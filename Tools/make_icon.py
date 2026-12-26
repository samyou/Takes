"""Draws the app icon into the asset catalog. Run: python3 Tools/make_icon.py"""
import json
import struct
import zlib
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "Takes/Assets.xcassets"


def cover(distance):
    return max(0.0, min(1.0, 0.5 - distance))


def png(n):
    pad, radius, c = n * 0.098, n * 0.185, n / 2
    half = c - pad - radius
    rows = []
    for y in range(n):
        row = bytearray(b"\0")
        for x in range(n):
            dx, dy = abs(x + .5 - c), abs(y + .5 - c)
            r = (dx * dx + dy * dy) ** 0.5
            qx, qy = max(dx - half, 0), max(dy - half, 0)
            alpha = cover((qx * qx + qy * qy) ** 0.5 - radius)
            px = (28, 30, 34)
            for amount, color in ((cover(abs(r - n * 0.265) - n * 0.016), (255, 255, 255)),
                                  (cover(r - n * 0.195), (240, 58, 47))):
                px = tuple(p + (q - p) * amount for p, q in zip(px, color))
            row += bytes((int(px[0]), int(px[1]), int(px[2]), int(alpha * 255)))
        rows.append(bytes(row))

    def part(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", n, n, 8, 6, 0, 0, 0))
            + part(b"IDAT", zlib.compress(b"".join(rows), 9)) + part(b"IEND", b""))


icons = OUT / "AppIcon.appiconset"
icons.mkdir(parents=True, exist_ok=True)
info = {"author": "xcode", "version": 1}
(OUT / "Contents.json").write_text(json.dumps({"info": info}, indent=2))
for n in (16, 32, 64, 128, 256, 512, 1024):
    (icons / ("%d.png" % n)).write_bytes(png(n))
images = [{"idiom": "mac", "size": "%dx%d" % (s, s), "scale": "%dx" % k, "filename": "%d.png" % (s * k)}
          for s in (16, 32, 128, 256, 512) for k in (1, 2)]
(icons / "Contents.json").write_text(json.dumps({"images": images, "info": info}, indent=2))
