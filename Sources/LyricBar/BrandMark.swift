// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import SwiftUI

/// The app icon, drawn in code from the very same geometry as `Resources/AppIcon.svg` (which
/// `scripts/make-icon.py` writes): the squircle plate, the rim of light along its top edge, and the
/// "L" whose foot is the line being sung, gold as far as it has been sung. Every number below is
/// the icon's own, in the icon's 824-point plate, so the logo in the app is the icon at any size.
struct BrandMark: View {
    var size: CGFloat

    /// How many points one unit of the icon's plate is at this size.
    private var unit: CGFloat { size / 824 }

    var body: some View {
        let u = unit
        ZStack {
            BrandPlate()
                .fill(LinearGradient(
                    stops: [
                        .init(color: Color(red: 0.173, green: 0.173, blue: 0.173), location: 0),
                        .init(color: Color(red: 0.114, green: 0.114, blue: 0.114), location: 0.55),
                        .init(color: Color(red: 0.071, green: 0.071, blue: 0.071), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ))
                .shadow(color: .black.opacity(0.45), radius: 40 * u, y: 20 * u)

            BrandPlate(inset: 1.5)
                .stroke(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.34), location: 0),
                            .init(color: Color.white.opacity(0.06), location: 0.3),
                            .init(color: Color.white.opacity(0), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: max(0.5, 3 * u)
                )

            ZStack {
                // The part already sung, gold.
                BrandL()
                    .fill(LinearGradient(
                        stops: [
                            .init(color: Color(red: 0.988, green: 0.953, blue: 0.867), location: 0),
                            .init(color: Color(red: 0.937, green: 0.831, blue: 0.604), location: 0.55),
                            .init(color: Color(red: 0.851, green: 0.671, blue: 0.294), location: 1),
                        ],
                        startPoint: UnitPoint(x: 240 / 824, y: 162 / 824),
                        endPoint: UnitPoint(x: 420 / 824, y: 662 / 824)
                    ))
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: (536 - 100) * u)
                    }
                // The part still to come, grey.
                BrandL()
                    .fill(LinearGradient(
                        colors: [Color(red: 0.467, green: 0.467, blue: 0.482), Color(red: 0.373, green: 0.373, blue: 0.388)],
                        startPoint: UnitPoint(x: 0.5, y: 162 / 824),
                        endPoint: UnitPoint(x: 0.5, y: 662 / 824)
                    ))
                    .mask(alignment: .trailing) {
                        Rectangle().frame(width: (924 - 536) * u)
                    }
            }
            .shadow(color: .black.opacity(0.5), radius: 18 * u, y: 8 * u)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The icon's plate: a superellipse (the shape macOS icons use), 824 wide.
private struct BrandPlate: Shape {
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let u = rect.width / 824
        let half = (412 - inset) * u
        var path = Path()
        let steps = 240
        for i in 0..<steps {
            let t = 2 * Double.pi * Double(i) / Double(steps)
            let c = cos(t), s = sin(t)
            let x = rect.midX + half * CGFloat(copysign(pow(abs(c), 0.4), c))
            let y = rect.midY + half * CGFloat(copysign(pow(abs(s), 0.4), s))
            if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        path.closeSubpath()
        return path
    }
}

/// The "L", as the icon draws it: an 80-wide stem with a round top, a foot with a round end, a
/// round outer corner and a softened inner one.
private struct BrandL: Shape {
    func path(in rect: CGRect) -> Path {
        let u = rect.width / 824
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x - 100) * u, y: rect.minY + (y - 100) * u)
        }
        let r = 40 * u
        var p = Path()
        p.move(to: pt(322, 302))
        p.addArc(tangent1End: pt(322, 262), tangent2End: pt(362, 262), radius: r)
        p.addArc(tangent1End: pt(402, 262), tangent2End: pt(402, 302), radius: r)
        p.addLine(to: pt(402, 664))
        p.addQuadCurve(to: pt(420, 682), control: pt(402, 682))
        p.addLine(to: pt(662, 682))
        p.addArc(tangent1End: pt(702, 682), tangent2End: pt(702, 722), radius: r)
        p.addArc(tangent1End: pt(702, 762), tangent2End: pt(662, 762), radius: r)
        p.addLine(to: pt(362, 762))
        p.addArc(tangent1End: pt(322, 762), tangent2End: pt(322, 722), radius: r)
        p.closeSubpath()
        return p
    }
}
