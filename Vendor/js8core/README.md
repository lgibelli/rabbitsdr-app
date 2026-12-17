# JS8Call's dictionary

`jsc-words.lzma` is the word list that JS8 uses to send text as numbers of words: 262,144 words and pieces of words, in
the order of their numbers. It comes from JS8Core (https://github.com/JS8Call-improved/JS8Core, commit 5f4c1f3 of
16 December 2026, `src/protocol/jsc_map.cpp.inc`), under the MIT licence in `LICENSE`. JS8Core's notes say that Jordan
Sherer, KN4CRD, who made JS8Call and the dictionary, gave it that licence for JS8Core.

The file is LZMA-compressed. Inside, first one byte per word with its length, then all the words one after the other.
It was made with `scripts/js8-words.py`, which also checks JS8Core's digest of the dictionary, `0x2c2236ac`.
