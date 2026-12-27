#!/usr/bin/env python3
"""Test cube.asm and turn.math in the simulation. No board.

  python -B check.py             everything
  python -B check.py <text>      only jobs with this text in their line

  tables     the .inc files are the output of make_tables.py and math_asm.py
  places     the numbers of both methods against floating point. No simulation
  screens    each screen while the program runs at full speed: no screen may have pixels of two pictures.
             It also counts how many screens each picture stays, for both objects and both methods
  angles     special and random angles, and the clocks of both methods
  moments    IRQ and NMI at special instructions: while the unit works, with 8 bit A, X and Y, in the sending
  auto       the method changes alone, and no more after S1
  speed      pictures each second from the angles 0, 0, 0. The text LCD must show this number, rounded
  clocks     the clocks in the serial text, and between two pixels
  start      an old picture is in the LCD: it must go away, and no wrong color may come
  buttons    S1 and S2 on the pins: the texts of the text LCD, and the other object
  no unit    a program that looks for the unit at an address without a register
  reset      a reset while the unit works
  defect     a planted defect in a copy of cube.asm or turn.math must be found

The real PC tool (tools/monitor.py) loads the program into the complete monitor design in Verilator. Each comparison
takes the picture for the HDMI encoder, all 6144 pixels, against the class Model below. Model.exact() is the
definition: angles, matrix, perspective, in floating point.

- CPU: Model.cpu_places() has its whole numbers.
- Unit: Model.unit_places() runs turn.math in the model of the unit (tb/math_model.py). For each picture, the test
  compares these places with Model.exact(): the next pixel is right only if the exact place is within 0.02
  pixel of the border.

After a stop at the end of a picture, the screen goes on. At its next vertical blank the color LCD
shows the new picture, and port.frame() waits for a screen that starts after that.

The RAM of the simulation starts with 0, the RAM of a used board does not. So each job fills the 8 KB
with other bytes before the reset. The LCD has an old picture too.

Needs OSS CAD Suite, g++ (or SST_GXX) and naken_asm (or NAKEN_ASM), as tb/run_lcd_tb.py does. Works in
tangnano20k/tb/build/cube and deletes it after a pass.
"""
import copy
import functools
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
import math_asm  # noqa: E402
import math_model  # noqa: E402
import monitor  # noqa: E402
import run_cpu_tests  # noqa: E402
import run_monitor_tb  # noqa: E402
from lcd_models import wide  # noqa: E402
from sim_link import FastLink, verilate  # noqa: E402
from slots import Pool  # noqa: E402

NAME, UNIT_NAME = "cube.asm", "turn.math"
MASK = 0xFFFFFFFF
ANGLES, PICTURES, MATH = 0x10, 0x1C, 0x20   # variables of the program, 8 x 32 bits from ANGLES on
RING = 0x44                             # it writes RING first in each picture
CLOCK = 27000000
SCREEN = 1440 * 741 * 5 // 12           # clocks for one screen: 1440 x 741 dots at 64.8 MHz
CPU, UNIT = 0, 1
STAY = (2, 3), (1, 1)                   # CPU and unit: a picture stays so many screens
LIMIT = CLOCK / 28, 0.95 * SCREEN       # the most clocks of work for a picture
TIME = 116, 243                         # pictures until the method changes alone: 4 seconds
OBJECTS = "cube", "ring"
BYTE = 19                               # clocks for one byte on the SPI port
OLD_RAM = random.Random(65832).randbytes(0x2000)  # the same bytes in each run
# The memory of the LCD keeps the picture of the program before. In the simulation it starts with 0.
OLD_PICTURE, OLD = run_lcd_tb.OLD_PICTURE, run_lcd_tb.OLD_COLORS
BLACK = [run_lcd_tb.BLACK] * 6144
OBJECT_TEXTS = "CUBE: 1016 points", "RING: 1024 points"
METHOD_TEXTS = "CPU alone       29/s", "NO UNIT: CPU    29/s", "MATH UNIT x2.1  61/s"
BUTTON_TEXT = "S1 math    S2 object"
FIELDS = "a", "b", "c", "pictures", "math", "object", "flip", "left"


def unit_words(text):
    """The program memory of the unit: turn.math and the library. -> (words, names)"""
    library = math_asm.load_library()
    code = math_asm.assemble(text, library, UNIT_NAME)
    words = [0] * 512
    for part in (library, code):
        for address, word in part.words.items():
            words[address] = word
    return words, {**library.names, **code.names}, math_asm.include_text(code, UNIT_NAME)


