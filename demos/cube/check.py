#!/usr/bin/env python3
"""Test cube.asm in the simulation. No board.

  python -B check.py             everything
  python -B check.py <text>      only jobs with this text in their line

  tables     the .inc files are the output of make_tables.py, and they are large enough
  places     the numbers of the CPU version against floating point: a full turn, both objects, and random angles.
             No simulation
  start      an old picture is in the LCD: it must go away, and no wrong color may come
  pictures   the first pictures of both objects, one after the other. Also the clocks for the math and for a picture
  angles     special and random angles
  buttons    S1 and S2 on the pins: the texts of the text LCD, and the other object
  moments    IRQ and NMI at special instructions: in the math, with 8 bit A, in the loop that sends pixels
  unit       jobs with this word use the math unit. All the others set MATH = 0: the CPU does the math
             also: the texts with the unit, and with a program that looks for it at an address without a register
  screens    each screen while the program runs at full speed: no screen may have pixels of two
             pictures. It also counts how many screens each picture stays
  speed      many pictures without a stop, then a comparison. Clocks, serial port and text LCD
  defect     a planted defect in a copy of the program must be found

The real PC tool (tools/monitor.py) loads the program into the complete monitor design in Verilator. Each comparison
takes the picture for the HDMI encoder, all 6144 pixels, and the list of places in RAM, against the class Model below.
Model.exact() is the definition: angles, matrix, perspective, in floating point. Model.places() has the whole numbers of the
CPU version. The numbers of the unit can be in the next pixel. So the test reads them, compares them with Model.exact()
(1 pixel, depth 2 / 1024), and makes the picture from them. Model.picture() draws a line from its formula, not step by step as the program does.
Exit code 0 only if all is right.

After a stop at the end of a picture, the screen goes on. At its next vertical blank the color LCD
shows the new picture, and port.frame() waits for a screen that starts after that.

The RAM of the simulation starts with 0, the RAM of a used board does not. So each job fills the 8 KB
with other bytes before the reset. The LCD has an old picture too.

Needs OSS CAD Suite, g++ (or SST_GXX) and naken_asm (or NAKEN_ASM), as tb/run_lcd_tb.py does. Works in
tangnano20k/tb/build/cube and deletes it after a pass.
"""
import copy
import itertools
import math
import os
import random
import re
import shutil
import sys
import time

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
TB = os.path.join(os.path.dirname(os.path.dirname(HERE)), "tangnano20k", "tb")
WORK = os.path.join(TB, "build", "cube")
sys.path[:0] = [TB, HERE]
import make_tables  # noqa: E402
import run_lcd_tb  # noqa: E402  (also sets the paths of the modules below)
import assemble  # noqa: E402
import monitor  # noqa: E402
import run_cpu_tests  # noqa: E402
import run_monitor_tb  # noqa: E402
from lcd_models import wide  # noqa: E402
from sim_link import FastLink, verilate  # noqa: E402
from slots import Pool  # noqa: E402

NAME = "cube.asm"
MASK = 0xFFFFFFFF
ANGLES, PICTURES = 0x10, 0x1C           # variables of the program, 6 x 32 bits from ANGLES on
ANGLE_C = 0x18                          # the program writes it just before PICTURES
SHOWN, RING = 0x34, 0x2C                # it writes RING first in each picture
PLACES = 0x0200
MATH = 0x20
CLOCK = 27000000
SCREEN = 1440 * 741 * 5 // 12           # clocks for one screen: 1440 x 741 dots at 64.8 MHz
LIMIT = 0.9 * SCREEN, 920000             # the most clocks of work for a picture of the cube and of the ring
STAY = ((1, 1), (2, 3)), ((1, 1), (1, 2))  # CPU and unit: a picture of the cube and of the ring stays so many screens
RATE = (60.7, 30), (60.7, 42.6)         # pictures each second
BYTE = 19                               # clocks for one byte on the SPI port
OLD_RAM = random.Random(65832).randbytes(0x2000)  # the same bytes in each run
# The memory of the LCD keeps the picture of the program before. In the simulation it starts with 0.
OLD_PICTURE, OLD = run_lcd_tb.OLD_PICTURE, run_lcd_tb.OLD_COLORS
BLACK = [run_lcd_tb.BLACK] * 6144
FIRST = 0, len(make_tables.CUBE)        # the number of the first point of each object
TEXTS = [["CUBE: 8 points", "60.7 pictures/second"], ["RING: 512 points", "about 30 pictures/s"], ["RING: 512 points", "about 43 pictures/s"]]
MATH_TEXTS = "Math: CPU alone", "NO MATH UNIT: CPU", "Math: MATH UNIT"
BUTTON_TEXT = "S1 math    S2 object"


def sine(angle):
    """65535 x sine, from the table with 4096 steps for a turn."""
    angle &= MASK
    half, part = divmod(angle, 1 << 31)
    if part >= 1 << 30:
        part = (1 << 31) - part
    value = make_tables.SINE[part >> 20]
    return -value if half else value


def cosine(angle):
    return sine(angle + (1 << 30))


