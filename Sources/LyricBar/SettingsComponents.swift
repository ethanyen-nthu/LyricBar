// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore
import SwiftUI

/// Things the settings pages ask the app to do.
struct SettingsActions {
    var openSearch: () -> Void = {}
    var editLayout: () -> Void = {}
    var copyDiagnostics: () -> Void = {}
    var showWelcome: () -> Void = {}
    var importLyrics: () -> Void = {}
    var reportProblem: () -> Void = {}
    var openFullScreen: () -> Void = {}
    var arrangeFullScreen: () -> Void = {}
    var syncLyrics: () -> Void = {}
    var exportSettings: () -> Void = {}
    var importSettings: () -> Void = {}
    var placeLockLyrics: () -> Void = {}
}

/// "Made by Ethanyen-nthu", linking to the author's GitHub page.
struct MadeByLink: View {
    var size: CGFloat = 11.5
    @State private var hovering = false

    var body: some View {
        Button {
            if let url = URL(string: "https://github.com/ethanyen-nthu") { NSWorkspace.shared.open(url) }
        } label: {
            HStack(spacing: 4) {
                Text(tr("Made by"))
                    .foregroundStyle(UI.textTertiary)
                Text("Ethanyen-nthu")
                    .accentForeground(hovering, otherwise: UI.textSecondary)
                    .underline(hovering)
            }
            .font(.system(size: size))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.lbOut(0.15), value: hovering)
        .help("github.com/ethanyen-nthu")
    }
}

/// The version that is running, and a way to ask whether there is a newer one, for people who have
/// the automatic check off.
struct VersionFooter: View {
    @ObservedObject private var updater = Updater.shared
    @ObservedObject var store: PreferencesStore
    @State private var hovering = false

