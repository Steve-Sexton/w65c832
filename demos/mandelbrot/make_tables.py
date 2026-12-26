#!/usr/bin/env python3
"""Make tables.inc for mandelbrot.asm: tables of squares, the colors and the pictures.

  python -B make_tables.py       write tables.inc

A square of a long number comes from the squares of its digits. For the digits a and b:
2ab = (a + b)^2 - a^2 - b^2. So the program needs only tables of squares and additions.
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
MASK = 0xFFFFFFFF


def near(n):
    """n / 1024, to the nearest whole number."""
    return (n + 512) >> 10


# ---- 32 bits: x = a * 2^20 + b * 2^10 + c. a has 11 bits, b and c have 10 bits ----

def squares():
    return [n * n for n in range(2047 + 1023 + 1)]


def high_digit():
    """The part of a^2 in x * x / 2^30, less the a^2 that the program adds. The 1 is the carry
    of the last ADC."""
    return [(1023 * a * a - near(a * a) - 1) & MASK for a in range(2048)]


def middle_digit():
    """What the program subtracts for b."""
    return [b * b - near(b * b) for b in range(1024)]


# ---- 16 bits: x = a * 2^7 + b. a has 8 bits, b has 7 bits ----

def squares_16():
    return [n * n & 0xFFFF for n in range(255 + 127 + 1)]


def low_digit_16():
    """What the program subtracts for b. The 64 is one half before the division by 128. With this, the
    result is x * x / 2^14, to the nearest number."""
    return [b * b - (b * b >> 7) - 64 & 0xFFFF for b in range(128)]


# ---- Colors ----

KEYS = [(0, 8, 64), (0, 52, 168), (24, 132, 232), (150, 214, 255), (255, 255, 240), (255, 204, 64),
        (248, 128, 0), (150, 44, 0), (0, 8, 64)]
ORDERS = [(0, 1, 2), (1, 2, 0), (2, 0, 1), (1, 0, 2)]   # which of red, green and blue goes where


def colors():
    """4 x 33 colors, RGB 5 6 5. The last one of each 33 is black."""
    out = []
    for order in ORDERS:
        for n in range(32):
            low, high, part = KEYS[n // 4], KEYS[n // 4 + 1], n % 4
            r, g, b = [(low[i] * (4 - part) + high[i] * part) // 4 for i in order]
            out.append(r >> 3 << 11 | g >> 2 << 5 | b >> 3)
        out.append(0)
    return out


def color_words():
    """Two words for each color: the high byte and the low byte, each with the start bit of the SPI
    port in bit 17. A store of the word to 0x8001 sends the byte."""
    return [part | 0x00020000 for c in colors() for part in (c >> 8, c & 255)]


# ---- The pictures ----

WHOLE = -0.5, 0.0
FIRST = -0.21752674703, 1.11445426587
SECOND = 0.41291602473, 0.61480676014
# Place, bits of the zoom, text for the left half, seconds that the picture stays
GOOD, ERRORS, BLOCKS = 0, 1, 2
PICTURES = [(WHOLE, 0, GOOD, 2), (FIRST, 3, GOOD, 2), (FIRST, 6, GOOD, 2), (FIRST, 9, ERRORS, 3),
            (FIRST, 12, BLOCKS, 6), (FIRST, 14, BLOCKS, 12),
            (WHOLE, 0, GOOD, 2), (SECOND, 3, GOOD, 2), (SECOND, 6, GOOD, 2), (SECOND, 9, ERRORS, 3),
            (SECOND, 12, BLOCKS, 6), (SECOND, 13, BLOCKS, 12)]
WAIT_LOOP = 220                         # clocks of the loop that waits


def pictures():
    """For each picture: the number c of its first pixel (2 words, 2.30), the step from pixel to
    pixel, the time to wait, the bits of the zoom and the text."""
    out = []
    for (re, im), bits, text, seconds in PICTURES:
        step = 1 << 26 - bits
        out += [round(re * 2**30) - 24 * step & MASK, round(im * 2**30) - 32 * step & MASK, step,
                seconds * 27000000 // WAIT_LOOP, bits, text, 0, 0]
    return out


def words(name, kind, values, address=None):
    digits = 8 if kind == ".dc32" else 4
    lines = [".org 0x%04x" % address] if address else []
    lines.append(name + ":")
    lines += ["  %s %s" % (kind, ", ".join("0x%0*x" % (digits, v) for v in values[n:n + 8]))
              for n in range(0, len(values), 8)]
    return "\n".join(lines) + "\n\n"


def tables():
    return (";; Made by make_tables.py. Do not change it here.\n\n"
            ";; n x n for n from 1. The place of n = 0 is empty: the PC tool writes 0 there. (With a byte at\n"
            ";; 0x4000, it would start the program there.)\n" + words("squares_1", ".dc32", squares()[1:], 0x4004)
            + words("middle_digit", ".dc32", middle_digit(), 0x7000)
            + words("high_digit", ".dc32", high_digit(), 0xD000)
            + words("squares_16", ".dc16", squares_16(), 0xF000)
            + words("low_digit_16", ".dc16", low_digit_16())
            + words("colors", ".dc32", color_words()) + words("pictures", ".dc32", pictures()))


if __name__ == "__main__":
    with open(os.path.join(HERE, "tables.inc"), "w", newline="\n") as fp:
        fp.write(tables())
