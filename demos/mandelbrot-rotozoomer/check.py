#!/usr/bin/env python3
"""Test mandelbrot_rotozoomer.asm in the simulation. No board.

  python -B check.py             everything
  python -B check.py <text>      only jobs with this text in their line

  tables     the .inc files are the output of make_tables.py
  set        the picture of the LCD against a direct calculation of the Mandelbrot set. No simulation
  start      an old picture is in the LCD: it must go away, and no wrong color may come
  pictures   the first pictures, one after the other. Also the clocks for a picture
  edges      special numbers for zoom and turn: the edges of the texture and of the number range
  buttons    S1 and S2 on the pins: other colors, other direction
  moments    IRQ and NMI at special instructions: A with 8 bits, decimal mode, between two stores
  screens    each screen while the program runs at full speed: no screen may have pixels of two
             pictures. It also counts how many screens each picture stays
  speed      many pictures without a stop, then a comparison. Clocks, serial port and text LCD
  defect     a planted defect in a copy of the program must be found

The real PC tool (tools/monitor.py) loads the program into the complete monitor design in Verilator.
Each comparison takes the picture for the HDMI encoder, all 6144 pixels, against the class Model
below. It calculates the row and the column in the texture for each pixel from its distance and its
angle. It does not use the one number for both, the map, the runs or the half turn of the program.
Exit code 0 only if all is right.

After a stop at the end of a picture, the screen goes on. At its next vertical blank the color LCD
shows the new picture, and port.frame() waits for a screen that starts after that.

The RAM of the simulation starts with 0, the RAM of a used board does not. So each job fills the 8 KB
with other bytes before the reset. The LCD has an old picture too.

Needs OSS CAD Suite, g++ (or SST_GXX) and naken_asm (or NAKEN_ASM), as tb/run_lcd_tb.py does. Works in
tangnano20k/tb/build/mandelbrot-rotozoomer and deletes it after a pass.
"""
import cmath
import itertools
import math
import os
import random
import re
import shutil
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
TB = os.path.join(os.path.dirname(os.path.dirname(HERE)), "tangnano20k", "tb")
WORK = os.path.join(TB, "build", "mandelbrot-rotozoomer")
sys.path[:0] = [TB, HERE]
import make_tables  # noqa: E402
import run_lcd_tb  # noqa: E402  (also sets the paths of the modules below)
import monitor  # noqa: E402
import run_cpu_tests  # noqa: E402
import run_monitor_tb  # noqa: E402
from lcd_models import wide  # noqa: E402
from make_tables import HEIGHT, LEVELS, WIDTH  # noqa: E402
from sim_link import FastLink, verilate  # noqa: E402
from slots import Pool  # noqa: E402

NAME = "mandelbrot_rotozoomer.asm"
MASK = 0xFFFFFFFF
ZOOMED, STEPS, SPIN = 0x20, 0x24, 0x28  # addresses of variables in the program, up to TURN
FILTER = 0x48                           # the program writes it first in each picture
CLOCK = 27000000
SCREEN = 1440 * 741 * 5 // 12           # clocks for one screen: 1440 x 741 dots at 64.8 MHz
STAY = 2                                # each picture stays so many screens
MARGIN = 0.02                           # so much of this time must be free
BYTE = 19                               # clocks for one byte on the SPI port
OLD_RAM = random.Random(65832).randbytes(0x2000)  # the same bytes in each run
# The memory of the LCD keeps the picture of the program before. In the simulation it starts with 0.
OLD_PICTURE = ("rtl/lcd_ssd1331.v", "memory[n] = 0;", "memory[n] = n * 37 + 85;")
OLD = [((n % 2048) * 37 + 85 & 255) * 0x101 for n in range(6144)]
BLACK = [run_lcd_tb.BLACK] * 6144


def pixels(function):
    return [function(x, y) for y in range(HEIGHT) for x in range(WIDTH)]


