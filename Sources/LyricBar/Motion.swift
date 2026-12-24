// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import SwiftUI

// MARK: - Motion

extension Animation {
    /// "Reduce motion" in System Settings, Accessibility, Display.
    static var lbReduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Starts fast and settles gently: for anything that answers a click or appears.
    static func lbOut(_ duration: Double = 0.18) -> Animation {
        lbReduced(.timingCurve(0.23, 1, 0.32, 1, duration: duration))
    }

    /// For things that travel across the screen.
    static func lbInOut(_ duration: Double = 0.28) -> Animation {
        lbReduced(.timingCurve(0.77, 0, 0.175, 1, duration: duration))
    }

    /// Any animation, or a near-instant change when Reduce motion is on. Things that move
    /// or scale become a plain change of state; the change itself still happens.
    static func lbReduced(_ animation: Animation) -> Animation {
        lbReduceMotion ? .linear(duration: 0.01) : animation
    }
}

extension AnyTransition {
    /// One page giving way to another: the old one is gone at once, so the two are never read on top of each other,
    /// and the new one settles up into place.
    static var lbPage: AnyTransition {
        if Animation.lbReduceMotion { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 10)).animation(.lbOut(0.34).delay(0.05)),
            removal: .opacity.animation(.linear(duration: 0.08))
        )
    }
}

/// Something that slides open under a row and closes again. The room it takes grows smoothly, pushing what is below
/// it down, and the contents come down with it from behind the row instead of appearing over what is there.
struct Reveal<Content: View>: View {
    let isOpen: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            if isOpen {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(Animation.lbReduceMotion ? .opacity : .opacity.combined(with: .offset(y: -10)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .clipShape(OpenSides())
    }

    /// Cuts off above and below only: rows light up a little past their sides.
    private struct OpenSides: Shape {
        func path(in rect: CGRect) -> Path { Path(rect.insetBy(dx: -40, dy: 0)) }
    }
}

/// The contents of one of a page's tabs, turning like the pages do.
struct TurningPart<Part: Hashable, Content: View>: View {
    let part: Part
    @ViewBuilder let content: () -> Content

    var body: some View {
        // On top of each other, so the one leaving does not push the one arriving down.
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 34) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(part)
                .transition(.lbPage)
        }
        .animation(.lbOut(0.34), value: part)
    }
}

extension UI {
    /// One press value for every button.
    static let pressScale: CGFloat = 0.97
}

/// Shrinks a control a little while it is pressed. For buttons that draw their own look.
struct PressScaleStyle: ButtonStyle {
    var scale: CGFloat = UI.pressScale

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.lbOut(0.15), value: configuration.isPressed)
    }
}

// MARK: - Switch

/// A switch that slides, stretches under the pointer and keeps a dark knob on the accent
/// color so on and off can be told apart without colour alone.
struct LBSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        LBSwitch(isOn: configuration.$isOn)
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }
            }
    }
}

private struct LBSwitch: View {
    @Binding var isOn: Bool
    @State private var hovering = false

    var body: some View {
        Button { isOn.toggle() } label: { Color.clear }
            .buttonStyle(LBSwitchButtonStyle(isOn: isOn, hovering: hovering))
            .onHover { hovering = $0 }
    }
}

private struct LBSwitchButtonStyle: ButtonStyle {
    let isOn: Bool
    let hovering: Bool
    @Environment(\.isEnabled) private var isEnabled

    private let width: CGFloat = 34
    private let height: CGFloat = 20
    private let inset: CGFloat = 2.5

    /// A round switch with a knob that stretches a little while it is pressed, as people know it from macOS.
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let knobWidth: CGFloat = pressed ? 18 : 15
        let travel = width - inset * 2 - knobWidth
        let slot = Capsule(style: .circular)
        let knob = Capsule(style: .circular)

        return ZStack(alignment: .leading) {
            slot.fill(isOn ? UI.accent : UI.ink.opacity(hovering && isEnabled ? 0.26 : 0.19))
            knob
                .fill(isOn ? UI.accentInk : Color.white)
                .shadow(color: .black.opacity(isOn ? 0 : 0.3), radius: 1.5, y: 0.5)
                .frame(width: knobWidth, height: height - inset * 2)
                .offset(x: inset + (isOn ? travel : 0))
        }
        .frame(width: width, height: height)
        .contentShape(slot)
        .opacity(isEnabled ? 1 : 0.4)
        .animation(.lbOut(0.18), value: isOn)
        .animation(.lbOut(0.12), value: pressed)
        .animation(.lbOut(0.15), value: hovering)
    }
}

// MARK: - Slider

/// A thin track with a small knob that grows under the pointer. Drag anywhere on the track,
/// or focus it and use the arrow keys. VoiceOver sees an ordinary slider.
struct LBSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// Zero means smooth; anything else snaps to multiples of it.
    var step: Double = 0

    @State private var hovering = false
    @State private var dragging = false
    @Environment(\.isEnabled) private var isEnabled

    private let trackHeight: CGFloat = 4
    private let knob: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            let travel = max(geo.size.width - knob, 1)
            let span = max(range.upperBound - range.lowerBound, .leastNonzeroMagnitude)
            let fraction = min(max((value - range.lowerBound) / span, 0), 1)
            let x = CGFloat(fraction) * travel

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(UI.ink.opacity(0.14))
                    .frame(height: trackHeight)
                Capsule()
                    .fill(UI.accent)
                    .frame(width: x + knob / 2, height: trackHeight)
                Circle()
                    .fill(Color.white)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
                    .scaleEffect(dragging || hovering ? 1.1 : 1)
                    .offset(x: x)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        dragging = true
                        update(toX: drag.location.x, travel: travel)
                    }
                    .onEnded { _ in dragging = false }
            )
            .animation(.lbOut(0.15), value: dragging)
            .animation(.lbOut(0.15), value: hovering)
        }
        .frame(height: 22)
        .opacity(isEnabled ? 1 : 0.4)
        .allowsHitTesting(isEnabled)
        .focusable()
        .onMoveCommand { direction in
            let delta = step > 0 ? step : (range.upperBound - range.lowerBound) / 20
            switch direction {
            case .left, .down: set(value - delta)
            case .right, .up: set(value + delta)
            default: break
            }
        }
        .accessibilityRepresentation {
            if step > 0 {
                Slider(value: $value, in: range, step: step)
            } else {
                Slider(value: $value, in: range)
            }
        }
    }

    private func update(toX x: CGFloat, travel: CGFloat) {
        let fraction = min(max(Double((x - knob / 2) / travel), 0), 1)
        set(range.lowerBound + fraction * (range.upperBound - range.lowerBound))
    }

    private func set(_ raw: Double) {
        var next = raw
        if step > 0 {
            next = ((raw - range.lowerBound) / step).rounded() * step + range.lowerBound
        }
        next = min(max(next, range.lowerBound), range.upperBound)
        if abs(next - value) > 1e-9 { value = next }
    }
}
