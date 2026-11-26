#!/usr/bin/env python3
"""Stage 2: locate PNG offset/size fields inside splash entries."""
import struct

RES = "/Applications/Adobe Photoshop 2026/Adobe Photoshop 2026.app/Contents/Resources"
IDX = f"{RES}/IconResources.idx"

DATS = ["PSIconsLowRes.dat", "PSIconsHighRes.dat", "PSIconsXLowRes.dat", "PSIconsXHighRes.dat"]
dat = {}
for i, name in enumerate(DATS):
    try:
        dat[i] = open(f"{RES}/{name}", "rb").read()
        print(f"dat[{i}] {name}: {len(dat[i])} bytes")
    except FileNotFoundError:
        print(f"dat[{i}] {name}: MISSING")

data = open(IDX, "rb").read()
PNG = b"\x89PNG\r\n\x1a\n"

def hexdump(buf, base=0):
    for i in range(0, len(buf), 16):
        row = buf[i : i + 16]
        hexs = " ".join(f"{b:02x}" for b in row)
        text = "".join(chr(b) if 32 <= b < 127 else "." for b in row)
        print(f"  {base + i:06x}  {hexs:<47}  {text}")

def png_probe(value):
    """Return dat index if value is a valid PNG offset in that dat."""
    hits = []
    for di, buf in dat.items():
        if 0 <= value < len(buf) - 8 and buf[value : value + 8] == PNG:
            hits.append(di)
    return hits

print("\n=== file tail ===")
hexdump(data[-128:], len(data) - 128)

print("\n=== entry slot dump + field scan ===")
slots = {
    "SplashBackground": 0x22462,
    "StaticImageSplash": 0x27932,
    "BetaSplash": 0x5C222,
    "Splash@0x5e4b0": 0x5E4B0,
    "Splash@0x91810": 0x91810,
    "Splash@0xa9da0": 0xA9DA0,
    "CanvasArrowDot": 0x222,
}
for label, off in slots.items():
    slot = data[off : off + 128]
    name = slot.split(b"\0")[0].decode(errors="replace")
    print(f"\n--- {label} @0x{off:x} name={name!r} ---")
    hexdump(slot, off)
    # scan every u32 in slot: png offset? or plausible size (png at offset+size ends with IEND?)
    for pos in range(0, 128, 4):
        v = struct.unpack_from("<I", slot, pos)[0]
        if v == 0:
            continue
        hits = png_probe(v)
        if hits:
            di = hits[0]
            blob = dat[di]
            end = blob.find(b"IEND", v)
            print(f"  +0x{pos:02x}: u32={v}  -> PNG offset in dat[{di}]! IEND ends at {end + 4 if end >= 0 else '?'}")
        elif 1000 < v < 10_000_000:
            # maybe size: check if dat[v?]... can't know; just report
            print(f"  +0x{pos:02x}: u32={v}")