class Model:
    """What the program must do. steps: 16 bits after the point. spin: 2^32 = one turn."""
    FILTERS = 0xFF, 0xFC, 0x1F, 0xE3
    TEXTURES = PLACES = None            # main() sets them: they take some seconds

    def __init__(self):
        self.zoomed = self.steps = self.spin = self.colors = self.turn = 0

    def picture(self):
        """6144 colors, RGB 5 6 5."""
        part = (self.steps & 0xFFFF) / 0x10000
        moved = [(math.floor(part * level.rows), math.floor(self.spin / 2 ** 32 * level.columns - part * level.shift))
                 for level in LEVELS]
        color = self.FILTERS[self.colors & 3]
        out = []
        for number, row, column in self.PLACES:
            level = LEVELS[number]
            # After ROWS rows, the same picture comes again, turned by SHIFT columns.
            step, row = divmod(row + moved[number][0], level.rows)
            out.append(wide(self.TEXTURES[number][row][(column + moved[number][1] + step * level.shift) % level.columns] & color))
        return out

    def next(self):
        self.spin = self.spin + make_tables.SPINS[self.turn & 1] & MASK
        self.steps = self.steps + make_tables.ZOOM_STEP & MASK
        self.zoomed = (self.zoomed + make_tables.DECADE) % 100000000

    def variables(self):
        return [int(str(self.zoomed), 16), self.steps, self.spin, self.colors, self.turn]


class Wrong(Exception):
    """The program does not do what the model does."""


class Demo:
    """The program in the simulated design. It stops each time it has a complete picture."""

    def __init__(self, folder, change=None, begin=True):
        self.folder, self.change = folder, change
        text = run_cpu_tests.read(os.path.join(HERE, NAME))
        for old, new in change or ():
            assert text.count(old) == 1, old
            text = text.replace(old, new)
        source = os.path.join(folder, NAME)
        run_cpu_tests.write(source, text)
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
        self.count = 0                  # complete pictures
        self.last, self.work = 0, []
        if begin:
            self.stop_at(ZOOMED)
            self.go()                   # the first write clears the counter

    def stop_at(self, address):
        self.link.breakpoint(0, monitor.OFF if address is None else monitor.WRITE, address or 0)

    def go(self):
        """Run until the breakpoint."""
        self.link.run()
        for _ in range(80):
            self.port.sleep(0.05)
            state = self.link.state()
            if state.status == monitor.BREAK:
                return state
        raise Wrong("the program does not end its picture")

    def compare(self, name, picture):
        """The variables, which are for the next picture, and all pixels."""
        data = self.link.read(ZOOMED, 20)
        values = [int.from_bytes(data[n:n + 4], "little") for n in range(0, 20, 4)]
        if values != self.model.variables():
            raise Wrong("%s: the variables are %s, not %s" % (
                name, ["%08x" % v for v in values], ["%08x" % v for v in self.model.variables()]))
        wrong = run_lcd_tb.window_errors(self.port.frame(), picture)
        if wrong:
            raise Wrong("%s: %d of %d dots wrong, first at %d, %d" % (
                name, len(wrong), run_lcd_tb.WINDOW_W * run_lcd_tb.WINDOW_H, *wrong[0]))

    def next(self, name):
        """The next picture, and its comparison. The program stood still at the end of the picture before,
        so that one is on the screen, and the program does not wait. So the clocks from stop to stop are
        its work: they have only one pass of the loop that waits."""
        state = self.go()
        self.ended(name, state)

    def ended(self, name, state):
        picture = self.model.picture()
        self.model.next()
        self.count += 1
        self.compare(name, picture)
        if self.count > 1:
            self.work.append(state.clocks - self.last)
            if self.work[-1] > STAY * SCREEN * (1 - MARGIN):
                raise Wrong("%s: %d clocks, too slow for %d screens" % (name, self.work[-1], STAY))
        self.last = state.clocks

    def times(self):
        return "%d to %d clocks for a picture, %.1f %% of %d screens free" % (
            min(self.work), max(self.work), 100 - 100 * max(self.work) / (STAY * SCREEN), STAY)

    def set(self, zoomed, steps, spin):
        """Other values for the next picture."""
        self.model.zoomed, self.model.steps, self.model.spin = zoomed, steps, spin
        self.link.write(ZOOMED, b"".join(v.to_bytes(4, "little") for v in self.model.variables()[:3]))