UNIT_WORDS, UNIT_NAMES, UNIT_INCLUDE = unit_words(run_cpu_tests.read(os.path.join(HERE, UNIT_NAME)))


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

    def __init__(self, a=0, b=0, c=0, ring=0, method=UNIT, there=1):
        self.a, self.b, self.c, self.object = a, b, c, ring
        self.pictures = self.math = 0
        self.there = there              # the unit is there
        self.flip, self.left = method, TIME[UNIT]

    def with_unit(self):
        return self.math + self.flip & 1 and self.there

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
        """9 numbers x 2^18, with half of the last row in the first two rows."""
        a, b, c = self.a, self.b, self.c
        x = [2 * (cosine(b - c) + cosine(b + c)),
             cosine(a - b - c) + cosine(a - b + c) - cosine(a + b - c) - cosine(a + b + c) - 2 * (sine(a + c) - sine(a - c)),
             sine(a + b + c) + sine(a + b - c) - sine(a - b + c) - sine(a - b - c) + 2 * (cosine(a - c) - cosine(a + c))]
        y = [2 * (sine(b + c) - sine(b - c)),
             sine(a - b + c) - sine(a - b - c) - sine(a + b + c) + sine(a + b - c) + 2 * (cosine(a - c) + cosine(a + c)),
             cosine(a + b - c) - cosine(a + b + c) - cosine(a - b - c) + cosine(a - b + c) - 2 * (sine(a + c) + sine(a - c))]
        z = [4 * sine(-b), 2 * (sine(a + b) + sine(a - b)), 2 * (cosine(a - b) + cosine(a + b))]
        return [p + (r >> 1) for p, r in zip(x, z)], [q + (r >> 1) for q, r in zip(y, z)], z

    def cpu_places(self):
        """The whole numbers of the CPU version: (column, row, 4 x depth) of each point."""
        across, down, deep = self.matrix()
        both, depth = [], []            # for each byte of a point, 64 sums
        for n in range(4):              # the last byte has the digit that counts 1
            steps = [((x << 3 + 2 * n) + 0x8000 >> 16 << 16) + ((y << 3 + 2 * n) + 0x8000 >> 16) for x, y in zip(across, down)]
            for table, row, camera in ((both, steps, make_tables.CAMERA_PLACE * 0x10001),
                                       (depth, [z << 2 * n for z in deep], make_tables.CAMERA_DEPTH)):
                table.insert(0, [(0 if n else camera) + sum(m * (2 * (case >> 2 * k & 3) - 3) for k, m in enumerate(row)) & MASK
                                 for case in range(64)])

        out = []
        for point in PACKED[self.object & 1]:
            d3, d2, d1, d0 = (b >> 2 for b in point)
            place = both[0][d3]
            for table, case in ((both[1], d2), (both[2], d1), (both[3], d0)):
                place = (place & MASK) + table[case] + (place >> 32)
            place &= MASK
            z = depth[2][d1] + depth[3][d0] + (place >> 2 & 1)      # C is the last bit that LSR moves out
            for table, case in ((depth[0], d3), (depth[1], d2)):
                z = (z & MASK) + table[case] + (z >> 32)
            z &= MASK
            log = make_tables.LOG_DEPTH[(z >> 17) - make_tables.NEAR]
            column, row = (make_tables.PIXEL[make_tables.LOG[n] - log] for n in (place >> 20 & 0xFFF, place >> 4 & 0xFFF))
            out.append((column + make_tables.LEFT, row, z >> 24))
        return out

    def unit_places(self):
        """The same from the math unit. Its model gives each bit of the real unit."""
        r = math_model.run(UNIT_WORDS, UNIT_NAMES["rot"], [self.a, self.b, self.c] + [0x5A5A5A5A] * 29).registers
        r = math_model.run(UNIT_WORDS, UNIT_NAMES["prepare"], r).registers
        out = []
        for point, exact in zip(PACKED[self.object & 1], self.exact()):
            r[0] = int.from_bytes(bytes(point), "little")
            result = math_model.run(UNIT_WORDS, UNIT_NAMES["point"], r)
            r = result.registers
            value = r[result.rp]
            if value & 0xF0FFF000:
                raise Wrong("the unit gives %08x" % value)
            place = (value & 63) + make_tables.LEFT, value >> 6 & 63, value >> 24
            # Another number is right only if the exact place is next to its border.
            for got, want, near in zip(place, (exact[0], exact[1], 4 * exact[2]), (0.02, 0.02, 0.0001)):
                if not math.floor(want - near) <= got <= math.floor(want + near):
                    raise Wrong("a point of the unit has the place %s, not %.3f, %.3f, %.4f" % (place, exact[0], exact[1], 4 * exact[2]))
            out.append(place)
        return out

    def places(self):
        return self.unit_places() if self.with_unit() else self.cpu_places()

    def picture(self):
        """6144 colors, RGB 5 6 5. In each pixel the largest number wins."""
        return picture(self.a, self.b, self.c, self.object & 1, bool(self.with_unit()))

    def next(self):
        """The program makes a picture. -> the model with the numbers of this picture"""
        if not self.math and self.there:    # nobody has pressed S1
            if not self.left:
                self.flip += 1
                self.left = TIME[self.flip & 1]
            self.left -= 1
        drawn = copy.copy(self)
        self.a, self.b, self.c = ((v + (n << 20)) & MASK for v, n in zip((self.a, self.b, self.c), make_tables.STEPS))
        self.pictures += 1
        return drawn

    def variables(self):
        return [getattr(self, name) for name in FIELDS]

    def texts(self):
        method = (self.math + self.flip & 1) * (1 + self.there)
        return [OBJECT_TEXTS[self.object & 1], METHOD_TEXTS[method], "#" * (20 if method == 2 else 10), BUTTON_TEXT]


