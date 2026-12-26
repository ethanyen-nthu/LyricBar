// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu
// Writes whole numbers in as few bits as their odds allow (rANS, eight states in turn, odds out of 4096), for small.py.
#include <stdint.h>
#include <string.h>
// `q`: whole numbers. Those without odds of their own are written out after the mark 127. One block of rows; returns the 16-bit words used.
long block(const int16_t *q, long rows, long columns, const uint8_t *kind, const uint16_t *odds, uint8_t *out, long room) {
    static uint32_t from[256][256];
    int seen[256] = {0};
    for (long r = 0; r < rows; r++) if (!seen[kind[r]]) {
        seen[kind[r]] = 1;
        for (uint32_t s = 0, a = 0; s < 256; s++) { from[kind[r]][s] = a; a += odds[kind[r] * 256 + s]; }
    }
    uint16_t *end = (uint16_t *)(out + room), *p = end; uint32_t x[8];
    for (int i = 0; i < 8; i++) x[i] = 1u << 16;
    for (long r = rows - 1; r >= 0; r--) for (long c = columns - 1; c >= 0; c--) {
        const uint16_t *o = odds + kind[r] * 256; int v = q[r * columns + c], far = v > 126 || v < -126 || !o[v + 127], s = (far ? 127 : v) + 127; uint32_t f = o[s], *y = &x[c & 7];
        if (!f || (uint8_t *)(p - 24) < out) return -1;
        if (far) *--p = (uint16_t)(int16_t)v;
        if ((uint64_t)*y >= (uint64_t)f << 20) { *--p = (uint16_t)*y; *y >>= 16; }
        *y = ((*y / f) << 12) + *y % f + from[kind[r]][s];
    }
    long words = end - p; memmove(out + 32, p, words * 2); memcpy(out, x, 32); return words;
}
