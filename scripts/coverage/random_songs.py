# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
"""A random list of songs in the form of charts.tsv, for checking the lyrics on songs nobody picked.

python3 scripts/coverage/random_songs.py SEED > random.tsv
Asks Apple's public song search for everyday words and draws a few songs from each answer, whatever they are.
Left out: karaoke and backing tracks, songs already in charts.tsv, and lengths no single song has.
"""
import json, os, random, re, sys, time, urllib.parse, urllib.request

WORDS = {
    "tw": ["雨", "夜", "回憶", "朋友", "自己", "時間", "海", "再見", "天空", "夢"],
    "hk": ["情", "星", "明天", "秘密"],
    "us": ["river", "money", "home", "tonight", "baby", "road", "fire", "summer", "ghost", "dance"],
    "gb": ["rain", "city", "young", "goodbye"],
    "jp": ["花", "空", "夏", "恋", "未来", "声"],
    "kr": ["사랑", "밤", "바람", "기억", "너"],
    "es": ["corazon", "noche"],
    "fr": ["amour", "soleil"],
}
NOT_A_SONG = re.compile(r"karaoke|instrumental|tribute|made famous|backing|伴奏|オルゴール|カラオケ|ringtone|lullaby|8.?bit|music box|sound effect|cover", re.I)

seed = int(sys.argv[1]) if len(sys.argv) > 1 else 1
draw = random.Random(seed)
here = os.path.dirname(os.path.abspath(__file__))
seen = {tuple(line.rstrip("\n").split("\t")[1:3]) for line in open(os.path.join(here, "charts.tsv"), encoding="utf-8")}
artists = set()
for country, words in WORDS.items():
    for word in words:
        url = "https://itunes.apple.com/search?" + urllib.parse.urlencode({"term": word, "entity": "song", "limit": 200, "country": country})
        found = []
        for attempt in range(3):
            try:
                found = json.load(urllib.request.urlopen(url, timeout=30))["results"]
                break
            except Exception as problem:
                print(country, word, problem, file=sys.stderr)
                time.sleep(20)
        draw.shuffle(found)
        taken = 0
        for song in found:
            title, artist, album = (re.sub(r"\s+", " ", song.get(k, "")) for k in ("trackName", "artistName", "collectionName"))
            seconds = round(song.get("trackTimeMillis", 0) / 1000)
            if not title or not 90 <= seconds <= 480 or NOT_A_SONG.search(" ".join((title, artist, album))) or (title, artist) in seen or artist in artists:
                continue
            seen.add((title, artist))
            artists.add(artist)
            print(country, title, artist, album, seconds, sep="\t")
            taken += 1
            if taken == 4:
                break
        time.sleep(3.2)
