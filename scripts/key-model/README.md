# How LyricBar finds a song's key

`KeyFinder.swift` turns the sound into notes and `KeyModel.swift` holds a small network (about 12,000 numbers) that says which key they are in. `features.py` and `train.py` are how those numbers were made. No recording is in this repository or in the app.

**Trained on** 5,475 songs from the Free Music Archive with keys written down by experts: [FMAK](https://zenodo.org/records/10719860) (CC BY 4.0), with the 30-second clips of [FMA](https://github.com/mdeff/fma).

**Tested on** songs from other collections, none of them trained on: 660 from GTZAN (pop, rock, disco, reggae, country, metal, hip-hop) with [Lerch's key labels](https://github.com/alexanderlerch/gtzan_key) and 80 electronic tracks from GiantSteps. "Right" means the right notes, so that A minor for C major counts, because both need the same move.

| After | Right | Right key among the first four |
|---|---|---|
| 3 s | 57% | 89% |
| 5 s | 61% | 91% |
| 8 s | 68% | 93% |
| 15 s | 73% | 94% |
| 30 s | 76% | 94% |

After 30 seconds it is right for 88% of reggae and country, 86% of pop, 78% of rock and disco, 70% of metal, 68% of electronic music and 47% of hip-hop, which often has few notes to go by. On the same songs the listening in 0.7.55 was right for 67%, and Essentia's KeyExtractor for 65 to 71% depending on its profile. The model size was also chosen on these songs, though the three sizes tried were within a point of each other. On another 120 electronic tracks it was right for 62%.