PACKED = [[make_tables.packed(point) for point in points] for points in make_tables.OBJECTS]


@functools.lru_cache(200)
def picture(a, b, c, ring, unit):
    colors = [0] * 6144
    for x, y, depth in Model(a, b, c, ring, unit).places():
        color = (make_tables.ICE, make_tables.FIRE)[ring][depth - make_tables.FIRST_COLOR]
        assert 16 <= x < 80 and 0 <= y < 64
        colors[y * 96 + x] = max(colors[y * 96 + x], color)
    return [wide(c) for c in colors]


# No register has this address, so a read is the same as in a design without the unit.
NO_UNIT = "UNIT_ID      equ 0x803f", "UNIT_ID      equ 0x802f"


class Wrong(Exception):
    """The program does not do what the model does."""


class Demo:
    """The program in the simulated design. It stops each time it has a complete picture."""

    def __init__(self, folder, change=None, method=UNIT, begin=True):
        self.folder, self.change, self.method = folder, change, method
        texts = {name: run_cpu_tests.read(os.path.join(HERE, name)) for name in (NAME, UNIT_NAME)}
        for old, new in change or ():
            name = next((name for name in texts if texts[name].count(old) == 1), None)
            assert name, old
            texts[name] = texts[name].replace(old, new)
        source = os.path.join(folder, NAME)
        run_cpu_tests.write(source, texts[NAME])
        for name in make_tables.files():
            shutil.copy(os.path.join(HERE, name), folder)
        run_cpu_tests.write(os.path.join(folder, "turn.inc"), unit_words(texts[UNIT_NAME])[2])
        self.labels = labels(source)
        self.text = bytearray()
        self.port = FastLink(os.path.join(folder, "fast.exe"))
        self.link = monitor.Link(self.port, self.text.extend, sleep=self.port.sleep)
        self.link.speed(5)
        self.link.stop()
        self.link.write(0x0000, OLD_RAM)
        self.memory = monitor.assemble(source, [folder])
        monitor.load(self.link, self.memory)    # with a reset at its end
        self.link.page(1)
        for _ in range(20):             # until page 2 is there, with the old picture in the LCD
            if not run_lcd_tb.window_errors(self.port.frame(), OLD):
                break
        else:
            raise RuntimeError("the screen does not show page 2 with the old picture")
        self.there = int(change is None or NO_UNIT not in change)
        self.count = 0                  # complete pictures
        self.last, self.work, self.draw = 0, {}, {}
        self.after_reset(begin)

    def after_reset(self, begin=True):
        self.model = Model(method=self.there, there=self.there)
        if begin:
            self.stop_at(PICTURES)
            self.go()                   # the first write clears the counter
            self.code_stop("no_unit")
            self.go()
            self.code_stop(None)
            if self.link.read(ANGLES, 32) != self.bytes():
                raise Wrong("the program starts with wrong variables")
            if self.there and self.method != UNIT:
                self.model.math = 1     # as after S1: the CPU does the math
                self.link.write(ANGLES, self.bytes())

    def bytes(self):
        return b"".join(v.to_bytes(4, "little") for v in self.model.variables())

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

    def compare(self, name, drawn):
        """The variables, which are for the next picture, then all pixels of the picture "drawn"."""
        data = self.link.read(ANGLES, 32)
        if data != self.bytes():
            raise Wrong("%s: the variables are %s, not %s" % (name, data.hex(" ", 4), self.bytes().hex(" ", 4)))
        wrong = run_lcd_tb.window_errors(self.port.frame(), drawn.picture())
        if wrong:
            raise Wrong("%s: %d of %d dots wrong, first at %d, %d" % (
                name, len(wrong), run_lcd_tb.WINDOW_W * run_lcd_tb.WINDOW_H, *wrong[0]))

    def next(self, name):
        """The next picture, and its comparison. The program stood still at the end of the picture before,
        so that one is on the screen, and the program does not wait. So the clocks from stop to stop are
        its work: they have only one pass of the loop that waits."""
        draw = 0
        if self.count:
            self.code_stop("math_start")
            draw = -self.go().clocks
            self.code_stop("drawn")
            draw += self.go().clocks
            self.code_stop(None)
        return self.ended(name, self.go(), draw)

    def ended(self, name, state, draw=0):
        drawn = self.model.next()
        self.count += 1
        self.compare(name, drawn)
        if draw:
            kind = drawn.object & 1, 1 if drawn.with_unit() else 0
            work = state.clocks - self.last
            self.work.setdefault(kind, []).append(work)
            self.draw.setdefault(kind, []).append(draw)
            if work > LIMIT[kind[1]]:
                raise Wrong("%s: %d clocks, more than %d" % (name, work, LIMIT[kind[1]]))
        self.last = state.clocks
        return drawn

    def times(self):
        note = []
        for kind, work in sorted(self.work.items()):
            draw = self.draw[kind]
            rest = [w - d for w, d in zip(work, draw)]
            note.append("%s, %s: math and drawing %d to %d, sending %d to %d, all %d clocks or less" % (
                OBJECTS[kind[0]], ("CPU", "unit")[kind[1]], min(draw), max(draw), min(rest), max(rest), max(work)))
        return ". ".join(note)

    def set(self, **values):
        """Other values for the next picture."""
        for name, value in values.items():
            setattr(self.model, name, value)
        self.link.write(ANGLES, self.bytes())

    def lines(self):
        return run_lcd_tb.lcd_lines(self.port.frame())

    def check_texts(self, name, drawn):
        if self.lines() != drawn.texts():
            raise Wrong("%s: the text LCD shows %s, not %s" % (name, self.lines(), drawn.texts()))
        return self.lines()[1]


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


