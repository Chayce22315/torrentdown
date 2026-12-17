"""Generates the app icon (opaque 1024x1024 PNG) without third-party libraries.

Usage: python scripts/make_icon.py App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png

The background is a diagonal three-stop gradient (blue, violet, pink: the app's
default "spectrum" theme) with two soft light blooms. A white download arrow sits
on top, anti-aliased with 4x4 supersampling along its edges.
"""
import math
import struct
import sys
import zlib

SIZE = 1024
STOPS = [(10, 132, 255), (122, 92, 255), (255, 62, 154)]  # #0A84FF, #7A5CFF, #FF3E9A
SAMPLES = 4


def inside_arrow(x, y):
    cx = SIZE / 2
    # Shaft
    if abs(x - cx) <= 70 and 210 <= y <= 560:
        return True
    # Head (triangle pointing down)
    if 500 <= y <= 760:
        half = (760 - y) * (250 / 260)
        if abs(x - cx) <= half:
            return True
    # Tray
    if 820 <= y <= 880 and 230 <= x <= SIZE - 230:
        return True
    if 700 <= y <= 880 and (230 <= x <= 290 or SIZE - 290 <= x <= SIZE - 230):
        return True
    return False


def lerp(a, b, t):
    return a + (b - a) * t


def gradient(x, y):
    t = (x + y) / (2 * SIZE)
    if t < 0.5:
        a, b, u = STOPS[0], STOPS[1], t / 0.5
    else:
        a, b, u = STOPS[1], STOPS[2], (t - 0.5) / 0.5
    return [lerp(a[i], b[i], u) for i in range(3)]


def bloom(x, y, cx, cy, radius, strength):
    d = math.hypot(x - cx, y - cy) / radius
    if d >= 1:
        return 0.0
    return strength * (1 - d * d) ** 2


def background(x, y):
    r, g, b = gradient(x, y)
    # Soft highlights: top-left and around the arrow.
    light = bloom(x, y, 220, 160, 620, 0.32) + bloom(x, y, SIZE / 2, 560, 430, 0.16)
    # Gentle vignette toward the bottom-right corner.
    shade = bloom(x, y, SIZE, SIZE, 700, 0.22)
    return [min(255.0, c + (255 - c) * light) * (1 - shade) for c in (r, g, b)]


def coverage(x, y):
    """Fraction of the pixel (x, y) covered by the arrow."""
    corners = (inside_arrow(x, y), inside_arrow(x + 1, y), inside_arrow(x, y + 1), inside_arrow(x + 1, y + 1))
    if all(corners):
        return 1.0
    step = 1 / SAMPLES
    hits = 0
    for sy in range(SAMPLES):
        for sx in range(SAMPLES):
            if inside_arrow(x + (sx + 0.5) * step, y + (sy + 0.5) * step):
                hits += 1
    return hits / (SAMPLES * SAMPLES)


def pixel(x, y):
    bg = background(x + 0.5, y + 0.5)
    if 228 <= x <= SIZE - 228 and 208 <= y <= 882:
        a = coverage(x, y)
        if a > 0:
            return tuple(int(round(lerp(c, 255, a))) for c in bg)
    return tuple(int(round(c)) for c in bg)


def main(path):
    raw = bytearray()
    for y in range(SIZE):
        raw.append(0)
        for x in range(SIZE):
            raw.extend(pixel(x, y))

    def chunk(kind, data):
        c = struct.pack(">I", len(data)) + kind + data
        return c + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


if __name__ == "__main__":
    main(sys.argv[1])
