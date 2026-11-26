#!/usr/bin/env python3
"""Stage 3: brute-force map every PNG-offset field in idx -> correlate with resource names."""
import struct

RES = "/Applications/Adobe Photoshop 2026/Adobe Photoshop 2026.app/Contents/Resources"
IDX = f"{RES}/IconResources.idx"
PNG = b"\x89PNG\r\n\x1a\n"

data = open(IDX, "rb").read()
dat = {}
for i, name in enumerate(["PSIconsLowRes.dat", "PSIconsHighRes.dat", "PSIconsXLowRes.dat", "PSIconsXHighRes.dat"]):
    dat[i] = open(f"{RES}/{name}", "rb").read()

# collect PNG blob starts per dat (magic offsets), and build lookup: png_start -> (dat, iend_end)
hits_by_offset = {}  # dat -> set of png start offsets
for di, buf in dat.items():
    starts = []
    pos = buf.find(PNG)
    while pos >= 0:
        starts.append(pos)
        pos = buf.find(PNG, pos + 1)
    hits_by_offset[di] = set(starts)
    print(f"dat[{di}]: {len(starts)} PNG blobs")

def png_info(di, off):
    buf = dat[di]
    end = buf.find(b"IEND", off)
    if end < 0 or end - off > 50_000_000:
        return None
    w, h = struct.unpack_from(">II", buf, off + 16)
    return w, h, end + 4 - off  # width, height, size

# brute force: every u32 (unaligned) in idx that equals a png start
print("\n=== scanning idx for u32 == PNG starts ===")
found = []  # (idx_pos, dat_idx, png_off)
for pos in range(0, len(data) - 4):
    v = struct.unpack_from("<I", data, pos)[0]
    if v < 1000:
        continue
    for di, s in hits_by_offset.items():
        if v in s:
            found.append((pos, di, v))
print(f"total offset-field hits: {len(found)}")

# collect names (printable runs >= 4 terminated by NUL)
names = []  # (start, end, string)
i = 0x222
import re
for m in re.finditer(rb"[ -~]{4,}\x00", data[0x222:]):
    names.append((0x222 + m.start(), 0x222 + m.end() - 1, m.group()[:-1].decode()))
print(f"names found: {len(names)}")

import bisect
name_starts = [n[0] for n in names]

def nearest_name(pos):
    k = bisect.bisect_right(name_starts, pos) - 1
    if k >= 0:
        s, e, txt = names[k]
        return f"{txt} (+{pos - s})"
    return "?"

# distribution: distance from hit to nearest name start
from collections import Counter
dist_ctr = Counter()
for pos, di, v in found:
    k = bisect.bisect_right(name_starts, pos) - 1
    if k >= 0:
        dist_ctr[pos - names[k][0]] += 1
print("\n=== hit distance-from-name distribution (top 20) ===")
for d, c in dist_ctr.most_common(20):
    print(f"  +{d}: {c} hits")

print("\n=== sample hits ===")
for pos, di, v in found[:10]:
    info = png_info(di, v)
    print(f"  idx@0x{pos:x} -> dat[{di}]@{v} dims={info[0]}x{info[1]} size={info[2]}  near: {nearest_name(pos)}")
