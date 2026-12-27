#!/usr/bin/env python3
"""Make the texture and the tables of mandelbrot_rotozoomer.asm. It takes about 10 seconds.

  python -B make_tables.py             write texture.inc and tables.inc
  python -B make_tables.py picture.ppm also write the texture as a picture for the PC

The place C is a point of the Mandelbrot set. Around it, the set looks the same again after a zoom of
|RHO| = 1.3283 and a turn of 119.55 degrees. We call this one step. So the texture has only one step
of the zoom, and all angles:

  row     0 to ROWS - 1: ROWS rows are one step. A larger row is nearer to C
  column  0 to COLUMNS - 1: COLUMNS columns are one turn

The next step has the same picture, but turned. So row r + ROWS, column c is the same as
row r, column c + SHIFT. SHIFT / COLUMNS is 119.55 degrees, but as a whole odd number. The small rest is
in the texture as a twist: see Level.angle.

One number for a place: (SHIFT x row + ROWS x column) mod (ROWS x COLUMNS). Places with the same
picture have the same number, and all others have different numbers, because SHIFT is odd. So one
addition moves both the row and the column, and one AND does all that is necessary at each edge.

check.py uses the class Level, but it calculates the pixels from the rows and columns.
"""
import cmath
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
WIDTH, HEIGHT = 96, 64
BLOCK = 4                               # the loop of the program has 4 pixels
START = 1e-5                            # distance from C of row 0. Smaller = more exact
ORIGIN = 0.26                           # direction of column 0 in turns. Row 0, column 0 must be black:
                                        # it is the byte at 0x4000, and the program has no byte there
SAMPLES = 4                             # 4 x 4 points for one byte of the texture
BLUR = 1.6                              # they are from a place 1.6 columns wide
CUTS = 30, 15, 7.5, 3.75                # from this radius in pixels on, the next level


def misiurewicz():
    """C, where z after 4 steps is a point that stays, and RHO, the zoom and turn of one step."""
    c = -0.10109636384562 + 0.95628651080914j
    for _ in range(20):                 # Newton: z4 = z5
        z = d = 0
        points = []
        for _ in range(5):
            z, d = z * z + c, 2 * z * d + 1
            points.append((z, d))
        (z4, d4), (z5, d5) = points[3:]
        if abs(z5 - z4) < 1e-15:
            break
        c -= (z5 - z4) / (d5 - d4)
    return c, 2 * z4


C, RHO = misiurewicz()
ZOOM = math.log(abs(RHO))               # of one step, natural logarithm
TURN = cmath.phase(RHO) / (2 * math.pi)     # of one step, in turns

# The movement for each picture
DECADE = 6                              # zoom 10^0.006, the number that the program shows
ZOOM_STEP = round(DECADE / 1000 * math.log(10) / ZOOM * 0x10000)    # 0x10000 = one step
SPIN = 0.0025                           # turn that you see: 1/400 of a turn
SPINS = [round(0x100000000 * (TURN * ZOOM_STEP / 0x10000 + spin)) for spin in (SPIN, -SPIN)]


# Linear light, red green blue: far from the set to near
RAMP = ((0, 0, 0), (0, 0, 0.04), (0.05, 0, 0.4), (0.45, 0, 0.35), (0.95, 0.12, 0.02), (1, 0.5, 0), (1, 0.9, 0.2), (1, 1, 1))
NEAR = 7.5                              # white: nearer than 2^-7.5 of the distance to C


def distance(offset):
    """About how far C + offset is from the set, as a part of the distance to C."""
    c, z, d = C + offset, 0, 0
    for _ in range(300):
        d = 2 * z * d + 1
        z = z * z + c
        if z.real * z.real + z.imag * z.imag > 1e12:
            return 2 * abs(z) * math.log(abs(z)) / abs(d) / abs(offset)
    return 0


def light(near):
    """The color of a distance: 3 numbers from 0 to 1."""
    k = (len(RAMP) - 1) * min(1, max(0, -math.log2(near + 1e-9) / NEAR))
    n = min(int(k), len(RAMP) - 2)
    return [a + (b - a) * (k - n) for a, b in zip(RAMP[n], RAMP[n + 1])]


def byte(color):
    """Linear light to RRRGGGBB."""
    r, g, b = (int(top * value ** (1 / 2.2) + 0.5) for top, value in zip((7, 7, 3), color))
    return r << 5 | g << 2 | b


class Level:
    """One texture. Each next level has half of the rows and half of the columns, for the pixels nearer
    to the middle: there, one pixel is a larger part of a turn."""

    def __init__(self, number):
        self.columns, self.rows = 512 >> number, 32 >> number
        self.size = self.columns * self.rows
        self.shift = int(TURN * self.columns) | 1
        self.twist = (self.shift - TURN * self.columns) / self.rows     # columns for each row

    def color(self, row, column):
        total = [0, 0, 0]
        places = [((n + 0.5) / SAMPLES - 0.5) * BLUR for n in range(SAMPLES)]
        high = 2 * math.pi / self.columns / (ZOOM / self.rows)          # a row is thinner than a column
        for a in places:
            for b in places:
                v = row + a * high
                u = column + b + self.twist * v
                offset = START * cmath.exp(complex(-ZOOM * v / self.rows, 2 * math.pi * (u / self.columns + ORIGIN)))
                total = [x + y for x, y in zip(total, light(distance(offset)))]
        return byte([x / SAMPLES ** 2 for x in total])

    def texture(self):
        """rows x columns of RRRGGGBB."""
        return [[self.color(row, column) for column in range(self.columns)] for row in range(self.rows)]

    def number(self, row, column):
        return (self.shift * row + self.rows * column) % self.size

    def place(self, x, y):
        """(row, column) of a pixel of the LCD. The middle is between 4 pixels."""
        x, y = x - (WIDTH - 1) / 2, y - (HEIGHT - 1) / 2
        v = -math.log(math.hypot(x, y) / 64) / ZOOM * self.rows
        u = math.atan2(y, x) / (2 * math.pi) * self.columns - self.twist * v
        return math.floor(v + 0.5), math.floor(u + 0.5)


