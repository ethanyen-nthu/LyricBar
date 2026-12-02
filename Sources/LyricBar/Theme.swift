import LyricBarCore
import SwiftUI

// MARK: - Lyric themes (what the floating window looks like)

/// The part of `Preferences` a theme controls.
struct Appearance: Equatable {
    var fontFamily: String
    var fontDesign: FontDesignChoice
    var fontSize: Double
    var fontWeight: FontWeightChoice
    var activeColor: RGBAColor
    var inactiveColor: RGBAColor
    var inactiveScale: Double
    var lineSpacing: Double
    var textShadow: Bool
    var showBackground: Bool
    var blurBackground: Bool
    var backgroundColor: RGBAColor
    var backgroundOpacity: Double
    var cornerRadius: Double
    var showBorder: Bool
    var borderColor: RGBAColor
}

extension Preferences {
    var appearance: Appearance {
        get {
            Appearance(
                fontFamily: fontFamily, fontDesign: fontDesign, fontSize: fontSize, fontWeight: fontWeight,
                activeColor: activeColor, inactiveColor: inactiveColor, inactiveScale: inactiveScale,
                lineSpacing: lineSpacing, textShadow: textShadow, showBackground: showBackground,
                blurBackground: blurBackground, backgroundColor: backgroundColor,
                backgroundOpacity: backgroundOpacity, cornerRadius: cornerRadius,
                showBorder: showBorder, borderColor: borderColor
            )
        }
        set {
            fontFamily = newValue.fontFamily
            fontDesign = newValue.fontDesign
            fontSize = newValue.fontSize
            fontWeight = newValue.fontWeight
            activeColor = newValue.activeColor
            inactiveColor = newValue.inactiveColor
            inactiveScale = newValue.inactiveScale
            lineSpacing = newValue.lineSpacing
            textShadow = newValue.textShadow
            showBackground = newValue.showBackground
            blurBackground = newValue.blurBackground
            backgroundColor = newValue.backgroundColor
            backgroundOpacity = newValue.backgroundOpacity
            cornerRadius = newValue.cornerRadius
            showBorder = newValue.showBorder
            borderColor = newValue.borderColor
        }
    }
}

struct LyricTheme: Identifiable {
    let id: String
    let name: String
    let look: Appearance

    func apply(to prefs: inout Preferences) {
        prefs.appearance = look
    }

    /// True when the visible style matches, ignoring size and spacing tweaks.
    func matches(_ prefs: Preferences) -> Bool {
        let a = prefs.appearance
        return a.fontFamily == look.fontFamily
            && a.fontDesign == look.fontDesign
            && a.fontWeight == look.fontWeight
            && a.activeColor == look.activeColor
            && a.inactiveColor == look.inactiveColor
            && a.showBackground == look.showBackground
            && a.blurBackground == look.blurBackground
            && a.backgroundColor == look.backgroundColor
            && a.backgroundOpacity == look.backgroundOpacity
            && a.showBorder == look.showBorder
            && a.cornerRadius == look.cornerRadius
    }

    /// Dark glass, white type.
    static let noir = LyricTheme(id: "noir", name: "Noir", look: Appearance(
        fontFamily: "System", fontDesign: .standard, fontSize: 30, fontWeight: .semibold,
        activeColor: RGBAColor(hex: 0xFFFFFF), inactiveColor: RGBAColor(hex: 0xFFFFFF, alpha: 0.38),
        inactiveScale: 0.74, lineSpacing: 10, textShadow: true,
        showBackground: true, blurBackground: true,
        backgroundColor: RGBAColor(hex: 0x0B0B0D), backgroundOpacity: 0.42, cornerRadius: 22,
        showBorder: true, borderColor: RGBAColor(hex: 0xFFFFFF, alpha: 0.16)
    ))

    /// Serif type with a warm gold current line.
    static let champagne = LyricTheme(id: "champagne", name: "Champagne", look: Appearance(
        fontFamily: "System", fontDesign: .serif, fontSize: 32, fontWeight: .medium,
        activeColor: RGBAColor(hex: 0xF0D9A6), inactiveColor: RGBAColor(hex: 0xF5ECDC, alpha: 0.36),
        inactiveScale: 0.72, lineSpacing: 12, textShadow: true,
        showBackground: true, blurBackground: true,
        backgroundColor: RGBAColor(hex: 0x120F0A), backgroundOpacity: 0.58, cornerRadius: 24,
        showBorder: true, borderColor: RGBAColor(hex: 0xF0D9A6, alpha: 0.30)
    ))

