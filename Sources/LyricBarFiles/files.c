// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

#include "LyricBarFiles.h"

// Files that go into the program itself, in a part of their own, read by Embedded.swift: the networks that hear when each word is
// sung (scripts/word-model), the pronunciations, the interface's text in other languages,
// and the notices of others' work. Whoever builds the app gets them that way: the
// signed releases are built elsewhere, and what only a script here copied next to the program was missing from them.
//
// The program is two programs in one file, for Apple chips and for Intel. Only the first half holds them, or everybody would fetch
// them twice; the other half reads them there.
#if defined(__arm64__)
#define HOLDS_FILES 1
__asm__(
    ".pushsection __LYRICBAR,__words,regular,no_dead_strip\n.p2align 4\n.incbin \"Resources/words.model\"\n.popsection\n"
    ".pushsection __LYRICBAR,__sounds,regular,no_dead_strip\n.p2align 4\n.incbin \"Resources/words.sounds\"\n.popsection\n"
    ".pushsection __LYRICBAR,__strings,regular,no_dead_strip\n.p2align 4\n.incbin \"Resources/strings.tsv\"\n.popsection\n"
    ".pushsection __LYRICBAR,__notices,regular,no_dead_strip\n.p2align 4\n.incbin \"THIRD-PARTY.md\"\n.popsection\n");
#else
#define HOLDS_FILES 0
#endif

int lyricbar_has_files(void) { return HOLDS_FILES; }
