// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import SwiftUI

/// The first thing a new person sees. LyricBar lives in the menu bar and has no window of
/// its own, so this says where it went and what to do next.
struct WelcomeView: View {
    @ObservedObject var store: PreferencesStore
    var openSettings: () -> Void
    var close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            BrandMark(size: 64)

            Text(tr("Welcome to LyricBar"))
                .font(UI.title(30))
                .tracking(-0.4)
                .foregroundStyle(UI.textPrimary)
                .padding(.top, 14)
            Text(tr("Synced lyrics for Spotify, Apple Music and YouTube, right on your Mac."))
                .font(.system(size: 13.5))
                .foregroundStyle(UI.textSecondary)
                .padding(.top, 4)

            MenuBarMock()
                .padding(.top, 24)

            VStack(alignment: .leading, spacing: 15) {
                WelcomeStep(
                    number: 1,
                    title: tr("Pick where you listen, then play a song"),
                    detail: tr("Use the desktop app, or turn on Browser for YouTube, YouTube Music and music websites in Chrome, Safari and more.")
                )
                MusicAppPicker(selection: $store.prefs.musicApp, browserOn: $store.prefs.youTubeEnabled, controller: nil)
                    .padding(.leading, 38)
                if store.prefs.youTubeEnabled {
                    Text(tr("One more step for the browser: open Settings, then Music, and follow the steps there."))
                        .font(.system(size: 12))
                        .foregroundStyle(UI.textSecondary)
                        .padding(.leading, 38)
                }
                WelcomeStep(
                    number: 2,
                    title: tr("Click OK when macOS asks"),
                    detail: tr("That lets LyricBar read the song and where you are in it. Nothing else.")
                )
                WelcomeStep(
                    number: 3,
                    title: tr("Click the icon to change anything"),
                    detail: tr("Themes, colors, the top bar and shortcuts are all in Settings.")
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 26)

            Text(tr("Lost it? Open LyricBar again from Applications or Spotlight, or press ⌘, to open Settings. On a Mac with a notch, extra menu bar icons can hide behind it: hold ⌘ and drag icons off the bar to make room."))
                .font(.system(size: 11.5))
                .foregroundStyle(UI.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 18)

            Text(tr("To find lyrics, LyricBar sends each song's title and artist to LRCLIB, Kugou, NetEase and Better Lyrics. Turn any of them off in Settings, Lyrics."))
                .font(.system(size: 11.5))
                .foregroundStyle(UI.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)

            SettingsCard {
                ToggleRow(
                    title: tr("Show LyricBar in the Dock"),
                    detail: tr("Easier to find. Click its Dock icon to open Settings."),
                    isOn: $store.prefs.showInDock
                )
            }
            .padding(.top, 18)

            Spacer(minLength: 16)

            HStack(spacing: 10) {
                Button(tr("Open Settings")) {
                    close()
                    openSettings()
                }
                .buttonStyle(PillButtonStyle())
                Button(tr("Start")) { close() }
                    .buttonStyle(PillButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
            }

            MadeByLink()
                .padding(.top, 16)
        }
        .padding(.horizontal, 44)
        .padding(.top, 46)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(UI.window)
        .appTheme(store.prefs)
        .ignoresSafeArea()
        .id(store.prefs.language)
    }
}

/// A numbered step.
private struct WelcomeStep: View {
    let number: Int
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)")
                .font(.system(size: 12.5, weight: .semibold))
                .accentForeground()
                .frame(width: 24, height: 24)
                .background(Circle().fill(UI.accent.opacity(0.12)))
                .overlay(Circle().strokeBorder(UI.accent.opacity(0.35), lineWidth: 1))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(UI.textPrimary)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(UI.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A small picture of the right-hand end of the menu bar, with LyricBar's icon picked out.
private struct MenuBarMock: View {
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 16) {
                Text(tr("Finder"))
                    .font(.system(size: 11.5, weight: .semibold))
                Text(tr("File"))
                Text(tr("Edit"))
                Text(tr("View"))
                Spacer(minLength: 0)
                Image(systemName: "wifi")
                Image(systemName: "battery.100")
                LyricBarGlyph()
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(UI.accent.opacity(0.18)))
                    .overlay(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).strokeBorder(UI.accent.opacity(0.7), lineWidth: 1))
                Text("9:41")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .font(.system(size: 11.5))
            .foregroundStyle(UI.textSecondary)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(UI.ink.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).strokeBorder(UI.ink.opacity(0.07), lineWidth: 1))

            HStack(spacing: 6) {
                Spacer(minLength: 0)
                Image(systemName: "arrow.up")
                    .font(.system(size: 10, weight: .semibold))
                Text(tr("This is LyricBar, at the top right of your screen"))
                    .font(.system(size: 11.5))
            }
            .accentForeground()
            .padding(.trailing, 44)
        }
    }
}

/// The same mark as the menu bar icon.
private struct LyricBarGlyph: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            Capsule().frame(width: 10, height: 2.2).opacity(0.55).offset(x: 2, y: 1.6)
            Capsule().frame(width: 16, height: 2.2).opacity(0.55).offset(x: 2, y: 5.4)
            Capsule().frame(width: 7.5, height: 2.2).opacity(0.55).offset(x: 2, y: 9.2)
            Capsule().frame(width: 16, height: 2.2)
                .mask(alignment: .leading) { Rectangle().frame(width: 7.5) }
                .offset(x: 2, y: 5.4)
            Capsule().frame(width: 1.2, height: 5).offset(x: 9.2, y: 4)
        }
        .accentForeground()
        .frame(width: 20, height: 14, alignment: .topLeading)
    }
}
