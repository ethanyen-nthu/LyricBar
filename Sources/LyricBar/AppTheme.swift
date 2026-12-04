import AppKit
import SwiftUI

// MARK: - Light, dark or the system's

/// How LyricBar's own windows look. The lyrics have their own themes.
enum UIAppearanceChoice: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return tr("Match system")
        case .light: return tr("Light")
        case .dark: return tr("Dark")
        }
    }

    /// `nil` follows macOS.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

// MARK: - Accent

struct AccentPreset: Identifiable {
    let id: String
    let name: String
    let color: RGBAColor
}

enum AccentPalette {
    /// The original accent, a muted gold.
    static let gold = RGBAColor(hex: 0xE3BF7A)

    static var presets: [AccentPreset] {
        [
            AccentPreset(id: "gold", name: tr("Gold"), color: gold),
            AccentPreset(id: "blue", name: tr("Blue"), color: RGBAColor(hex: 0x6FA8FF)),
            AccentPreset(id: "violet", name: tr("Violet"), color: RGBAColor(hex: 0xA999FF)),
            AccentPreset(id: "pink", name: tr("Pink"), color: RGBAColor(hex: 0xFF8DB0)),
            AccentPreset(id: "green", name: tr("Green"), color: RGBAColor(hex: 0x6FCB92)),
            AccentPreset(id: "orange", name: tr("Orange"), color: RGBAColor(hex: 0xFFA566)),
            AccentPreset(id: "graphite", name: tr("Graphite"), color: RGBAColor(hex: 0xC7CAD1)),
        ]
    }

    static func matches(_ a: RGBAColor, _ b: RGBAColor) -> Bool {
        abs(a.r - b.r) < 0.012 && abs(a.g - b.g) < 0.012 && abs(a.b - b.b) < 0.012
    }

    /// Text on the accent is dark, so a custom color is lifted until that stays readable.
    static func clamped(_ color: RGBAColor) -> RGBAColor {
        let base = NSColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        base.usingColorSpace(.sRGB)?.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let lifted = NSColor(hue: hue, saturation: saturation, brightness: max(brightness, 0.68), alpha: 1)
        let rgb = lifted.usingColorSpace(.sRGB) ?? lifted
        return RGBAColor(Double(rgb.redComponent), Double(rgb.greenComponent), Double(rgb.blueComponent), 1)
    }
}

// MARK: - Applying it to a window

extension View {
    /// Gives a settings-style window the user's appearance and accent.
    func appTheme(_ prefs: Preferences) -> some View {
        modifier(AppThemeModifier(appearance: prefs.uiAppearance, accent: prefs.uiAccent))
    }

    /// The accent as text or an icon: a shade darker on a light window, where the light
    /// accent colors would not be readable.
    func accentShade(_ active: Bool = true) -> some View {
        modifier(AccentShade(active: active))
    }
}

private struct AppThemeModifier: ViewModifier {
    let appearance: UIAppearanceChoice
    let accent: RGBAColor

    func body(content: Content) -> some View {
        content
            .accentColor(accent.color)
            .tint(accent.color)
            .preferredColorScheme(appearance.colorScheme)
            .background(WindowAppearance(choice: appearance))
    }
}

private struct AccentShade: ViewModifier {
    let active: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.brightness(active && scheme == .light ? -0.32 : 0)
    }
}

/// Sets the hosting window's appearance, so the adaptive colors (and the title bar buttons)
/// follow the choice, and again whenever the choice changes.
private struct WindowAppearance: NSViewRepresentable {
    let choice: UIAppearanceChoice

    func makeNSView(context: Context) -> Probe {
        let probe = Probe(frame: .zero)
        probe.choice = choice
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.choice = choice
    }

    final class Probe: NSView {
        var choice: UIAppearanceChoice = .dark { didSet { apply() } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        private func apply() {
            window?.appearance = choice.nsAppearance
        }
    }
}
