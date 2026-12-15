"""Generates the app icon (opaque 1024x1024 PNG) without third-party libraries."""
import struct
import sys
import zlib

SIZE = 1024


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


def pixel(x, y):
    t = (x + y) / (2 * SIZE)
    top = (10, 132, 255)
    bottom = (88, 86, 214)
    r = int(top[0] + (bottom[0] - top[0]) * t)
    g = int(top[1] + (bottom[1] - top[1]) * t)
    b = int(top[2] + (bottom[2] - top[2]) * t)
    if inside_arrow(x, y):
        return (255, 255, 255)
    return (r, g, b)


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
