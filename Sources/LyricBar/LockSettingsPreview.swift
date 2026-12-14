// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore
import SwiftUI

/// A small picture of the lock screen with the lyrics where they will sit, drawn from the
/// current settings: the layout, the colour, the lines, the cover and the progress bar. It uses
/// the same `LockBlock` as the real window, so what shows here is what shows on the lock screen.
struct LockSettingsPreview: View {
    @ObservedObject var store: PreferencesStore

    var body: some View {
        let p = store.prefs
        let screen = NSScreen.screens.first?.frame.size ?? CGSize(width: 1512, height: 982)
        let coverSize = CGFloat(min(max(p.lockScreenCoverSize, 48), 260))
        // The space the lyrics have and where its centre is, as the real window works them out.
        let width = min(screen.width - 80, max(360, screen.width * CGFloat(p.lockScreenWidth)))
        let height = min(max(CGFloat(p.lockScreenBlockHeight), 160), max(160, screen.height - 80))
        let cx = min(max(screen.width * CGFloat(p.lockScreenMiddleX), width / 2), screen.width - width / 2)
        let cy = min(max(screen.height * CGFloat(p.lockScreenMiddleHeight), height / 2), screen.height - height / 2)
        GeometryReader { geo in
            let k = geo.size.width / screen.width
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(white: 0.2), Color(white: 0.06)], startPoint: .top, endPoint: .bottom)
                // Where the clock and the password box are, so the lyrics can be seen between them.
                Text("9:41")
                    .font(.system(size: screen.width * 0.07, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.35))
                    .frame(width: screen.width)
                    .scaleEffect(k, anchor: .topLeading)
                    .offset(y: screen.height * 0.06 * k)
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.white.opacity(0.16))
                    .frame(width: screen.width * 0.14 * k, height: screen.height * 0.035 * k)
                    .position(x: screen.width * 0.5 * k, y: screen.height * 0.9 * k)
                LockBlock(
                    prefs: p,
                    hasCover: p.lockScreenCover,
                    title: tr("Song title"),
                    artist: tr("Artist"),
                    previous: p.lockScreenPrevious ? tr("The line before") : "",
                    next: p.lockScreenNext ? tr("The next line") : "",
                    cover: {
                        RoundedRectangle(cornerRadius: coverSize * 0.14, style: .continuous)
                            .fill(Color.white.opacity(0.18))
                            .frame(width: coverSize, height: coverSize)
                            .overlay(
                                Image(systemName: "music.note")
                                    .font(.system(size: coverSize * 0.33))
                                    .foregroundStyle(p.lockScreenColor.color.opacity(0.8))
                            )
                    },
                    current: { Text(tr("The line being sung")) },
                    footer: {
                        if p.lockScreenProgress || p.lockScreenTimes {
                            LockProgressView(
                                snapshot: PlaybackSnapshot.lockPreviewSample,
                                bar: p.lockScreenProgress,
                                times: p.lockScreenTimes,
                                color: p.lockScreenColor.color
                            )
                        }
                    }
                )
                .frame(width: width, height: height)
                .scaleEffect(k, anchor: .topLeading)
                .offset(x: (cx - width / 2) * k, y: (cy - height / 2) * k)
            }
            .frame(width: geo.size.width, height: geo.size.width * screen.height / screen.width, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(UI.ink.opacity(0.14), lineWidth: 1))
            .accessibilityHidden(true)
        }
        .aspectRatio(screen.width / screen.height, contentMode: .fit)
        .frame(maxWidth: 400)
    }
}
