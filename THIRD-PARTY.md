# What LyricBar uses from others

LyricBar itself is GPL-3.0. These parts come from other projects, under their own licences.

## Taking the voice out of a song: Spleeter

`Resources/words.model` holds the vocals half of the 2-stem model of [Spleeter](https://github.com/deezer/spleeter), with its numbers rounded to three bits on average (`scripts/word-model/tight.py`). The code that runs it is LyricBar's own. Its makers describe the code and the models as released under the MIT licence ([Hennequin et al., *Spleeter: a fast and efficient music source separation tool with pre-trained models*, JOSS 2020](https://doi.org/10.21105/joss.02154)).

```
MIT License

Copyright (c) 2019-present, Deezer SA.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Hearing the sounds of speech: LyricsAlignment-Multilingual

`Resources/words.model` also holds the acoustic model of [LyricsAlignment-Multilingual](https://github.com/jhuang448/LyricsAlignment-Multilingual) (Jiawen Huang, Emmanouil Benetos, Sebastian Ewert, *Improving Lyrics Alignment through Joint Pitch Detection*, ICASSP 2022), rounded the same way.

```
MIT License

Copyright (c) 2022 Jiawen Huang

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Headphone corrections: AutoEq

The curves for 29 headphones are worked out from the measurements in [AutoEq](https://github.com/jaakkopasanen/AutoEq).

```
MIT License

Copyright (c) 2018-2022 Jaakko Pasanen

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Pronunciations: eSpeak NG and wordfreq

`Resources/words.sounds` lists how common English, French, German and Spanish words are pronounced. It was written by
`scripts/word-model/lexicon.py` with [eSpeak NG](https://github.com/espeak-ng/espeak-ng) (GNU General Public License, version 3
or later; the text is in `LICENSE`) for the words that [wordfreq](https://github.com/rspeer/wordfreq) by Robyn Speer counts as
common (code under the Apache License 2.0, data under
[Creative Commons Attribution-ShareAlike 4.0](https://creativecommons.org/licenses/by-sa/4.0/)). Neither program is part of LyricBar.

## Hearing words more exactly: Omnilingual ASR

On Macs with an Apple chip LyricBar fetches `speech-2.model` from its own releases when somebody turns that on in Settings. It is the 300M CTC model of
[Omnilingual ASR](https://github.com/facebookresearch/omnilingual-asr), Copyright 2025 (c) Meta Platforms, Inc. and affiliates, under the
[Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0) (the notice is next to the file), as converted by
[sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx). Changed: its numbers are rounded to about two bits each (`scripts/word-model/small.py`). The code
that runs it is LyricBar's own.