    private var busy: Bool {
        switch updater.state {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    private var note: String? {
        switch updater.state {
        case .checking: return tr("Checking…")
        case .upToDate: return tr("You're up to date")
        case .available(let version): return String(format: tr("LyricBar %@ is available"), version)
        case .failed: return tr("Couldn't check for updates")
        case .downloading: return tr("Downloading…")
        case .installing: return tr("Installing. LyricBar will restart.")
        case .idle: return store.prefs.checkForUpdates ? nil : tr("Automatic update checks are off.")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(format: tr("Version %@"), updater.currentVersion))
                .font(.system(size: 11.5))
                .foregroundStyle(UI.textTertiary)
                .lineLimit(1)
            if let note {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(UI.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if updater.canUpdate, !busy {
                Button {
                    Task { await updater.check(userInitiated: true) }
                } label: {
                    Text(tr("Check for updates"))
                        .font(.system(size: 11.5))
                        .accentForeground(hovering, otherwise: UI.textSecondary)
                        .underline(hovering)
                        .lineLimit(1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .animation(.lbOut(0.15), value: hovering)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Buttons

struct PillButtonStyle: ButtonStyle {
    enum Kind { case secondary, primary }
    var kind: Kind = .secondary

    func makeBody(configuration: Configuration) -> some View {
        PillButtonBody(configuration: configuration, kind: kind)
    }
}

private struct PillButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: PillButtonStyle.Kind
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    private var fill: Color {
        let pressed = configuration.isPressed
        let hot = hovering && isEnabled
        switch kind {
        case .primary: return UI.accent
        case .secondary: return UI.ink.opacity(pressed ? 0.12 : (hot ? 0.07 : 0))
        }
    }

    /// Primary buttons lighten under the pointer and darken while pressed, whatever the accent is.
    private var tint: Color {
        guard kind == .primary else { return .clear }
        if configuration.isPressed { return Color.black.opacity(0.14) }
        return hovering && isEnabled ? UI.ink.opacity(0.18) : .clear
    }

    /// Square-cornered, with a firm outline and no fill until the pointer is over it.
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(kind == .primary ? UI.accentInk : UI.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(shape.fill(fill))
            .overlay(shape.fill(tint))
            .overlay {
                if kind == .secondary {
                    shape.strokeBorder(UI.ink.opacity(hovering && isEnabled ? 0.42 : 0.26), lineWidth: 1)
                }
            }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && isEnabled ? UI.pressScale : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { hovering = $0 }
            .animation(.lbOut(0.15), value: configuration.isPressed)
            .animation(.lbOut(0.15), value: hovering)
    }
}

// MARK: - Page structure

struct SettingsPage<Content: View>: View {
    let title: String
    let subtitle: String
    let content: Content

    init(_ title: String, _ subtitle: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    /// A serif title over one plain sentence, then tables. The column is capped so rows never
    /// stretch into long lines on a wide window.
    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(UI.title(30))
                        .tracking(-0.4)
                        .foregroundStyle(UI.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(UI.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                content
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, 44)
            .padding(.top, 50)
            .padding(.bottom, 44)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .onReceive(SettingsRouter.shared.$target) { target in
            guard let target else { return }
            Task { @MainActor in
                // The page, its tab and a folded group need a moment to be there.
                try? await Task.sleep(nanoseconds: 220_000_000)
                withAnimation(.lbOut(0.35)) { proxy.scrollTo(SettingsAnchorID.of(target.title), anchor: .center) }
            }
        }
        }
    }
}

/// The small heading above a table: sentence case, in the body face, a step quieter than the rows.
struct TableLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        if SettingsItem.headings.contains(where: { tr($0) == text }) {
            label.settingsAnchor(text)
        } else {
            label
        }
    }

    private var label: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(UI.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SettingsSection<Content: View>: View {
    let title: String
    let footnote: String?
    let card: Bool
    let content: Content

    init(_ title: String, footnote: String? = nil, card: Bool = true, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footnote = footnote
        self.card = card
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TableLabel(title)
            if card {
                SettingsCard { content }
            } else {
                content
            }
            if let footnote {
                Text(footnote)
                    .font(.system(size: 11.5))
                    .foregroundStyle(UI.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

enum SettingsDisclosure {
    /// The screenshots open every group, to show all the options at once.
    static var openAll = false
}

/// A group of options that starts folded away, for the ones most people never touch. Tapping its
/// row opens it. Nothing in it is removed: it is the same rows as in `SettingsSection`.
struct CollapsibleSection<Content: View>: View {
    let title: String
    let footnote: String?
    let content: Content
    @State private var isOpen: Bool
    @State private var hovering = false

    init(_ title: String, footnote: String? = nil, open: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footnote = footnote
        self.content = content()
        _isOpen = State(initialValue: open || SettingsDisclosure.openAll)
    }

    private func toggle() {
        withAnimation(.lbOut(0.32)) { isOpen.toggle() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // One row that stays put: clicking anywhere on it opens and closes the group.
            Button(action: toggle) {
                Row(title) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(hovering ? UI.textPrimary : UI.textTertiary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .background {
                    RoundedRectangle(cornerRadius: UI.radius + 2, style: .continuous)
                        .fill(UI.ink.opacity(hovering ? 0.05 : 0))
                        .padding(.horizontal, -10)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(.lbOut(0.12), value: hovering)
            .accessibilityValue(isOpen ? tr("Open") : tr("Closed"))

            Reveal(isOpen: isOpen) {
                VStack(alignment: .leading, spacing: 9) {
                    VStack(spacing: 0) { content }
                    if let footnote {
                        Text(footnote)
                            .font(.system(size: 11.5))
                            .foregroundStyle(UI.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.bottom, 6)
            }
        }
        .overlay(alignment: .top) { UI.rule.frame(height: 1) }
        // The search is going to something in here: open up.
        .onReceive(SettingsRouter.shared.$target) { target in
            if let section = target?.item.section, tr(section) == title, !isOpen { withAnimation(.lbOut(0.2)) { isOpen = true } }
        }
    }
}

/// A table: a heavier rule opens it and each row closes with a hairline. No box, no fill.
struct SettingsCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) { content }
            .overlay(alignment: .top) { UI.rule.frame(height: 1) }
    }
}

struct Row<Trailing: View>: View {
    let title: String
    let detail: String?
    let trailing: Trailing

    init(_ title: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(UI.textPrimary)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(UI.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        .background(UI.row)
        .overlay(alignment: .bottom) { UI.line.frame(height: 1) }
        .settingsAnchor(title)
    }
}

// MARK: - Row controls

struct ToggleRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        Row(title, detail: detail) {
            Toggle(title, isOn: $isOn)
                .toggleStyle(LBSwitchStyle())
                .labelsHidden()
        }
    }
}

struct SliderRow: View {
    let title: String
    var detail: String?
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var format: String = "%.0f"
    var suffix: String = ""
    /// Shows a 0...1 value as a percentage.
    var scaled: Bool = false

    var body: some View {
        Row(title, detail: detail) {
            HStack(spacing: 12) {
                LBSlider(value: $value, range: range, step: step)
                    .frame(width: 180)
                Text(String(format: format, scaled ? value * 100 : value) + suffix)
                    .font(.system(size: 12.5))
                    .monospacedDigit()
                    .foregroundStyle(UI.textSecondary)
                    .frame(width: 64, alignment: .trailing)
            }
        }
    }
}

struct StepperRow: View {
    let title: String
    var detail: String?
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    var unit: String = ""

    var body: some View {
        Row(title, detail: detail) {
            HStack(spacing: 12) {
                Text("\(value)\(unit)")
                    .font(.system(size: 12.5))
                    .monospacedDigit()
                    .foregroundStyle(UI.textSecondary)
                    .accessibilityHidden(true)
                HStack(spacing: 0) {
                    stepButton("minus", enabled: value > range.lowerBound) {
                        value = max(range.lowerBound, value - step)
                    }
                    Rectangle().fill(UI.ink.opacity(0.09)).frame(width: 1, height: 14)
                    stepButton("plus", enabled: value < range.upperBound) {
                        value = min(range.upperBound, value + step)
                    }
                }
                .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(UI.ink.opacity(0.07)))
                .overlay(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).strokeBorder(UI.edge, lineWidth: 1))
            }
            // VoiceOver gets one control it can adjust, not a number and two bare buttons.
            .accessibilityRepresentation {
                Stepper(title, value: $value, in: range, step: step)
            }
        }
    }

    private func stepButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        StepButton(symbol: symbol, enabled: enabled, action: action)
    }
}

private struct StepButton: View {
    let symbol: String
    let enabled: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(UI.textPrimary)
                .frame(width: 28, height: 22)
                .background(UI.ink.opacity(hovering && enabled ? 0.09 : 0))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.9))
        .opacity(enabled ? 1 : 0.35)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .animation(.lbOut(0.12), value: hovering)
        .accessibilityLabel(symbol == "minus" ? tr("Decrease") : tr("Increase"))
    }
}

struct ColorRow: View {
    let title: String
    let selection: Binding<Color>
    var opacity = true
    @State private var hovering = false

    private var hex: String {
        let c = RGBAColor(selection.wrappedValue)
        let code = String(format: "%02X%02X%02X", Int((c.r * 255).rounded()), Int((c.g * 255).rounded()), Int((c.b * 255).rounded()))
        return opacity && c.a < 0.995 ? "#\(code)  \(Int((c.a * 100).rounded()))%" : "#\(code)"
    }

    var body: some View {
        Row(title) {
            HStack(spacing: 12) {
                Text(hex)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(UI.textTertiary)
                // The system color well is bright white, so draw our own swatch and lay
                // the real picker over it, nearly transparent, to keep the panel.
                ZStack {
                    RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(UI.ink.opacity(0.10))
                    RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(selection.wrappedValue)
                    RoundedRectangle(cornerRadius: UI.radius, style: .continuous).strokeBorder(UI.ink.opacity(hovering ? 0.42 : 0.22), lineWidth: 1)
                    ColorPicker(title, selection: selection, supportsOpacity: opacity)
                        .labelsHidden()
                        .opacity(0.02)
                        .accessibilityLabel(title)
                        .accessibilityValue(hex)
                }
                .frame(width: 46, height: 24)
                .onHover { hovering = $0 }
                .animation(.lbOut(0.15), value: hovering)
            }
        }
    }
}

/// A choice from a list. A few short options sit side by side in a segmented control, so one look
/// shows them all and one click picks; a longer list opens in a popover with a tick beside the
/// current one. Either way the choice is made without a menu sliding open from the edge.
struct MenuPicker<T: Hashable>: View {
    @Binding var selection: T
    let options: [(value: T, title: String)]
    var width: CGFloat = 170

    /// Whether the options are few and short enough to show side by side.
    private var fitsSegments: Bool {
        guard (2...4).contains(options.count) else { return false }
        var total = 0.0
        for option in options {
            // Wide (Chinese, Japanese, Korean) characters take about twice the room of Latin ones.
            let text = option.title.unicodeScalars.reduce(0.0) { $0 + ($1.value >= 0x2E80 ? 13.0 : 6.6) }
            total += text + 28
        }
        return total <= 340
    }

    var body: some View {
        if fitsSegments {
            SegmentedPicker(selection: $selection, options: options)
        } else {
            PopoverPicker(selection: $selection, options: options, width: width)
        }
    }
}

/// The closed picker is one quiet pill; it opens a list in a popover.
private struct PopoverPicker<T: Hashable>: View {
    @Binding var selection: T
    let options: [(value: T, title: String)]
    var width: CGFloat
    @State private var open = false
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let current = options.first { $0.value == selection }?.title ?? ""
        let shape = RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
        Button {
            open.toggle()
        } label: {
            HStack(spacing: 8) {
                Text(current)
                    .font(.system(size: 12.5))
                    .foregroundStyle(UI.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(UI.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(width: width)
            .background(shape.fill(UI.ink.opacity(hovering || open ? 0.07 : 0)))
            .overlay(shape.strokeBorder(UI.ink.opacity(hovering || open ? 0.42 : 0.26), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.lbOut(0.15), value: hovering)
        .animation(.lbOut(0.18), value: open)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            list.environment(\.colorScheme, scheme)
        }
        .fixedSize()
        .accessibilityValue(current)
    }

    private var list: some View {
        let rows = CGFloat(options.count)
        return ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(options.indices, id: \.self) { i in
                    PickerRow(title: options[i].title, selected: options[i].value == selection) {
                        selection = options[i].value
                        open = false
                    }
                }
            }
            .padding(6)
        }
        .scrollIndicators(.hidden)
        .frame(width: max(width, 210), height: min(rows * 30 + 12, 330))
    }
}

private struct PickerRow: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 12)
                    .opacity(selected ? 1 : 0)
                    .accentForeground(true)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 12.5, weight: selected ? .medium : .regular))
                    .foregroundStyle(UI.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 29)
            .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(UI.ink.opacity(hovering ? 0.09 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.lbOut(0.1), value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A few short choices side by side: plain text, the chosen one underlined in the accent.
struct SegmentedPicker<T: Hashable>: View {
    @Binding var selection: T
    let options: [(value: T, title: String)]
    @Namespace private var highlight
    @State private var hovered: Int?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                let on = options[i].value == selection
                Button {
                    selection = options[i].value
                } label: {
                    Text(options[i].title)
                        .font(.system(size: 12.5, weight: on ? .semibold : .regular))
                        .foregroundStyle(on || hovered == i ? UI.textPrimary : UI.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4.5)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: UI.radius - 1.5, style: .continuous)
                                    .fill(UI.segmentThumb)
                                    .shadow(color: .black.opacity(0.14), radius: 1.5, y: 0.5)
                                    .matchedGeometryEffect(id: "thumb", in: highlight)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .onHover { inside in
                    if inside { hovered = i } else if hovered == i { hovered = nil }
                }
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: UI.radius + 0.5, style: .continuous).fill(UI.ink.opacity(0.07)))
        .animation(.lbOut(0.2), value: selection)
        .animation(.lbOut(0.12), value: hovered)
    }
}

struct Keycap: View {
    let text: String
    var active = false
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
        Text(text)
            .font(.system(size: 12.5, weight: .medium))
            .accentForeground(active, otherwise: UI.textPrimary)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .frame(minWidth: 84)
            .background(shape.fill(UI.ink.opacity(hovering && !active ? 0.10 : 0.06)))
            .overlay(shape.strokeBorder(active ? UI.accent.opacity(0.85) : UI.ink.opacity(hovering ? 0.18 : 0.10), lineWidth: 1))
            .onHover { hovering = $0 }
            .animation(.lbOut(0.15), value: hovering)
            .animation(.lbOut(0.15), value: active)
    }
}

// MARK: - Accent picker

/// The preset accent colors and a custom one.
struct AccentPicker: View {
    @Binding var accent: RGBAColor

    var body: some View {
        let presets = AccentPalette.presets
        let isPreset = presets.contains { AccentPalette.matches(accent, $0.color) }
        HStack(spacing: 6) {
            ForEach(presets) { preset in
                AccentSwatch(
                    fill: AnyShapeStyle(AccentPalette.drawn(preset.color)),
                    selected: AccentPalette.matches(accent, preset.color),
                    label: preset.name
                ) { accent = preset.color }
            }
            AccentSwatch(
                fill: AnyShapeStyle(AngularGradient(
                    colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center
                )),
                selected: !isPreset,
                label: tr("Custom color"),
                action: {}
            )
            .overlay(
                ColorPicker("", selection: Binding(
                    get: { accent.color },
                    set: { accent = AccentPalette.clamped(RGBAColor($0)) }
                ), supportsOpacity: false)
                .labelsHidden()
                .frame(width: 26, height: 26)
                .clipped()
                .opacity(0.02)
            )
        }
    }
}

private struct AccentSwatch: View {
    let fill: AnyShapeStyle
    let selected: Bool
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(fill)
                Circle().strokeBorder(UI.ink.opacity(0.18), lineWidth: 0.5)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(UI.accentInk)
                }
            }
            .frame(width: 20, height: 20)
            .padding(3)
            .overlay(Circle().strokeBorder(selected ? UI.textPrimary.opacity(0.85) : Color.clear, lineWidth: 1.5))
            .scaleEffect(hovering && !selected ? 1.1 : 1)
            .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .onHover { hovering = $0 }
        .animation(.lbOut(0.15), value: hovering)
        .animation(.lbOut(0.18), value: selected)
        .accessibilityLabel(label)
        .help(label)
    }
}

