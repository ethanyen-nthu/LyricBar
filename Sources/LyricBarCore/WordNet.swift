// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Accelerate
import Foundation

/// The two networks that make out sung words: one takes the voice out of a song (the 2-stem model of Deezer's Spleeter,
/// MIT licence, vocals half only), the other says which speech sound is heard at every moment (LyricsAlignment-Multilingual
/// by Jiawen Huang, MIT licence). Their numbers are packed into `words.model` by `scripts/word-model/export.py`.
///
/// Everything is worked out on this Mac's processor. The sound itself is not kept.
public final class WordNet {
    /// Sound goes in at this rate, in one channel.
    public static let sampleRate = 22_050.0
    /// Samples looked at in one go (23.8 s), and what comes out of it.
    public static let chunk = 1024 * 512
    public static let steps = 682
    /// Samples from one step to the next: 0.035 s.
    public static let stride = 768
    public static var stepSeconds: Double { Double(stride) / sampleRate }
    /// Steps at each end that only give the middle its surroundings.
    public static let margin = 55
    /// How many speech sounds there are, the gap between two words (69) and "nothing new" (71) included.
    public static let sounds = 72

    private struct Table {
        var rows: Int
        var columns: Int
        var values: [Float]
    }

    /// One of the four kinds of places in a picture made twice as large: which rows and columns of the kernel land there.
    private struct Corner {
        var y: Int
        var x: Int
        var ky: [Int]
        var kx: [Int]
        var weights: [Float]
    }

    private var tables: [String: Table] = [:]
    private var corners: [[Corner]] = []
    private let window2048: [Float]
    private let window512: [Float]
    private let bank: [(first: Int, weights: [Float])]

