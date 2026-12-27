#!/usr/bin/env python3
"""Make the three .inc files of cube.asm.

  python -B make_tables.py        write points.inc, points_16.inc and tables.inc

points.inc   the points of the cube and of the ring, in the form that the program wants, and the lines of the cube
points_16.inc  the same points as 16 bit numbers, for the math unit
tables.inc   sine, logarithm and power tables, the colors, and the numbers for the camera

A coordinate of a point is an odd number from -255 to 255. 256 is the size 1.0. So the same number in the format 16.16
is the coordinate x 256: words_16_16() gives it. The program makes it with a read at an address that is 2 smaller.

Each odd number from -255 to 255 has exactly one form 64 d3 + 16 d2 + 4 d1 + d0, where each d is -3, -1, 1 or 3. The program
goes through the points digit by digit. For one digit it needs the three digits of x, y and z together: 64 cases.
"""
import math
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))

ONE = 256                               # the coordinate 1.0
DISTANCE = 608                          # from the eye to the middle of the object: 2.375
SIZE = 64                               # a coordinate at the distance 1.0 covers so many pixels
MIDDLE = 48, 32                         # column and row
LEFT = 16                               # the picture in RAM has only the columns 16 to 79. The others are always black
STEPS = 9, 14, 5                        # the turn for each picture: 4096 = a full turn
RADIUS = 255                            # all points are inside a ball of this size

# Formats of the program
SCALE = 1 << 18                         # a sum of the point loop: the coordinate x 2^18
OCTAVE = 1024                           # steps of the logarithm for a factor of 2
LOWEST = 2                              # the power table starts at pixel 2

RING, TUBE = 32, 16                     # points along the ring, and around the tube
RING_RADIUS, TUBE_RADIUS = 188, 66

# RRRGGGBB, from near to far, for the depths 5 to 13 (x 256). A nearer color must be a larger number: where two
# things meet, the program keeps the larger one.
ICE = 0xFF, 0xDF, 0x9F, 0x5F, 0x1F, 0x17, 0x0F, 0x0A, 0x05
FIRE = 0xFF, 0xFD, 0xFC, 0xF4, 0xEC, 0xE4, 0xC4, 0xA0, 0x60
FIRST_COLOR = 5
BIG = 0xFC                              # a point with this color or a nearer one has 2 x 2 pixels


def odd(value):
    """The odd number next to it."""
    return 2 * math.floor(value / 2) + 1


def ring_point(i, j):
    around = 2 * math.pi * (j + i % 2 / 2) / TUBE       # each second circle has its points between the others
    along = 2 * math.pi * i / RING
    radius = RING_RADIUS + TUBE_RADIUS * math.cos(around)
    return odd(radius * math.cos(along)), odd(radius * math.sin(along)), odd(TUBE_RADIUS * math.sin(around))


CUBE = [(x, y, z) for z in (-147, 147) for y in (-147, 147) for x in (-147, 147)]
LINES = [(a, a | bit) for bit in (1, 2, 4) for a in range(8) if not a & bit]
DOTS = [ring_point(i, j) for i in range(RING) for j in range(TUBE)]
OBJECTS = CUBE, DOTS