def start(demo):
    """Each second screen from the start on. First the old picture, then a part of it is black, then all is
    black, then the first picture. No other color may come."""
    demo.stop_at(ZOOMED)
    demo.go()                           # the first write clears the counter
    first = demo.model.picture()
    demo.link.run()
    seen = []
    for _ in range(40):
        screen = demo.port.frame()
        if not run_lcd_tb.window_errors(screen, BLACK):
            kind = "black"
        elif not run_lcd_tb.window_errors(screen, first):
            kind = "the first picture"
        else:
            other = set(run_lcd_tb.window_errors(screen, OLD)) & set(run_lcd_tb.window_errors(screen, BLACK))
            if other or "black" in seen:
                raise Wrong("a screen has %d dots with a wrong color after %s" % (len(other), seen))
            kind = "old"
        if kind not in seen:
            seen.append(kind)
        if kind == "the first picture":
            break
    if seen[-2:] != ["black", "the first picture"]:
        raise Wrong("the screens show %s" % seen)
    demo.ended("picture 1", demo.link.state())      # it stands at the end of picture 1
    demo.next("picture 2")              # it is in the other half of the memory
    demo.next("picture 3")
    return "the screens show: " + ", ".join(seen)


def pictures(demo, count):
    for n in range(count):
        demo.next("picture %d" % (n + 1))
    return "%d pictures, %s, mean %.0f" % (count, demo.times(), sum(demo.work) / len(demo.work))


# Zoom counter, steps (16 bits after the point), turn
EDGES = [(0, 0, 0), (99999999, 0x0000FFFF, 0xFFFFFFFF), (99999994, 0xFFFFFFFF, 0), (9999, 0x00010000, 0x80000000),
         (12345678, 0x7FFF07FF, 0x7FFFFFFF), (90909090, 0x00000800, 0x007FFFFF), (1, 0x0000F800, 0x00800000), (99994, 0x0000F7FF, 0xFF800000),
         (5000, 0x55558000, 0x40000000), (95959595, 0xAAAA7FFF, 0xC0000001), (31415926, 0x1234ABCD, 0xDEADBEEF), (27182818, 0x00000001, 1)]


def edges(demo, first):
    demo.next("picture 1")
    for zoomed, steps, spin in EDGES[first::2]:
        demo.set(zoomed, steps, spin)
        demo.next("steps %08x, turn %08x" % (steps, spin))
    return "%d pictures, %s" % (demo.count, demo.times())


def buttons(demo):
    """Press the buttons in the middle of a picture. The colors change from the next picture on, the
    direction from the end of this picture on."""
    demo.next("picture 1")
    for n, (s1, s2) in enumerate(((1, 0), (0, 1), (1, 0), (1, 0), (0, 1), (1, 1))):
        demo.link.run()
        demo.port.sleep(0.3)
        demo.port.buttons(s1, s2)
        demo.port.sleep(0.3)
        demo.port.buttons(0, 0)
        demo.port.sleep(0.6)
        state = demo.link.state()
        if state.status != monitor.BREAK:
            raise Wrong("press %d: no complete picture" % (n + 1))
        picture = demo.model.picture()  # with the old colors
        demo.model.colors += s1
        demo.model.turn += s2
        demo.model.next()
        demo.count += 1
        demo.last = state.clocks
        demo.compare("press %d" % (n + 1), picture)
        demo.next("the picture after press %d" % (n + 1))
    return "4 x S1, 3 x S2, %d pictures" % demo.count


# Instructions from the start of a picture until the IRQ. The NMI comes some instructions later.
MOMENTS = 3, 60, 151, 252, 700, 1100, 1530, 1715, 1717, 1719, 5001, 40002


