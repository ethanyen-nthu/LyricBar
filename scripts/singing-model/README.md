# How LyricBar lines lyrics up by the singing

`SingingFinder.swift` turns the sound into 48 bands and `SingingModel.swift` holds a small network (about 16,000 numbers) that says when somebody is singing. The pattern of singing and pauses is laid over the one the lyrics' own times make, and where they fit best is where the lyrics belong. No word has to be made out, so it works in any language. These scripts are how the numbers were made; they expect the two collections under `/tmp/vad`. No recording is in this repository or in the app.

**Trained on** the 93 songs of the [Jamendo Corpus for Singing Voice Detection](https://zenodo.org/records/2585988) (CC BY 4.0; Ramona, Richard and David, ICASSP 2008). Trained on 61 of them, it says rightly whether somebody is singing 88% of the time on the 16 songs of the collection's own test set.

**Tested on** the 79 songs of [JamendoLyrics](https://huggingface.co/datasets/jamendolyrics/jamendolyrics) (English, German, French, Spanish), none of them trained on, whose lines were timed by hand. The lyrics were made worse first, as copies on the web are: every line moved by about a quarter of a second at random, one in fourteen left out, and the whole copy shifted by up to 10 seconds, or not at all.

| Heard, from the start | Sure of an answer | Right (within 0.8 s) when sure |
|---|---|---|
| 60 s | 39% | 100% |
| 90 s | 48% | 100% |
| 120 s | 57% | 99% |
| 180 s | 74% | 99% |

"Sure" is 0.95 or more from a formula fitted on the same 79 songs, always scored on songs it was not fitted on. The answers were typically 0.12 s off. Lyrics that already fitted were moved more than 1.5 s by mistake in 0.6% of the tries. With a video, whose lyrics may be up to a minute late, it needs longer: sure for 35% after three minutes, and right every time in this test.

The songs are free-licensed European pop, rock, hip-hop and electronic music. Other kinds, and songs with a lot of wordless singing, may do worse.

## A part cut out, and single lines

`breaks.py` moves all lines after a random place in the middle of each song by 1.5 to 9 seconds, as happens with another edit, on top of the usual errors. A break is taken only when both halves are sure of their own answer and each fits clearly worse with the other's. It was found in 37% of the 316 cases, and in those the lines within 0.8 s went from 53% to 91%. Of 158 tries with nothing cut, one was split. The limits were chosen on the same songs, so expect somewhat less elsewhere.

`single-lines.py` moves single lines. Only 37% of all lines follow a pause of half a second or more; the start of those is heard within 0.08 s, the others cannot be placed by singing alone. With a rule strict enough to leave right lines alone (1 in 1,000 moved), about one in sixteen lines that are more than half a second off is corrected. That is little, and most wrong lines stay as they were.
