# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
"""The notes sounding in a piece of music: the same arithmetic as KeyFinder.swift, for training."""
import numpy as np

RATE, WINDOW, HOP = 12000, 8192, 4096
FIRST_NOTE, NOTES = 33, 72
_hann = (0.5 - 0.5 * np.cos(2 * np.pi * np.arange(WINDOW) / (WINDOW - 1))).astype(np.float32)


def notes(x):
    """One row of 72 notes, at a length of one, for every stretch of `x` (one channel at 12 kHz) that is not silent."""
    rows, tuning = [], 0j
    low, high = int(50 * WINDOW / RATE), int(3500 * WINDOW / RATE)
    for start in range(0, len(x) - WINDOW + 1, HOP):
        part = x[start:start + WINDOW]
        if np.sqrt((part ** 2).mean()) < 1e-3:
            continue
        m = np.abs(np.fft.rfft(part * _hann))
        k = np.arange(low, high)
        k = k[(m[k] > m[k - 1]) & (m[k] >= m[k + 1]) & (m[k] > m[low:high].max() * 0.002)]
        a, b, c = np.log(m[k - 1] + 1e-12), np.log(m[k] + 1e-12), np.log(m[k + 1] + 1e-12)
        pitch = 69 + 12 * np.log2((k + np.clip(0.5 * (a - c) / (a - 2 * b + c - 1e-12), -.5, .5)) * RATE / WINDOW / 440)
        running = np.concatenate([[0], np.cumsum(m)])
        reach = np.maximum(6, (k * 0.1).astype(int))
        lo, hi = np.maximum(0, k - reach), np.minimum(len(m), k + reach + 1)
        around = (running[hi] - running[lo]) / (hi - lo)
        tuning += (m[k] * np.exp(2j * np.pi * pitch)).sum()
        pitch = pitch - np.angle(tuning) / (2 * np.pi)
        nearest = np.round(pitch)
        weight = np.sqrt(m[k]) * np.log(np.maximum(1, m[k] / around)) * np.cos(np.pi * (pitch - nearest)) ** 2
        row = np.zeros(NOTES)
        i = nearest.astype(int) - FIRST_NOTE
        ok = (i >= 0) & (i < NOTES)
        np.maximum.at(row, i[ok], weight[ok])
        rows.append(row / (np.linalg.norm(row) + 1e-9))
    return np.array(rows, np.float32)