def moments(demo):
    """The PC tool can send IRQ and NMI to a CPU that stands still. So the place is exact."""
    demo.next("picture 1")
    seen = set()

    def interrupt(name):
        state = demo.link.state()
        for bit, letter in ((3, "decimal"), (5, "8 bit A")):
            if state.flags >> bit & 1:
                seen.add(letter)
        seen.add(state.pc)
        (demo.link.irq if name == "IRQ" else demo.link.nmi)()

    def steps(count):
        demo.link.step(count)
        for _ in range(200):
            demo.port.sleep(0.02)
            if not demo.link.state().running:
                return
        raise RuntimeError("the steps do not end")

    for number, moment in enumerate(MOMENTS):
        demo.stop_at(FILTER)            # the colors of this picture are read
        demo.go()
        steps(moment)
        interrupt("IRQ")
        steps(1 + number % 5)
        interrupt("NMI")
        demo.stop_at(ZOOMED)
        state = demo.go()
        picture = demo.model.picture()
        demo.model.colors += 1
        demo.model.turn += 1
        demo.model.next()
        demo.count += 1
        demo.compare("IRQ after %d instructions" % moment, picture)
        demo.last = state.clocks
    # The end of a picture: the turn is written, then decimal mode begins.
    for number in range(9):
        demo.stop_at(SPIN)
        demo.go()
        steps(number + 1)
        interrupt("IRQ")
        demo.link.nmi()
        demo.stop_at(ZOOMED)
        demo.go()
        picture = demo.model.picture()
        demo.model.next()               # the turn is done: S2 is for the next picture
        demo.model.colors += 1
        demo.model.turn += 1
        demo.count += 1
        demo.compare("IRQ %d instructions after the turn" % (number + 1), picture)
    if not {"decimal", "8 bit A"} <= seen:
        raise RuntimeError("the moments do not have all modes: %s" % seen)
    return "%d x IRQ and NMI at %d places, also with 8 bit A and in decimal mode" % (len(MOMENTS) + 9, len(seen) - 2)