LEVELS = [Level(n) for n in range(5)]


def level_of(x, y):
    """The number of the level for a pixel: the same for a block of 4 pixels."""
    x -= x % BLOCK
    radius = math.exp(sum(math.log(math.hypot(x + n - (WIDTH - 1) / 2, y - (HEIGHT - 1) / 2)) for n in range(BLOCK)) / BLOCK)
    return sum(radius < cut for cut in CUTS)


def runs():
    """[(end, level)] for the upper half of the LCD, one line after the other: all pixels from the end of
    the run before to this end have this level."""
    out = []
    for block in range(0, WIDTH * HEIGHT // 2, BLOCK):
        level = level_of(block % WIDTH, block // WIDTH)
        if out and out[-1][1] == level:
            out.pop()
        out.append((block + BLOCK, level))
    return out


def pixel_map():
    """The number of the place for each pixel of the upper half. The pixel on the other side of the middle has
    the same row and a column that is COLUMNS / 2 larger, so its number is ROWS x COLUMNS / 2 larger."""
    out = []
    for n in range(WIDTH * HEIGHT // 2):
        x, y = n % WIDTH, n // WIDTH
        level = LEVELS[level_of(x, y)]
        out.append(level.number(*level.place(x, y)))
    return out


def lines(values, form, count):
    return "".join("  .%s " % ("db" if form == "0x%02x" else "dc32") + ", ".join(form % v for v in values[n:n + count]) + "\n"
                   for n in range(0, len(values), count))


def words(data):
    """Bytes as 32 bit numbers."""
    return lines([int.from_bytes(data[n:n + 4], "little") for n in range(0, len(data), 4)], "0x%08x", 8)


def by_number(level):
    out = bytearray(level.size)
    for row, colors in enumerate(level.texture()):
        for column, color in enumerate(colors):
            out[level.number(row, column)] = color
    return bytes(out)


def files():
    """name -> text"""
    first = ";; Made by make_tables.py. Do not change it by hand.\n"
    large, *small = map(by_number, LEVELS)
    assert large[0] == 0
    table = [level.size - 1 | level.size - 1 << 16 for level in LEVELS]
    return {
        "texture.inc": first + ";; Level 0 of the texture: 32 rows of 512 columns, one byte each (RRRGGGBB). The first byte has\n"
                       ";; the number 1. Number 0 is black, and the monitor writes 0 there.\n" +
                       lines(large[1:4], "0x%02x", 3) + words(large[4:]),
        "tables.inc": first + "ZOOM_STEP  equ 0x%08x ; for each picture. 0x10000 = one step: zoom %.4f, turn %.2f degrees\n" % (
                          ZOOM_STEP, abs(RHO), 360 * TURN) +
                      "SPIN_LEFT  equ 0x%08x\nSPIN_RIGHT equ 0x%08x\n" % tuple(SPINS) +
                      "".join("texture_%d:              ; %d rows of %d columns\n" % (n + 1, level.rows, level.columns) + words(data)
                              for n, (level, data) in enumerate(zip(LEVELS[1:], small))) +
                      "map:                     ; the number of the place for each pixel, 16 bits, upper half\n" +
                      words(b"".join(n.to_bytes(2, "little") for n in pixel_map())) + "map_end:\n" +
                      "  .dc32 0\nruns:                    ; bits 15:0 end of the run in the map, bits 23:16 level x 4\n" +
                      lines([2 * end | level << 18 for end, level in runs()], "0x%08x", 8) + "runs_end:\n" +
                      "masks:                   ; rows x columns - 1, two times\n" + lines(table, "0x%08x", 8) +
                      "halves:                  ; rows x columns / 2, two times\n" +
                      lines([(n + 0x10001) // 2 for n in table], "0x%08x", 8) +
                      "shifts:                  ; columns of one step\n" + lines([level.shift for level in LEVELS], "0x%08x", 8),
    }


def main():
    for name, text in files().items():
        with open(os.path.join(HERE, name), "w", newline="\n") as fp:
            fp.write(text)
    if sys.argv[1:]:
        rows = LEVELS[0].texture()
        with open(sys.argv[1], "wb") as fp:
            fp.write(b"P6 %d %d 255\n" % (len(rows[0]), len(rows)))
            fp.write(bytes(v for row in rows for c in row for v in ((c >> 5) * 255 // 7, (c >> 2 & 7) * 255 // 7, (c & 3) * 85)))


if __name__ == "__main__":
    main()