def places(count):
    """Angles of the program, then random angles. unit_places() has its own comparison."""
    rnd = random.Random(1)
    some = [[n * 4096 // count * step << 20 & MASK for step in make_tables.STEPS] for n in range(count)]
    some += [[rnd.getrandbits(32) for _ in range(3)] for _ in range(count)]
    numbers, worst = [0, 0, 0], 0
    for n, abc in enumerate(some):
        model = Model(*abc, n & 1)
        for exact, cpu, unit in zip(model.exact(), model.cpu_places(), model.unit_places()):
            for k in (0, 1):
                numbers[0] += 1
                numbers[1] += math.floor(exact[k]) != unit[k]
                if math.floor(exact[k]) != cpu[k]:
                    numbers[2] += 1
                    worst = max(worst, cpu[k] - exact[k], exact[k] - cpu[k] - 1)
            if abs(cpu[2] - math.floor(4 * exact[2])) > (min(4 * exact[2] % 1, -4 * exact[2] % 1) < 0.05):
                raise Wrong("CPU: wrong depth %d, not %.3f" % (cpu[2], 4 * exact[2]))
            for place in (cpu, unit):
                if not (16 <= place[0] < 80 and 0 <= place[1] < 64 and 5 <= place[2] < 14):
                    raise Wrong("a place is not in the picture: %s" % (place,))
    if worst > 0.25 or numbers[2] > 0.03 * numbers[0]:
        raise Wrong("CPU: too far from floating point: %.3f pixel, %.2f %%" % (worst, 100 * numbers[2] / numbers[0]))
    return "%d numbers. In the next pixel: %.3f %% with the unit, %.2f %% with the CPU, and there the place is %.3f pixel or less from the border" % (
        numbers[0], 100 * numbers[1] / numbers[0], 100 * numbers[2] / numbers[0], worst)


def tables():
    for name, text in {**make_tables.files(), "turn.inc": UNIT_INCLUDE}.items():
        if run_cpu_tests.read(os.path.join(HERE, name)) != text:
            raise Wrong(name + " is not the output of its tool")
    for points in make_tables.OBJECTS:
        for point in points:
            if math.hypot(*point) > make_tables.RADIUS + 1 or not any(make_tables.packed(point)):
                raise Wrong("a point is too far from the middle: %s" % (point,))
            for k, c in enumerate(point):
                if sum((2 * (b >> 2 + 2 * k & 3) - 3) * 4 ** (3 - n) for n, b in enumerate(make_tables.packed(point))) != c:
                    raise Wrong("wrong digits for %d" % c)
    if [len(set(points)) for points in make_tables.OBJECTS] != [1016, 1024]:
        raise Wrong("not 1016 and 1024 points")
    if any(a <= b for colors in (make_tables.ICE, make_tables.FIRE) for a, b in zip(colors, colors[1:])):
        raise Wrong("a nearer color must be a larger number")
    return ", ".join([*make_tables.files(), "turn.inc"])


def start(demo):
    """Each second screen from the start on, until the first picture begins: first the old picture, then a part of it is
    black. At the end all must be black. Then the first picture. No other color may come."""
    first = copy.copy(demo.model).next().picture()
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


QUARTER = 1 << 30
ANGLE_SETS = [(0, 0, 0), (QUARTER, 0, 0), (0, QUARTER, 0), (0, 0, QUARTER), (2 * QUARTER, QUARTER, 3 * QUARTER),
              (MASK, MASK, MASK), (QUARTER - 1, 3 * QUARTER + 1, 2 * QUARTER - 1), (QUARTER // 2, QUARTER // 2, QUARTER // 2),
              (0x12345678, 0x9ABCDEF0, 0xDEADBEEF), (0x000FFFFF, 0x00100000, 0xFFF00000), (3 * QUARTER, 3 * QUARTER, 3 * QUARTER),
              (0x26000000, 0xDA000000, 0)]      # the last one: a corner is next to the eye


def angles(demo, count, methods=(UNIT, CPU), objects=(0, 1)):
    """Each angle set with one method. The next set has the other method, and each second one the other object."""
    demo.next("picture 1")
    rnd = random.Random(count)
    some = ANGLE_SETS[1:] + [[rnd.getrandbits(32) for _ in range(3)] for _ in range(100)]
    for n, (a, b, c) in enumerate(some[:count]):
        method, ring = methods[n % len(methods)], objects[n // len(methods) % len(objects)]
        demo.set(a=a, b=b, c=c, object=ring, math=1 if method == CPU else 2)
        demo.next("%s, %s, angles %08x %08x %08x" % (OBJECTS[ring], ("CPU", "unit")[method], a, b, c))
    return "%d pictures. %s" % (demo.count - 1, demo.times())


def after_run(demo, name):
    """The program runs. Stop at the end of a picture and compare it: the angles, the picture and the texts."""
    demo.stop_at(PICTURES)
    state = demo.go()
    count = int.from_bytes(demo.link.read(PICTURES, 4), "little")
    while demo.model.pictures < count:
        drawn = demo.model.next()
    demo.compare(name, drawn)
    demo.last = state.clocks
    return demo.check_texts(name, drawn)


def buttons(demo):
    """The pins, while the program runs at full speed. Then the next picture, with its texts."""
    seen = [demo.check_texts("picture 1", demo.next("picture 1"))]
    for n, (s1, s2) in enumerate(((1, 0), (0, 1), (1, 0), (1, 1))):
        demo.stop_at(None)
        demo.link.run()
        demo.port.sleep(0.3 + 0.07 * n)
        demo.port.buttons(s1, s2)
        demo.port.sleep(0.8)
        demo.port.buttons(0, 0)
        demo.port.sleep(0.8)
        demo.stop_at(PICTURES)
        demo.last = demo.go().clocks
        # The time until the first press: the variables of the program say it.
        now = [int.from_bytes(demo.link.read(ANGLES + 4 * k, 4), "little") for k in range(8)]
        demo.model.math += s1
        demo.model.object += s2
        if now[4:6] != [demo.model.math, demo.model.object]:
            raise Wrong("press %d: the counters are %s" % (n + 1, now[4:6]))
        steps = now[3] - demo.model.pictures
        for name, step in zip("abc", make_tables.STEPS):
            setattr(demo.model, name, getattr(demo.model, name) + (steps * step << 20) & MASK)
        demo.model.pictures, demo.model.left = now[3], now[7]
        name = "the picture after press %d" % (n + 1)
        seen.append(demo.check_texts(name, demo.next(name)))
    return "3 x S1, 2 x S2. The second line: %s" % ", ".join(seen)


# Labels in the program, and the instructions from there until the IRQ
BOTH = [("last_pixel", 2), ("not_shown", 3), ("send_window", 3), ("send_frame", 2), ("send_row", 30), ("send_row", 811)]
MOMENTS = [("draw_cpu", 1), ("wave", 3), ("sine", 5), ("middle", 4), ("join_rows", 6), ("sums_16", 9), ("next_point", 1), ("next_point", 12),
           ("next_point", 16), ("next_point", 24), ("next_point", 40), ("next_point", 70)] + BOTH, \
          [("draw_unit", 2), ("draw_unit", 7), ("draw_unit", 14), ("draw_unit", 20), ("draw_unit", 25), ("unit_point", 5), ("unit_point", 7),
           ("unit_point", 8), ("unit_point", 9), ("unit_point", 12), ("unit_point", 14), ("unit_last", 1), ("unit_last", 2)] + BOTH


def moments(demo):
    """The PC tool can send IRQ and NMI to a CPU that stands still. So the place is exact."""
    demo.next("picture 1")
    seen, places_ = set(), set()

    def interrupt(send):
        state = demo.link.state()
        seen.add(state.flags >> 4 & 3)  # the sizes of A and of X, Y
        places_.add(state.pc)
        send()

    def steps(count):
        demo.link.step(count)
        for _ in range(200):
            demo.port.sleep(0.002)
            if not demo.link.state().running:
                return
        raise RuntimeError("the steps do not end")

    some = MOMENTS[demo.method]
    for number, (label, moment) in enumerate(some):
        demo.set(math=demo.model.math + (demo.model.math + 1 + demo.method & 1), object=number & 1)
        demo.code_stop(label)
        demo.go()
        steps(moment)
        interrupt(demo.link.irq)
        steps(1 + number % 5)
        interrupt(demo.link.nmi)
        demo.code_stop(None)
        state = demo.go()
        drawn = demo.model.next()
        demo.model.math += 1            # they count for the next picture
        demo.model.object += 1
        demo.count += 1
        demo.last = state.clocks
        name = "IRQ %d instructions after %s" % (moment, label)
        demo.compare(name, drawn)
        if number % 5 == 0:
            demo.check_texts(name, drawn)
        if number % 6 == 1:             # the other method makes the other object
            demo.next("the picture after " + name)
    if len(seen) < 2 + (demo.method == CPU):
        raise RuntimeError("the moments do not have all sizes of A and X: %s" % seen)
    return "%d x IRQ and NMI at %d places, with 8 and 32 bit registers" % (len(some), len(places_))


def auto(demo):
    """The method changes when LEFT is 0. At full speed, then at the exact picture. After S1 the method stays."""
    if demo.next("picture 1").left != TIME[UNIT] - 1:
        raise Wrong("the wrong time until the first change")
    demo.set(left=8)
    demo.stop_at(None)
    demo.link.run()
    demo.port.sleep(6)
    seen = [after_run(demo, "at full speed")]
    if demo.model.flip != 2 or demo.model.with_unit():
        raise Wrong("the CPU does not work after the change")
    demo.set(left=1)
    for n in range(3):
        name = "picture %d at the change" % n
        seen.append(demo.check_texts(name, demo.next(name)))
    if demo.model.left != TIME[UNIT] - 2:
        raise Wrong("the wrong time until the next change")
    demo.set(math=1, left=1)            # as after S1
    for n in range(3):
        name = "picture %d after S1" % n
        seen.append(demo.check_texts(name, demo.next(name)))
    return "the second line: " + ", ".join(seen)


def no_unit(demo):
    """The texts at the start and after S1."""
    seen = []
    for ring in 0, 1:
        name = "picture %d" % (ring + 1)
        seen.append(demo.check_texts(name, demo.next(name)))
        demo.set(math=1, object=1, left=0)
    return "the text LCD shows: %s, and after S1: %s" % tuple(seen)


def reset(demo):
    """The reset comes while the unit works. The program must start as after the first load."""
    demo.next("picture 1")
    for moment in 5, 9, 10:
        demo.set(object=1)
        demo.code_stop("unit_point")
        demo.go()
        demo.code_stop(None)
        demo.link.step(moment)
        demo.port.sleep(0.002)
        demo.link.reset()
        demo.link.stop()
        demo.count = 0
        demo.after_reset()
        for n in 1, 2:
            name = "picture %d after the reset" % n
            demo.check_texts(name, demo.next(name))
    return "3 resets, 2 pictures after each"


def shown(demo, ring, count, later):
    """Run at full speed and look at each second screen: {number of the screen: number of the picture}.
    later: 1 = begin one screen later. Each screen must be exactly one picture."""
    demo.next("picture 1")
    demo.set(object=ring, math=1 if demo.method == CPU else 2)
    before = demo.next("picture 2")     # with the text for this object. It is on the screen now
    demo.stop_at(None)
    model = copy.copy(demo.model)
    demo.link.run()
    # Not at the end of a screen: fast_main.cpp can count it up to 527 clocks late.
    demo.port.sleep((later * SCREEN + 5000.5) / demo.port.CLOCKS)
    waiting, found, phase = [(before.pictures, before.picture())], {}, set()
    for _ in range(count):
        screen = demo.port.frame()
        clocks = demo.port.clocks()
        phase.add(clocks % SCREEN)
        while waiting[-1][0] < waiting[0][0] + 4:
            drawn = model.next()
            waiting.append((drawn.pictures, drawn.picture()))
        wrong = [len(run_lcd_tb.window_errors(screen, picture)) for _, picture in waiting]
        if 0 not in wrong:
            raise Wrong("screen %d is not one complete picture: %s" % (clocks // SCREEN, ", ".join(
                "%d dots are not of picture %d" % (dots, number) for dots, (number, _) in zip(wrong, waiting))))
        at = wrong.index(0)
        found[clocks // SCREEN] = waiting[at][0]
        waiting = waiting[at:]
    if len(phase) > 1:
        raise RuntimeError("a screen does not have %d clocks" % SCREEN)
    return found


def screens(demo, ring, count):
    """port.frame() can read only each second screen. So the same run comes two times: the second time
    it reads the screens between. The simulation gives the same run each time."""
    found = shown(demo, ring, count, 0)
    again = Demo(demo.folder, demo.change, demo.method)
    try:
        found.update(shown(again, ring, count, 1))
    finally:
        again.port.end()
    numbers = sorted(found)
    if numbers != list(range(numbers[0], numbers[0] + 2 * count)):
        raise RuntimeError("a screen is missing: %s" % numbers)
    # The first picture and the last one are not complete in this list.
    stay = [(picture, len(list(group))) for picture, group in itertools.groupby(found[n] for n in numbers)][1:-1]
    order = [picture for picture, _ in stay]
    if order != list(range(order[0], order[0] + len(order))):
        raise Wrong("pictures are missing or in the wrong order: %s" % order)
    rate = CLOCK * len(stay) / (sum(n for _, n in stay) * SCREEN)
    note = "%d screens, each is one picture. %d pictures stay %s: %.2f pictures each second" % (
        len(numbers), len(stay), " or ".join("%d screen%s" % (n, "s" * (n > 1)) for n in sorted({n for _, n in stay})), rate)
    if any(n not in STAY[demo.method] for _, n in stay):
        raise Wrong(note)
    return note


def rate(demo, ring, method, seconds):
    """Pictures each second at full speed, from the angles 0, 0, 0. The texts must show this number, rounded."""
    demo.next("picture 1")
    demo.set(object=ring, math=1 if method == CPU else 2)
    demo.next("picture 2")
    demo.set(a=0, b=0, c=0)
    begin, first = demo.last, demo.model.pictures
    demo.stop_at(None)
    demo.link.run()
    demo.port.sleep(seconds * CLOCK / demo.port.CLOCKS)
    name = "%s, %s at full speed" % (OBJECTS[ring], ("CPU", "unit")[method])
    line = after_run(demo, name)
    number = CLOCK * (demo.model.pictures - first) / (demo.last - begin)
    most = CLOCK / SCREEN               # the unit has a new picture on each screen: see the job "screens"
    if method == UNIT and abs(number / most - 1) < 0.03:
        number = most
    if not line.endswith(" %d/s" % round(number)):
        raise Wrong("%s: the text LCD says %s, but it is %.2f" % (name, line, number))
    if method == CPU and "x%.1f" % (most / number) not in METHOD_TEXTS[2]:
        raise Wrong("the unit is %.2f times as fast" % (most / number))
    if abs(TIME[method] / number - 4) > 0.1:
        raise Wrong("the method changes after %.2f seconds, not 4" % (TIME[method] / number))
    return "%d pictures from the angles 0, 0, 0: %.2f each second. The text LCD says: %s" % (demo.model.pictures - first, number, line)


def clocks(demo):
    """The clocks in the serial text. Also the time from one start of the SPI port to the next one: sty 0x8003."""
    demo.next("picture 1")
    demo.link.poll()
    text = demo.text.decode("latin-1")
    if any(len(line) > 78 for line in re.split("[\r\n]+", text)) or text.count("\n") > 9:
        raise Wrong("the serial text does not fit on page 2")
    if "about 29 with the CPU alone, 60.7 with" not in text or " 29/s" not in METHOD_TEXTS[0]:
        raise Wrong("the serial text has a wrong speed")
    for ring in 0, 1:
        for method in UNIT, CPU:
            demo.set(object=ring, math=1 if method == CPU else 2)
            for n in range(2):
                demo.next("work %d" % n)
    want = [sum(demo.draw[ring, method]) / 2 for ring in (0, 1) for method in (CPU, UNIT)]
    said = [int(n) for n in re.findall(r"(?:CPU|unit) (\d+)", text)]
    if len(said) != 4 or any(abs(a / b - 1) > 0.01 for a, b in zip(said, want)):
        raise Wrong("the serial text says %s, not %s" % (said, ["%.0f" % v for v in want]))
    row = demo.labels["send_row"]       # beq to the 4 black pixels. The listing can show the load before it in the macro
    row += 0 if demo.memory[row] == 0xF0 else 3
    black = row + 2 + demo.memory[row + 1]
    demo.stop_at(None)
    for slot, address in enumerate((black, black + 3)):
        demo.link.breakpoint(slot, monitor.CODE, address)
    one, two = demo.go(), demo.go()
    gap = two.clocks - one.clocks
    if (one.pc, two.pc) != (black, black + 3) or gap <= BYTE:
        raise Wrong("only %d clocks from one pixel to the next" % gap)
    return "the serial text is right. %d clocks between two black pixels. %s" % (gap, demo.times())


# (what is wrong, the job that must find it, its arguments, the change)
UNITS, CPUS = (angles, (3, (UNIT,), (1, 0))), (angles, (3, (CPU,), (1, 0)))
DEFECTS = [
    ("unit: a wrong center, half a pixel", UNITS, [("LDC c0,q30(DISTANCE/2)", "LDC c0,q30(DISTANCE/2 + 1/64)")]),
    ("unit: no sign for the coordinates", UNITS, [("LDC e,q30(255/256)", "LDC e,0")]),
    ("unit: a coordinate loses its last digit", UNITS, [("NUMBER   = 0x7f800000", "NUMBER   = 0x7e000000")]),
    ("unit: a wrong depth", UNITS, [("LDC c1,q30(DISTANCE)", "LDC c1,q30(DISTANCE + 1/32)")]),
    ("unit: only one step for 1 / z", UNITS, [("  MULU e,z,inv,31; SUB e,zero,e; MULU inv,inv,e,31\n  MULU b", "  MULU b")]),
    ("unit: the CPU sends the next point too early", UNITS, [("  ldx UNIT_DATA          ; the result of this one. This read waits for the end of the program\n  sta UNIT_DATA ",
                                                             "  sta UNIT_DATA\n  ldx UNIT_DATA ")]),
    ("unit: the last point is missing", UNITS, [("  ldx UNIT_DATA\n  draw_result\n  rts", "  rts")]),
    ("the program does not wait for the screen", (screens, (0, 6)), [("  bne not_shown\n", "")]),
    ("the mode with one picture, 0x32", (screens, (0, 6)), [("  lda.b #0xf2\n", "  lda.b #0x32\n")]),
    ("the work with the unit needs more than 1 screen", (screens, (0, 6)), [("\npicture:\n", "\npicture:\n  ldx.l #30000\nslow:\n  dex\n  bne slow\n")]),
    ("the LCD keeps the old picture", (start, ()), [("  bne clear_lcd\n", "")]),
    ("the picture in RAM is not cleared at the start", (angles, (1,)), [("  bpl clear_frame\n", "")]),
    ("the picture in RAM is not cleared after it is sent", (angles, (2,)), [("  stz FRAME+at,x\n", "")]),
    ("a variable is not set after a reset", (angles, (1,)), [("  stz ANGLE_C\n", "")]),
    ("the ID of the unit comes after a register that can be 0x31", (no_unit, ()), [
        NO_UNIT, ("  lda SPI_DIV_0\n", "  lda.b #0x31\n  sta SPI_TX_0\n  lda SPI_TX_0\n")]),
    ("the method also changes after S1", (auto, ()), [("  bne method_known       ; the user has pressed S1\n", "")]),
    ("CPU: one number of the matrix has a wrong sign", (angles, (8, (CPU,), (1, 0))), [("  sub(PMM+COS)\n  add(PMP+COS)\n  sta ROW_Y+8", "  add(PMM+COS)\n  add(PMP+COS)\n  sta ROW_Y+8")]),
    ("CPU: the sine has no sign", CPUS, [("  bit SIGN\n", "  lda.l #0\n")]),
    ("CPU: a turn uses 3 of 4 digits", CPUS, [("  adc PLACES_0,y\n", "")]),
    ("CPU: the depth in the division is wrong", CPUS, [("  lda log_depth-NEAR-NEAR,x\n", "  lda log_depth-NEAR-NEAR+64,x\n")]),
    ("a far point covers a near one", UNITS, [("  cmp FRAME,x            ; keep the nearer color\n  bcc hidden\n", "")]),
    ("a handler changes A", (moments, ()), [("  inc MATH\n", "  inc MATH\n  lda MATH\n")]),
    ("the SPI clock is too slow: starts are lost", UNITS, [("  ldy.l #2\n", "  ldy.l #0x00010002\n")]),
]


def main():
    if sys.argv[1:2] in (["-h"], ["--help"]):
        sys.exit(__doc__)
    wanted = " ".join(sys.argv[1:])
    # (text of the line, function, its arguments after the demo, change of the program, method). The most important first
    jobs = [("tables   made by the tools", tables, ()),
            ("places   against floating point", places, (40,)),
            ("screens  cube, unit", screens, (0, 12)),
            ("screens  ring, unit", screens, (1, 12)),
            ("screens  cube, CPU", screens, (0, 12), None, CPU),
            ("screens  ring, CPU", screens, (1, 12), None, CPU),
            ("angles   both objects and methods", angles, (32,)),
            ("moments  S1 and S2, unit", moments, ()),
            ("moments  S1 and S2, CPU", moments, (), None, CPU),
            ("auto     the method changes alone", auto, ()),
            ("speed    cube, CPU, 4 seconds", rate, (0, CPU, 4), None, CPU),
            ("speed    ring, CPU, 4 seconds", rate, (1, CPU, 4), None, CPU),
            ("speed    cube, unit", rate, (0, UNIT, 1)),
            ("speed    ring, unit", rate, (1, UNIT, 1)),
            ("clocks   in the serial text", clocks, ()),
            ("start    with an old picture in the LCD", start, ()),
            ("buttons  S1 and S2", buttons, ()),
            ("no unit  the CPU does the math", no_unit, (), [NO_UNIT]),
            ("reset    while the unit works", reset, ())]
    jobs = [(*job, *(None, UNIT)[len(job) - 3:], False) for job in jobs]
    jobs += [("defect   " + name, *job, change, UNIT, True) for name, job, change in DEFECTS]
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
                demo = Demo(folder, change, method, function is not start)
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
    with Pool(3) as pool:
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