def words_16_16(points):
    """The same points for the math unit."""
    return [c * 65536 // ONE for point in points for c in point]


def digits(c):
    """d3 to d0, each as 0 to 3 for -3, -1, 1 and 3."""
    assert c & 1 and -255 <= c <= 255
    return [((c + 255) // 2) >> shift & 3 for shift in (6, 4, 2, 0)]


SINE = [round(65535 * math.sin(math.pi / 2 * n / 1024)) for n in range(1025)]
# The number n of the logarithm tables stands for the coordinates from n / 2 to (n + 1) / 2.
NEAR, FAR = 2 * (DISTANCE - RADIUS - 1), 2 * (DISTANCE + RADIUS + 1)
LOG = [round(OCTAVE * math.log2(n + 0.5)) for n in range(FAR * 5 // 4)]
# pixel = SIZE x (across / depth), and across is a power of 2 from the first table. So this table has all the rest.
LOG_DEPTH = [LOG[n] - round(OCTAVE * math.log2(SIZE / LOWEST)) & 0xFFFF for n in range(NEAR, FAR)]


def pixel(n):
    return LOWEST * 2 ** (n / OCTAVE)


FIRST_X = int(OCTAVE * math.log2(18 / LOWEST))
POWER_X = [4 * (math.floor(pixel(n)) - LEFT) for n in range(FIRST_X, int(OCTAVE * math.log2(78.5 / LOWEST)))]
POWER_Y = [math.floor(pixel(n)) for n in range(int(OCTAVE * math.log2(62.5 / LOWEST)))]


def camera(middle):
    """What each sum gets for the distance. The 4 digits of a point count 64 + 16 + 4 + 1 = 85 times."""
    return round(DISTANCE * middle / SIZE * SCALE / 85)


def lines(kind, values, width):
    text = ["%d" % v if kind != ".db" else "0x%02x" % v for v in values]
    return "".join("  %s %s\n" % (kind, ", ".join(text[n:n + width])) for n in range(0, len(text), width))


HEAD = ";; Made by make_tables.py. Do not change it by hand.\n"


def files():
    points = [p for points in OBJECTS for p in points]
    text = HEAD
    text += "POINTS equ %d\nCUBE_END equ %d\nRING_END equ %d\n" % (len(points), 4 * len(CUBE), 4 * len(points))
    for number in range(4):
        text += "\n;; Digit %d of each point: 4 x (x + 4 y + 16 z)\ndigit_%d:\n" % (3 - number, 3 - number)
        words = [4 * sum(digits(c)[number] << 2 * n for n, c in enumerate(p)) for p in points]
        text += lines(".dc32", words, 16)
    text += "\n;; The 12 lines of the cube: 4 x the number of both ends\nlines:\n"
    text += lines(".dc32", [4 * n for line in LINES for n in line], 8) + "lines_end:\n"
    tables = HEAD
    tables += "CAMERA_X equ %d\nCAMERA_Y equ %d\nCAMERA_Z equ %d\n" % (camera(MIDDLE[0]), camera(MIDDLE[1]), camera(SIZE))
    tables += "STEP_A equ 0x%08x\nSTEP_B equ 0x%08x\nSTEP_C equ 0x%08x\n" % tuple(n << 20 for n in STEPS)
    tables += "NEAR equ %d\nFIRST_X equ %d\nFIRST_COLOR equ %d\nBIG equ 0x%02x\n" % (NEAR, FIRST_X, FIRST_COLOR, BIG)
    tables += "\n;; 65535 x sine, 0 to 90 degrees\nsine_table:\n" + lines(".dw", SINE, 16)
    tables += "\n;; 1024 x log2 of n + 1/2\nlog_table:\n" + lines(".dw", LOG, 16)
    tables += "\n;; The same for the depth, from NEAR on, with the size of the picture in it\nlog_depth:\n" + lines(".dw", LOG_DEPTH, 16)
    tables += "\n;; From the logarithm to the row\npower_y:\n" + lines(".db", POWER_Y, 32)
    tables += "\n;; From the logarithm to 4 x (column - 16), from FIRST_X on\npower_x:\n" + lines(".db", POWER_X, 32)
    tables += "\nice:\n" + lines(".db", ICE, 16) + "fire:\n" + lines(".db", FIRE, 16)
    words = HEAD + "\n;; x, y, z of each point, 256 = 1.0, for the math unit. A read of 32 bits begins 2 bytes before a number\n  .dw 0\nwords_16:\n"
    words += lines(".dw", [c & 0xFFFF for p in points for c in p], 12)
    return {"points.inc": text, "points_16.inc": words, "tables.inc": tables}


def main():
    if len(sys.argv) > 1:
        sys.exit(__doc__)
    for name, text in files().items():
        with open(os.path.join(HERE, name), "w", newline="\n") as fp:
            fp.write(text)
        print("wrote", name)


if __name__ == "__main__":
    main()
