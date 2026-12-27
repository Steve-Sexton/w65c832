#!/usr/bin/env python3
"""Make the two .inc files of cube.asm.

  python -B make_tables.py        write points.inc and tables.inc

points.inc   the points of the cube and of the ring, 4 bytes for each point. The CPU version and the math unit use
             the same bytes. A 0 is behind the last point of each object. Also the tables for
             the sine and the depth
tables.inc   the tables for logarithm, pixels and colors, and the numbers for the camera

A coordinate of a point is an odd number from -255 to 255. 256 is the size 1.0. Each of these numbers has exactly one
form 64 d3 + 16 d2 + 4 d1 + d0, where each digit d is -3, -1, 1 or 3. A digit needs 2 bits: 0 to 3.
A byte of a point has the same digit of x, y and z: 4 x (x + 4 y + 16 z). The first byte has d3, the last one d0.

- The CPU version uses each byte as an index: one digit of x, y and z together has 64 cases, with 4 bytes for each case.
- The math unit joins the 4 digits of a coordinate with one multiplication (turn.math).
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

# Formats of the CPU version
PLACE = 32                              # a sum for the column or the row: the coordinate x 2^5, so two fit in 32 bits
DEPTH = 1 << 18                         # a sum for the depth: the coordinate x 2^18
OCTAVE = 600                            # steps of the logarithm for a factor of 2
LOWEST = 2                              # the table "pixels" starts at pixel 2
FRAME = 0x1000                          # the picture in RAM: 64 rows of 64 bytes
PIXELS = 0xC000                         # address of the table "pixels"

RING, TUBE = 64, 16                     # points along the ring, and around the tube
RING_RADIUS, TUBE_RADIUS = 188, 66
CORNER, EDGE = 147, 40                  # the cube: the place of the corners, and the points on an edge between them
CIRCLE, CIRCLE_RADIUS = 88, 95          # the points of the circle on each side of the cube

# RRRGGGBB, from near to far, for the depths 5 to 13 (x 4). A nearer color must be a larger number: where two
# things meet, the program keeps the larger one.
ICE = 0xFF, 0xDF, 0x9F, 0x5F, 0x1F, 0x17, 0x0F, 0x0A, 0x05
FIRE = 0xFF, 0xFD, 0xFC, 0xF4, 0xEC, 0xE4, 0xC4, 0xA0, 0x60
FIRST_COLOR = 5


def odd(value):
    """The odd number next to it."""
    return 2 * math.floor(value / 2) + 1


def ring_points():
    for i in range(RING):
        for j in range(TUBE):
            around = 2 * math.pi * (j + i % 2 / 2) / TUBE       # each second circle has its points between the others
            along = 2 * math.pi * i / RING
            radius = RING_RADIUS + TUBE_RADIUS * math.cos(around)
            yield odd(radius * math.cos(along)), odd(radius * math.sin(along)), odd(TUBE_RADIUS * math.sin(around))


def cube_points():
    """8 corners, 12 edges, and a circle on each of the 6 sides."""
    ends = -CORNER, CORNER
    yield from ((x, y, z) for z in ends for y in ends for x in ends)
    for n in range(EDGE):
        at = odd(CORNER * (2 * (n + 1) / (EDGE + 1) - 1))
        for p in ends:
            for q in ends:
                yield from ((at, p, q), (p, at, q), (p, q, at))
    for n in range(CIRCLE):
        angle = 2 * math.pi * n / CIRCLE
        u, v = odd(CIRCLE_RADIUS * math.cos(angle)), odd(CIRCLE_RADIUS * math.sin(angle))
        for side in ends:
            yield from ((u, v, side), (v, side, u), (side, u, v))


OBJECTS = list(cube_points()), list(ring_points())


def digits(c):
    """d3 to d0, each as 0 to 3 for -3, -1, 1 and 3."""
    assert c & 1 and -255 <= c <= 255
    return [((c + 255) // 2) >> shift & 3 for shift in (6, 4, 2, 0)]


def packed(point):
    """The 4 bytes of a point. They are never all 0: that point is outside of the ball."""
    return [4 * (x + 4 * y + 16 * z) for x, y, z in zip(*map(digits, point))]


SINE = [round(65535 * math.sin(math.pi / 2 * n / 1024)) for n in range(1025)]
# The number n of the logarithm tables stands for the coordinates from n / 2 to (n + 1) / 2.
NEAR, FAR = 2 * (DISTANCE - RADIUS - 1), 2 * (DISTANCE + RADIUS + 1)
LOG = [round(OCTAVE * math.log2(n + 0.5)) for n in range(FAR + 8)]
# pixel = SIZE x (across / depth), and across is a power of 2 from the first table. So this table has all the rest.
LOG_DEPTH = [LOG[n] - round(OCTAVE * math.log2(SIZE / LOWEST)) for n in range(NEAR, FAR)]
# From the logarithm to the pixel. Both places go from 2 to 62.
PIXEL = [math.floor(LOWEST * 2 ** (n / OCTAVE)) for n in range(int(OCTAVE * math.log2(62.9 / LOWEST)))]
CAMERA_PLACE = DISTANCE // 2 * PLACE    # the middle is pixel 32 of 64 in both directions: half of the depth
CAMERA_DEPTH = DISTANCE * DEPTH


def colors():
    """The CPU version looks with 4 x depth, the unit with 64 x depth: bits 27:24 of its result are 4 x depth too."""
    table = []
    for shades in (ICE, FIRE):
        table += [0] * FIRST_COLOR + list(shades) + [0] * (256 - FIRST_COLOR - len(shades))
    return table[:256 + FIRST_COLOR + len(FIRE)]


def lines(kind, values, width):
    text = ["%d" % v if kind != ".db" else "0x%02x" % v for v in values]
    return "".join("  %s %s\n" % (kind, ", ".join(text[n:n + width])) for n in range(0, len(text), width))


HEAD = ";; Made by make_tables.py. Do not change it by hand.\n"


def files():
    text = HEAD
    for name, points in zip(("cube", "ring"), OBJECTS):
        text += "\n;; %d points, 4 bytes for each. Then 0\npoints_%s:\n" % (len(points), name)
        text += lines(".db", [b for point in points for b in packed(point)], 32) + "  .dc32 0\n"
    text += "\n;; The tables for the sine and the depth are here because the memory from 0xc000 is full"
    text += "\n;; 65535 x sine, 0 to 90 degrees\nsine_table:\n" + lines(".dw", SINE, 16)
    text += "\n;; 4 x (%d x log2 of the depth, from NEAR on, with the size of the picture in it) - address of the table pixels\n" % OCTAVE
    text += "log_depth:\n" + lines(".dw", [4 * n - PIXELS & 0xFFFF for n in LOG_DEPTH], 16)
    tables = HEAD
    tables += "CAMERA_PLACE equ 0x%08x\nCAMERA_DEPTH equ 0x%08x\n" % (CAMERA_PLACE * 0x10001, CAMERA_DEPTH)
    tables += "STEP_A equ 0x%08x\nSTEP_B equ 0x%08x\nSTEP_C equ 0x%08x\n" % tuple(n << 20 for n in STEPS)
    tables += "NEAR equ %d\n" % NEAR
    tables += "\n;; From the logarithm to the place in the picture: FRAME + column, 64 x row. It must be at 0x%04x\npixels:\n" % PIXELS
    tables += lines(".dw", [word for n in PIXEL for word in (FRAME + n, 64 * n)], 16)
    tables += "\n;; 4 x (%d x log2 of n + 1/2)\nlog_table:\n" % OCTAVE + lines(".dw", [4 * n for n in LOG], 16)
    tables += "\n;; The colors for 4 x depth. First the cube, 256 bytes later the ring\ncolors:\n" + lines(".db", colors(), 16)
    return {"points.inc": text, "tables.inc": tables}


def main():
    if len(sys.argv) > 1:
        sys.exit(__doc__)
    for name, text in files().items():
        with open(os.path.join(HERE, name), "w", newline="\n") as fp:
            fp.write(text)
        print("wrote", name)


if __name__ == "__main__":
    main()
