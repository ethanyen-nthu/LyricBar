// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// A colour as red, green and blue between 0 and 1, with the hue, saturation and brightness
/// maths the full-screen view needs to pick and blend colours. No AppKit, so it can be tested.
public struct PaletteColor: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
    }

    /// Hue wraps around, so 1.05 is the same as 0.05.
    public init(hue: Double, saturation: Double, brightness: Double) {
        let h = hue - hue.rounded(.down)
        let s = min(max(saturation, 0), 1)
        let v = min(max(brightness, 0), 1)
        let scaled = h * 6
        let sector = min(Int(scaled), 5)
        let f = scaled - Double(sector)
        let p = v * (1 - s)
        let q = v * (1 - s * f)
        let t = v * (1 - s * (1 - f))
        switch sector {
        case 0: self.init(red: v, green: t, blue: p)
        case 1: self.init(red: q, green: v, blue: p)
        case 2: self.init(red: p, green: v, blue: t)
        case 3: self.init(red: p, green: q, blue: v)
        case 4: self.init(red: t, green: p, blue: v)
        default: self.init(red: v, green: p, blue: q)
        }
    }

    public var brightness: Double { max(red, green, blue) }

    public var saturation: Double {
        let top = max(red, green, blue)
        guard top > 0 else { return 0 }
        return (top - min(red, green, blue)) / top
    }

    /// 0 for red, a third for green, two thirds for blue. Grey has no hue and reads as 0.
    public var hue: Double {
        let top = max(red, green, blue)
        let spread = top - min(red, green, blue)
        guard spread > 0 else { return 0 }
        var h: Double
        if top == red {
            h = (green - blue) / spread
            if h < 0 { h += 6 }
        } else if top == green {
            h = (blue - red) / spread + 2
        } else {
            h = (red - green) / spread + 4
        }
        return h / 6
    }

    /// The same colour with its brightness multiplied, for darker backgrounds.
    public func scaled(brightness factor: Double) -> PaletteColor {
        PaletteColor(red: red * factor, green: green * factor, blue: blue * factor)
    }

    /// A straight blend of two colours: 0 is `self`, 1 is `other`.
    public func mixed(with other: PaletteColor, amount: Double) -> PaletteColor {
        let t = min(max(amount, 0), 1)
        return PaletteColor(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t
        )
    }
}

/// Picks a few colours that stand for a picture, to tint the full-screen background.
public enum ArtworkPalette {
    /// Up to `count` colours from tightly packed RGBA bytes (four per pixel, rows from the top),
    /// most common first. Always returns exactly `count` colours: a grey or empty picture gets
    /// a quiet slate palette instead of nothing.
    public static func colors(rgba: [UInt8], width: Int, height: Int, count: Int = 4) -> [PaletteColor] {
        let want = max(1, min(count, 8))
        guard width > 0, height > 0, rgba.count >= width * height * 4 else {
            return fallback(seed: "empty", count: want)
        }

        struct Bucket {
            var weight = 0.0
            var cosine = 0.0
            var sine = 0.0
            var saturation = 0.0
            var brightness = 0.0
        }
        let bucketCount = 12
        var buckets = Array(repeating: Bucket(), count: bucketCount)
        var neutralWeight = 0.0
        var neutralBrightness = 0.0

        let total = width * height
        let step = max(1, total / 4096)
        var pixel = 0
        while pixel < total {
            let o = pixel * 4
            pixel += step
            guard rgba[o + 3] >= 128 else { continue }
            let c = PaletteColor(
                red: Double(rgba[o]) / 255,
                green: Double(rgba[o + 1]) / 255,
                blue: Double(rgba[o + 2]) / 255
            )
            let s = c.saturation
            let v = c.brightness
            if s < 0.2 || v < 0.12 {
                neutralWeight += 1
                neutralBrightness += v
                continue
            }
            // Vivid, bright pixels count for more than dull ones.
            let w = (0.25 + s) * (0.3 + v)
            let angle = c.hue * 2 * Double.pi
            let slot = min(bucketCount - 1, Int(c.hue * Double(bucketCount)))
            buckets[slot].weight += w
            buckets[slot].cosine += cos(angle) * w
            buckets[slot].sine += sin(angle) * w
            buckets[slot].saturation += s * w
            buckets[slot].brightness += v * w
        }

        let colourWeight = buckets.reduce(0) { $0 + $1.weight }
        var chosen: [PaletteColor] = []
        if colourWeight > 0 {
            let ranked = buckets.filter { $0.weight >= colourWeight * 0.04 }.sorted { $0.weight > $1.weight }
            for bucket in ranked {
                var hue = atan2(bucket.sine, bucket.cosine) / (2 * Double.pi)
                if hue < 0 { hue += 1 }
                if chosen.contains(where: { hueDistance($0.hue, hue) < 0.08 }) { continue }
                // Backgrounds need colour that is neither grey nor near black.
                let s = min(max(bucket.saturation / bucket.weight, 0.35), 0.95)
                let v = min(max(bucket.brightness / bucket.weight, 0.45), 0.95)
                chosen.append(PaletteColor(hue: hue, saturation: s, brightness: v))
                if chosen.count == want { break }
            }
        }

        if chosen.isEmpty {
            // Black and white art: cool slate tones around the picture's own brightness.
            let average = neutralWeight > 0 ? neutralBrightness / neutralWeight : 0.5
            let base = min(max(average, 0.4), 0.85)
            return (0..<want).map { i in
                PaletteColor(hue: 0.60 + 0.015 * Double(i), saturation: 0.16, brightness: max(0.3, base - 0.1 * Double(i)))
            }
        }

        // Fewer distinct colours than asked for: continue the palette with close relatives.
        var extra = 0
        while chosen.count < want {
            let source = chosen[extra % max(chosen.count, 1)]
            extra += 1
            chosen.append(PaletteColor(
                hue: source.hue + 0.06 * Double(extra),
                saturation: source.saturation * 0.92,
                brightness: max(0.45, source.brightness - 0.08 * Double(extra))
            ))
        }
        return chosen
    }

    /// A palette for a song that has no picture. The same seed always gives the same colours,
    /// and different songs give different ones, so the screen still has a look of its own.
    public static func fallback(seed: String, count: Int = 4) -> [PaletteColor] {
        let want = max(1, min(count, 8))
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let base = Double(hash % 360) / 360
        let offsets: [Double] = [0, 0.08, 0.5, 0.92, 0.33, 0.66, 0.17, 0.75]
        return (0..<want).map { i in
            PaletteColor(
                hue: base + offsets[i % offsets.count],
                saturation: 0.62 + 0.08 * Double(i % 3),
                brightness: 0.78 - 0.06 * Double(i % 2)
            )
        }
    }

    /// The shorter way round the colour wheel, 0 to 0.5.
    static func hueDistance(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b)
        return min(d, 1 - d)
    }
}