    /// Nil when the file is not what it should be.
    public init?(model: Data) {
        window2048 = (0..<2048).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / 2048)) }
        window512 = (0..<512).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / 512)) }
        func mel(_ f: Double) -> Double { 2595 * log10(1 + f / 700) }
        let edges = (0..<130).map { 700 * (pow(10, mel(11_025) * Double($0) / 129 / 2595) - 1) }
        bank = (0..<128).map { b in
            let a = edges[b], c = edges[b + 1], d = edges[b + 2]
            let all = (0...256).map { bin -> Float in
                let f = Double(bin) * 11_025 / 256
                return Float(max(0, min((f - a) / (c - a), (d - f) / (d - c))))
            }
            guard let first = all.firstIndex(where: { $0 > 0 }), let last = all.lastIndex(where: { $0 > 0 }) else { return (0, []) }
            return (first, Array(all[first...last]))
        }
        guard Self.read(model, into: &tables) else { return nil }
        for i in 0..<6 {
            guard let kernel = tables["d\(i).w"] else { return nil }
            corners.append(Self.corners(of: kernel))
            tables["d\(i).w"] = nil
        }
    }

    private static func read(_ data: Data, into tables: inout [String: Table]) -> Bool {
        var at = 0
        let bytes = [UInt8](data)
        func number() -> Int? {
            guard at + 4 <= bytes.count else { return nil }
            defer { at += 4 }
            return Int(UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24)
        }
        func floats(_ count: Int) -> [Float]? {
            guard count >= 0, at + count * 4 <= bytes.count else { return nil }
            var out = [Float](repeating: 0, count: count)
            out.withUnsafeMutableBytes { target in
                bytes.withUnsafeBytes { target.copyMemory(from: UnsafeRawBufferPointer(rebasing: $0[at..<(at + count * 4)])) }
            }
            at += count * 4
            return out
        }
        guard bytes.count > 8, Array(bytes[0..<4]) == Array("LBW1".utf8) else { return false }
        at = 4
        guard let count = number(), count < 1000 else { return false }
        for _ in 0..<count {
            guard at < bytes.count else { return false }
            let length = Int(bytes[at])
            guard at + 1 + length + 1 <= bytes.count, let name = String(bytes: bytes[(at + 1)..<(at + 1 + length)], encoding: .utf8) else { return false }
            at += 1 + length
            let small = bytes[at] == 1
            at += 1
            guard let rows = number(), let columns = number(), rows * columns < 40_000_000 else { return false }
            if small {
                guard let scales = floats(rows), at + rows * columns <= bytes.count else { return false }
                var values = [Float](repeating: 0, count: rows * columns)
                for r in 0..<rows {
                    let scale = scales[r], from = at + r * columns
                    for c in 0..<columns { values[r * columns + c] = Float(Int8(bitPattern: bytes[from + c])) * scale }
                }
                at += rows * columns
                tables[name] = Table(rows: rows, columns: columns, values: values)
            } else {
                guard let values = floats(rows * columns) else { return false }
                tables[name] = Table(rows: rows, columns: columns, values: values)
            }
        }
        return at == bytes.count && count == 78
    }

    private static func corners(of kernel: Table) -> [Corner] {
        let channels = kernel.columns / 25
        var out: [Corner] = []
        for y in 0..<2 {
            for x in 0..<2 {
                // The place 2r + y of the large picture, one further because of the edge, is 2i + k.
                let ky = (0..<5).filter { ($0 + y + 1) % 2 == 0 }, kx = (0..<5).filter { ($0 + x + 1) % 2 == 0 }
                var weights: [Float] = []
                weights.reserveCapacity(kernel.rows * channels * ky.count * kx.count)
                for row in 0..<kernel.rows {
                    for c in 0..<channels {
                        for a in ky { for b in kx { weights.append(kernel.values[row * kernel.columns + c * 25 + a * 5 + b]) } }
                    }
                }
                out.append(Corner(y: y, x: x, ky: ky, kx: kx, weights: weights))
            }
        }
        return out
    }

    // MARK: Hearing

    /// For every step, how likely each speech sound is (logarithms, `sounds` for each of `steps`).
    /// `samples` are `chunk` of them, as loud as a finished recording usually is.
    public func hear(_ samples: [Float]) -> [Float] {
        precondition(samples.count == Self.chunk)
        return listen(to: voice(in: samples))
    }

    /// The same, and the voice alone, for somebody else to listen to.
    func hearing(_ samples: [Float]) -> (likely: [Float], voice: [Float]) {
        precondition(samples.count == Self.chunk)
        let voice = voice(in: samples)
        return (listen(to: voice), voice)
    }

    private func numbers(_ name: String) -> [Float] { tables[name]?.values ?? [] }

    // MARK: Arithmetic

    /// `a` (m by p) times `b` (p by n).
    private static func multiply(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, _ out: UnsafeMutablePointer<Float>, m: Int, n: Int, p: Int) {
        vDSP_mmul(a, 1, b, 1, out, 1, vDSP_Length(m), vDSP_Length(n), vDSP_Length(p))
    }

    /// Copies every `step`th number, and zeros where the row (`width` long, `from` being `shift` into it) has none.
    @inline(__always)
    private static func spreadOut(_ from: UnsafePointer<Float>, _ to: UnsafeMutablePointer<Float>, step: Int, shift: Int, width: Int, count: Int) {
        let first = min(count, shift >= 0 ? 0 : (-shift + step - 1) / step)
        let end = max(first, min(count, (width - 1 - shift) / step + 1))
        if first > 0 { to.update(repeating: 0, count: first) }
        if end < count { (to + end).update(repeating: 0, count: count - end) }
        if step == 1 {
            (to + first).update(from: from + first, count: end - first)
        } else {
            var one: Float = 1
            if end > first { vDSP_vsmul(from + first * step, step, &one, to + first, 1, vDSP_Length(end - first)) }
        }
    }

    /// A layer that looks at a small window around every place. Pictures are kept channel by channel, row by row.
    private static func convolve(
        _ x: [Float], channels: Int, height: Int, width: Int, weights: [Float], bias: [Float],
        kernel: (y: Int, x: Int), step: Int, before: Int, spread: Int = 1, outHeight: Int, outWidth: Int
    ) -> [Float] {
        let outs = bias.count, depth = channels * kernel.y * kernel.x
        var result = [Float](repeating: 0, count: outs * outHeight * outWidth)
        // Enough places at once for the multiplication to be worth it.
        let rows = max(1, min(outHeight, 1024 / outWidth))
        var columns = [Float](repeating: 0, count: depth * rows * outWidth)
        var product = [Float](repeating: 0, count: outs * rows * outWidth)
        x.withUnsafeBufferPointer { x in
            weights.withUnsafeBufferPointer { weights in
                result.withUnsafeMutableBufferPointer { result in
                    columns.withUnsafeMutableBufferPointer { columns in
                        product.withUnsafeMutableBufferPointer { product in
                            var top = 0
                            while top < outHeight {
                                let count = min(rows, outHeight - top), places = count * outWidth
                                var line = 0
                                for c in 0..<channels {
                                    for ky in 0..<kernel.y {
                                        for kx in 0..<kernel.x {
                                            for r in 0..<count {
                                                let to = columns.baseAddress! + line * places + r * outWidth
                                                let iy = (top + r) * step - before + ky * spread
                                                guard iy >= 0, iy < height else { to.update(repeating: 0, count: outWidth); continue }
                                                let from = x.baseAddress! + (c * height + iy) * width
                                                spreadOut(from + (kx * spread - before), to, step: step, shift: kx * spread - before, width: width, count: outWidth)
                                            }
                                            line += 1
                                        }
                                    }
                                }
                                multiply(weights.baseAddress!, columns.baseAddress!, product.baseAddress!, m: outs, n: places, p: depth)
                                for o in 0..<outs {
                                    var add = bias[o]
                                    vDSP_vsadd(product.baseAddress! + o * places, 1, &add, result.baseAddress! + (o * outHeight + top) * outWidth, 1, vDSP_Length(places))
                                }
                                top += count
                            }
                        }
                    }
                }
            }
        }
        return result
    }

    /// A layer that makes a picture twice as large.
    private static func enlarge(_ x: [Float], channels: Int, height: Int, width: Int, corners: [Corner], bias: [Float]) -> [Float] {
        let outs = bias.count, wide = width * 2
        var result = [Float](repeating: 0, count: outs * height * 2 * wide)
        let rows = max(1, min(height, 1024 / width))
        var columns = [Float](repeating: 0, count: channels * 9 * rows * width)
        var product = [Float](repeating: 0, count: outs * rows * width)
        x.withUnsafeBufferPointer { x in
            result.withUnsafeMutableBufferPointer { result in
                columns.withUnsafeMutableBufferPointer { columns in
                    product.withUnsafeMutableBufferPointer { product in
                        for corner in corners {
                            let depth = channels * corner.ky.count * corner.kx.count
                            corner.weights.withUnsafeBufferPointer { weights in
                                var top = 0
                                while top < height {
                                    let count = min(rows, height - top), places = count * width
                                    var line = 0
                                    for c in 0..<channels {
                                        for ky in corner.ky {
                                            for kx in corner.kx {
                                                for r in 0..<count {
                                                    let to = columns.baseAddress! + line * places + r * width
                                                    let iy = (2 * (top + r) + corner.y + 1 - ky) / 2
                                                    guard 2 * (top + r) + corner.y + 1 >= ky, iy < height else { to.update(repeating: 0, count: width); continue }
                                                    let from = x.baseAddress! + (c * height + iy) * width
                                                    // Always even, so this is exact below zero too.
                                                    let shift = (corner.x + 1 - kx) / 2
                                                    spreadOut(from + shift, to, step: 1, shift: shift, width: width, count: width)
                                                }
                                                line += 1
                                            }
                                        }
                                    }
                                    multiply(weights.baseAddress!, columns.baseAddress!, product.baseAddress!, m: outs, n: places, p: depth)
                                    for o in 0..<outs {
                                        var add = bias[o]
                                        for r in 0..<count {
                                            let to = result.baseAddress! + (o * height * 2 + 2 * (top + r) + corner.y) * wide + corner.x
                                            let from = product.baseAddress! + (o * count + r) * width
                                            vDSP_vsadd(from, 1, &add, to, 2, vDSP_Length(width))
                                        }
                                    }
                                    top += count
                                }
                            }
                        }
                    }
                }
            }
        }
        return result
    }

    /// Every channel times its own number, plus its own number.
    private static func scale(_ x: inout [Float], by a: [Float], plus c: [Float]) {
        let size = x.count / a.count
        x.withUnsafeMutableBufferPointer { x in
            for channel in a.indices {
                let row = x.baseAddress! + channel * size
                var times = a[channel], add = c[channel]
                vDSP_vsmsa(row, 1, &times, &add, row, 1, vDSP_Length(size))
            }
        }
    }

    /// Makes what is below zero smaller, or nothing.
    private static func soften(_ x: inout [Float], by share: Float) {
        x.withUnsafeMutableBufferPointer { x in
            for i in 0..<x.count {
                let v = x[i]
                x[i] = v < 0 ? v * share : v
            }
        }
    }

    // MARK: The voice alone

    private func voice(in samples: [Float]) -> [Float] {
        let size = 2048, hop = 512, bins = 1024, block = 512, frames = Self.chunk / hop
        var re = [Float](repeating: 0, count: frames * size), im = re
        var a = [Float](repeating: 0, count: size), b = a
        for t in 0..<frames {
            for i in 0..<size {
                let at = t * hop - size / 2 + i
                a[i] = at >= 0 && at < samples.count ? samples[at] * window2048[i] : 0
                b[i] = 0
            }
            SpectrumAnalyzer.fft(&a, &b)
            for i in 0..<size { re[t * size + i] = a[i]; im[t * size + i] = b[i] }
        }
        var out = [Float](repeating: 0, count: samples.count)
        for start in Swift.stride(from: 0, to: frames, by: block) {
            var loud = [Float](repeating: 0, count: block * bins)
            for t in 0..<block {
                // It learnt from recordings with twice as many samples to add up.
                for f in 0..<bins {
                    let i = (start + t) * size + f
                    loud[t * bins + f] = 2 * (re[i] * re[i] + im[i] * im[i]).squareRoot()
                }
            }
            let share = voiceShare(loud, height: block, width: bins)
            for t in 0..<block {
                let row = (start + t) * size
                for i in 0..<size {
                    let f = i <= bins ? i : size - i
                    let part = f < bins ? share[t * bins + f] : 0
                    // The way back is the way there with the sign turned.
                    a[i] = re[row + i] * part
                    b[i] = -im[row + i] * part
                }
                SpectrumAnalyzer.fft(&a, &b)
                for i in 0..<size {
                    let at = (start + t) * hop - size / 2 + i
                    // Four windows lie over each other everywhere, and their squares add up to one and a half.
                    if at >= 0, at < out.count { out[at] += a[i] * window2048[i] / (Float(size) * 1.5) }
                }
            }
        }
        return out
    }

    /// For every moment and pitch, how much of the sound is the voice.
    private func voiceShare(_ loud: [Float], height: Int, width: Int) -> [Float] {
        var kept: [(x: [Float], channels: Int, height: Int, width: Int)] = []
        var x = loud, channels = 1, h = height, w = width
        for i in 0..<6 {
            let bias = numbers("c\(i).b")
            x = Self.convolve(x, channels: channels, height: h, width: w, weights: numbers("c\(i).w"), bias: bias,
                              kernel: (5, 5), step: 2, before: 1, outHeight: h / 2, outWidth: w / 2)
            channels = bias.count
            h /= 2
            w /= 2
            kept.append((x, channels, h, w))
            guard i < 5 else { break }
            Self.scale(&x, by: numbers("n\(i).a"), plus: numbers("n\(i).c"))
            Self.soften(&x, by: 0.2)
        }
        for i in 0..<6 {
            let bias = numbers("d\(i).b")
            x = Self.enlarge(x, channels: channels, height: h, width: w, corners: corners[i], bias: bias)
            channels = bias.count
            h *= 2
            w *= 2
            Self.soften(&x, by: 0)
            Self.scale(&x, by: numbers("n\(6 + i).a"), plus: numbers("n\(6 + i).c"))
            if i < 5 {
                let side = kept[4 - i]
                x = side.x + x
                channels += side.channels
            }
        }
        let two = Self.convolve(x, channels: 1, height: h, width: w, weights: numbers("f.w"), bias: numbers("f.b"),
                                kernel: (4, 4), step: 1, before: 3, spread: 2, outHeight: h, outWidth: w)
        let half = h * w
        return (0..<half).map { 0.5 / (1 + exp(-two[$0])) + 0.5 / (1 + exp(-two[half + $0])) }
    }

    // MARK: The sounds of speech

    private func listen(to voice: [Float]) -> [Float] {
        let bands = 128, frames = Self.steps * 3, channels = 32, size = 512
        var x = [Float](repeating: 0, count: bands * frames)
        var a = [Float](repeating: 0, count: size), b = a
        for t in 0..<frames {
            for i in 0..<size {
                let at = t * 256 - size / 2 + i
                a[i] = at >= 0 && at < voice.count ? voice[at] * window512[i] : 0
                b[i] = 0
            }
            SpectrumAnalyzer.fft(&a, &b)
            for (m, band) in bank.enumerated() {
                var sum: Float = 0
                for (i, weight) in band.weights.enumerated() {
                    let f = band.first + i
                    sum += weight * (a[f] * a[f] + b[f] * b[f])
                }
                x[m * frames + t] = sum
            }
        }
        func look(_ x: [Float], from: Int, _ name: String) -> [Float] {
            Self.convolve(x, channels: from, height: bands, width: frames, weights: numbers(name + ".w"), bias: numbers(name + ".b"),
                          kernel: (3, 3), step: 1, before: 1, outHeight: bands, outWidth: frames)
        }
        x = look(x, from: 1, "e0")
        Self.soften(&x, by: 0)
        var y = x
        Self.settle(&y, channels: channels, bands: bands, frames: frames, by: numbers("l1.a"), plus: numbers("l1.c"))
        y = look(y, from: channels, "e1")
        Self.settle(&y, channels: channels, bands: bands, frames: frames, by: numbers("l2.a"), plus: numbers("l2.c"))
        y = look(y, from: channels, "e2")
        for i in y.indices { y[i] += x[i] }

        // The loudest of two bands and three moments.
        let steps = Self.steps, half = bands / 2, wide = channels * half
        var small = [Float](repeating: 0, count: steps * wide)
        for c in 0..<channels {
            for f in 0..<half {
                let one = (c * bands + 2 * f) * frames, two = one + frames
                for t in 0..<steps {
                    let i = t * 3
                    small[t * wide + c * half + f] = max(max(y[one + i], max(y[one + i + 1], y[one + i + 2])), max(y[two + i], max(y[two + i + 1], y[two + i + 2])))
                }
            }
        }
        var h = Self.through(small, rows: steps, weights: numbers("fc.w"), bias: numbers("fc.b"))
        h = remember(h, steps: steps)
        for i in 1...2 { h = gate(h, steps: steps, layer: i) }
        var out = Self.through(h, rows: steps, weights: numbers("out.w"), bias: numbers("out.b"))
        for t in 0..<steps {
            let row = t * Self.sounds
            let top = out[row..<(row + Self.sounds)].max() ?? 0
            var sum: Float = 0
            for i in 0..<Self.sounds { sum += exp(out[row + i] - top) }
            let less = top + log(sum)
            for i in 0..<Self.sounds { out[row + i] -= less }
        }
        return out
    }

    /// `x / 2 * (1 + erf(x / √2))` for x from -6 to 6.
    private static let bends: [Float] = (0...1536).map { let x = Double($0) / 128 - 6; return Float(0.5 * x * (1 + erf(x * 0.5.squareRoot()))) }

    /// Brings the bands of every moment to the same size, and bends what is below zero (GELU).
    private static func settle(_ x: inout [Float], channels: Int, bands: Int, frames: Int, by a: [Float], plus c: [Float]) {
        let v = UnsafeMutablePointer<Float>.allocate(capacity: frames), count = vDSP_Length(frames)
        defer { v.deallocate() }
        var perOne: Float = 128, middle: Float = 768, end: Float = 6, back: Float = -6
        bends.withUnsafeBufferPointer { bent in x.withUnsafeMutableBufferPointer { x in
            var mean = [Float](repeating: 0, count: frames), square = mean
            for channel in 0..<channels {
                let base = x.baseAddress! + channel * bands * frames
                for t in 0..<frames { mean[t] = 0; square[t] = 0 }
                for f in 0..<bands { let row = base + f * frames; for t in 0..<frames { mean[t] += row[t] } }
                for t in 0..<frames { mean[t] /= Float(bands) }
                for f in 0..<bands { let row = base + f * frames; for t in 0..<frames { let d = row[t] - mean[t]; square[t] += d * d } }
                for t in 0..<frames { square[t] = 1 / (square[t] / Float(bands) + 1e-5).squareRoot() }
                for f in 0..<bands {
                    let row = base + f * frames
                    var times = a[f], add = c[f]
                    vDSP_vsub(mean, 1, row, 1, v, 1, count)
                    vDSP_vmul(v, 1, square, 1, v, 1, count)
                    vDSP_vsmsa(v, 1, &times, &add, v, 1, count)
                    // The bend from a table: it is wanted seventeen million times for one stretch. Beyond its end everything stays as it is.
                    vDSP_vtabi(v, 1, &perOne, &middle, bent.baseAddress!, 1, vDSP_Length(bent.count), row, 1, count)
                    vDSP_vthr(v, 1, &end, v, 1, count)
                    vDSP_vsadd(v, 1, &back, v, 1, count)
                    vDSP_vadd(row, 1, v, 1, row, 1, count)
                }
            }
        } }
    }

    /// `x` holds one row after another; every row through the same weights.
    private static func through(_ x: [Float], rows: Int, weights: [Float], bias: [Float]) -> [Float] {
        let outs = bias.count, wide = x.count / rows
        var turned = [Float](repeating: 0, count: weights.count)
        vDSP_mtrans(weights, 1, &turned, 1, vDSP_Length(wide), vDSP_Length(outs))
        var out = [Float](repeating: 0, count: rows * outs)
        multiply(x, turned, &out, m: rows, n: outs, p: wide)
        for r in 0..<rows { for i in 0..<outs { out[r * outs + i] += bias[i] } }
        return out
    }

    private static func bend(_ x: Float) -> Float { 1 / (1 + exp(-x)) }

    /// The layer with a memory (LSTM), once forwards and once backwards.
    private func remember(_ x: [Float], steps: Int) -> [Float] {
        let size = 256
        var out = [Float](repeating: 0, count: steps * size * 2)
        for (side, name) in ["r0f", "r0b"].enumerated() {
            let inputs = Self.through(x, rows: steps, weights: numbers(name + ".x"), bias: numbers(name + ".b"))
            let own = numbers(name + ".h")
            var h = [Float](repeating: 0, count: size), c = h
            var back = [Float](repeating: 0, count: size * 4)
            for n in 0..<steps {
                let t = side == 0 ? n : steps - 1 - n
                Self.multiply(own, h, &back, m: size * 4, n: 1, p: size)
                let row = t * size * 4
                for i in 0..<size {
                    let put = Self.bend(inputs[row + i] + back[i]), keep = Self.bend(inputs[row + size + i] + back[size + i])
                    let new = tanh(inputs[row + 2 * size + i] + back[2 * size + i]), show = Self.bend(inputs[row + 3 * size + i] + back[3 * size + i])
                    c[i] = keep * c[i] + put * new
                    h[i] = show * tanh(c[i])
                    out[t * size * 2 + side * size + i] = h[i]
                }
            }
        }
        return out
    }

    /// The same kind of layer looking at one moment at a time, as this network was made.
    private func gate(_ x: [Float], steps: Int, layer: Int) -> [Float] {
        let size = 256
        var out = [Float](repeating: 0, count: steps * size * 2)
        for (side, name) in ["r\(layer)f", "r\(layer)b"].enumerated() {
            let inputs = Self.through(x, rows: steps, weights: numbers(name + ".x"), bias: numbers(name + ".b"))
            for t in 0..<steps {
                let row = t * size * 4
                for i in 0..<size {
                    let c = Self.bend(inputs[row + i]) * tanh(inputs[row + 2 * size + i])
                    out[t * size * 2 + side * size + i] = Self.bend(inputs[row + 3 * size + i]) * tanh(c)
                }
            }
        }
        return out
    }
}