// MARK: - Preview

/// A quiet stand-in for a wallpaper, so transparency and blur are visible.
struct PreviewBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.20, green: 0.22, blue: 0.25), Color(red: 0.07, green: 0.08, blue: 0.10)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [UI.accent.opacity(0.22), .clear],
                center: .topTrailing,
                startRadius: 0,
                endRadius: 280
            )
        }
    }
}

/// The floating lyrics, drawn live from the current settings and advancing
/// through sample lines.
struct PreviewStage: View {
    @ObservedObject var store: PreferencesStore
    private let interval = 3.2

    var body: some View {
        TimelineView(.periodic(from: .now, by: interval)) { context in
            let step = Int(context.date.timeIntervalSinceReferenceDate / interval) % DemoLyrics.lines.count
            let p = store.prefs
            GeometryReader { geo in
                let scale = min(1, (geo.size.width - 36) / p.overlayWidth, (geo.size.height - 28) / p.overlayHeight)
                ZStack {
                    PreviewBackdrop()
                    LyricsCanvas(
                        prefs: p,
                        size: CGSize(width: p.overlayWidth, height: p.overlayHeight),
                        lines: DemoLyrics.lines,
                        activeIndex: step,
                        placeholder: nil,
                        header: p.showTrackHeader ? "Demo Song — LyricBar" : nil,
                        artwork: nil,
                        toast: nil,
                        systemBlur: false
                    )
                    .scaleEffect(scale)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .frame(height: 214)
        .clipShape(RoundedRectangle(cornerRadius: UI.radius + 2, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: UI.radius + 2, style: .continuous).strokeBorder(UI.edge, lineWidth: 1))
    }
}

struct ThemeTile: View {
    let theme: LyricTheme
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let look = theme.look
        Button(action: action) {
            VStack(spacing: 9) {
                ZStack {
                    PreviewBackdrop()
                    ZStack {
                        if look.showBackground {
                            RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
                                .fill(look.backgroundColor.color.opacity(max(look.backgroundOpacity, 0.55)))
                            if look.showBorder {
                                RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
                                    .strokeBorder(look.borderColor.color, lineWidth: 1)
                            }
                        }
                        Text(tr("Lyrics"))
                            .font(.system(size: 15, weight: look.fontWeight.weight, design: look.fontDesign.design))
                            .foregroundStyle(look.activeColor.color)
                            .shadow(color: .black.opacity(look.textShadow ? 0.5 : 0), radius: 3, y: 1)
                    }
                    .padding(9)
                }
                .frame(height: 64)
                .clipShape(RoundedRectangle(cornerRadius: UI.radius, style: .continuous))

                Text(tr(theme.name))
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? UI.textPrimary : UI.textSecondary)
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: UI.radius + 2, style: .continuous).fill(selected ? UI.ink.opacity(0.05) : (hovering ? UI.ink.opacity(0.03) : .clear)))
            .overlay(
                RoundedRectangle(cornerRadius: UI.radius + 2, style: .continuous)
                    .strokeBorder(selected ? UI.accent.opacity(0.8) : UI.ink.opacity(hovering ? 0.13 : 0.06), lineWidth: selected ? 1.5 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .onHover { hovering = $0 }
        .animation(.lbOut(0.18), value: selected)
        .animation(.lbOut(0.15), value: hovering)
    }
}

// MARK: - Screen position picker

struct ScreenPicker: View {
    @ObservedObject var store: PreferencesStore

    var body: some View {
        let anchor = store.prefs.anchor
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let barH = h * 0.07
            let pillW = w * 0.38
            let pillH = h * 0.15
            let inset = h * 0.06
            let x = inset + CGFloat(anchor.column) * (w - pillW - inset * 2) / 2
            let y = barH + inset + CGFloat(anchor.row) * (h - barH - pillH - inset * 2) / 2
            let shape = RoundedRectangle(cornerRadius: UI.radius, style: .continuous)

            ZStack(alignment: .topLeading) {
                PreviewBackdrop()
                Rectangle().fill(Color.black.opacity(0.28)).frame(height: barH)

                // Nine zones
                ForEach(0..<9, id: \.self) { i in
                    Circle()
                        .fill(Color.white.opacity(0.16))
                        .frame(width: 4, height: 4)
                        .position(x: w * (CGFloat(i % 3) * 2 + 1) / 6, y: h * (CGFloat(i / 3) * 2 + 1) / 6)
                }

                if anchor != .custom {
                    RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
                        .fill(UI.accent)
                        .frame(width: pillW, height: pillH)
                        .overlay(
                            VStack(spacing: pillH * 0.16) {
                                Capsule().fill(UI.accentInk.opacity(0.75)).frame(width: pillW * 0.62, height: max(2, pillH * 0.14))
                                Capsule().fill(UI.accentInk.opacity(0.35)).frame(width: pillW * 0.40, height: max(2, pillH * 0.14))
                            }
                        )
                        .environment(\.colorScheme, .dark)
                        .offset(x: x, y: y)
                        .animation(.lbReduced(.spring(response: 0.35, dampingFraction: 0.86)), value: anchor)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(UI.ink.opacity(0.1), lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onEnded { value in
                    let col = min(2, max(0, Int(value.location.x / (w / 3))))
                    let row = min(2, max(0, Int(value.location.y / (h / 3))))
                    store.prefs.anchor = ScreenAnchor.grid[row][col]
                }
            )
        }
        .aspectRatio(16.0 / 10.0, contentMode: .fit)
        .frame(width: 270)
    }
}

// MARK: - Sidebar

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, currentSong, music, sound, floating, topBar, lockScreen, fullScreen, lyrics, hotkeys, app, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return tr("General")
        case .currentSong: return tr("Current song")
        case .music: return tr("Music")
        case .sound: return tr("Sound")
        case .floating: return tr("Floating window")
        case .topBar: return tr("Top bar")
        case .lockScreen: return tr("Lock screen")
        case .fullScreen: return tr("Full screen")
        case .lyrics: return tr("Lyrics")
        case .hotkeys: return tr("Hotkeys")
        case .app: return tr("App")
        case .about: return tr("About")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .currentSong: return "music.note.list"
        case .music: return "music.note"
        case .sound: return "slider.vertical.3"
        case .floating: return "macwindow.on.rectangle"
        case .topBar: return "rectangle.topthird.inset.filled"
        case .lockScreen: return "lock"
        case .fullScreen: return "display"
        case .lyrics: return "text.quote"
        case .hotkeys: return "command"
        case .app: return "macwindow"
        case .about: return "info.circle"
        }
    }

    /// The pages in the sidebar's groups: the basics, then one page for each place lyrics show,
    /// then the rest.
    static var groups: [(title: String?, tabs: [SettingsTab])] {
        [
            (nil, [.general, .currentSong, .lyrics, .music, .sound]),
            (tr("Where lyrics show"), [.floating, .topBar, .lockScreen, .fullScreen]),
            (tr("More"), [.hotkeys, .app, .about]),
        ]
    }
}

final class SettingsRouter: ObservableObject {
    static let shared = SettingsRouter()
    @Published var tab: SettingsTab = .general
    /// What is typed in the search field; while it is not empty the results show in place of the page.
    @Published var query = ""
    /// The setting being shown to the person, for the couple of seconds that takes.
    @Published private(set) var target: SettingsTarget?
    /// The last target whose row was on the page.
    private(set) var foundToken = 0
    private var serial = 0
    var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Opens the page a setting is on, scrolls to it and lights it up. When its row is not there, because it only
    /// appears with another setting switched on, it is that other setting that is shown.
    func reveal(_ item: SettingsItem) {
        query = ""
        tab = item.tab
        guard !item.isPage else { target = nil; return }
        let token = aim(at: item, title: item.title)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            var last = token
            if self.serial == token, self.foundToken != token, let fallback = item.fallback {
                last = self.aim(at: item, title: tr(fallback))
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if self.serial == last { self.target = nil }
        }
    }

