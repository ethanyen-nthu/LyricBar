// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import LyricBarCore

/// The interface text for the language in use. English is the key: with English,
/// or when no translation exists yet, the same text comes back.
/// Formatted text goes through `String(format: tr("... %@"), value)`.
func tr(_ english: String) -> String {
    Translator.shared.tr(english)
}
