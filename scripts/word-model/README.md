# How LyricBar hears when each word is sung

The words of a song are known; only their times are not. So nothing has to be recognized, which mostly fails for singing over a band. Two networks and one search do it, on the Mac's processor, while the song plays:

1. The voice is taken out of the music (Spleeter's vocals network, `WordNet.swift`).
2. A second network says, every 0.035 seconds, how likely each of 70 speech sounds is (LyricsAlignment-Multilingual, `WordNet.swift`).
3. The lyrics say which sounds have to come in which order (`WordSounds.swift`, rough letter rules for English, French, German, Spanish and others, and readings for Chinese, Japanese and Korean). The likeliest way to fit them all is where the words are (`WordEar.swift`).

Both networks are other people's work under the MIT licence; see [THIRD-PARTY.md](../../THIRD-PARTY.md). `export.py` packs them into `Resources/words.model`. No recording is in this repository or in the app, and the sound is thrown away as it is heard.

## How well it works

Songs with every word timed by hand: [JamendoLyrics](https://huggingface.co/datasets/jamendolyrics/jamendolyrics) (free licences; English, French, German, Spanish). The line times were made worse first, as lyrics on the web are: every line a little off, one in ten off by one to three seconds. The figures are from the app's own code on 16 of the songs, run by `.github/workflows/singing.yml`.

| Words that start within | 0.1 s | 0.2 s | 0.3 s | 0.5 s |
|---|---|---|---|---|
| Guessed from the line times (`WordPace.swift`) | 21% | 39% | 55% | 73% |
| Heard, with the guess where a line was not made out | 84% | 93% | 95% | 97% |
| Only the lines it trusts (49 words in 50) | 86% | 94% | 96% | 98% |
| Lyrics with no times at all, 14 of 16 songs it answered for | 85% | 94% | 96% | 97% |
| A third of the song cut away without a word, 2 of 4 songs it answered for | 73% | 91% | 94% | 97% |

With the original programs on all 79 songs the second row is 85%, 92%, 95% and 96% (a milder disturbance of the lines).

Other songs, which the figures above had never included (0.7.77; the workflow takes `set`, which fifth of the 79 to hear):

| Words within 0.3 seconds, heard once | Before 0.7.77 | 0.7.77 |
|---|---|---|
| The second fifth, 16 songs | 95.3% | 95.3% |
| The fourth fifth, 16 songs | 92.5% | 94.5% |

33 of 48 songs are at 95% or above, and the worst are at 74% (a voice behind heavy effects, and a song of little but "ah"). Two mistakes were found on the way. Lyrics were refused for songs whose voice fits its own words hardly better than others; now it also counts whether the lines are heard about when they should come. And a few lines that fitted by chance could move a whole song: a rap went from 89% to 45% that way when its line times were disturbed a little differently.

What made the difference since the first version (86% then): each song is heard twice, the second time a tenth slower; words are drawn lightly towards the time and the pace of their line; common words are looked up in a pronunciation list; and it is no longer how well the sounds fit that decides whether lyrics are believed, but how much better they fit than the same lines in another order. That tells right from wrong lyrics even where the voice is hard to hear (none of the 15 songs given another song's lyrics was fooled), so nearly every line can be used. A third of what is left comes from four songs with distorted, doubled or rapped voices.

Chinese, Japanese and Korean were tried on 24 recordings of [GTSinger](https://huggingface.co/datasets/AaronZ345/GTSinger) (a single voice, with music from other songs mixed in as loud as the voice; used for testing only): 96% of the characters within 0.3 seconds in Mandarin, 82% in Korean, 77% in Japanese. Real records in these languages have not been measured.

The two small networks take 5.0 MB in the app (`tight.py`; 13.6 MB before any packing, 8.1 MB up to 0.7.77, 6.2 MB in 0.7.78). What rounding a number leaves over is made up for by the numbers after it, so much coarser numbers do. Which numbers matter is found by running the networks on songs, and since 0.7.79 also on Mandarin, Cantonese, Japanese and Korean voices (`asia.py`), without which those languages lost about half as much again. Words within 0.3 seconds, 6.2 MB and 5.0 MB: 94.6% and 94.2% on the first fifth of the 79 songs, 84.8% and 86.4% on 11 songs picked for being hard, 82.3% and 83.0% on 12 Mandarin recordings of GTSinger over loud music that has singing of its own. With the app's own code on the Mac: 95.2%, 95.3% and 95.7% on three fifths of the songs before, 94.8%, 95.6% and 95.7% now.

What it cannot do: the first time a song plays, a line is heard only as it is sung, so its words are placed for the next time (a chorus gains at once). Rap, choirs and voices behind heavy effects do worse, and songs that play faster or slower than normal are not listened to.

## Where the lyrics belong

`WordEar.shift` tries every shift on what was heard so far, and then whether the lines lie on a slope: a cover is seldom sung at the speed of the original. On the 16 songs above, with the app's own code:

| | Found | Wrongly |
|---|---|---|
| 37 seconds late, after 30 s of singing | 12 of 16 (9 s late in this one) | 0 |
| after 42 s | 13 of 16 | 0 |
| after 60 s | 14 of 16 | 0 |
| Lyrics 6% too fast or too slow and 8 s off, after 60 s | 26 of 32 | 0 |
| A scene of 15 s in the middle, after 50 s | 12 of 16 | 0 |
| The right lyrics among those of five other songs, after 55 s | 11 of 13 | 0 |
| Only those of five other songs | none taken | 0 of 13 |

How well the lines fit at a place is the sum, over their sounds, of how likely each was heard there, less how likely it is heard somewhere in any second of this song: a sound that comes all the time says little. In the first 45 seconds a place within two seconds of where the lyrics stand needs little to speak for it, any other needs much more, or two looks two seconds apart that agree (`Shift.isSoon`). Tried from two places in each of 48 songs, with lines as far off as above:

| Right after so many seconds from the first word on | 12 s | 18 s | 22 s | 28 s | 41 s | Wrongly |
|---|---|---|---|---|---|---|
| Lyrics a second off, the rules before | 37 of 96 | 66 | 72 | 77 | – | 3 |
| Lyrics a second off, 0.7.79 | 42 | 75 | 83 | 88 | 91 | 1 |

| | 16 s | 20 s | 24 s | 28 s | 41 s | Wrongly |
|---|---|---|---|---|---|---|
| Lyrics three seconds off, 0.7.79 | 46 of 96 | 64 | 68 | 74 | 84 | 2 |

These are finished records in English, French, German and Spanish. Covers and live versions in other languages have not been measured.

## The larger network

The app fetches it at 78 MB (`speech-2.model`). `small.py` makes it out of what `big.py` packs (190 MB): numbers that matter little are rounded more, and what the rounding leaves over is made up for by the numbers after it. Both hear nearly the same, in words within 0.3 seconds (original programs):

| | 365 MB, the original | 190 MB | 78 MB |
| --- | --- | --- | --- |
| 6 songs | 97.7% | 97.5% | 97.3% |
| Mandarin, 4 recordings of GTSinger | 97.2% | 97.3% | 97.2% |
| Japanese, 4 recordings | 79.6% | 79.6% | 78.6% |
| Korean, 4 recordings | 83.7% | 84.0% | 83.2% |

At 58 MB the songs fell to 96.9% and Japanese to 76.2%. The figures below were measured with the 190 MB file, except for the first two rows.

`big.py` packs Omnilingual ASR (300M, CTC, Apache License 2.0) for `SpeechNet.swift`. It hears letters and characters, the small one speech sounds, and they make different mistakes: it says where each word probably starts, and the small one's fit is drawn there. All figures are words within 0.3 seconds.

| | Small one | Both |
| --- | --- | --- |
| The 16 songs above, the app's own code (8.1 MB and 78 MB) | 94.8% | 95.2% |
| The same, lyrics with no times | 95.9% | 96.0% |
| 28 songs, original programs | 94.3% | 95.9% |
| 32 songs of the second and third fifth, the app's own code (5.0 MB and 78 MB, 0.7.79) | 95.7% | 97.2% |
| Mandarin, 4 recordings of GTSinger | 94.8% | 97.2% |
| Japanese, 4 recordings | 74.5% | 79.6% |
| Korean, 4 recordings | 82.0% | 83.7% |

What is left are mostly cries ("oh", "ah", about a quarter of it), rapped or distorted voices, and a few places where the timing by hand is itself open to question. Hearing a song at a second speed did not help the larger network, nor did three or more speeds the small one.