class Model:
    """What the program must do."""

    def __init__(self, a=0, b=0, c=0, ring=0):
        self.a, self.b, self.c, self.object = a, b, c, ring
        self.pictures = self.math = 0
        self.unit = 1                   # the unit is there

    def with_unit(self):
        return self.math & 1 and self.unit

    def exact(self):
        """The definition, in floating point: (column, row, depth) of each point. It is what "rot" and "project" of the
        math unit calculate."""
        (sa, ca), (sb, cb), (sc, cc) = [(math.sin(t), math.cos(t)) for t in (
            v * 2 * math.pi / 2 ** 32 for v in (self.a, self.b, self.c))]
        matrix = ((cb * cc, sa * sb * cc - ca * sc, ca * sb * cc + sa * sc),
                  (cb * sc, sa * sb * sc + ca * cc, ca * sb * sc - sa * cc),
                  (-sb, sa * cb, ca * cb))
        out = []
        for point in make_tables.OBJECTS[self.object & 1]:
            x, y, z = (sum(m * p for m, p in zip(row, point)) / make_tables.ONE for row in matrix)
            z += make_tables.DISTANCE / make_tables.ONE
            out.append((make_tables.MIDDLE[0] + make_tables.SIZE * x / z, make_tables.MIDDLE[1] + make_tables.SIZE * y / z, z))
        return out

    def matrix(self):
        """9 numbers x 2^18, with the middle of the screen in the first two rows."""
        a, b, c = self.a, self.b, self.c
        x = [2 * (cosine(b - c) + cosine(b + c)),
             cosine(a - b - c) + cosine(a - b + c) - cosine(a + b - c) - cosine(a + b + c) - 2 * (sine(a + c) - sine(a - c)),
             sine(a + b + c) + sine(a + b - c) - sine(a - b + c) - sine(a - b - c) + 2 * (cosine(a - c) - cosine(a + c))]
        y = [2 * (sine(b + c) - sine(b - c)),
             sine(a - b + c) - sine(a - b - c) - sine(a + b + c) + sine(a + b - c) + 2 * (cosine(a - c) + cosine(a + c)),
             cosine(a + b - c) - cosine(a + b + c) - cosine(a - b - c) + cosine(a - b + c) - 2 * (sine(a + c) + sine(a - c))]
        z = [4 * sine(-b), 2 * (sine(a + b) + sine(a - b)), 2 * (cosine(a - b) + cosine(a + b))]
        return [p + (r >> 1) + (r >> 2) for p, r in zip(x, z)], [q + (r >> 1) for q, r in zip(y, z)], z

    def places(self):
        """The whole numbers of the CPU version: (column, row, depth x 1024) of each point."""
        rows = [(row, make_tables.camera(middle)) for row, middle in zip(self.matrix(), (*make_tables.MIDDLE, make_tables.SIZE))]
        out = []
        for point in make_tables.OBJECTS[self.object & 1]:
            digits = list(zip(*map(make_tables.digits, point)))
            across, down, depth = [], [], []
            for (row, camera), result in zip(rows, (across, down, depth)):
                total = 0
                for three in digits:
                    # The second of two shifts leaves bit 30 in C, and the addition takes it.
                    total = (total << 2) + (total >> 30 & 1) + camera + sum(m * (2 * d - 3) for m, d in zip(row, three)) & MASK
                result.append(total >> 16)
            log = make_tables.LOG_DEPTH[(depth[0] >> 1) - make_tables.NEAR]
            column = make_tables.POWER_X[(make_tables.LOG[across[0] >> 1] - log & 0x1FFF) - make_tables.FIRST_X]
            row = make_tables.POWER_Y[make_tables.LOG[down[0] >> 1] - log & 0x1FFF]
            out.append((column // 4 + make_tables.LEFT, row, depth[0]))
        return out

    def picture(self, places=None):
        """6144 colors, RGB 5 6 5. In each pixel the largest number wins."""
        colors = [0] * 6144

        def pixel(x, y, color):
            assert 16 <= x < 80 and 0 <= y < 64
            colors[y * 96 + x] = max(colors[y * 96 + x], color)
        places = places or self.places()
        if self.object & 1:
            for x, y, depth in places:
                color = make_tables.FIRE[(depth >> 8) - make_tables.FIRST_COLOR]
                size = 2 if color >= make_tables.BIG else 1
                for n in range(size * size):
                    pixel(x + n % 2, y + n // 2, color)
            return [wide(c) for c in colors]
        for one, two in make_tables.LINES:
            (x, y, near), (right, bottom, far) = places[one], places[two]
            color = make_tables.ICE[(near + far >> 9) - make_tables.FIRST_COLOR]
            wide_, high = right - x, bottom - y
            steps = max(abs(wide_), abs(high))
            for n in range(steps + 1):
                # The nearest pixel. If two are at the same distance, the one that is more away from the start.
                across, down = (((2 * n * abs(d) + steps) // max(2 * steps, 1)) * (1 if d >= 0 else -1) for d in (wide_, high))
                pixel(x + across, y + down, color)
        return [wide(c) for c in colors]

    def next(self):
        self.a, self.b, self.c = ((v + (n << 20)) & MASK for v, n in zip((self.a, self.b, self.c), make_tables.STEPS))
        self.pictures += 1

    def variables(self):
        return [self.a, self.b, self.c, self.pictures, self.math, self.object]

    def texts(self):
        return [*TEXTS[(self.object & 1) * (1 + self.with_unit())], MATH_TEXTS[(self.math & 1) * (1 + self.unit)], BUTTON_TEXT]


# No register has this address, so a read is the same as in a design without the unit.
NO_UNIT = "UNIT_ID   equ 0x803f", "UNIT_ID   equ 0x802f"


class Wrong(Exception):
    """The program does not do what the model does."""


class Demo:
    """The program in the simulated design. It stops each time it has a complete picture."""

    def __init__(self, folder, change=None, begin=True, method=0):
        self.folder, self.change, self.method = folder, change, method
        text = run_cpu_tests.read(os.path.join(HERE, NAME))
        for old, new in change or ():
            assert text.count(old) == 1, old
            text = text.replace(old, new)
        source = os.path.join(folder, NAME)
        run_cpu_tests.write(source, text)
        for name in make_tables.files():
            shutil.copy(os.path.join(HERE, name), folder)
        self.labels = labels(source)
        self.text = bytearray()
        self.port = FastLink(os.path.join(folder, "fast.exe"))
        self.link = monitor.Link(self.port, self.text.extend, sleep=self.port.sleep)
        self.link.speed(5)
        self.link.stop()
        self.link.write(0x0000, OLD_RAM)
        self.memory = monitor.assemble(source, [HERE])
        monitor.load(self.link, self.memory)    # with a reset at its end
        self.link.page(1)
        for _ in range(20):             # until page 2 is there, with the old picture in the LCD
            if not run_lcd_tb.window_errors(self.port.frame(), OLD):
                break
        else:
            raise RuntimeError("the screen does not show page 2 with the old picture")
        self.model = Model()
        self.model.unit = int(change is None or NO_UNIT not in change)
        self.far, self.numbers = 0, 0   # how many numbers of the unit are in the next pixel, and all
        self.count = 0                  # complete pictures
        self.last, self.work, self.math, self.draw = 0, ([], []), ([], []), ([], [])
        if begin:
            self.stop_at(PICTURES)
            self.go()                   # the first write clears the counter
            self.code_stop("no_unit")
            self.go()
            self.code_stop(None)
            if int.from_bytes(self.link.read(MATH, 4), "little") != self.model.unit:
                raise Wrong("the program starts with the wrong method")
            self.model.math = method if self.model.unit else 0
            self.link.write(MATH, self.model.math.to_bytes(4, "little"))

    def stop_at(self, address):
        self.link.breakpoint(0, monitor.OFF if address is None else monitor.WRITE, address or 0)

    def code_stop(self, name):
        self.link.breakpoint(1, monitor.OFF if name is None else monitor.CODE, self.labels[name] if name else 0)

    def go(self):
        """Run until a breakpoint."""
        self.link.run()
        for _ in range(100):
            self.port.sleep(0.03)
            state = self.link.state()
            if state.status == monitor.BREAK:
                return state
        raise Wrong("the program does not end its picture")

    def read_places(self, name, before):
        """The places in RAM. They must be right for the model "before"."""
        ring = before.object & 1
        data = self.link.read(PLACES + 4 * FIRST[ring], 4 * len(make_tables.OBJECTS[ring]))
        # Bits 1:0 of the first byte have no use.
        got = [(data[n] // 4 + make_tables.LEFT, data[n + 1], data[n + 2] + 256 * data[n + 3]) for n in range(0, len(data), 4)]
        if before.with_unit():
            for n, (place, exact) in enumerate(zip(got, before.exact())):
                away = [abs(place[k] - math.floor(exact[k])) for k in (0, 1)]
                self.far += sum(map(bool, away))
                self.numbers += 2
                # The next pixel is right only if the exact place is next to its border.
                border = [k for k in (0, 1) if away[k] and not math.floor(exact[k] - 0.02) <= place[k] <= math.floor(exact[k] + 0.02)]
                if border or abs(place[2] - 1024 * exact[2]) > 2:
                    raise Wrong("%s: point %d of the unit has the place %s, not %.2f, %.2f, %.1f" % (
                        name, n, place, exact[0], exact[1], 1024 * exact[2]))
            return got
        want = before.places()
        if got != want:
            at = next(n for n in range(len(got)) if got[n] != want[n])
            raise Wrong("%s: point %d has the place %s, not %s" % (name, at, got[at], want[at]))
        return got

    def compare(self, name, before):
        """The variables, which are for the next picture, then the places and all pixels of the picture "before"."""
        data = self.link.read(ANGLES, 24)
        values = [int.from_bytes(data[n:n + 4], "little") for n in range(0, 24, 4)]
        if values != self.model.variables():
            raise Wrong("%s: the variables are %s, not %s" % (
                name, ["%08x" % v for v in values], ["%08x" % v for v in self.model.variables()]))
        picture = before.picture(self.read_places(name, before))
        wrong = run_lcd_tb.window_errors(self.port.frame(), picture)
        if wrong:
            raise Wrong("%s: %d of %d dots wrong, first at %d, %d" % (
                name, len(wrong), run_lcd_tb.WINDOW_W * run_lcd_tb.WINDOW_H, *wrong[0]))

    def next(self, name):
        """The next picture, and its comparison. The program stood still at the end of the picture before,
        so that one is on the screen, and the program does not wait. So the clocks from stop to stop are
        its work: they have only one pass of the loop that waits."""
        ring = self.model.object & 1
        if self.count:
            self.code_stop("math_start")
            begin = self.go().clocks
            self.code_stop("math_done")
            middle = self.go().clocks
            self.math[ring].append(middle - begin)
            self.code_stop("drawn")
            self.draw[ring].append(self.go().clocks - middle)
            self.code_stop(None)
        self.ended(name, self.go())

    def ended(self, name, state):
        ring = self.model.object & 1
        before = copy.copy(self.model)
        self.model.next()
        self.count += 1
        self.compare(name, before)
        if self.count > 1:
            self.work[ring].append(state.clocks - self.last)
            if self.work[ring][-1] > LIMIT[ring]:
                raise Wrong("%s: %d clocks, more than %d" % (name, self.work[ring][-1], LIMIT[ring]))
        self.last = state.clocks

    def times(self, ring):
        work, math_, draw = self.work[ring], self.math[ring], self.draw[ring]
        return "math %d to %d, drawing %d to %d, all %d to %d clocks, %.2f screens or less%s" % (
            min(math_), max(math_), min(draw), max(draw), min(work), max(work), max(work) / SCREEN,
            ". %.2f %% of the numbers of the unit are in the next pixel" % (100 * self.far / self.numbers) if self.numbers else "")

    def set(self, a, b, c, ring):
        """Other values for the next picture."""
        self.model.a, self.model.b, self.model.c, self.model.object = a, b, c, ring
        self.link.write(ANGLES, b"".join(v.to_bytes(4, "little") for v in self.model.variables()))

    def lines(self):
        return run_lcd_tb.lcd_lines(self.port.frame())


def labels(source):
    """{name: address} from the listing: a line with a label, and the address of the next instruction."""
    files, error = assemble.assemble(os.environ.get("NAKEN_ASM") or shutil.which("naken_asm"), source)
    if error:
        raise RuntimeError(error)
    found, waiting = {}, []
    for line in files[".lst"].decode("latin-1").splitlines():
        if match := re.match(r"0x([0-9a-f]+): ", line):
            found.update((name, int(match[1], 16)) for name in waiting)
            waiting.clear()
        elif match := re.match(r"(\w+):", line):
            waiting.append(match[1])
    return found


def places(random_angles):
    """The angles come again after 4096 pictures. The cube with all of them, the ring with each 16th. Then random angles."""
    rnd = random.Random(1)
    angles = [[n * step << 20 & MASK for step in make_tables.STEPS] for n in range(4096)]
    note = []
    for name, some in (("angles of the program", angles), ("%d random angles" % random_angles, [
            [rnd.getrandbits(32) for _ in range(3)] for _ in range(random_angles)])):
        count = other = 0
        worst, low, high = 0, [99, 99, 99999], [0, 0, 0]
        for number, (a, b, c) in enumerate(some):
            for ring in (0,) if some is angles and number % 16 else (0, 1):
                model = Model(a, b, c, ring)
                for exact, got in zip(model.exact(), model.places()):
                    for n in (0, 1):
                        count += 1
                        if math.floor(exact[n]) != got[n]:
                            other += 1
                            worst = max(worst, got[n] - exact[n], exact[n] - got[n] - 1)
                    if abs(exact[2] * 1024 - got[2]) > 8:
                        raise Wrong("depth %d, not %.1f" % (got[2], exact[2] * 1024))
                    low, high = [*map(min, low, got)], [*map(max, high, got)]
        if worst > 0.25 or other > 0.03 * count:
            raise Wrong("too far from floating point: %.3f pixel, %.2f %%" % (worst, 100 * other / count))
        # A near point has 2 x 2 pixels, and FRAME has the columns 16 to 79.
        if low[0] < 16 or low[1] < 0 or high[0] > 78 or high[1] > 62 or low[2] < 5 * 256 or high[2] >= 14 * 256:
            raise Wrong("a place is not on the screen: %s to %s" % (low, high))
        note.append("%s: %d numbers, %.2f %% are in the next pixel, by %.3f pixel or less. Columns %d to %d, rows %d to %d" % (
            name, count, 100 * other / count, worst, low[0], high[0], low[1], high[1]))
    return ". ".join(note)


def tables():
    for name, text in make_tables.files().items():
        if run_cpu_tests.read(os.path.join(HERE, name)) != text:
            raise Wrong(name + " is not the output of make_tables.py")
    for points in make_tables.OBJECTS:
        for point in points:
            if math.hypot(*point) > make_tables.RADIUS + 1:
                raise Wrong("a point is too far from the middle: %s" % (point,))
            for c, word in zip(point, make_tables.words_16_16([point])):
                if sum((2 * d - 3) * 4 ** (3 - n) for n, d in enumerate(make_tables.digits(c))) != c or word != c * 256:
                    raise Wrong("wrong digits for %d" % c)
    if len(set(make_tables.DOTS)) != 512 or len(make_tables.LINES) != 12:
        raise Wrong("not 512 points and 12 lines")
    if any(a <= b for colors in (make_tables.ICE, make_tables.FIRE) for a, b in zip(colors, colors[1:])):
        raise Wrong("a nearer color must be a larger number")
    return ", ".join(make_tables.files())


def start(demo):
    """Each second screen from the start on, until the first picture begins: first the old picture, then a part of it is
    black. At the end all must be black. Then the first picture. No other color may come."""
    first = demo.model.picture()
    seen = []

    def until(address, kinds):
        """Run to the write to this address. Each screen on the way must be one of the kinds."""
        demo.stop_at(address)
        demo.link.run()
        for _ in range(40):
            screen = demo.port.frame()
            wrong = {name: set(run_lcd_tb.window_errors(screen, picture)) for name, picture in kinds.items()}
            kind = next((name for name in kinds if not wrong[name]), "")
            if not kind:
                other = set.intersection(*wrong.values())
                if other or "old" not in kinds:
                    raise Wrong("a screen has %d dots with a wrong color after %s" % (len(other or wrong["black"]), seen))
                kind = "old, a part is black"
            if kind not in seen:
                seen.append(kind)
            if demo.link.state().status == monitor.BREAK:
                return
        raise Wrong("the program does not come to its first picture")

    until(PICTURES, {"old": OLD, "black": BLACK})       # the first write clears the counter
    until(RING, {"old": OLD, "black": BLACK})
    if run_lcd_tb.window_errors(demo.port.frame(), BLACK):
        raise Wrong("the LCD is not black before the first picture")
    until(PICTURES, {"black": BLACK, "the first picture": first})
    demo.ended("picture 1", demo.link.state())
    demo.next("picture 2")              # it is in the other half of the memory
    demo.next("picture 3")
    return "the screens show: " + ", ".join(seen)


def turn(demo, ring):
    """The same angles, the other object."""
    demo.set(demo.model.a, demo.model.b, demo.model.c, ring)


def pictures(demo, count):
    note = []
    for ring, name in enumerate(("cube", "ring")):
        if ring:
            turn(demo, ring)
        for n in range(count):
            demo.next("%s, picture %d" % (name, n + 1))
        note.append("%s: %s" % (name, demo.times(ring)))
    return ". ".join(note)


QUARTER = 1 << 30
ANGLE_SETS = [(0, 0, 0), (QUARTER, 0, 0), (0, QUARTER, 0), (0, 0, QUARTER), (2 * QUARTER, QUARTER, 3 * QUARTER),
              (MASK, MASK, MASK), (QUARTER - 1, 3 * QUARTER + 1, 2 * QUARTER - 1), (QUARTER // 2, QUARTER // 2, QUARTER // 2),
              (0x12345678, 0x9ABCDEF0, 0xDEADBEEF), (0x000FFFFF, 0x00100000, 0xFFF00000), (3 * QUARTER, 3 * QUARTER, 3 * QUARTER),
              (0x26000000, 0xDA000000, 0)]      # the last one: a corner is next to the eye


def angles(demo, ring, random_angles):
    demo.next("picture 1")
    rnd = random.Random(ring)
    for abc in ANGLE_SETS + [[rnd.getrandbits(32) for _ in range(3)] for _ in range(random_angles)]:
        demo.set(*abc, ring)
        demo.next("angles %08x %08x %08x" % tuple(abc))
    return "%d pictures, %s" % (demo.count - 1, demo.times(ring))


def buttons(demo):
    """The pins, while the program runs at full speed. Then the next picture, with its texts."""
    demo.next("picture 1")
    lines = demo.lines()
    if lines != demo.model.texts():
        raise Wrong("the text LCD shows %s, not %s" % (lines, demo.model.texts()))
    seen = [lines[2]]
    for n, (s1, s2) in enumerate(((1, 0), (0, 1), (1, 0), (1, 1), (0, 1))):
        demo.stop_at(None)
        demo.link.run()
        demo.port.sleep(0.3 + 0.07 * n)
        demo.port.buttons(s1, s2)
        demo.port.sleep(0.8)
        demo.port.buttons(0, 0)
        demo.port.sleep(0.8)
        demo.stop_at(PICTURES)
        demo.last = demo.go().clocks
        demo.model.math += s1
        demo.model.object += s2
        count = int.from_bytes(demo.link.read(PICTURES, 4), "little")
        while demo.model.pictures < count:
            demo.model.next()
        demo.next("the picture after press %d" % (n + 1))
        lines = demo.lines()
        if lines != demo.model.texts():
            raise Wrong("the text LCD shows %s, not %s" % (lines, demo.model.texts()))
        seen.append(lines[2])
    return "3 x S1, 3 x S2. The third line: %s" % ", ".join(seen)


# Labels in the program, and the instructions from there until the IRQ
BOTH = [("transform", 1), ("wave", 3), ("sine", 5), ("middle", 4), ("sums_16", 9), ("next_point", 1), ("next_point", 12), ("next_point", 40),
        ("last_pixel", 2), ("not_shown", 3), ("send_window", 3), ("send_frame", 2), ("send_row", 30), ("send_row", 811), ("send_row", 1507)]
MOMENTS = ([("draw_lines", 30), ("line_pixel", 2), ("line_pixel", 5), ("line_pixel", 9), ("major", 3)],
           [("draw_dots", 7), ("next_dot", 9), ("next_dot", 13), ("next_dot", 17), ("small", 1)])

UNIT_MOMENTS = [("transform_unit", 2), ("transform_unit", 7), ("transform_unit", 14), ("transform_unit", 45), ("unit_point", 4), ("unit_point", 5),
                ("unit_point", 13), ("unit_point", 17), ("unit_point", 30), ("last_pixel", 2), ("send_row", 811)]


def moments(demo, ring):
    """The PC tool can send IRQ and NMI to a CPU that stands still. So the place is exact."""
    demo.next("picture 1")
    seen, places_ = set(), set()

    def interrupt(send):
        state = demo.link.state()
        seen.add(8 if state.flags >> 5 & 1 else 32)
        places_.add(state.pc)
        send()

    def steps(count):
        demo.link.step(count)
        for _ in range(200):
            demo.port.sleep(0.01)
            if not demo.link.state().running:
                return
        raise RuntimeError("the steps do not end")

    some = (UNIT_MOMENTS if demo.method else BOTH) + MOMENTS[ring]
    for number, (label, moment) in enumerate(some):
        demo.model.math += (demo.model.math ^ demo.method) & 1
        turn(demo, demo.model.object + ((demo.model.object ^ ring) & 1))
        demo.code_stop(label)
        demo.go()
        steps(moment)
        interrupt(demo.link.irq)
        steps(1 + number % 5)
        interrupt(demo.link.nmi)
        demo.code_stop(None)
        state = demo.go()
        before = copy.copy(demo.model)
        demo.model.math += 1            # they count for the next picture
        demo.model.object += 1
        demo.model.next()
        demo.count += 1
        demo.last = state.clocks
        name = "IRQ %d instructions after %s" % (moment, label)
        demo.compare(name, before)
        if number % 5 == 0 and demo.lines() != before.texts():
            raise Wrong("%s: the text LCD shows %s" % (name, demo.lines()))
        if demo.method and number % 4 == 0:     # now the CPU makes the other object
            demo.next("the picture after " + name)
    if seen != {8, 32}:
        raise RuntimeError("the moments do not have both sizes of A")
    return "%d x IRQ and NMI at %d places, with 8 and 32 bit A" % (len(some), len(places_))


def unit(demo):
    """The texts at the start and after S1."""
    seen = []
    for name in "picture 1", "after S1":
        demo.next(name)
        if demo.lines() != demo.model.texts():
            raise Wrong("the text LCD shows %s, not %s" % (demo.lines(), demo.model.texts()))
        seen.append(demo.lines()[2])
        demo.model.math += 1
        turn(demo, 0)
    return "the text LCD shows: %s, and after S1: %s" % tuple(seen)


def shown(demo, ring, count, later, press):
    """Run at full speed and look at each second screen: {number of the screen: (picture, object)}.
    later: 1 = begin one screen later. press: S2 comes in the run. Each screen must be exactly one picture."""
    demo.next("picture 1")
    turn(demo, ring)
    known = {}
    if demo.method:                     # the places of the unit: first all pictures one after the other
        begin = copy.copy(demo.model)
        for n in range(2 * count + 10):
            demo.last = demo.go().clocks
            known[demo.model.a, demo.model.b, demo.model.c] = demo.read_places("picture %d before the run" % n, demo.model)
            demo.model.next()
        demo.model = begin
        turn(demo, ring)

    def draw(model):
        return model.picture(known.get((model.a, model.b, model.c)))
    demo.next("picture 2")              # with the text for this object
    demo.stop_at(None)
    model = Model(demo.model.a, demo.model.b, demo.model.c, ring)
    number = demo.count
    demo.link.run()
    # Not at the end of a screen: fast_main.cpp can count it up to 527 clocks late.
    demo.port.sleep((later * SCREEN + 5000.5) / demo.port.CLOCKS)
    waiting, found, phase = [], {}, set()
    before = Model(demo.model.a, demo.model.b, demo.model.c, ring)
    for value, step in zip("abc", make_tables.STEPS):       # the picture that is on the screen now
        setattr(before, value, getattr(before, value) - (step << 20) & MASK)
    waiting = [(number, ring, draw(before))]
    for n in range(count):
        if press and n == count // 2:   # both at the same clock in the two runs
            demo.port.buttons(0, 1)
        screen = demo.port.frame()
        clocks = demo.port.clocks()
        phase.add(clocks % SCREEN)
        while waiting[-1][0] < waiting[0][0] + 6:
            number += 1
            for model.object in (ring, 1 - ring) if press else (ring,):
                waiting.append((number, model.object, draw(model)))
            model.next()
        wrong = [len(run_lcd_tb.window_errors(screen, picture)) for _, _, picture in waiting]
        if 0 not in wrong:
            raise Wrong("screen %d is not one complete picture: %s" % (clocks // SCREEN, ", ".join(
                "%d dots are not of picture %d" % (dots, other) for dots, (other, _, _) in zip(wrong, waiting))))
        at = wrong.index(0)
        found[clocks // SCREEN] = waiting[at][:2]
        waiting = [entry for entry in waiting if entry[0] >= waiting[at][0]]
    if len(phase) > 1:
        raise RuntimeError("a screen does not have %d clocks" % SCREEN)
    return found


def screens(demo, ring, count, press=False):
    """port.frame() can read only each second screen. So the same run comes two times: the second time
    it reads the screens between. The simulation gives the same run each time."""
    found = shown(demo, ring, count, 0, press)
    if press:                           # the two runs are not the same: the button comes one screen later
        numbers = sorted(found)
        objects = [found[n][1] for n in numbers]
        if objects != sorted(objects, key=lambda n: n != ring) or len(set(objects)) != 2:
            raise Wrong("the objects are %s" % objects)
        if [found[n][0] for n in numbers] != sorted(found[n][0] for n in numbers):
            raise Wrong("the pictures have the wrong order")
        return "%d screens, each is one picture: first the %s, then the %s" % (len(numbers), *("cube", "ring")[::1 - 2 * ring])
    again = Demo(demo.folder, demo.change, True, demo.method)
    try:
        found.update(shown(again, ring, count, 1, press))
    finally:
        again.port.end()
    numbers = sorted(found)
    if numbers != list(range(numbers[0], numbers[0] + 2 * count)):
        raise RuntimeError("a screen is missing: %s" % numbers)
    # The first picture and the last one are not complete in this list.
    stay = [(picture, len(list(group))) for picture, group in itertools.groupby(found[n][0] for n in numbers)][1:-1]
    order = [picture for picture, _ in stay]
    if order != list(range(order[0], order[0] + len(order))):
        raise Wrong("pictures are missing or in the wrong order: %s" % order)
    rate = CLOCK * len(stay) / (sum(n for _, n in stay) * SCREEN)
    note = "%d screens, each is one picture. %d pictures stay %s: %.2f pictures each second" % (
        len(numbers), len(stay), " or ".join("%d screen%s" % (n, "s" * (n > 1)) for n in sorted({n for _, n in stay})), rate)
    least, most = STAY[demo.method][ring]
    if any(not least <= n <= most for _, n in stay) or abs(rate / RATE[demo.method][ring] - 1) > (0.002, 0.08)[ring]:
        raise Wrong(note)
    return note


def speed(demo, seconds):
    """Both objects at full speed. All numbers in the texts must be true."""
    note, want = [], []
    demo.next("picture 1")
    for ring in (0, 1):
        turn(demo, ring)
        for n in range(6):              # clocks of the work, without the wait
            demo.next("work %d" % n)
        begin, first = demo.last, demo.model.pictures
        demo.stop_at(None)
        demo.link.run()
        demo.port.sleep(seconds)
        demo.stop_at(PICTURES)
        state = demo.go()
        count = int.from_bytes(demo.link.read(PICTURES, 4), "little") - first
        for _ in range(count):
            before = copy.copy(demo.model)
            demo.model.next()
        demo.compare("picture %d" % demo.model.pictures, before)
        demo.last = state.clocks
        # The first pictures after a stop wait less. The job "screens" has the exact speed.
        rate = CLOCK * count / (state.clocks - begin)
        if demo.lines() != demo.model.texts() or abs(rate / RATE[demo.method][ring] - 1) > (0.03, 0.08)[demo.method]:
            raise Wrong("the text LCD shows %s, but there are %.2f pictures each second" % (demo.lines(), rate))
        want.append(sum(demo.math[ring]) / len(demo.math[ring]))
        note.append("math %.0f clocks, %d pictures, %.2f each second" % (want[-1], count, rate))
    demo.link.poll()
    text = demo.text.decode("latin-1")
    said = [int(n) for n in re.findall(("CPU", "unit")[demo.method] + r" (\d+)", text)]
    if len(said) != 2 or any(abs(a / b - 1) > 0.01 for a, b in zip(said, want)):
        raise Wrong("the serial text says %s, not %s" % (said, ["%.0f" % v for v in want]))
    if "each %d clocks" % SCREEN not in text or "has 60.7" not in text or "about 30 (CPU) or 43 (math unit)" not in text:
        raise Wrong("the serial text has a wrong speed")
    if any(len(line) > 78 for line in re.split("[\r\n]+", text)) or text.count("\n") > 9:
        raise Wrong("the serial text does not fit on page 2")
    # The time from one start of the SPI port to the next one. Two starts in the black part of a row: sty 0x8003.
    row = demo.labels["send_row"]
    demo.stop_at(None)
    for slot, address in enumerate((row, row + 3)):
        demo.link.breakpoint(slot, monitor.CODE, address)
    one, two = demo.go(), demo.go()
    gap = two.clocks - one.clocks
    if (one.pc, two.pc) != (row, row + 3) or gap <= BYTE:
        raise Wrong("only %d clocks from one pixel to the next" % gap)
    return "cube: %s. ring: %s. The texts are right. %d clocks between two black pixels" % (*note, gap)


# (what is wrong, the job that must find it, its arguments, the change)
CUBE, RINGS = (angles, (0, 2)), (angles, (1, 0))
UNITS = angles, (1, 0), 1               # with the unit
DEFECTS = [
    ("the unit gets a wrong center, half a pixel", UNITS, [("  lda.l #0x00200000      ; its center: column 48 - 16, row 32\n", "  lda.l #0x00208000\n")]),
    ("the unit gets a wrong distance", UNITS, [("  lda.l #0x02600000\n", "  lda.l #0x02680000\n")]),
    ("the LCD keeps the old picture", (start, ()), [("  bne clear_lcd\n", "")]),
    ("the picture in RAM is not cleared at the start", (pictures, (1,)), [("  bpl clear_frame\n", "")]),
    ("the picture in RAM is not cleared after it is sent", CUBE, [("  stz FRAME+at,x\n", "")]),
    ("a variable is not set after a reset", (pictures, (1,)), [("  stz ANGLE_C\n", "")]),
    ("the ID of the unit comes after a register that can be 0x31", (unit, ()), [NO_UNIT, 
        ("  lda SPI_DIV_0\n", "  lda.b #0x31\n  sta SPI_TX_0\n  lda SPI_TX_0\n")]),
    ("one number of the matrix has a wrong sign", CUBE, [("  sub(PMM+COS)\n  add(PMP+COS)\n  sta SUMS_Y+8", "  add(PMM+COS)\n  add(PMP+COS)\n  sta SUMS_Y+8")]),
    ("the sine has no sign", CUBE, [("  bit SIGN\n", "  lda.l #0\n")]),
    ("a turn uses 3 of 4 digits", RINGS, [("  ldx digit_0,y\n  adc sums,x\n", "  ldx digit_0,y\n")]),
    ("the depth in the division is wrong", RINGS, [("  lda log_depth-NEAR-NEAR,x\n", "  lda log_depth-NEAR-NEAR+64,x\n")]),
    ("a far line covers a near one", CUBE, [("  bcc line_hidden\n", "")]),
    ("a line begins half a pixel too early", CUBE, [("  tay                    ; Y: negative", "  ldy.l #0-1             ; Y: negative")]),
    ("a handler changes A", (moments, (1,)), [("  inc MATH\n", "  inc MATH\n  lda MATH\n")]),
    ("the SPI clock is too slow: starts are lost", CUBE, [("  ldy.l #2\n", "  ldy.l #0x00010002\n")]),
    ("the program does not wait for the screen", (screens, (0, 8)), [("  bne not_shown\n", "")]),
    ("the mode with one picture, 0x32", (screens, (0, 8)), [("  lda.b #0xf2\n", "  lda.b #0x32\n")]),
    ("the work for the cube needs more than 1 screen", (screens, (0, 8)), [("\npicture:\n", "\npicture:\n  ldx.l #30000\nslow:\n  dex\n  bne slow\n")]),
]


def main():
    if sys.argv[1:2] in (["-h"], ["--help"]):
        sys.exit(__doc__)
    wanted = " ".join(sys.argv[1:])
    # (text of the line, function, its arguments after the demo, change of the program, 1 = with the math unit)
    jobs = [("tables   made by make_tables.py", tables, (), None),
            ("places   against floating point", places, (400,), None),
            ("unit     not there", unit, (), [NO_UNIT]),
            ("unit     there", unit, (), None, 1),
            ("angles   cube, unit", angles, (0, 4), None, 1),
            ("angles   ring, unit", angles, (1, 2), None, 1),
            ("moments  S1 and S2, cube, unit", moments, (0,), None, 1),
            ("moments  S1 and S2, ring, unit", moments, (1,), None, 1),
            ("screens  ring at full speed, unit", screens, (1, 16), None, 1),
            ("speed    without a stop, unit", speed, (5,), None, 1),
            ("start    with an old picture in the LCD", start, (), [("  inc MATH               ; so use it", "  ; so use it")]),
            ("pictures the first of both objects", pictures, (3,), None),
            ("angles   cube", angles, (0, 4), None),
            ("angles   ring", angles, (1, 2), None),
            ("buttons  S1 and S2", buttons, (), None),
            ("moments  IRQ and NMI, cube", moments, (0,), None),
            ("moments  IRQ and NMI, ring", moments, (1,), None),
            ("screens  cube at full speed", screens, (0, 12), None),
            ("screens  ring at full speed", screens, (1, 16), None),
            ("screens  S2 at full speed", screens, (0, 16, True), None),
            ("speed    without a stop", speed, (20,), None)]
    jobs = [(*job[:4], (*job, 0)[4], False) for job in jobs]
    jobs += [("defect   " + name, *job[:2], change, len(job) - 2, True) for name, job, change in DEFECTS]
    jobs = [job for job in jobs if wanted in job[0]]
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_monitor_tb.WORK = WORK
    run_cpu_tests.SRC = os.path.join(WORK, "cpu")
    run_cpu_tests.prepare_sources()
    # One design for all jobs. Each job gets a copy, because the picture is a file.
    design = run_monitor_tb.monitor_folder("design", run_monitor_tb.DEMO, OLD_PICTURE)
    verilate(design)

    seconds = {}

    def run(number, function, arguments, change, method):
        begin = time.monotonic()
        try:
            if function in (tables, places):
                return [], function(*arguments)
            folder = os.path.join(WORK, str(number))
            shutil.copytree(design, folder, ignore=shutil.ignore_patterns("obj", "*.cpp", "*.o"))
            demo = None
            try:
                demo = Demo(folder, change, function is not start, method)
                return [], function(demo, *arguments)
            finally:
                if demo:
                    demo.port.end()
                seconds[number] = time.monotonic() - begin
        except Wrong as error:
            return [str(error)], ""
        except Exception as error:      # a job that breaks must not stop the others
            return None, "%s: %s" % (type(error).__name__, error)

    failures = 0
    with Pool(2) as pool:
        results = [pool.submit(run, n, *job[1:5]) for n, job in enumerate(jobs)]
        for number, ((name, *_, defect), result) in enumerate(zip(jobs, results)):
            failed, note = result.result()
            # A defect counts only if a comparison found it, not if the run broke.
            good = failed is not None and bool(failed) == defect
            failures += not good
            print("%s %s (%.0f s): %s" % ("PASS" if good else "FAIL", name, seconds.get(number, 0), ("found: " if defect and failed else "") + (
                failed[0] if failed else note)), flush=True)
    print("%d of %d jobs passed" % (len(jobs) - failures, len(jobs)))
    if not failures:
        shutil.rmtree(WORK)
        if not os.listdir(os.path.dirname(WORK)):
            os.rmdir(os.path.dirname(WORK))
    return failures or not jobs


if __name__ == "__main__":
    sys.exit(main())
