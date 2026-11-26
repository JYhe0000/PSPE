#!/usr/bin/env python3
"""Stage 1: probe IconResources.idx structure (header, dat slots, entry table layout)."""
import sys

IDX = "/Applications/Adobe Photoshop 2026/Adobe Photoshop 2026.app/Contents/Resources/IconResources.idx"

data = open(IDX, "rb").read()
print("idx size:", len(data))

nl = data.index(b"\n")
header = data[: nl + 1]
print("header:", header)

start = nl + 1  # first dat slot begins here (hypothesis)

def hexdump(buf, base=0):
    for i in range(0, len(buf), 16):
        row = buf[i : i + 16]
        hexs = " ".join(f"{b:02x}" for b in row)
        text = "".join(chr(b) if 32 <= b < 127 else "." for b in row)
        print(f"  {base + i:06x}  {hexs:<47}  {text}")

print("\n=== dat slots (stride 128 hypothesis) ===")
for i in range(6):
    off = start + i * 128
    slot = data[off : off + 128]
    name = slot.split(b"\0")[0]
    printable = bool(name) and all(32 <= b < 127 for b in name)
    print(f"slot{i} @0x{off:x}: name={name!r} printable={printable}")
    hexdump(slot[-16:], off + 112)
    if not printable:
        break

print("\n=== offsets of known resource names ===")
known = [b"SplashBackground", b"StaticImageSplash", b"BetaSplash", b"Splash"]
for name in known:
    offs = []
    idx = 0
    while True:
        i = data.find(name, idx)
        if i < 0:
            break
        offs.append(i)
        idx = i + 1
    print(f"{name!r}: count={len(offs)} first={[hex(o) for o in offs[:8]]}")

print("\n=== context around first SplashBackground ===")
i = data.find(b"SplashBackground")
if i >= 0:
    hexdump(data[i - 96 : i + 96], i - 96)

print("\n=== bytes right after 4th dat slot ===")
hexdump(data[start + 4 * 128 : start + 4 * 128 + 160], start + 4 * 128)
