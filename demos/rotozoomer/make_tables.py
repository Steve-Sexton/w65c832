#!/usr/bin/env python3
"""Make the texture and the tables of rotozoomer.asm.

  python -B make_tables.py             write texture.inc and tables.inc
  python -B make_tables.py picture.ppm also write the texture as a picture for the PC

check.py uses the functions below for its model of the program.
"""
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
WIDTH, HEIGHT = 256, 64
JUMP = bytes([0x4C, 0x00, 0xC0])        # jmp 0xc000, at 0x4000

# 5 x 7 dots
LETTERS = {
    "W": ("#...#", "#...#", "#...#", "#.#.#", "#.#.#", "##.##", "#...#"),
    "6": (".###.", "#....", "#....", "####.", "#...#", "#...#", ".###."),
    "5": ("#####", "#....", "####.", "....#", "....#", "#...#", ".###."),
    "C": (".###.", "#...#", "#....", "#....", "#....", "#...#", ".###."),
    "8": (".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."),
    "3": ("####.", "....#", "....#", ".###.", "....#", "....#", "####."),
    "2": (".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"),
}
# RRRGGGBB, from the top of the letters to their bottom: white, yellow, orange, red
FIRE = (0xFF, 0xFE, 0xFC, 0xF8, 0xF4, 0xEC, 0xE4)
RAINBOW = (0xE0, 0xF0, 0xFC, 0x1C, 0x1F, 0x13, 0x03, 0xE3)


def texture():
    """64 lines of 256 pixels, RRRGGGBB."""
    picture = [[0x01 if (x // 8 + y // 8) & 1 else 0x06 for x in range(WIDTH)] for y in range(HEIGHT)]
    for x in range(WIDTH):
        for y in (0, 1, 2, 3, 60, 61, 62, 63):          # a band that goes on over the edge
            picture[y][x] = RAINBOW[(x + (y + 4) % 64) // 8 % 8]
    for shift, shadow in ((3, True), (0, False)):
        for n, letter in enumerate("W65C832"):
            for row, dots in enumerate(LETTERS[letter]):
                for column, dot in enumerate(dots):
                    for y in range(6 * (dot == "#")):
                        for x in range(6):
                            picture[10 + 6 * row + y + shift][4 + 36 * n + 6 * column + x + shift] = (
                                0x00 if shadow else FIRE[row])
    data = bytes(c for line in picture for c in line)
    return JUMP + data[len(JUMP):]


def sines():
    """1024 values for one turn and 256 more for the cosine. 16384 = 1."""
    return [round(16384 * math.sin(2 * math.pi * n / 1024)) for n in range(1024 + 256)]


def zooms():
    """512 values: texture pixels for each LCD pixel x 256, from 0.5 to 2.5 and back. Equal
    steps change the size by the same factor."""
    middle, swing = math.sqrt(0.5 * 2.5), math.sqrt(2.5 / 0.5)
    return [round(256 * middle * swing ** -math.cos(2 * math.pi * n / 512)) for n in range(512)]


def words(values):
    return "".join("  .dc32 " + ", ".join("0x%08x" % (v & 0xFFFFFFFF) for v in values[n:n + 8]) + "\n"
                   for n in range(0, len(values), 8))


def files():
    """name -> text"""
    first = ";; Made by make_tables.py. Do not change it by hand.\n"
    data = texture()
    pixels = [int.from_bytes(data[n:n + 4], "little") for n in range(0, len(data), 4)]
    return {
        "texture.inc": first + ";; 64 lines of 256 pixels, one byte each (RRRGGGBB), 4 pixels in a number.\n" + words(pixels),
        "tables.inc": first + "sines:\n" + words(sines()) + "zooms:\n" + words(zooms()),
    }


def main():
    for name, text in files().items():
        with open(os.path.join(HERE, name), "w", newline="\n") as fp:
            fp.write(text)
    if sys.argv[1:]:
        with open(sys.argv[1], "wb") as fp:
            fp.write(b"P6 %d %d 255\n" % (WIDTH, HEIGHT))
            fp.write(bytes(v for c in texture() for v in ((c >> 5) * 255 // 7, (c >> 2 & 7) * 255 // 7, (c & 3) * 85)))


if __name__ == "__main__":
    main()
