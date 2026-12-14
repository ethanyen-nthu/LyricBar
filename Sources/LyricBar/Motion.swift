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
    private let height: CGFloat = 18
    private let inset: CGFloat = 3

    /// A squared-off switch: a slot with a block that slides in it, like a hardware toggle.
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let knobWidth: CGFloat = pressed ? 16 : 12
        let travel = width - inset * 2 - knobWidth
        let slot = RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
        let knob = RoundedRectangle(cornerRadius: UI.radius - 1.5, style: .continuous)

        return ZStack(alignment: .leading) {
            slot.fill(isOn ? UI.accent : UI.ink.opacity(hovering && isEnabled ? 0.10 : 0.06))
            slot.strokeBorder(isOn ? Color.clear : UI.ink.opacity(hovering && isEnabled ? 0.38 : 0.26), lineWidth: 1)
            knob
                .fill(isOn ? UI.accentInk : UI.ink.opacity(0.62))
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

    private let trackHeight: CGFloat = 2
    /// The thumb is a short bar, as on a mixing desk's fader.
    private let knob: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let travel = max(geo.size.width - knob, 1)
            let span = max(range.upperBound - range.lowerBound, .leastNonzeroMagnitude)
            let fraction = min(max((value - range.lowerBound) / span, 0), 1)
            let x = CGFloat(fraction) * travel

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(UI.ink.opacity(0.18))
                    .frame(height: trackHeight)
                Rectangle()
                    .fill(UI.accent)
                    .frame(width: x + knob / 2, height: trackHeight)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(UI.textPrimary)
                    .frame(width: knob, height: dragging || hovering ? 20 : 18)
                    .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous).strokeBorder(UI.window.opacity(0.9), lineWidth: 1.5))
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
