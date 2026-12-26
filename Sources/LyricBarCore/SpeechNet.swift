// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Accelerate
import Foundation

/// A large network that writes down speech in many languages (Omnilingual ASR, 300M, CTC, by Meta; Apache License 2.0). It is
/// not asked what is sung, which the lyrics say already, but how likely every letter or character is at every moment.
///
/// The voice goes in alone, as `WordNet` takes it out of the song. The numbers stay in their file, about two bits each, and are
/// unpacked one layer at a time, so that the network takes little memory. `scripts/word-model/small.py` makes the file.
public final class SpeechNet {
    public static let sampleRate = 16_000.0
    /// Samples and seconds from one step to the next.
    public static let stride = 320
    public static let stepSeconds = 0.02
    /// "Nothing new", and the gap between two words.
    public static let nothing = 0, gap = 4

    private enum Kind: UInt8 { case floats, bytes, nibbles, text, coded }
    private struct Entry {
        var kind: Kind
        var rows: Int
        var columns: Int
        var at: Int
    }

    private static let width = 1024, heads = 16, layers = 24, front = 512
    private let data: Data
    private var entries: [String: Entry] = [:]
    /// What each letter, syllable or character is called in the network.
    public let letters: [String: Int]
    private let curve: [Float]
    private var room = [Float]()

    /// Nil when the file is missing or not what it should be.
    public init?(file: URL) {
        guard let data = try? Data(contentsOf: file, options: .alwaysMapped), data.count > 1_000_000, data.prefix(4) == Data("LBB1".utf8) else { return nil }
        self.data = data
        var at = 4, found: [String: Entry] = [:]
        func number(_ bytes: Int) -> Int? {
            guard at + bytes <= data.count else { return nil }
            defer { at += bytes }
            return (0..<bytes).reduce(0) { $0 | Int(data[data.startIndex + at + $1]) << (8 * $1) }
        }
        guard let count = number(4), count < 2000 else { return nil }
        for _ in 0..<count {
            guard let length = number(1), at + length <= data.count, let name = String(data: data[(at)..<(at + length)], encoding: .utf8) else { return nil }
            at += length
            guard let code = number(1), let kind = Kind(rawValue: UInt8(code)), let rows = number(4), let columns = number(4), let place = number(8),
                  rows > 0, columns > 0, rows <= 20_000_000 / columns else { return nil }
            let size = rows * columns
            let bytes: Int
            switch kind {
            case .floats: bytes = size * 4
            case .bytes: bytes = size / 32 * 34
            case .nibbles: bytes = size / 32 * 18
            case .text: bytes = size
            case .coded: bytes = 16 + rows * 9 + columns * 4
            }
            guard place >= 0, place % 16 == 0, place + bytes <= data.count, kind == .floats || kind == .text || kind == .coded || size % 32 == 0 else { return nil }
            found[name] = Entry(kind: kind, rows: rows, columns: columns, at: place)
        }
        entries = found
        guard let names = found["letters"], names.kind == .text, let text = String(data: data[names.at..<(names.at + names.rows * names.columns)], encoding: .utf8),
              found["final_proj.w"] != nil, found["layers.\(Self.layers - 1).ffn.output_proj.w"] != nil else { return nil }
        letters = Dictionary(text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { (String($0.element), $0.offset) }, uniquingKeysWith: { a, _ in a })
        curve = (0...8192).map { i -> Float in
            let x = Double(i) / 512 - 8
            return Float(x * 0.5 * (1 + erf(x / 2.0.squareRoot())))
        }
    }

    /// How every piece of every line is written in the network's letters, as `LineProgress.tokens` cuts it: numbers out of
    /// `letters`. A piece it cannot write has none.
    public func spelled(_ lines: [String]) -> [[[Int]]] {
        lines.map { line in
            LineProgress.tokens(line).map { piece in
                piece.lowercased().precomposedStringWithCanonicalMapping.flatMap { letter -> [Int] in
                    guard letter.isLetter else { return [] }
                    if let known = letters[String(letter)] { return [known] }
                    return String(letter).folding(options: .diacriticInsensitive, locale: nil).compactMap { letters[String($0)] }
                }
            }
        }
    }

    /// Seconds spent on each kind of work, for the tests; nil otherwise.
    static var clock: [String: Double]?

    private func timed<T>(_ name: String, _ work: () -> T) -> T {
        guard Self.clock != nil else { return work() }
        let began = ProcessInfo.processInfo.systemUptime
        defer { Self.clock?[name, default: 0] += ProcessInfo.processInfo.systemUptime - began }
        return work()
    }

