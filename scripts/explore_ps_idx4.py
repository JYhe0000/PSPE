#!/usr/bin/env python3
"""Stage 4: full format-aware parse of IconResources.idx, dump splash records, extract blobs."""
import struct, os
from pathlib import Path

RES = "/Applications/Adobe Photoshop 2026/Adobe Photoshop 2026.app/Contents/Resources"
IDX = f"{RES}/IconResources.idx"
OUT = Path(__file__).resolve().parents[2] / "output" / "extracted-splashes"
os.makedirs(OUT, exist_ok=True)

HEADER = "Photoshop Icon Resource Index 1.0\n"
SLOT = 128
REC = 368

data = open(IDX, "rb").read()
hdr = data[: len(HEADER)].decode()
assert hdr == HEADER, hdr
pos = len(HEADER)
dat_names = []
for i in range(4):
    slot = data[pos : pos + SLOT]
    dat_names.append(slot.split(b"\x00")[0].decode())
    assert slot[-1:] == b"\n", f"slot{i} does not end with newline"
    pos += SLOT
print("dat slots:", dat_names)

body = data[pos:]
n, rem = divmod(len(body), REC)
print(f"records: {n}, remainder: {rem} (idx size {len(data)})")

dat = [open(f"{RES}/{d}", "rb").read() for d in dat_names]

FIELDS = {
    48: "w_low", 52: "w_high", 64: "h_low", 68: "h_high",
    112: "off_low", 136: "off_low_old", 144: "off_high", 168: "off_high_old",
    240: "size_low", 264: "size_low_old", 272: "size_high", 296: "size_high_old",
}

def parse_rec(i):
    b = body[i * REC : (i + 1) * REC]
    name = b[:48].split(b"\x00")[0].decode(errors="replace")
    return name, b

def blob_check(di, off, size):
    if di >= 4 or off == 0 or size == 0 or off + size > len(dat[di]):
        return "invalid"
    blob = dat[di][off : off + size]
    tag = "PNG" if blob[:8] == b"\x89PNG\r\n\x1a\n" else ("JPEG" if blob[:3] == b"\xff\xd8\xff" else "?")
    dims = ""
    if tag == "PNG":
        w, h = struct.unpack_from(">II", blob, 16)
        dims = f" {w}x{h}"
        iend = blob.rfind(b"IEND")
        if iend < 0 or iend + 8 != size:
            dims += " (IEND mismatch!)"
    return f"{tag}{dims} [{len(blob)} bytes]"

targets = ["SplashBackground", "StaticImageSplash", "BetaSplash"]
extracted = 0
for i in range(n):
    name, b = parse_rec(i)
    if name not in targets:
        continue
    print(f"\n=== record {i}: {name!r} @0x{pos + i * REC:x} ===")
    vals = {}
    for off, fname in FIELDS.items():
        v = struct.unpack_from("<I", b, off)[0]
        vals[fname] = v
    # unknown non-zero u32 fields (aligned, outside known ones)
    unk = []
    for off in range(48, REC - 3, 4):
        if off in FIELDS:
            continue
        v = struct.unpack_from("<I", b, off)[0]
        if v:
            unk.append((off, v))
    print("  fields:", {fname: vals[fname] for fname in FIELDS.values()})
    print("  unknown non-zero u32:", [(f"+{o}", v) for o, v in unk])
    for rtype, (off_f, size_f) in enumerate([("off_low", "size_low"), ("off_high", "size_high")]):
        off, size = vals[off_f], vals[size_f]
        di = rtype  # 0=LowRes, 1=HighRes
        chk = blob_check(di, off, size)
        print(f"  {off_f}={off} {size_f}={size} -> dat[{di}]: {chk}")
        if chk.startswith("PNG") and extracted < 6:
            with open(f"{OUT}/{name}_{rtype}.png", "wb") as f:
                f.write(dat[di][off : off + size])
            extracted += 1
    # also check _old fields
    for off_f, size_f, di in [("off_low_old", "size_low_old", 0), ("off_high_old", "size_high_old", 1)]:
        off, size = vals[off_f], vals[size_f]
        if off or size:
            print(f"  {off_f}={off} {size_f}={size} -> dat[{di}]: {blob_check(di, off, size)}")

# global JPEG-blob probe in dats
print("\n=== JPEG blobs per dat ===")
for di, buf in enumerate(dat):
    cnt = 0
    p = buf.find(b"\xff\xd8\xff")
    while p >= 0:
        cnt += 1
        p = buf.find(b"\xff\xd8\xff", p + 1)
    print(f"dat[{di}] {dat_names[0] if False else ''}JPEG starts: {cnt}")