def shown(demo, count, later):
    """Run at full speed and look at each second screen: {number of the screen: picture of the model}.
    later: 1 = begin one screen later. Each screen must be exactly one picture."""
    demo.next("picture 1")
    demo.stop_at(None)
    demo.link.run()
    model = Model()
    # Not at the end of a screen: fast_main.cpp can count it up to 527 clocks late.
    demo.port.sleep((later * SCREEN + 5000.5) / demo.port.CLOCKS)
    waiting, found, phase = [(1, model.picture())], {}, set()
    for _ in range(count):
        screen = demo.port.frame()
        clocks = demo.port.clocks()
        phase.add(clocks % SCREEN)
        while len(waiting) < 4:         # the picture of the last screen, and the next 3
            model.next()
            waiting.append((waiting[-1][0] + 1, model.picture()))
        wrong = [len(run_lcd_tb.window_errors(screen, picture)) for _, picture in waiting]
        if 0 not in wrong:
            raise Wrong("screen %d is not one complete picture: %s" % (clocks // SCREEN, ", ".join(
                "%d dots are not of picture %d" % (dots, number) for dots, (number, _) in zip(wrong, waiting))))
        del waiting[:wrong.index(0)]
        found[clocks // SCREEN] = waiting[0][0]
    if len(phase) > 1:
        raise RuntimeError("a screen does not have %d clocks" % SCREEN)
    return found


def screens(demo, count):
    """port.frame() can read only each second screen. So the same run comes two times: the second time
    it reads the screens between. The simulation gives the same run each time."""
    found = shown(demo, count, 0)
    again = Demo(demo.folder, demo.change)
    try:
        found.update(shown(again, count, 1))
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
    total = sum(n for _, n in stay)
    note = "%d screens, each is one picture. %d pictures stay %s screens: %.2f pictures each second" % (
        len(numbers), len(stay), " or ".join(map(str, sorted({n for _, n in stay}))), CLOCK * len(stay) / (total * SCREEN))
    if any(n != STAY for _, n in stay):
        raise Wrong(note)
    return note


def speed(demo, seconds):
    demo.next("picture 1")
    first = demo.last
    demo.stop_at(None)
    demo.link.run()
    demo.port.sleep(seconds)
    demo.stop_at(ZOOMED)
    state = demo.go()
    count = int("%x" % int.from_bytes(demo.link.read(ZOOMED, 4), "little")) // make_tables.DECADE
    while demo.count < count:
        picture = demo.model.picture()
        demo.model.next()
        demo.count += 1
    demo.compare("picture %d" % count, picture)
    demo.link.poll()
    text = demo.text.decode("latin-1")
    # The texts have the zoom of the picture that is on the LCD now.
    number = "%09.3f" % ((count - 1) * make_tables.DECADE / 1000)
    if not text.endswith("\rzoom 10^" + number) or "does NOT calculate the set" not in text:
        raise Wrong("the serial port sent %r, not %s" % (text[-40:], number))
    if "zoom of %.4f and a turn of %.2f degrees" % (abs(make_tables.RHO), 360 * make_tables.TURN) not in text:
        raise Wrong("the serial text has a wrong step")
    if any(len(line) > 78 for line in re.split("[\r\n]+", text)) or text.count("\n") > 9:
        raise Wrong("the serial text does not fit on page 2")
    clocks = (state.clocks - first) / (count - 1)
    rate = "%.1f pictures" % (CLOCK / clocks)
    lines = run_lcd_tb.lcd_lines(demo.port.frame())
    want = ["MANDELBROT ROTOZOOM", "zoom 10^" + number, rate + "/second", "S1 color    S2 turn"]
    if lines != want:
        raise Wrong("the text LCD shows %s, not %s" % (lines, want))
    if rate + " each second" not in text:
        raise Wrong("the serial text does not say " + rate)
    # The time from one start of the SPI port to the next one, in the loop of the upper half.
    stores = [a for a in sorted(demo.memory) if [demo.memory.get(a + n) for n in range(3)] == [0x8D, 0x01, 0x80]][:4]
    demo.stop_at(FILTER)
    demo.go()
    demo.stop_at(None)
    for slot, address in enumerate(stores):
        demo.link.breakpoint(slot, monitor.CODE, address)
    times = [demo.go().clocks for _ in range(5)]
    gaps = [b - a for a, b in zip(times, times[1:])]
    if min(gaps) <= BYTE:
        raise Wrong("only %d clocks from pixel to pixel" % min(gaps))
    return ("%d pictures, %.0f clocks for each, with the wait: %.2f each second. %.1f steps of zoom, %.1f turns of the numbers. "
            "From pixel to pixel %s clocks, mean %.1f" % (
                count, clocks, CLOCK / clocks, count * make_tables.ZOOM_STEP / 65536, count * make_tables.SPINS[0] / 2 ** 32,
                gaps, sum(gaps) / 4))


# (what is wrong, the job that must find it, its arguments, the change)
FIRST, FULL_SPEED = (pictures, (3,)), (screens, (8,))
DEFECTS = [
    ("the LCD keeps the old picture", (start, ()), [("  bne clear\n", "")]),
    ("the mode changes before the LCD is black", (start, ()), [("0xa0, 0x32, ", "0xa0, 0xf2, ")]),
    ("the SPI clock is too slow: starts are lost", FIRST, [("  stz SPI_DIV_0  ", "  lda.b #3\n  sta SPI_DIV_0  ")]),
    ("the lower half has no half turn", FIRST, [("  eor halves,x\n", "")]),
    ("a pixel comes from the pointer of its neighbor", FIRST, [("  lda (P),y              ;", "  lda (P+2),y            ;")]),
    ("one step of the zoom has no turn", (edges, (1,)), [("  adc COLUMN             ; COLUMN", "  lda COLUMN             ; COLUMN")]),
    ("no AND at the edge of the texture", (edges, (1,)), [("  lda map+4,x\n  adc OFFSET\n  and MASK\n", "  lda map+4,x\n  adc OFFSET\n")]),
    ("the small textures turn as the large one", FIRST, [("  lsr COLUMN\n", "")]),
    ("a variable is not set after a reset", FIRST, [("  stz SPIN\n", "")]),
    ("a handler changes A", (moments, ()), [("  inc COLORS\n", "  inc COLORS\n  lda COLORS\n")]),
    ("the program does not wait for the screen", FULL_SPEED, [("  bne not_shown\n", "")]),
    ("the mode with one picture, 0x32", FULL_SPEED, [("  lda.b #0xf2\n", "  lda.b #0x32\n")]),
    ("the work needs more than 2 screens", FULL_SPEED, [("\npicture:\n", "\npicture:\n  ldx.l #30000\nslow:\n  dex\n  bne slow\n")]),
]


def tables():
    for name, text in make_tables.files().items():
        if run_cpu_tests.read(os.path.join(HERE, name)) != text:
            raise Wrong(name + " is not the output of make_tables.py")
    decade = make_tables.ZOOM_STEP / 65536 * make_tables.ZOOM / math.log(10) * 1000
    if abs(decade / make_tables.DECADE - 1) > 1e-4:
        raise Wrong("the number of the zoom is wrong: 10^%.6f for each picture" % (decade / 1000))
    if [level.number(0, 0) for level in LEVELS] != [0] * 5 or Model.TEXTURES[0][0][0] != 0:
        raise Wrong("the byte at 0x4000 must be black")
    return "texture.inc and tables.inc"


# ---- The Mandelbrot set, calculated for each pixel ----

def distance(offset):
    """As make_tables.distance, for each size of offset down to 1e-300: it calculates with the difference to the
    orbit of C, which stays at one point after 4 steps. So the few bits of C are enough."""
    orbit = [0]
    for _ in range(4):
        orbit.append(orbit[-1] ** 2 + make_tables.C)
    z = small = d = 0
    for n in range(2000):
        d = 2 * z * d + 1
        small = (2 * orbit[min(n, 4)] + small) * small + offset
        z = orbit[min(n + 1, 4)] + small
        if z.real * z.real + z.imag * z.imag > 1e12:
            return 2 * abs(z) * math.log(abs(z)) / abs(d) / abs(offset)
    return 0


def direct(depth, turn, each):
    """The LCD, calculated from the set: 10^-depth is 64 pixels. Only one of `each` pixels. Each pixel takes points from a field as
    large as for a byte of the texture, but around its own middle."""
    def color(x, y):
        level = LEVELS[make_tables.level_of(x, y)]
        middle = complex(x - (WIDTH - 1) / 2, y - (HEIGHT - 1) / 2) * cmath.exp(2j * math.pi * turn) / 64
        total = [0, 0, 0]
        places = [((n + 0.5) / make_tables.SAMPLES - 0.5) * make_tables.BLUR * 2 * math.pi / level.columns for n in range(make_tables.SAMPLES)]
        for a in places:
            for b in places:
                near = distance(10 ** -depth * middle * cmath.exp(complex(-a, b)))
                total = [p + q for p, q in zip(total, make_tables.light(near))]
        return make_tables.byte([p / make_tables.SAMPLES ** 2 for p in total])
    return [color(n % WIDTH, n // WIDTH) for n in range(0, WIDTH * HEIGHT, each)]


def difference(one, two):
    """% of the pixels where a color is more than one step of 8 (red, green) or 4 (blue) away, and the mean
    difference of a color, % of full light."""
    def parts(c):
        return (c >> 5) / 7, (c >> 2 & 7) / 7, (c & 3) / 3
    pairs = [[abs(p - q) for p, q in zip(parts(a), parts(b))] for a, b in zip(one, two)]
    far = sum(max(r, g) > 1.5 / 7 or b > 1.5 / 3 for r, g, b in pairs)
    return 100 * far / len(pairs), 100 * sum(map(sum, pairs)) / 3 / len(pairs)


SET = 1, 2, 3, 6, 100                   # the corner of the LCD is about 10^-n away from C


def against_the_set(each):
    """For one of `each` pixels, at each depth: the LCD and the set at this zoom. And the set at this zoom and at the last one: that is
    the error of the statement "it looks the same again"."""
    note = []
    lcd = Model()
    lcd.steps, lcd.spin = 0x6000, 0x15000000
    want = []
    for number, row, column in Model.PLACES:
        level = LEVELS[number]
        part = lcd.steps / 65536
        step, row = divmod(row + math.floor(part * level.rows), level.rows)
        column += math.floor(lcd.spin / 2 ** 32 * level.columns - part * level.shift) + step * level.shift
        want.append(Model.TEXTURES[number][row][column % level.columns])
    pictures = {}
    for depth in SET:
        # The steps from START to this depth are not a whole number. Take the depth next to it that fits.
        whole = round((depth * math.log(10) + math.log(make_tables.START)) / make_tables.ZOOM - part)
        exact = (-math.log(make_tables.START) + (whole + part) * make_tables.ZOOM) / math.log(10)
        turn = make_tables.ORIGIN + lcd.spin / 2 ** 32 - (whole + part) * make_tables.TURN
        pictures[depth] = direct(exact, turn, each)
    for depth in SET:
        far, mean = difference(want[::each], pictures[depth])
        far_set, mean_set = difference(pictures[SET[-1]], pictures[depth])
        note.append("10^-%d: LCD %.1f %% (mean %.1f %%), set %.1f %% (mean %.1f %%)" % (depth, far, mean, far_set, mean_set))
        if depth >= 3 and (far > 10 or far_set > 4):
            raise Wrong("too far from the set: " + note[-1])
    return "pixels with another color. " + ". ".join(note)


def main():
    if sys.argv[1:2] in (["-h"], ["--help"]):
        sys.exit(__doc__)
    wanted = " ".join(sys.argv[1:])
    # (text of the line, function, its arguments after the demo, change of the program)
    jobs = [("tables   made by make_tables.py", tables, (), None),
            ("set      against a direct calculation", against_the_set, (11,), None),
            ("start    with an old picture in the LCD", start, (), None),
            ("pictures the first 8", pictures, (8,), None),
            ("edges    of the texture and the numbers", edges, (0,), None),
            ("edges    more", edges, (1,), None),
            ("buttons  S1 and S2", buttons, (), None),
            ("moments  IRQ and NMI", moments, (), None),
            ("screens  at full speed", screens, (24,), None),
            ("speed    without a stop", speed, (100,), None)]
    jobs += [("defect   " + name, *job, change) for name, job, change in DEFECTS]
    jobs = [job for job in jobs if wanted in job[0]]
    Model.TEXTURES = [level.texture() for level in LEVELS]
    Model.PLACES = pixels(lambda x, y: (make_tables.level_of(x, y), *LEVELS[make_tables.level_of(x, y)].place(x, y)))
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_monitor_tb.WORK = WORK
    run_cpu_tests.SRC = os.path.join(WORK, "cpu")
    run_cpu_tests.prepare_sources()
    # One design for all jobs. Each job gets a copy, because the picture is a file.
    design = run_monitor_tb.monitor_folder("design", run_monitor_tb.DEMO, OLD_PICTURE)
    verilate(design)

    def run(number, function, arguments, change):
        try:
            if function in (tables, against_the_set):
                return [], function(*arguments)
            folder = os.path.join(WORK, str(number))
            shutil.copytree(design, folder, ignore=shutil.ignore_patterns("obj", "*.cpp", "*.o"))
            demo = None
            try:
                demo = Demo(folder, change, function is not start)
                return [], function(demo, *arguments)
            finally:
                if demo:
                    demo.port.end()
        except Wrong as error:
            return [str(error)], ""
        except Exception as error:      # a job that breaks must not stop the others
            return None, "%s: %s" % (type(error).__name__, error)

    failures = 0
    with Pool(3) as pool:
        results = [pool.submit(run, n, *job[1:]) for n, job in enumerate(jobs)]
        for (name, _, _, change), result in zip(jobs, results):
            failed, note = result.result()
            # A defect counts only if a comparison found it, not if the run broke.
            good = failed is not None and bool(failed) == bool(change)
            failures += not good
            print("%s %s: %s" % ("PASS" if good else "FAIL", name, ("found: " if change and failed else "") + (
                failed[0] if failed else note)), flush=True)
    print("%d of %d jobs passed" % (len(jobs) - failures, len(jobs)))
    if not failures:
        shutil.rmtree(WORK)
        if not os.listdir(os.path.dirname(WORK)):
            os.rmdir(os.path.dirname(WORK))
    return failures or not jobs


if __name__ == "__main__":
    sys.exit(main())
