// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import SwiftUI

/// Rounded bars that rise from a baseline, low notes on the left.
struct SoundBarsView: View {
    let levels: [Float]
    var color: Color = .white

    var body: some View {
        Canvas { context, size in
            guard !levels.isEmpty else { return }
            let count = CGFloat(levels.count)
            let pitch = size.width / count
            let width = max(pitch * 0.62, 1)
            for (i, value) in levels.enumerated() {
                let v = CGFloat(min(max(value, 0), 1))
                // Never quite flat: a resting bar is a dot, so the row still reads as a row.
                let height = max(width, v * size.height)
                let x = pitch * (CGFloat(i) + 0.5) - width / 2
                let rect = CGRect(x: x, y: size.height - height, width: width, height: height)
                let path = Path(roundedRect: rect, cornerRadius: width / 2, style: .continuous)
                context.fill(path, with: .color(color.opacity(0.5 + 0.45 * Double(v))))
            }
        }
        .drawingGroup()
        .accessibilityHidden(true)
    }
}