    private func aim(at item: SettingsItem, title: String) -> Int {
        serial += 1
        target = SettingsTarget(item: item, title: title, token: serial)
        return serial
    }

    func noteFound(_ token: Int) { foundToken = token }
}

private struct SidebarRow: View {
    let tab: SettingsTab
    let selected: Bool
    let highlight: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    /// A symbol and a name; the chosen page sits on a soft tile that slides from row to row.
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(selected ? UI.textPrimary : UI.textTertiary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(tab.title)
                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                    .foregroundStyle(selected || hovering ? UI.textPrimary : UI.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                let tile = RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
                if selected {
                    tile.fill(UI.ink.opacity(0.10))
                        .matchedGeometryEffect(id: "rail-tile", in: highlight)
                } else if hovering {
                    tile.fill(UI.ink.opacity(0.045))
                }
            }
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.lbOut(0.12), value: hovering)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SettingsSidebar: View {
    @ObservedObject var router: SettingsRouter
    @ObservedObject var controller: LyricsController
    @ObservedObject var store: PreferencesStore
    @Namespace private var highlight

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BrandMark(size: 26)
                Text("LyricBar")
                    .font(UI.title(16))
                    .tracking(-0.2)
                    .foregroundStyle(UI.textPrimary)
            }
            .padding(.top, 46)
            .padding(.horizontal, 16)
            .padding(.bottom, 16)