    /// Light glass with dark type.
    static let frosted = LyricTheme(id: "frosted", name: "Frosted", look: Appearance(
        fontFamily: "System", fontDesign: .standard, fontSize: 30, fontWeight: .semibold,
        activeColor: RGBAColor(hex: 0x15151A), inactiveColor: RGBAColor(hex: 0x15151A, alpha: 0.42),
        inactiveScale: 0.74, lineSpacing: 10, textShadow: false,
        showBackground: true, blurBackground: true,
        backgroundColor: RGBAColor(hex: 0xF6F4F0), backgroundOpacity: 0.50, cornerRadius: 22,
        showBorder: true, borderColor: RGBAColor(hex: 0xFFFFFF, alpha: 0.65)
    ))

    /// No window at all, just lyrics on the desktop.
    static let minimal = LyricTheme(id: "minimal", name: "Minimal", look: Appearance(
        fontFamily: "System", fontDesign: .standard, fontSize: 34, fontWeight: .bold,
        activeColor: RGBAColor(hex: 0xFFFFFF), inactiveColor: RGBAColor(hex: 0xFFFFFF, alpha: 0.46),
        inactiveScale: 0.70, lineSpacing: 8, textShadow: true,
        showBackground: false, blurBackground: false,
        backgroundColor: RGBAColor(hex: 0x0B0B0D), backgroundOpacity: 0.42, cornerRadius: 22,
        showBorder: false, borderColor: RGBAColor(hex: 0xFFFFFF, alpha: 0.16)
    ))

    /// Solid charcoal with an amber current line.
    static let amber = LyricTheme(id: "amber", name: "Amber", look: Appearance(
        fontFamily: "System", fontDesign: .rounded, fontSize: 30, fontWeight: .bold,
        activeColor: RGBAColor(hex: 0xFFB02E), inactiveColor: RGBAColor(hex: 0xFFFFFF, alpha: 0.34),
        inactiveScale: 0.74, lineSpacing: 10, textShadow: false,
        showBackground: true, blurBackground: false,
        backgroundColor: RGBAColor(hex: 0x17171A), backgroundOpacity: 0.94, cornerRadius: 16,
        showBorder: true, borderColor: RGBAColor(hex: 0xFFFFFF, alpha: 0.08)
    ))

    static let all: [LyricTheme] = [.noir, .champagne, .frosted, .minimal, .amber]
}

// MARK: - Settings window design tokens

enum UI {
    /// Champagne gold. The one accent.
    static let accent = Color(red: 0.89, green: 0.75, blue: 0.48)
    static let accentInk = Color(red: 0.13, green: 0.10, blue: 0.05)

    // Warm-tinted near-blacks, so the surfaces sit well with the gold.
    static let window = Color(red: 0.059, green: 0.055, blue: 0.052)
    static let sidebar = Color(red: 0.078, green: 0.073, blue: 0.069)
    static let surface = Color(red: 0.098, green: 0.092, blue: 0.087)
    static let surfaceHover = Color(red: 0.122, green: 0.115, blue: 0.108)
    static let line = Color(red: 0.150, green: 0.142, blue: 0.134)

    static let textPrimary = Color(red: 0.95, green: 0.93, blue: 0.90)
    static let textSecondary = Color(red: 0.95, green: 0.93, blue: 0.90).opacity(0.52)
    static let textTertiary = Color(red: 0.95, green: 0.93, blue: 0.90).opacity(0.34)

    static let ok = Color(red: 0.45, green: 0.78, blue: 0.58)
    static let warn = Color(red: 0.93, green: 0.55, blue: 0.40)
}

/// Original sample lines for previews and demo mode.
enum DemoLyrics {
    static let texts = [
        "Every light along the avenue",
        "turns the evening into gold",
        "and I keep on walking slowly",
        "through the quiet we both know",
        "",
        "Home is just a feeling now",
    ]

    /// One line every four seconds.
    static let lines: [LyricLine] = texts.enumerated().map {
        LyricLine(id: $0.offset, time: Double($0.offset) * 4, text: $0.element)
    }
}

// MARK: - Background mode

/// One choice instead of two switches: what sits behind the text.
enum BackgroundMode: String, CaseIterable, Identifiable {
    case solid, frosted, transparent
    var id: String { rawValue }

    var title: String {
        switch self {
        case .solid: return tr("Solid")
        case .frosted: return tr("Frosted")
        case .transparent: return tr("Transparent")
        }
    }
}

extension Preferences {
    var backgroundMode: BackgroundMode {
        get {
            if !showBackground { return .transparent }
            return blurBackground ? .frosted : .solid
        }
        set {
            switch newValue {
            case .solid:
                showBackground = true
                blurBackground = false
            case .frosted:
                showBackground = true
                blurBackground = true
            case .transparent:
                showBackground = false
                // With nothing behind it, a soft shadow keeps the text readable.
                if !textShadow { textShadow = true }
            }
        }
    }
}
