import SwiftUI

/// Rounded bars that rise and fall about a centre line, low notes on the left.
struct SoundBarsView: View {
    let levels: [Float]
    var color: Color = .white

    var body: some View {
        Canvas { context, size in
            guard !levels.isEmpty else { return }
            let count = CGFloat(levels.count)
            let pitch = size.width / count
            let width = max(pitch * 0.62, 1)
            let mid = size.height / 2
            for (i, value) in levels.enumerated() {
                let v = CGFloat(min(max(value, 0), 1))
                // Never quite flat: a resting bar is a dot, so the row still reads as a row.
                let half = max(width / 2, v * size.height / 2)
                let x = pitch * (CGFloat(i) + 0.5) - width / 2
                let rect = CGRect(x: x, y: mid - half, width: width, height: half * 2)
                let path = Path(roundedRect: rect, cornerRadius: width / 2, style: .continuous)
                context.fill(path, with: .color(color.opacity(0.55 + 0.4 * Double(v))))
            }
        }
        .drawingGroup()
        .accessibilityHidden(true)
    }
}