    // MARK: Arithmetic

    /// The numbers of a table, unpacked.
    private func numbers(_ name: String) -> [Float] {
        guard let entry = entries[name] else { return [] }
        var out = [Float](repeating: 0, count: entry.rows * entry.columns)
        out.withUnsafeMutableBufferPointer { unpack(entry, into: $0.baseAddress!) }
        return out
    }

    private func unpack(_ entry: Entry, into out: UnsafeMutablePointer<Float>) {
        let size = entry.rows * entry.columns, blocks = size / 32
        data.withUnsafeBytes { all in
            let from = all.baseAddress! + entry.at
            guard entry.kind != .floats else { memcpy(out, from, size * 4); return }
            guard entry.kind != .coded else { Self.decode(entry, from, end: all.baseAddress! + all.count, into: out); return }
            // First what each group of 32 is to be multiplied by, then the groups.
            var steps = [Float](repeating: 0, count: blocks)
            steps.withUnsafeMutableBufferPointer { steps in
                var half = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: from), height: 1, width: vImagePixelCount(blocks), rowBytes: blocks * 2)
                var full = vImage_Buffer(data: steps.baseAddress!, height: 1, width: vImagePixelCount(blocks), rowBytes: blocks * 4)
                vImageConvert_Planar16FtoPlanarF(&half, &full, 0)
            }
            let packed = (from + blocks * 2).assumingMemoryBound(to: UInt8.self)
            if entry.kind == .nibbles {
                for b in 0..<blocks {
                    let pair = UnsafeRawPointer(packed + b * 16).loadUnaligned(as: SIMD16<UInt8>.self), to = UnsafeMutableRawPointer(out + b * 32), step = steps[b]
                    let low = SIMD16<Float>(SIMD16<Int8>(truncatingIfNeeded: pair & 15) &- 8) * step
                    let high = SIMD16<Float>(SIMD16<Int8>(truncatingIfNeeded: pair &>> 4) &- 8) * step
                    to.storeBytes(of: low, as: SIMD16<Float>.self)
                    (to + 64).storeBytes(of: high, as: SIMD16<Float>.self)
                }
            } else {
                for b in 0..<blocks {
                    let row = UnsafeRawPointer(packed + b * 32), to = UnsafeMutableRawPointer(out + b * 32), step = steps[b]
                    to.storeBytes(of: SIMD16<Float>(row.loadUnaligned(as: SIMD16<Int8>.self)) * step, as: SIMD16<Float>.self)
                    (to + 64).storeBytes(of: SIMD16<Float>((row + 16).loadUnaligned(as: SIMD16<Int8>.self)) * step, as: SIMD16<Float>.self)
                }
            }
        }
    }

    /// Numbers written in as few bits as their odds allow (rANS): whole ones, to be multiplied by a step for their row and one
    /// for their column. Rows that are about as busy share their odds. Every block of rows stands alone, so all cores can help.
    private static func decode(_ entry: Entry, _ from: UnsafeRawPointer, end: UnsafeRawPointer, into out: UnsafeMutablePointer<Float>) {
        let rows = entry.rows, columns = entry.columns
        let head = from.assumingMemoryBound(to: UInt32.self)
        let perBlock = Int(head[0]), blocks = Int(head[1]), kinds = Int(head[2])
        guard perBlock > 0, blocks == (rows + perBlock - 1) / perBlock, (1...256).contains(kinds) else { return }
        let steps = (from + 16).assumingMemoryBound(to: Float.self), columnSteps = steps + rows
        let kind = UnsafeRawPointer(columnSteps + columns).assumingMemoryBound(to: UInt8.self)
        // For each of 4096 places: which number it stands for, how many places that number has, and how far into them this one is.
        let places = UnsafeMutablePointer<UInt32>.allocate(capacity: kinds * 4096)
        defer { places.deallocate() }
        places.initialize(repeating: 0, count: kinds * 4096)
        let odds = UnsafeRawPointer(kind + (rows + 3) / 4 * 4).assumingMemoryBound(to: UInt16.self)
        var at = 0
        for k in 0..<kinds {
            // The first number that has odds, how many have, the odds of the mark for all others, and then theirs.
            guard UnsafeRawPointer(odds + at + 3) <= end else { return }
            let first = Int(odds[at]), many = Int(odds[at + 1])
            guard first + many <= 254, UnsafeRawPointer(odds + at + 3 + many) <= end else { return }
            var place = 0
            for i in 0...many {
                let number = i == many ? 254 : first + i, count = Int(odds[at + (i == many ? 2 : 3 + i)])
                guard place + count <= 4096 else { return }
                for j in 0..<count { places[k * 4096 + place + j] = UInt32(number) << 24 | UInt32(count - 1) << 12 | UInt32(j) }
                place += count
            }
            at += 3 + many
        }
        let starts = UnsafeRawPointer(odds + (at + 1) / 2 * 2).assumingMemoryBound(to: UInt32.self)
        guard UnsafeRawPointer(starts + blocks + 1) <= end else { return }
        DispatchQueue.concurrentPerform(iterations: blocks) { b in
            guard from + Int(starts[b]) + 32 <= end else { return }
            let first = (from + Int(starts[b])).assumingMemoryBound(to: UInt32.self)
            var words = UnsafeRawPointer(first + 8).assumingMemoryBound(to: UInt16.self)
            withUnsafeTemporaryAllocation(of: UInt32.self, capacity: 8) { states in
                for i in 0..<8 { states[i] = first[i] }
                for r in (b * perBlock)..<min(rows, (b + 1) * perBlock) {
                    // The file ends with room for one row more than there is, so that this is all there is to check.
                    guard UnsafeRawPointer(words + columns * 2) <= end, Int(kind[r]) < kinds else { return }
                    let table = places + Int(kind[r]) * 4096, step = steps[r], to = out + r * columns
                    for c in 0..<columns {
                        let i = c & 7
                        var state = states[i]
                        let place = table[Int(state & 4095)]
                        state = (((place >> 12) & 4095) + 1) &* (state >> 12) &+ (place & 4095)
                        if state < 65536 {
                            state = state << 16 | UInt32(words.pointee)
                            words += 1
                        }
                        states[i] = state
                        var number = Int32(place >> 24) &- 127
                        if number == 127 {
                            number = Int32(Int16(bitPattern: words.pointee))
                            words += 1
                        }
                        to[c] = Float(number)
                    }
                    var by = step
                    vDSP_vsmul(to, 1, &by, to, 1, vDSP_Length(columns))
                    vDSP_vmul(to, 1, columnSteps, 1, to, 1, vDSP_Length(columns))
                }
            }
        }
    }

    /// `out` = `x` (rows by p) times the table (p by n), plus its bias.
    private func apply(_ name: String, _ x: [Float], rows: Int) -> [Float] {
        guard let entry = entries[name + ".w"] else { return [] }
        let size = entry.rows * entry.columns
        if room.count < size { room = [Float](repeating: 0, count: size) }
        var out = [Float](repeating: 0, count: rows * entry.columns)
        room.withUnsafeMutableBufferPointer { room in
            timed("unpacking") { unpack(entry, into: room.baseAddress!) }
            timed("multiplying") { x.withUnsafeBufferPointer { x in
                out.withUnsafeMutableBufferPointer { out in
                    vDSP_mmul(x.baseAddress!, 1, room.baseAddress!, 1, out.baseAddress!, 1, vDSP_Length(rows), vDSP_Length(entry.columns), vDSP_Length(entry.rows))
                }
            } }
        }
        add(numbers(name + ".b"), to: &out)
        return out
    }

    /// The same row of numbers added to every row.
    private func add(_ bias: [Float], to x: inout [Float]) {
        let n = bias.count
        x.withUnsafeMutableBufferPointer { x in
            for r in 0..<(x.count / n) { vDSP_vadd(x.baseAddress! + r * n, 1, bias, 1, x.baseAddress! + r * n, 1, vDSP_Length(n)) }
        }
    }

    private static func add(_ y: [Float], to x: inout [Float]) {
        x.withUnsafeMutableBufferPointer { vDSP_vadd($0.baseAddress!, 1, y, 1, $0.baseAddress!, 1, vDSP_Length(y.count)) }
    }

    /// Every row brought to the same middle and spread, then to its own.
    private func even(_ x: inout [Float], _ name: String) {
        let times = numbers(name + ".lw"), plus = numbers(name + ".b"), n = times.count, count = vDSP_Length(n)
        x.withUnsafeMutableBufferPointer { x in
            for r in 0..<(x.count / n) {
                let row = x.baseAddress! + r * n
                var mean: Float = 0, square: Float = 0
                vDSP_meanv(row, 1, &mean, count)
                mean = -mean
                vDSP_vsadd(row, 1, &mean, row, 1, count)
                vDSP_measqv(row, 1, &square, count)
                var by = 1 / (square + 1e-5).squareRoot()
                vDSP_vsmul(row, 1, &by, row, 1, count)
                vDSP_vma(row, 1, times, 1, plus, 1, row, 1, count)
            }
        }
    }

    /// The bend between two layers (GELU).
    private func bend(_ x: inout [Float]) {
        let count = x.count
        var kept = [Float](repeating: 0, count: count)
        x.withUnsafeMutableBufferPointer { x in
            kept.withUnsafeMutableBufferPointer { kept in
                var low: Float = -8, high: Float = 8, scale: Float = 512, zero: Float = 4096
                vDSP_vclip(x.baseAddress!, 1, &low, &high, kept.baseAddress!, 1, vDSP_Length(count))
                for i in 0..<count { x[i] = max(x[i] - 8, 0) }
                vDSP_vtabi(kept.baseAddress!, 1, &scale, &zero, curve, vDSP_Length(curve.count), kept.baseAddress!, 1, vDSP_Length(count))
                vDSP_vadd(x.baseAddress!, 1, kept.baseAddress!, 1, x.baseAddress!, 1, vDSP_Length(count))
            }
        }
    }

    // MARK: Hearing

    /// How many steps so many samples give.
    public static func steps(of samples: Int) -> Int { max(0, (samples - 400) / stride + 1) }

    /// For every step, how likely each of `chosen` (numbers out of `letters`) is, as logarithms: a row for each step.
    public func hear(_ voice: [Float], chosen: [Int]) -> [Float] {
        let steps = Self.steps(of: voice.count)
        guard steps > 0 else { return [] }
        // As loud as the network is used to.
        var sound = voice, mean: Float = 0, square: Float = 0
        vDSP_meanv(sound, 1, &mean, vDSP_Length(sound.count))
        mean = -mean
        vDSP_vsadd(voice, 1, &mean, &sound, 1, vDSP_Length(sound.count))
        vDSP_measqv(sound, 1, &square, vDSP_Length(sound.count))
        let by = 1 / (square.squareRoot() + 1e-7)
        for i in sound.indices { sound[i] *= by }

        var x: [Float] = []
        x.reserveCapacity(steps * Self.front)
        let pieces = (0..<7).map { i in (weights: numbers("conv\(i).w"), bias: numbers("conv\(i).b"), kernel: [10, 3, 3, 3, 3, 2, 2][i], step: i == 0 ? 5 : 2) }
        // A few seconds at a time, for the first layers make a lot out of every one.
        let front = ProcessInfo.processInfo.systemUptime
        for from in Swift.stride(from: 0, to: steps, by: 200) {
            let count = min(200, steps - from)
            var part = Array(sound[(from * Self.stride)..<((from + count - 1) * Self.stride + 400)]), wide = 1
            for (i, layer) in pieces.enumerated() {
                part = Self.convolve(part, wide: wide, layer.weights, outs: Self.front, kernel: layer.kernel, step: layer.step)
                wide = Self.front
                add(layer.bias, to: &part)
                even(&part, "conv\(i).ln")
                timed("bending") { bend(&part) }
            }
            x += part
        }
        Self.clock?["front"] = ProcessInfo.processInfo.systemUptime - front
        even(&x, "post_extract_layer_norm")
        x = apply("model_dim_proj", x, rows: steps)
        var place = timed("around") { around(x, steps: steps) }
        bend(&place)
        Self.add(place, to: &x)
        for l in 0..<Self.layers {
            let name = "layers.\(l)."
            var y = x
            even(&y, name + "self_attn_layer_norm")
            Self.add(attend(y, name + "self_attn.", steps: steps), to: &x)
            y = x
            even(&y, name + "ffn_layer_norm")
            y = apply(name + "ffn.inner_proj", y, rows: steps)
            timed("bending") { bend(&y) }
            Self.add(apply(name + "ffn.output_proj", y, rows: steps), to: &x)
        }
        even(&x, "layer_norm")
        let all = apply("final_proj", x, rows: steps), kinds = all.count / steps
        var out = [Float](repeating: 0, count: steps * chosen.count), powers = [Float](repeating: 0, count: kinds)
        for t in 0..<steps {
            let row = Array(all[(t * kinds)..<((t + 1) * kinds)])
            var top: Float = 0, sum: Float = 0, n = Int32(kinds)
            vDSP_maxv(row, 1, &top, vDSP_Length(kinds))
            var down = -top
            var low = [Float](repeating: 0, count: kinds)
            vDSP_vsadd(row, 1, &down, &low, 1, vDSP_Length(kinds))
            vvexpf(&powers, low, &n)
            vDSP_sve(powers, 1, &sum, vDSP_Length(kinds))
            let whole = top + log(sum)
            for (i, c) in chosen.enumerated() { out[t * chosen.count + i] = row[c] - whole }
        }
        return out
    }

    /// A layer that looks at `kernel` places in a row. `x` has a row for every place.
    private static func convolve(_ x: [Float], wide: Int, _ weights: [Float], outs: Int, kernel: Int, step: Int) -> [Float] {
        let places = (x.count / wide - kernel) / step + 1
        var out = [Float](repeating: 0, count: places * outs)
        x.withUnsafeBufferPointer { x in
            weights.withUnsafeBufferPointer { weights in
                out.withUnsafeMutableBufferPointer { out in
                    for k in 0..<kernel {
                        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, Int32(places), Int32(outs), Int32(wide), 1, x.baseAddress! + k * wide, Int32(step * wide),
                                    weights.baseAddress! + k * wide * outs, Int32(outs), k == 0 ? 0 : 1, out.baseAddress!, Int32(outs))
                    }
                }
            }
        }
        return out
    }

    /// What is around every step, 1.3 seconds either way: tells the network where it is.
    private func around(_ x: [Float], steps: Int) -> [Float] {
        let groups = 16, wide = Self.width / groups, taps = 128
        let weights = numbers("pos.w")
        var out = [Float](repeating: 0, count: x.count), rows = [Float](repeating: 0, count: steps * taps * wide)
        for g in 0..<groups {
            x.withUnsafeBufferPointer { x in
                rows.withUnsafeMutableBufferPointer { rows in
                    for t in 0..<steps {
                        for k in 0..<taps {
                            let to = rows.baseAddress! + (t * taps + k) * wide, from = t + k - taps / 2
                            if from >= 0, from < steps { to.update(from: x.baseAddress! + from * Self.width + g * wide, count: wide) } else { to.update(repeating: 0, count: wide) }
                        }
                    }
                    weights.withUnsafeBufferPointer { weights in
                        out.withUnsafeMutableBufferPointer { out in
                            cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, Int32(steps), Int32(wide), Int32(taps * wide), 1, rows.baseAddress!, Int32(taps * wide),
                                        weights.baseAddress! + g * taps * wide * wide, Int32(wide), 0, out.baseAddress! + g * wide, Int32(Self.width))
                        }
                    }
                }
            }
        }
        add(numbers("pos.b"), to: &out)
        return out
    }

    /// Every step takes what it needs from all the others.
    private func attend(_ x: [Float], _ name: String, steps: Int) -> [Float] {
        let q = apply(name + "q_proj", x, rows: steps), k = apply(name + "k_proj", x, rows: steps), v = apply(name + "v_proj", x, rows: steps)
        let wide = Self.width / Self.heads
        var out = [Float](repeating: 0, count: x.count), share = [Float](repeating: 0, count: steps * steps)
        timed("sharing") { for h in 0..<Self.heads {
            share.withUnsafeMutableBufferPointer { share in
                q.withUnsafeBufferPointer { q in
                    k.withUnsafeBufferPointer { k in
                        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(steps), Int32(steps), Int32(wide), 1 / Float(wide).squareRoot(), q.baseAddress! + h * wide, Int32(Self.width),
                                    k.baseAddress! + h * wide, Int32(Self.width), 0, share.baseAddress!, Int32(steps))
                    }
                }
                var n = Int32(steps)
                for t in 0..<steps {
                    let row = share.baseAddress! + t * steps
                    var top: Float = 0, sum: Float = 0
                    vDSP_maxv(row, 1, &top, vDSP_Length(steps))
                    top = -top
                    vDSP_vsadd(row, 1, &top, row, 1, vDSP_Length(steps))
                    vvexpf(row, row, &n)
                    vDSP_sve(row, 1, &sum, vDSP_Length(steps))
                    sum = 1 / sum
                    vDSP_vsmul(row, 1, &sum, row, 1, vDSP_Length(steps))
                }
                v.withUnsafeBufferPointer { v in
                    out.withUnsafeMutableBufferPointer { out in
                        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, Int32(steps), Int32(wide), Int32(steps), 1, share.baseAddress!, Int32(steps),
                                    v.baseAddress! + h * wide, Int32(Self.width), 0, out.baseAddress! + h * wide, Int32(Self.width))
                    }
                }
            }
        } }
        return apply(name + "output_proj", out, rows: steps)
    }
}