            SettingsSearchField(router: router)
                .padding(.horizontal, 12)
                .padding(.bottom, 14)

            // The pages scroll if the window is ever too short for all of them, so the footer
            // below is never pushed out of the window.
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(SettingsTab.groups.indices, id: \.self) { index in
                        let group = SettingsTab.groups[index]
                        if let title = group.title {
                            Text(title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(UI.textTertiary)
                                .padding(.leading, 20)
                                .padding(.top, 18)
                                .padding(.bottom, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(group.tabs) { tab in
                            SidebarRow(tab: tab, selected: router.tab == tab && !router.isSearching, highlight: highlight) {
                                router.query = ""
                                router.tab = tab
                            }
                        }
                    }
                }
                .animation(.lbOut(0.22), value: router.tab)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.hidden)
            .frame(maxHeight: .infinity)

            UpdateBadge(store: store)

            ConnectionBadge(controller: controller, store: store, showGeneral: {
                router.query = ""
                router.tab = .music
            })
                .padding(.horizontal, 12)
                .padding(.top, 10)

            VStack(alignment: .leading, spacing: 4) {
                MadeByLink()
                VersionFooter(store: store)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 14)
            .layoutPriority(1)
        }
        .frame(width: 196)
        .frame(maxHeight: .infinity)
        .background(UI.sidebar)
        .overlay(alignment: .trailing) { UI.line.frame(width: 1) }
    }
}

