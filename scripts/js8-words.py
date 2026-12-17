#!/usr/bin/env python3
# Makes Vendor/js8core/jsc-words.lzma from JS8Core's src/protocol/jsc_map.cpp.inc: one byte per word with its length,
# in the order of the words' numbers, then all the words one after the other. Checks the digest JS8Core gives for it.
#
#   python3 scripts/js8-words.py path/to/JS8Core/src/protocol/jsc_map.cpp.inc words.raw
#   compression_tool -encode -a lzma -i words.raw -o Vendor/js8core/jsc-words.lzma
import re, sys
src, out = sys.argv[1], sys.argv[2]
text = open(src, encoding='latin-1').read()
body = text[re.search(r'JSC_TEXT\[\d+\] = \{', text).start():]
data = body[body.index('{') + 1: body.index('};')]
words_bytes = bytes(int(x) for x in re.findall(r'\d+', data))
offs_part = text[re.search(r'JSC_OFFSETS\[\d+\] = \{', text).start():]
offs_part = offs_part[offs_part.index('{') + 1: offs_part.index('};')]
offsets = [int(m.group(1)) for m in re.finditer(r'^\s*(\d+),', offs_part, re.M)]
assert len(offsets) == 262145, len(offsets)
assert offsets[-1] == len(words_bytes), (offsets[-1], len(words_bytes))
h = 2166136261
lengths = bytearray()
for i in range(262144):
    w = words_bytes[offsets[i]:offsets[i + 1]]
    n = len(w)
    assert n < 256
    lengths.append(n)
    for s in (0, 8, 16, 24):
        h = ((h ^ ((n >> s) & 0xFF)) * 16777619) & 0xFFFFFFFF
    for b in w:
        h = ((h ^ b) * 16777619) & 0xFFFFFFFF
print('digest %08x (expected 2c2236ac), longest %d, bytes %d' % (h, max(lengths), len(words_bytes)))
assert h == 0x2c2236ac
open(out, 'wb').write(bytes(lengths) + words_bytes)
