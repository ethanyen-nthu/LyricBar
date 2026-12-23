// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import SwiftUI

/// The app icon, drawn in code from the very same geometry as `Resources/AppIcon.svg` (which
/// `scripts/make-icon.py` writes): the squircle plate, the rim of light along its top edge, and the
/// "L" folded from one white ribbon, whose foot is the line being sung. Every number below is the icon's own, in the icon's 824-point plate, so the logo in the app is the icon at any size.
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
                        .init(color: Color(red: 0.173, green: 0.173, blue: 0.184), location: 0),
                        .init(color: Color(red: 0.098, green: 0.098, blue: 0.106), location: 0.5),
                        .init(color: Color(red: 0.047, green: 0.047, blue: 0.055), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ))
                .shadow(color: .black.opacity(0.45), radius: 40 * u, y: 20 * u)

            BrandPlate(inset: 1.5)
                .stroke(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.4), location: 0),
                            .init(color: Color.white.opacity(0.07), location: 0.3),
                            .init(color: Color.white.opacity(0), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: max(0.5, 3 * u)
                )

            BrandLetter()
                .frame(width: size, height: size)
                .shadow(color: .black.opacity(0.5), radius: 18 * u, y: 8 * u)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The "L" alone, placed as it is on the icon's plate in a square of the plate's size.
struct BrandLetter: View {
    var body: some View {
        ZStack {
            // The foot, brightening towards its end: the line being sung.
            BrandArm()
                .fill(LinearGradient(
                    stops: [
                        .init(color: Color(red: 0.435, green: 0.435, blue: 0.467), location: 0),
                        .init(color: Color(red: 0.647, green: 0.647, blue: 0.678), location: 0.3),
                        .init(color: Color(red: 0.902, green: 0.902, blue: 0.918), location: 0.7),
                        .init(color: Color(red: 1.000, green: 1.000, blue: 1.000), location: 1),
                    ],
                    startPoint: UnitPoint(x: 258 / 824, y: 0.5),
                    endPoint: UnitPoint(x: 626 / 824, y: 0.5)
                ))
            // The stem, falling into shadow at the fold.
            BrandStem()
                .fill(LinearGradient(
                    stops: [
                        .init(color: Color(red: 1.000, green: 1.000, blue: 1.000), location: 0),
                        .init(color: Color(red: 0.957, green: 0.957, blue: 0.965), location: 0.6),
                        .init(color: Color(red: 0.851, green: 0.851, blue: 0.871), location: 1),
                    ],
                    startPoint: UnitPoint(x: 238 / 824, y: 152 / 824),
                    endPoint: UnitPoint(x: 298 / 824, y: 672 / 824)
                ))
        }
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

/// A point of the icon's 1024 drawing in a view as wide as its plate.
private func iconPoint(_ x: CGFloat, _ y: CGFloat, in rect: CGRect) -> CGPoint {
    let u = rect.width / 824
    return CGPoint(x: rect.minX + (x - 100) * u, y: rect.minY + (y - 100) * u)
}

/// The upright of the folded "L": a round top, and a foot cut along the fold.
private struct BrandStem: Shape {
    func path(in rect: CGRect) -> Path {
        let r = 56 * rect.width / 824
        var p = Path()
        p.move(to: iconPoint(338, 308, in: rect))
        p.addArc(tangent1End: iconPoint(338, 252, in: rect), tangent2End: iconPoint(394, 252, in: rect), radius: r)
        p.addArc(tangent1End: iconPoint(450, 252, in: rect), tangent2End: iconPoint(450, 308, in: rect), radius: r)
        p.addLine(to: iconPoint(450, 660, in: rect))
        p.addLine(to: iconPoint(338, 772, in: rect))
        p.closeSubpath()
        return p
    }
}

/// The foot of the folded "L", from the fold to its round end.
private struct BrandArm: Shape {
    func path(in rect: CGRect) -> Path {
        let r = 56 * rect.width / 824
        var p = Path()
        p.move(to: iconPoint(338, 772, in: rect))
        p.addLine(to: iconPoint(450, 660, in: rect))
        p.addLine(to: iconPoint(670, 660, in: rect))
        p.addArc(tangent1End: iconPoint(726, 660, in: rect), tangent2End: iconPoint(726, 716, in: rect), radius: r)
        p.addArc(tangent1End: iconPoint(726, 772, in: rect), tangent2End: iconPoint(670, 772, in: rect), radius: r)
        p.closeSubpath()
        return p
    }
}