/// A new version is out: the button to take it, on every Settings page.
private struct UpdateBadge: View {
    @ObservedObject private var updater = Updater.shared
    @ObservedObject var store: PreferencesStore

    var body: some View {
        switch updater.state {
        case .available(let version):
            card {
                Text(String(format: tr("LyricBar %@ is available"), version))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(UI.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if store.prefs.autoInstallUpdates && store.prefs.checkForUpdates {
                    Text(tr("It will install when nothing is playing."))
                        .font(.system(size: 11))
                        .foregroundStyle(UI.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(tr("Update and restart")) { Task { await updater.installUpdate() } }
                    .buttonStyle(PillButtonStyle(kind: .primary))
            }
        case .downloading:
            card { progress(tr("Downloading…")) }
        case .installing:
            card { progress(tr("Installing. LyricBar will restart.")) }
        default:
            EmptyView()
        }
    }

    private func progress(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(UI.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(UI.accent.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).strokeBorder(UI.accent.opacity(0.3), lineWidth: 1))
            .padding(.horizontal, 12)
            .padding(.top, 12)
    }
}

/// Answers "is it connected?" at a glance.
private struct ConnectionBadge: View {
    @ObservedObject var controller: LyricsController
    @ObservedObject var store: PreferencesStore
    var showGeneral: () -> Void
    @State private var spin = 0.0
    @State private var reloadHover = false

    private var state: (color: Color, title: String, detail: String) {
        if controller.demoMode {
            return (UI.accent, tr("Demo lyrics"), tr("Showing sample text"))
        }
        if !controller.playerRunning {
            return (UI.textTertiary, String(format: tr("Waiting for %@"), controller.playerName), String(format: tr("Open %@"), controller.playerName))
        }
        switch controller.access {
        case .waiting: return (UI.warn, tr("Waiting for your OK"), tr("Answer the macOS prompt"))
        case .notAsked, .denied: return (UI.warn, tr("Access needed"), String(format: tr("Allow control of %@"), controller.playerName))
        case .unknown, .granted: break
        }
        if let snap = controller.snapshot {
            // Lyrics exist but nothing is set to show them: the case that looks like a bug.
            if controller.lyricsWaitingForADisplay {
                return (UI.warn, tr("Lyrics ready"), tr("Tap to choose where they show"))
            }
            if controller.status == .loading { return (UI.ok, tr("Connected"), tr("Loading lyrics…")) }
            return (UI.ok, tr("Connected"), snap.title)
        }
        if controller.playerReadFailed {
            return (UI.warn, String(format: tr("Can't read %@"), controller.playerName), tr("Copy diagnostics in About"))
        }
        return (UI.ok, tr("Connected"), tr("Nothing playing"))
    }

    private var canReload: Bool { controller.snapshot != nil && !controller.demoMode }

    var body: some View {
        // `store` is observed, so the card also redraws when a switch in Settings changes.
        let s = state
        HStack(alignment: .center, spacing: 10) {
            Circle().fill(s.color).frame(width: 7, height: 7)
                .animation(.lbOut(0.25), value: s.title)
            VStack(alignment: .leading, spacing: 1) {
                Text(s.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(UI.textPrimary)
                Text(s.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(UI.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if canReload {
                Button {
                    controller.reloadLyrics()
                    withAnimation(.lbInOut(0.5)) { spin += 360 }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(reloadHover ? UI.textPrimary : UI.textSecondary)
                        .rotationEffect(.degrees(spin))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(UI.ink.opacity(reloadHover ? 0.12 : 0.07)))
                        .contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.9))
                .onHover { reloadHover = $0 }
                .animation(.lbOut(0.15), value: reloadHover)
                .help(tr("Reload lyrics (⌘R)"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(UI.ink.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).strokeBorder(UI.ink.opacity(0.06), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: UI.radius, style: .continuous))
        .onTapGesture {
            if controller.lyricsWaitingForADisplay { showGeneral() }
        }
    }
}

// MARK: - Where lyrics appear

enum ModeState {
    case off, showing, waiting
}

/// A tiny picture of a screen with the spot where the lyrics go lit up.
struct ModePictogram: View {
    enum Kind { case floating, topBar, island }
    let kind: Kind
    var active: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
        let lit = active ? UI.accent : UI.ink.opacity(0.35)
        ZStack(alignment: .top) {
            shape.fill(UI.ink.opacity(0.04))
            switch kind {
            case .floating:
                VStack(spacing: 3) {
                    Spacer(minLength: 0)
                    Capsule().fill(lit).frame(width: 34, height: 4)
                    Capsule().fill(lit.opacity(0.45)).frame(width: 24, height: 3)
                }
                .padding(.bottom, 9)
                .frame(maxWidth: .infinity)
            case .island:
                HStack(spacing: 0) {
                    Capsule().fill(lit).frame(width: 13, height: 3)
                    Color.clear.frame(width: 16)
                    Capsule().fill(lit.opacity(0.45)).frame(width: 13, height: 3)
                }
                .frame(width: 54, height: 12)
                .background(UnevenRoundedRectangle(bottomLeadingRadius: 5, bottomTrailingRadius: 5, style: .continuous).fill(Color.black))
                .environment(\.colorScheme, .dark)
            case .topBar:
                VStack(spacing: 0) {
                    ZStack {
                        Rectangle().fill(Color.black).frame(height: 12)
                        HStack(spacing: 0) {
                            Capsule().fill(lit).frame(width: 15, height: 3).padding(.leading, 7)
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
                                .fill(UI.ink.opacity(0.10)).frame(width: 14, height: 9)
                            Spacer(minLength: 0)
                            Capsule().fill(lit.opacity(0.45)).frame(width: 15, height: 3).padding(.trailing, 7)
                        }
                    }
                    // The strip is black whatever the window is, so what is on it is drawn as on a dark one.
                    .environment(\.colorScheme, .dark)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(width: 78, height: 50)
        .clipShape(shape)
        .overlay(shape.strokeBorder(UI.ink.opacity(active ? 0.16 : 0.09), lineWidth: 1))
        .opacity(active ? 1 : 0.7)
        .animation(.lbOut(0.22), value: active)
    }
}

/// One way to show lyrics: a switch, a plain description, and what it is doing right now.
struct ModeCard: View {
    let kind: ModePictogram.Kind
    let title: String
    let detail: String
    let state: ModeState
    let status: String
    @Binding var isOn: Bool

    private var dot: Color {
        switch state {
        case .showing: return UI.ok
        case .waiting: return UI.accent
        case .off: return UI.textTertiary
        }
    }

    private var statusColor: Color {
        switch state {
        case .showing: return UI.ok
        case .waiting: return UI.textSecondary
        case .off: return UI.textTertiary
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
        HStack(alignment: .center, spacing: 16) {
            ModePictogram(kind: kind, active: isOn)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(UI.textPrimary)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(UI.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Circle().fill(dot).frame(width: 7, height: 7)
                    Text(status)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(statusColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 12)
            Toggle(title, isOn: $isOn)
                .toggleStyle(LBSwitchStyle())
                .labelsHidden()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(UI.surface))
        .background(shape.fill(UI.accent.opacity(isOn ? 0.06 : 0)))
        .overlay(shape.strokeBorder(isOn ? AnyShapeStyle(UI.accent.opacity(0.5)) : AnyShapeStyle(UI.edge), lineWidth: 1))
        .animation(.lbOut(0.2), value: isOn)
        .animation(.lbOut(0.2), value: state)
    }
}

// MARK: - Music app

/// Big choices, each with its icon and what it is doing right now, so it is clear what LyricBar
/// is following: Spotify or Apple Music (one at a time), and the browser, which is on or off
/// alongside them (whatever plays, wins).
struct MusicAppPicker: View {
    @Binding var selection: MusicApp
    @Binding var browserOn: Bool
    /// Nil where there is no live connection to report (the welcome guide).
    var controller: LyricsController?

    var body: some View {
        HStack(spacing: 10) {
            ForEach(MusicApp.allCases) { app in
                MusicAppCard(
                    app: app,
                    selected: selection == app,
                    status: status(for: app)
                ) {
                    selection = app
                }
            }
            if let controller {
                LiveBrowserCard(on: $browserOn, browser: controller.browser)
            } else {
                BrowserSourceCard(on: $browserOn, status: browserOn ? (.off, tr("On")) : (.off, tr("Off")))
            }
        }
    }

    private func status(for app: MusicApp) -> (ModeState, String) {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) != nil else {
            return (.off, tr("Not installed"))
        }
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
        if selection == app, let controller {
            if !controller.playerRunning { return (.waiting, tr("Not open")) }
            if controller.accessMissing { return (.waiting, tr("Needs your OK")) }
            return (.showing, tr("Connected"))
        }
        return running ? (.off, tr("Open")) : (.off, tr("Not open"))
    }
}

/// The browser card with what the browser monitor reports, so it updates as the state changes.
private struct LiveBrowserCard: View {
    @Binding var on: Bool
    @ObservedObject var browser: BrowserVideoMonitor

    private var status: (ModeState, String) {
        guard on else { return (.off, tr("Off")) }
        switch browser.status {
        case .watching: return (.showing, tr("Following"))
        case .needsAutomation, .needsJavaScript, .failed: return (.waiting, tr("Needs setup"))
        case .off, .musicPlaying, .noBrowser, .noVideoTab, .notASong: return (.off, tr("On"))
        }
    }

    var body: some View {
        BrowserSourceCard(on: $on, status: status)
    }
}

/// YouTube, YouTube Music and music websites in Chrome, Safari and the other browsers. It is a
/// switch, not a choice between apps: with it on, whatever plays, the app or the browser, is shown.
private struct BrowserSourceCard: View {
    @Binding var on: Bool
    let status: (ModeState, String)

    private var dot: Color {
        switch status.0 {
        case .showing: return UI.ok
        case .waiting: return UI.accent
        case .off: return UI.textTertiary
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
        Button { on.toggle() } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Image(systemName: "globe")
                        .font(.system(size: 26, weight: .regular))
                        .foregroundStyle(on ? UI.accent : UI.textSecondary)
                        .frame(width: 34, height: 34)
                    Spacer(minLength: 4)
                    Image(systemName: on ? "checkmark.square.fill" : "square")
                        .font(.system(size: 17))
                        .foregroundStyle(on ? UI.accent : UI.textTertiary)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("Browser"))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(UI.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Circle().fill(dot).frame(width: 7, height: 7)
                        Text(status.1)
                            .font(.system(size: 11.5))
                            .foregroundStyle(UI.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(UI.surface))
            .background(shape.fill(UI.accent.opacity(on ? 0.06 : 0)))
            .overlay(shape.strokeBorder(on ? AnyShapeStyle(UI.accent.opacity(0.5)) : AnyShapeStyle(UI.edge), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(tr("YouTube, YouTube Music and music websites in Chrome, Safari, Brave, Edge, Vivaldi or Arc"))
        .animation(.lbOut(0.2), value: on)
        .accessibilityLabel(tr("Browser"))
        .accessibilityValue(status.1)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(on ? .isSelected : AccessibilityTraits())
    }
}

private struct MusicAppCard: View {
    let app: MusicApp
    let selected: Bool
    let status: (ModeState, String)
    let choose: () -> Void

    private var icon: NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private var dot: Color {
        switch status.0 {
        case .showing: return UI.ok
        case .waiting: return UI.accent
        case .off: return UI.textTertiary
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Group {
                        if let icon {
                            Image(nsImage: icon).resizable().interpolation(.high)
                        } else {
                            Image(systemName: "music.note")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(UI.textTertiary)
                        }
                    }
                    .frame(width: 34, height: 34)
                    Spacer(minLength: 4)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17))
                        .foregroundStyle(selected ? UI.accent : UI.textTertiary)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(app.displayName)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(UI.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Circle().fill(dot).frame(width: 7, height: 7)
                        Text(status.1)
                            .font(.system(size: 11.5))
                            .foregroundStyle(UI.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(UI.surface))
            .background(shape.fill(UI.accent.opacity(selected ? 0.06 : 0)))
            .overlay(shape.strokeBorder(selected ? AnyShapeStyle(UI.accent.opacity(0.5)) : AnyShapeStyle(UI.edge), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .animation(.lbOut(0.2), value: selected)
        .accessibilityLabel(app.displayName)
        .accessibilityValue(status.1)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(selected ? .isSelected : AccessibilityTraits())
    }
}

/// A row that opens and closes the rows under it.
struct DisclosureRow: View {
    let title: String
    var detail: String?
    @Binding var isOpen: Bool

    var body: some View {
        Button {
            withAnimation(.lbOut(0.16)) { isOpen.toggle() }
        } label: {
            Row(title, detail: detail) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(UI.textTertiary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
            }
        }
        .buttonStyle(.plain)
    }
}
