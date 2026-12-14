// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// The parts of the lock-screen block a person can move inside it.
public enum LockBlockPart: String, Codable, CaseIterable, Sendable {
    case cover, song, lines, footer
}

/// Where each part of the lock-screen block is, as a move from where the block's own layout puts it.
/// Distances are fractions of the block's width and height, so a block made wider or taller keeps
/// its arrangement. Nothing moved is the layout the block has always had.
public struct LockBlockLayout: Codable, Equatable, Sendable {
    public var cover = StageOffset.still
    public var song = StageOffset.still
    public var lines = StageOffset.still
    public var footer = StageOffset.still

    public init() {}

    private enum CodingKeys: String, CodingKey { case cover, song, lines, footer }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cover = (try c.decodeIfPresent(StageOffset.self, forKey: .cover) ?? .still).clamped()
        song = (try c.decodeIfPresent(StageOffset.self, forKey: .song) ?? .still).clamped()
        lines = (try c.decodeIfPresent(StageOffset.self, forKey: .lines) ?? .still).clamped()
        footer = (try c.decodeIfPresent(StageOffset.self, forKey: .footer) ?? .still).clamped()
    }

    public subscript(part: LockBlockPart) -> StageOffset {
        get {
            switch part {
            case .cover: return cover
            case .song: return song
            case .lines: return lines
            case .footer: return footer
            }
        }
        set {
            let value = newValue.clamped()
            switch part {
            case .cover: cover = value
            case .song: song = value
            case .lines: lines = value
            case .footer: footer = value
            }
        }
    }

    public var isDefault: Bool { LockBlockPart.allCases.allSatisfy { self[$0].isStill } }

    /// This layout with one part moved by a fraction of the block from where it was when the drag began.
    public func moved(_ part: LockBlockPart, dx: Double, dy: Double) -> LockBlockLayout {
        var out = self
        var offset = self[part]
        offset.dx += dx
        offset.dy += dy
        out[part] = offset
        return out
    }

    /// A damaged or hand-edited setting made harmless.
    public func clamped() -> LockBlockLayout {
        var out = self
        for part in LockBlockPart.allCases { out[part] = self[part] }
        return out
    }
}
