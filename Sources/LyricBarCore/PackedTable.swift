// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Accelerate
import Foundation

/// The tables of the networks, as `scripts/word-model/coded.py` writes them.
enum PackedTable {
    /// Numbers written in as few bits as their odds allow (rANS): whole ones, to be multiplied by a step for their row and, in
    /// some tables, one for their column. Rows that are about as busy share their odds. Every block of rows stands alone, so all cores can help.
    static func unpack(_ from: UnsafeRawPointer, end: UnsafeRawPointer, rows: Int, columns: Int, into out: UnsafeMutablePointer<Float>) {
        let head = from.assumingMemoryBound(to: UInt32.self)
        let perBlock = Int(head[0]), blocks = Int(head[1]), hasColumnSteps = head[3] & 1 == 0
        // Since 0.7.79 the steps can be written in two bytes each, and columns be of several kinds as well as rows.
        let isShort = head[3] & 2 != 0, columnKinds = max(1, Int(head[3] >> 8)), rowKinds = Int(head[2]), kinds = rowKinds * columnKinds
        let many = rows + (hasColumnSteps ? columns : 0), bytes = isShort ? (many * 2 + 3) / 4 * 4 : many * 4
        guard perBlock > 0, blocks == (rows + perBlock - 1) / perBlock, (1...256).contains(kinds), from + 16 + bytes + rows + columns < end else { return }
        let steps = UnsafeMutablePointer<Float>.allocate(capacity: many), columnSteps = steps + rows
        defer { steps.deallocate() }
        if isShort {
            let short = (from + 16).assumingMemoryBound(to: UInt16.self)
            for i in 0..<many { steps[i] = exp2(Float(short[i]) / 2048 - 24) }
        } else {
            memcpy(steps, from + 16, bytes)
        }
        let kind = (from + 16 + bytes).assumingMemoryBound(to: UInt8.self)
        let columnKind = columnKinds > 1 ? kind + rows : nil, kindBytes = rows + (isShort ? columns : 0)
        // For each of 4096 places: which number it stands for, how many places that number has, and how far into them this one is.
        let places = UnsafeMutablePointer<UInt32>.allocate(capacity: kinds * 4096)
        defer { places.deallocate() }
        places.initialize(repeating: 0, count: kinds * 4096)
        let odds = UnsafeRawPointer(kind + (kindBytes + 3) / 4 * 4).assumingMemoryBound(to: UInt16.self)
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
                    guard UnsafeRawPointer(words + columns * 2) <= end, Int(kind[r]) < rowKinds else { return }
                    let table = places + Int(kind[r]) * columnKinds * 4096, step = steps[r], to = out + r * columns
                    for c in 0..<columns {
                        let i = c & 7
                        var state = states[i]
                        let place = table[(columnKind.map { Int($0[c]) * 4096 } ?? 0) + Int(state & 4095)]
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
                    if hasColumnSteps { vDSP_vmul(to, 1, columnSteps, 1, to, 1, vDSP_Length(columns)) }
                }
            }
        }
    }
}
