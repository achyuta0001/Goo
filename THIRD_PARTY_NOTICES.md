# Third-party notices

## Freefall

Parts of Goo are adapted from Freefall, https://github.com/walidboulanouar/freefall.
The code was rewritten in Swift for Goo; the ideas, phrasings and numbers
named below are Freefall's.

- `Sources/GooCore/InstantCommand.swift`: the instant command grammar, from
  `src/freefall/instant.py`: the phrasings, the browser-only shortcuts, the
  fifteen-second window for "again" and the 0.85 page.
- `Sources/GooCore/KeyChord.swift`: the key table and key aliases, from
  `src/freefall/act/keys.py`.
- `Sources/GooCore/FrameGate.swift`: the change test, from
  `src/freefall/capture/gate.py`: a small gray thumbnail compared by mean
  absolute difference, with a threshold of 1.5.

Freefall's licence:

```
MIT License

Copyright (c) 2026 Freefall contributors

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
