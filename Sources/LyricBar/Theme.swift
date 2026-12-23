// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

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
    /// The accent follows the app's accent color, which each settings window sets from the
    /// user's choice (see `AppTheme`).
    static let accent = Color.accentColor
    /// Text and icons on top of the accent. The colored accents are all light enough for dark text; black and
    /// white is black on a light window, so there it is white.
    static var accentInk: Color {
        AccentPalette.monoInUse
            ? Color(nsColor: adaptive(dark: (0.07, 0.07, 0.08, 1), light: (1, 1, 1, 1)))
            : Color(red: 0.09, green: 0.09, blue: 0.10)
    }

    /// A color that has one value for a dark window and another for a light one.
    static func adaptive(
        dark: (Double, Double, Double, Double),
        light: (Double, Double, Double, Double)
    ) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
        }
    }

    // The settings windows are quiet: neutral near-black (or near-white) with a darker rail, black and
    // white unless a color is picked, and tables drawn with hairlines instead of boxes.
    static let windowSolidNS = adaptive(dark: (0.086, 0.086, 0.094, 1), light: (0.984, 0.984, 0.988, 1))
    /// The same window color without any see-through, for panels that have no glass behind them.
    static let windowSolid = Color(nsColor: windowSolidNS)
    static let window = Color(nsColor: adaptive(dark: (0.086, 0.086, 0.094, 0.97), light: (0.984, 0.984, 0.988, 0.98)))
    /// The rail: a step darker than the page, with a hairline where it meets it.
    static let sidebar = Color(nsColor: adaptive(dark: (0.063, 0.063, 0.071, 1), light: (0.949, 0.949, 0.957, 1)))
    /// A table row: nothing behind it, so the rules are the only structure.
    static let row = Color.clear
    /// A tile (a choice you can pick, a banner): a faint tint on the page, outlined by `edge`.
    static let surface = Color(nsColor: adaptive(dark: (1, 1, 1, 0.045), light: (1, 1, 1, 0.55)))
    static let surfaceHover = Color(nsColor: adaptive(dark: (1, 1, 1, 0.08), light: (1, 1, 1, 0.9)))
    /// A hairline between rows.
    static let line = Color(nsColor: adaptive(dark: (1, 1, 1, 0.085), light: (0, 0, 0, 0.09)))
    /// The heavier rule that opens a table.
    static let rule = Color(nsColor: adaptive(dark: (1, 1, 1, 0.16), light: (0, 0, 0, 0.16)))
    /// One corner radius for everything that has corners.
    static let radius: CGFloat = 7

    /// Light across the top of a window. Kept for the few places that still want it; the windows
    /// themselves no longer have a sheen.
    static let sheen = Color(nsColor: adaptive(dark: (1, 1, 1, 0.07), light: (1, 1, 1, 0.45)))

    /// The outline of a tile: one hairline all the way round (a gradient of one color, so every
    /// `strokeBorder(UI.edge)` keeps working).
    static let edge = LinearGradient(
        colors: [
            Color(nsColor: adaptive(dark: (1, 1, 1, 0.13), light: (0, 0, 0, 0.13))),
            Color(nsColor: adaptive(dark: (1, 1, 1, 0.13), light: (0, 0, 0, 0.13))),
        ],
        startPoint: .top,
        endPoint: .bottom
    )

    /// White on a dark window, black on a light one. For hover fills and hairlines, which
    /// are always "a little of the opposite of the window".
    static let ink = Color(nsColor: adaptive(dark: (1, 1, 1, 1), light: (0, 0, 0, 1)))

    /// The thumb of a segmented control (kept for the few places that still use one).
    static let segmentThumb = Color(nsColor: adaptive(dark: (1, 1, 1, 0.16), light: (1, 1, 1, 1)))

    static let textPrimary = Color(nsColor: adaptive(dark: (0.961, 0.961, 0.969, 1), light: (0.090, 0.090, 0.102, 1)))
    static let textSecondary = Color(nsColor: adaptive(dark: (0.961, 0.961, 0.969, 0.64), light: (0.090, 0.090, 0.102, 0.66)))
    static let textTertiary = Color(nsColor: adaptive(dark: (0.961, 0.961, 0.969, 0.50), light: (0.090, 0.090, 0.102, 0.58)))

    /// The page and rail titles: the system's own face, set large and firm.
    static func title(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold) }

    static let ok = Color(nsColor: adaptive(dark: (0.45, 0.78, 0.58, 1), light: (0.14, 0.53, 0.30, 1)))
    static let warn = Color(nsColor: adaptive(dark: (0.93, 0.55, 0.40, 1), light: (0.78, 0.33, 0.16, 1)))
}

/// Original sample lines for previews and demo mode.
enum DemoLyrics {
    static let texts = [
        "This is how your lyrics will look",
        "The line being sung is highlighted",
        "Lines before and after stay softer",
        "Change the style in Settings",
        "",
        "Play a song to begin",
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
