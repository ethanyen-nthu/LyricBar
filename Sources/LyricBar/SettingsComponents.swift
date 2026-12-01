import AppKit
import LyricBarCore
import SwiftUI

// MARK: - Buttons

struct PillButtonStyle: ButtonStyle {
    enum Kind { case secondary, primary }
    var kind: Kind = .secondary
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(kind == .primary ? UI.accentInk : UI.textPrimary)
            .padding(.horizontal, 13)
            .padding(.vertical, 6)
            .background(shape.fill(kind == .primary ? UI.accent : Color.white.opacity(configuration.isPressed ? 0.13 : 0.07)))
            .overlay(shape.strokeBorder(Color.white.opacity(kind == .primary ? 0 : 0.09), lineWidth: 1))
            .opacity(isEnabled ? (configuration.isPressed && kind == .primary ? 0.85 : 1) : 0.4)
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.system(size: 28, weight: .semibold, design: .serif))
                        .foregroundStyle(UI.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(UI.textSecondary)
                }
                content
            }
            .padding(.horizontal, 34)
            .padding(.top, 46)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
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
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(UI.textSecondary)
                .padding(.leading, 4)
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
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// Rows sit on `UI.surface` with a 1pt gap between them; the card's own
/// background shows through the gap and reads as a hairline divider.
struct SettingsCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(spacing: 1) { content }
            .background(UI.line)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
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
        HStack(alignment: .center, spacing: 16) {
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
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        .background(UI.surface)
    }
}

// MARK: - Row controls

struct ToggleRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        Row(title, detail: detail) {
            Toggle("", isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .tint(UI.accent)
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
                Slider(value: $value, in: range, step: step)
                    .tint(UI.accent)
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
            HStack(spacing: 10) {
                Text("\(value)\(unit)")
                    .font(.system(size: 12.5))
                    .monospacedDigit()
                    .foregroundStyle(UI.textSecondary)
                Stepper("", value: $value, in: range, step: step)
                    .labelsHidden()
            }
        }
    }
}

struct ColorRow: View {
    let title: String
    let selection: Binding<Color>
    var opacity = true

    var body: some View {
        Row(title) {
            ColorPicker("", selection: selection, supportsOpacity: opacity)
                .labelsHidden()
        }
    }
}

struct Keycap: View {
    let text: String
    var active = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Text(text)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(active ? UI.accent : UI.textPrimary)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .frame(minWidth: 84)
            .background(shape.fill(Color.white.opacity(0.06)))
            .overlay(shape.strokeBorder(active ? UI.accent.opacity(0.85) : Color.white.opacity(0.10), lineWidth: 1))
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
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
    }
}

struct ThemeTile: View {
    let theme: LyricTheme
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let look = theme.look
        Button(action: action) {
            VStack(spacing: 9) {
                ZStack {
                    PreviewBackdrop()
                    ZStack {
                        if look.showBackground {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(look.backgroundColor.color.opacity(max(look.backgroundOpacity, 0.55)))
                            if look.showBorder {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(look.borderColor.color, lineWidth: 1)
                            }
                        }
                        Text("Lyrics")
                            .font(.system(size: 15, weight: look.fontWeight.weight, design: look.fontDesign.design))
                            .foregroundStyle(look.activeColor.color)
                            .shadow(color: .black.opacity(look.textShadow ? 0.5 : 0), radius: 3, y: 1)
                    }
                    .padding(9)
                }
                .frame(height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                Text(theme.name)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? UI.textPrimary : UI.textSecondary)
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(selected ? Color.white.opacity(0.05) : .clear))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? UI.accent.opacity(0.8) : Color.white.opacity(0.06), lineWidth: selected ? 1.5 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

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
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(UI.accent)
                        .frame(width: pillW, height: pillH)
                        .offset(x: x, y: y)
                        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: anchor)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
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
    case general, appearance, position, lyrics, hotkeys, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .position: return "Position"
        case .lyrics: return "Lyrics"
        case .hotkeys: return "Hotkeys"
        case .about: return "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .appearance: return "paintpalette"
        case .position: return "rectangle.dashed"
        case .lyrics: return "text.quote"
        case .hotkeys: return "command"
        case .about: return "info.circle"
        }
    }
}

final class SettingsRouter: ObservableObject {
    static let shared = SettingsRouter()
    @Published var tab: SettingsTab = .general
}

private struct SidebarRow: View {
    let tab: SettingsTab
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 13, weight: .regular))
                    .frame(width: 18)
                    .foregroundStyle(selected ? UI.accent : UI.textSecondary)
                Text(tab.title)
                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                    .foregroundStyle(selected ? UI.textPrimary : UI.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.white.opacity(0.08) : (hovering ? Color.white.opacity(0.04) : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct SettingsSidebar: View {
    @ObservedObject var router: SettingsRouter
    @ObservedObject var controller: LyricsController

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 0) {
                    Text("LyricBar")
                        .font(.system(size: 16, weight: .semibold, design: .serif))
                        .foregroundStyle(UI.textPrimary)
                    Text("Version \(version)")
                        .font(.system(size: 11))
                        .foregroundStyle(UI.textTertiary)
                }
            }
            .padding(.top, 48)
            .padding(.horizontal, 18)
            .padding(.bottom, 24)

            VStack(spacing: 2) {
                ForEach(SettingsTab.allCases) { tab in
                    SidebarRow(tab: tab, selected: router.tab == tab) { router.tab = tab }
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 0)

            ConnectionBadge(controller: controller)
                .padding(12)
        }
        .frame(width: 208)
        .frame(maxHeight: .infinity)
        .background(UI.sidebar)
    }
}

/// Answers "is it connected?" at a glance.
private struct ConnectionBadge: View {
    @ObservedObject var controller: LyricsController

    private var state: (color: Color, title: String, detail: String) {
        if controller.demoMode {
            return (UI.accent, "Demo lyrics", "Showing sample text")
        }
        if controller.automationDenied {
            return (UI.warn, "Access needed", "Allow control of Spotify")
        }
        if !controller.spotifyRunning {
            return (UI.textTertiary, "Waiting for Spotify", "Open the Spotify app")
        }
        if let snap = controller.snapshot {
            return (UI.ok, "Connected", snap.title)
        }
        return (UI.ok, "Connected", "Nothing playing")
    }

    var body: some View {
        let s = state
        HStack(alignment: .center, spacing: 10) {
            Circle().fill(s.color).frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(s.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(UI.textPrimary)
                Text(s.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(UI.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
    }
}
