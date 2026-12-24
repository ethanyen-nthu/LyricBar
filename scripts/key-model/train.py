# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
"""Trains the network in KeyModel.swift.

    python3 train.py songs.npz model.pt

`songs.npz` holds, for each song, the rows of features.notes() for about 30 seconds of it under any name, and an
array "labels" with each song's key in the order of the other names: 0 to 11 for C major to B major, 12 to 23 for
C minor to B minor. See README.md for the songs used."""
import sys

import numpy as np
import torch
from torch import nn

FRAMES, LOOKS = 4, 21


class Net(nn.Module):
    """The same numbers look at the notes from each of the twelve home notes."""

    def __init__(self, first=96, second=48, drop=0.4):
        super().__init__()
        self.a, self.b, self.c = nn.Linear(72, first), nn.Linear(first, second), nn.Linear(second, 2)
        self.direct, self.drop = nn.Linear(72, 2, bias=False), nn.Dropout(drop)
        self.register_buffer("order", torch.tensor([[o * 12 + (i + home - 9) % 12 for o in range(6) for i in range(12)] for home in range(12)]))

    def forward(self, looks, there):
        share = there / there.sum(1, keepdim=True)
        x = looks[:, :, self.order]
        whole = torch.einsum("bstd,bs->btd", x, share)
        whole = 3 * whole / (whole.norm(dim=2, keepdim=True) + 1e-6)
        hidden = torch.einsum("bstd,bs->btd", torch.relu(self.a(3 * x)), share)
        out = self.c(torch.relu(self.b(self.drop(hidden)))) + self.direct(whole)
        return out.permute(0, 2, 1).reshape(len(looks), 24)


def main(source, target, epochs=30, batch=128, rate=3e-3):
    torch.manual_seed(0)
    np.random.seed(0)
    data = np.load(source)
    names = [n for n in data.files if n != "labels"]
    keys = torch.tensor(data["labels"]).long()
    looks, there = torch.zeros(len(names), LOOKS, 72), torch.zeros(len(names), LOOKS)
    for i, name in enumerate(names):
        rows = data[name].astype(np.float32)
        n = min(len(rows) // FRAMES, LOOKS)
        looks[i, :n] = torch.from_numpy(rows[:n * FRAMES].reshape(n, FRAMES, 72).mean(1))
        there[i, :n] = 1
    net = Net()
    steps = (len(names) + batch - 1) // batch
    optimizer = torch.optim.AdamW(net.parameters(), rate, weight_decay=1e-3)
    schedule = torch.optim.lr_scheduler.OneCycleLR(optimizer, rate, total_steps=epochs * steps)
    loss = nn.CrossEntropyLoss(label_smoothing=0.05)
    for _ in range(epochs):
        for part in torch.randperm(len(names)).split(batch):
            # Stretches of every length, because the app has to answer after a few seconds.
            length = int(np.random.choice([2, 3, 4, 6, 10, 16, 21]))
            at = np.random.randint(0, LOOKS - length + 1)
            mask = there[part, at:at + length]
            ok = mask.sum(1) > 0
            value = loss(net(looks[part, at:at + length][ok], mask[ok]), keys[part][ok])
            optimizer.zero_grad()
            value.backward()
            optimizer.step()
            schedule.step()
    torch.save(net.state_dict(), target)


if __name__ == "__main__":
    main(*sys.argv[1:3])
