// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore
import SwiftUI

/// What the full-screen stage tells its owner while the person drags a part: which part, how far
/// as fractions of the screen so far, and whether the finger has lifted.
struct StageEditor {
    static let space = "lyricbar.stage"
    var drag: (StagePart, CGSize, Bool) -> Void
}

/// The dashed outline and name tag of a part while it is being arranged. Dragging it moves the part.
struct StageChrome: View {
    let part: StagePart
    let title: String
    let size: CGSize
    let edit: StageEditor

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        shape
            .fill(Color.white.opacity(0.07))
            .overlay(shape.strokeBorder(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5])))
            .overlay(alignment: .topLeading) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color.black)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white))
                    // Above the outline, so the name never hides what it names.
                    .offset(x: 6, y: -22)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(StageEditor.space))
                    .onChanged { value in
                        edit.drag(part, CGSize(width: value.translation.width / max(size.width, 1), height: value.translation.height / max(size.height, 1)), false)
                    }
                    .onEnded { value in
                        edit.drag(part, CGSize(width: value.translation.width / max(size.width, 1), height: value.translation.height / max(size.height, 1)), true)
                    }
            )
            .accessibilityLabel(title)
            .accessibilityHint(tr("Drag to move"))
    }
}
