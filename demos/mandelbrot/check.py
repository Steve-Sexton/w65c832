#!/usr/bin/env python3
"""Test mandelbrot.asm in the simulation. No board.

  python -B check.py             everything
  python -B check.py <text>      only jobs with this text in their line

  numbers    Python only: the pictures of both number sizes against the exact Mandelbrot set
  tables     tables.inc is the output of make_tables.py
  picture    a complete picture: all 6144 pixels on the LCD, also after each of the 3 rough steps.
             The counts in the RAM, the texts, the clocks, the time that it stays
  loop       the clocks of one pass of the inner loops
  buttons    S1 and S2 at many places of the program, with 8, 16 and 32 bit A. Hold and go on.
             The next picture, also after the last one
  defect     a planted defect in a copy of the program must be found

The real PC tool (tools/monitor.py) loads the program into the complete monitor design in Verilator.
The expected pictures come from the functions below: whole numbers in Python, with the same number of
bits. The places, colors and texts are written here again, and do not come from the program.
Exit code 0 only if all is right.

The RAM of the simulation starts with 0, the RAM of a used board does not. So each job fills the 8 KB
with other bytes before the reset. The program must set each variable itself. Some jobs use the opposite
bytes (each bit is changed). So a bit that is right by luck in one job is wrong in another job.

Needs OSS CAD Suite, g++ (or SST_GXX) and naken_asm (or NAKEN_ASM), as tb/run_lcd_tb.py does. Works in
tangnano20k/tb/build/mandelbrot and deletes it after a pass.
"""
import functools
import os
import random
import shutil
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
TB = os.path.join(os.path.dirname(os.path.dirname(HERE)), "tangnano20k", "tb")
WORK = os.path.join(TB, "build", "mandelbrot")
sys.path[:0] = [TB, HERE]
import make_tables  # noqa: E402
import run_lcd_tb  # noqa: E402  (also sets the paths of the modules below)
import monitor  # noqa: E402
import run_cpu_tests  # noqa: E402
import run_monitor_tb  # noqa: E402
from sim_link import FastLink, verilate  # noqa: E402
from slots import Pool  # noqa: E402

CLOCK = 27000000
OLD_RAM = bytes(random.Random(65832).choices(range(1, 256), k=0x2000))     # the same in each run, no 0
OPPOSITE_RAM = bytes(value ^ 0xFF for value in OLD_RAM)
# Addresses of variables in mandelbrot.asm
COUNT, COLORS, HOLD, PICTURE, WAIT, SIZE, COUNTS = 0x20, 0x60, 0x64, 0x68, 0x6C, 0x94, 0x0800
PASSES = 128
GOOD_LIMIT = 3072 * 5 // 100            # GOOD: 5 % wrong pixels or less in the left half

# ---------------------------------------------------------------- what the program must show

WHOLE = -0.5, 0.0
FIRST = -0.21752674703, 1.11445426587
SECOND = 0.41291602473, 0.61480676014
# Place, zoom, word for the left half, seconds
PICTURES = [(WHOLE, 1, "GOOD", 2), (FIRST, 8, "GOOD", 2), (FIRST, 64, "GOOD", 2), (FIRST, 512, "ERRORS", 3),
            (FIRST, 4096, "BLOCKS", 6), (FIRST, 16384, "BLOCKS", 12),
            (WHOLE, 1, "GOOD", 2), (SECOND, 8, "GOOD", 2), (SECOND, 64, "GOOD", 2), (SECOND, 512, "ERRORS", 3),
            (SECOND, 4096, "BLOCKS", 6), (SECOND, 8192, "BLOCKS", 12)]
TITLE = ("\x0cThe same place of the Mandelbrot set two times. Left: 16 bits. Right: 32 bits.\r\n"
         "16 bits: steps of 1/16384. Some pixels are wrong, from zoom 512 more than 5 %.\r\n"
         "One pass of the loop: 16 bits about 900 clocks, 32 bits about 1470 clocks.\r\n")
LOOP_16, LOOP_32 = 900, 1470            # the numbers in this text
DRAWING = "%-20sdrawing both halves: large blocks first, then finer"
RESULT = "\r%-20sthe halves differ at %04d of 3072 pixels           \r\n"
RGB = """000840 00135a 001e74 00298e 0034a8 0648b8 0c5cc8 1270d8 1884e8 3798ed 57adf3 76c1f9 96d6ff b0e0fb
caeaf7 e4f4f3 fffff0 fff2c4 ffe598 ffd86c ffcc40 fdb930 fba620 f99310 f88000 df6b00 c75600 ae4100 962c00 702310
4b1a20 251130""".split()


def color(count, presses):
    """RGB 5 6 5 for a number of passes. 0: not calculated. 128: never outside."""
    if count in (0, PASSES):
        return 0
    c = [int(RGB[count % 32][n:n + 2], 16) for n in (0, 2, 4)]
    r, g, b = [(c[0], c[1], c[2]), (c[1], c[2], c[0]), (c[2], c[0], c[1]), (c[1], c[0], c[2])][presses % 4]
    return r >> 3 << 11 | g >> 2 << 5 | b >> 3


def points(place, zoom):
    """c of the 48 x 64 pixels of a half, in units of 2^-30. Zoom 1: 16 pixels are 1.0."""
    step = 2 ** 26 // zoom
    re, im = (round(v * 2 ** 30) for v in place)
    return [(re + (x - 24) * step, im + (y - 32) * step) for y in range(64) for x in range(48)]


def square_16(x):
    """2.14 numbers, to the nearest number."""
    return x * x + 0x2000 >> 14


def square_32(x):
    """2.30 numbers, from three digits as the program does it. The product of the two lowest digits is not
    used, and three parts are rounded."""
    a, b, c = x >> 20, x >> 10 & 1023, x & 1023
    return (a * a << 10) + 2 * a * b + (a * a + 2 * a * c + 512 >> 10) - (a * a + 512 >> 10) + (b * b + 512 >> 10)


def nearest_16(c):
    """The 2.14 number that is nearest to a 2.30 number."""
    return c + 0x8000 >> 16


def passes(re, im, bits):
    """How many times z = z * z + c until z is outside, with numbers of 16 or 32 bits."""
    square, two = (square_16, 1 << 15) if bits == 16 else (square_32, 1 << 31)
    if bits == 16:
        re, im = nearest_16(re), nearest_16(im)
    x, y = re, im
    for n in range(1, PASSES):
        a, b = abs(x), abs(y)
        if a >= two or b >= two:
            return n
        aa, bb = square(a), square(b)
        if aa + bb >= 2 * two:
            return n
        product = aa + bb - square(abs(a - b))          # 2 |x y|
        y = im + (product if (x < 0) == (y < 0) else -product)
        x = aa - bb + re
        if not (-two <= x < two and -two <= y < two):
            return n + 1
    return PASSES


@functools.lru_cache(None)
def halves(number):
    """The counts of the left and of the right half."""
    place, zoom, _, _ = PICTURES[number]
    return tuple([passes(re, im, bits) for re, im in points(place, zoom)] for bits in (16, 32))


def exact(re, im):
    """The same count with 120 bits of fraction."""
    re, im = re << 90, im << 90
    x, y = re, im
    for n in range(1, PASSES):
        aa, bb = x * x >> 120, y * y >> 120
        if aa + bb >= 4 << 120:
            return n
        x, y = aa - bb + re, (x * y >> 119) + im
    return PASSES


def counts(number, size=1):
    """The 6144 counts of the LCD. size: blocks of 8, 4, 2 or 1 pixels, each with the count of its first."""
    left, right = halves(number)
    return [half[(y - y % size) * 48 + x - x % size] for y in range(64) for half in (left, right) for x in range(48)]


def differ(number):
    left, right = halves(number)
    return sum(a != b for a, b in zip(left, right))


def lcd_text(number, ready, hold):
    _, zoom, word, _ = PICTURES[number]
    if ready:
        lines = ["LEFT  16 BIT: " + word, "RIGHT 32 BIT: SHARP", "S1 COLOR  S2 GO ON" if hold else "S1 COLOR  S2 HOLD"]
    else:
        lines = ["LEFT  16 BIT NUMBERS", "RIGHT 32 BIT NUMBERS", "DRAWING, THEN HOLD" if hold else "DRAWING    S2 = HOLD"]
    return ["ZOOM x %d" % zoom] + lines


# ---------------------------------------------------------------- jobs without a simulation

class Wrong(Exception):
    """The program does not do what it must do."""


def numbers():
    """Is the right half near the true picture, and the left half not? Are the texts true?"""
    rnd = random.Random(1)
    error = 0
    for x in [rnd.randrange(2 ** 31) for _ in range(200000)] + list(range(2 ** 31 - 5000, 2 ** 31)) + list(range(5000)):
        s = square_32(x)
        error = max(error, abs(s - (x * x >> 30)))
        if not 0 <= s < 2 ** 32:
            raise Wrong("the square of %x is outside" % x)
    print("  numbers  32 bit squares: error up to %d x 2^-30" % error)
    for n, (place, zoom, word, _) in enumerate(PICTURES):
        if n == 6:
            continue
        c = points(place, zoom)
        true = [exact(re, im) for re, im in c]
        wrong = [sum(a != b for a, b in zip(half, true)) for half in halves(n)]
        far = [sum(abs(a - b) > 1 for a, b in zip(half, true)) for half in halves(n)]
        different = len({(nearest_16(re), nearest_16(im)) for re, im in c})
        print("  numbers  picture %2d, zoom %5d: wrong pixels: left %4d, right %2d of 3072. More than 1 pass wrong: left %4d, "
              "right %2d. The left half has %d different numbers c" % (n, zoom, *wrong, *far, different), flush=True)
        if error > 3 or wrong[1] > 31:
            raise Wrong("picture %d: the right half is not near the true picture" % n)
        if word != ("BLOCKS" if different < 3072 else "ERRORS" if wrong[0] > GOOD_LIMIT else "GOOD"):
            raise Wrong("picture %d: the text %s is not true" % (n, word))
        if word == "BLOCKS" and wrong[0] < 1536:
            raise Wrong("picture %d: the left half is not bad" % n)
    return "the right half is right for 99 % of the pixels or more. With blocks, more than half of the left half is wrong"


def tables():
    if run_cpu_tests.read(os.path.join(HERE, "tables.inc")) != make_tables.tables():
        raise Wrong("tables.inc is not the output of make_tables.py")
    return "tables.inc"


# ---------------------------------------------------------------- jobs in the simulation

class Demo:
    """The program in the simulated design."""

    def __init__(self, folder, change=None, ram=OLD_RAM):
        text = run_cpu_tests.read(os.path.join(HERE, "mandelbrot.asm"))
        for old, new in change or ():
            assert text.count(old) == 1, old
            text = text.replace(old, new)
        source = os.path.join(folder, "mandelbrot.asm")
        run_cpu_tests.write(source, text)
        self.text = bytearray()
        self.port = FastLink(os.path.join(folder, "fast.exe"))
        self.link = monitor.Link(self.port, self.text.extend, sleep=self.port.sleep)
        self.link.speed(5)
        self.link.stop()
        self.link.write(0x0000, ram)
        monitor.load(self.link, monitor.assemble(source, [HERE]))   # with a reset at its end
        self.link.page(1)
        for _ in range(20):             # until page 2 is there
            if not run_lcd_tb.window_errors(self.port.frame(), run_lcd_tb.OLD_COLORS):
                break
        else:
            raise RuntimeError("the screen does not show page 2")
        self.presses = 0
        self.limit = 30                 # seconds at 27 MHz until the next stop
        self.until(PICTURE, "the program does not start")

    def until(self, address, problem="the program does not go on", step=0.05):
        """Run until the program writes to this variable."""
        self.link.breakpoint(0, monitor.WRITE, address)
        self.link.run()
        start = self.port.clocks()
        while self.port.clocks() - start < self.limit * CLOCK:
            self.port.sleep(step)
            state = self.link.state()
            if state.status == monitor.BREAK:
                self.link.breakpoint(0, monitor.OFF)
                return state
        raise Wrong(problem)

    def number(self, address, size=4):
        return int.from_bytes(self.link.read(address, size), "little")

    def set(self, address, value):
        self.link.write(address, value.to_bytes(4, "little"))

    def compare(self, name, want):
        """All counts and all pixels."""
        got = self.link.read(COUNTS, 6144)
        bad = [n for n in range(6144) if got[n] != want[n]]
        if bad:
            raise Wrong("%s: %d of 6144 counts wrong, first at %d, %d: %d, not %d" % (
                name, len(bad), bad[0] % 96, bad[0] // 96, got[bad[0]], want[bad[0]]))
        self.screen(name, want)

    def screen(self, name, want):
        wrong = run_lcd_tb.window_errors(self.port.frame(), [color(c, self.presses) for c in want])
        if wrong:
            raise Wrong("%s: %d of %d dots of the LCD wrong, first at %d, %d" % (
                name, len(wrong), run_lcd_tb.WINDOW_W * run_lcd_tb.WINDOW_H, *wrong[0]))

    def lcd(self, *what):
        lines = run_lcd_tb.lcd_lines(self.port.frame())
        if lines != lcd_text(*what):
            raise Wrong("the text LCD shows %s, not %s" % (lines, lcd_text(*what)))

    def serial(self, want):
        """The text of the serial port since the last call."""
        self.port.sleep(0.01)
        self.link.poll()
        got, self.text[:] = self.text.decode("latin-1"), b""
        if got != want:
            raise Wrong("the serial port sent %r, not %r" % (got, want))


def title(number):
    return (TITLE if number in (0, 6) else "") + DRAWING % ("ZOOM x %d" % PICTURES[number][1])


def result(number):
    return RESULT % ("ZOOM x %d" % PICTURES[number][1], differ(number))


def picture(demo, number, sizes=(8, 4, 2, 1)):
    """One picture, from its start. Stops after each size of the blocks."""
    demo.set(PICTURE, number)
    start = demo.link.state().clocks
    demo.until(SIZE)
    demo.screen("before the first block", [0] * 6144)
    demo.lcd(number, False, False)
    demo.serial(title(number))
    times = []
    for size in sizes:
        times.append((demo.until(SIZE).clocks - start) / CLOCK)
        demo.compare("picture %d, blocks of %d" % (number, size), counts(number, size))
    if sizes[-1] != 1:
        return ""
    ready = demo.until(WAIT).clocks
    times.append((ready - start) / CLOCK)
    demo.lcd(number, True, False)
    demo.serial(result(number))
    demo.compare("picture %d" % number, counts(number))
    first, wait = demo.until(WAIT).clocks, demo.number(WAIT)
    stays = wait * (demo.until(WAIT).clocks - first) / CLOCK
    if abs(stays / PICTURES[number][3] - 1) > 0.05:
        raise Wrong("the picture stays %.2f seconds" % stays)
    if times[0] > 2 or times[-1] > 30:
        raise Wrong("too slow: %s" % times)
    return "zoom %5d: %4d pixels differ. Seconds at 27 MHz: %s, complete %.1f, stays %.1f" % (
        PICTURES[number][1], differ(number), ", ".join("%.2f" % t for t in times[:3]), times[-1], stays)


def pictures(demo, *order):
    notes = []
    for n in order:
        notes.append(picture(demo, n))
        print("  picture %2d, %s" % (n, notes[-1]), flush=True)
        demo.set(WAIT, 1)
        demo.until(PICTURE)
        if demo.number(PICTURE) != n + 1:
            raise Wrong("picture %d comes after picture %d" % (demo.number(PICTURE), n))
    demo.until(SIZE)                    # the start of the next one
    demo.screen("the next picture", [0] * 6144)
    demo.serial(title(n + 1))
    return "%d pictures, all pixels right" % len(order)


def loop(demo):
    """Clocks from one write of the counter of the passes to the next, in the first blocks of picture 5."""
    demo.set(PICTURE, 5)
    demo.until(SIZE)
    times, last, seen = {16: [], 32: []}, None, 0
    while min(map(len, times.values())) < 500 and seen < 5000:
        state = demo.until(COUNT, step=0.0005)
        seen += 1
        now = state.clocks, 32 if state.flags & 0x100 else 16, demo.number(COUNT, 2)
        if last and now[1] == last[1] and now[2] == last[2] - 1:
            times[now[1]].append(now[0] - last[0])
        last = now
    mean = {bits: sum(t) / len(t) for bits, t in times.items()}
    if abs(mean[16] / LOOP_16 - 1) > 0.03 or abs(mean[32] / LOOP_32 - 1) > 0.03:
        raise Wrong("one pass takes %s clocks" % mean)
    return "clocks for one pass: 16 bits %.0f (%d to %d), 32 bits %.0f (%d to %d). %d passes measured" % (
        mean[16], min(times[16]), max(times[16]), mean[32], min(times[32]), max(times[32]), sum(map(len, times.values())))


def stop(demo):
    demo.link.stop()
    demo.port.sleep(0.5)                # the monitor paints the screen after a stop


def press(demo, s1, s2):
    """A button on the pins, while the program runs. Then stop it."""
    demo.link.run()
    demo.port.buttons(s1, s2)
    demo.port.sleep(0.5)
    demo.port.buttons(0, 0)
    demo.port.sleep(3)                  # enough for the complete LCD
    stop(demo)
    demo.presses += s1


def buttons(demo, count):
    rnd = random.Random(7)
    demo.set(PICTURE, 1)
    demo.until(SIZE)
    demo.set(HOLD, 251)                 # as S2 while the program draws
    demo.link.run()
    demo.port.sleep(1)
    stop(demo)
    demo.lcd(1, False, True)
    # With 8 bits, INC goes from 255 to 0 and loses the carry. This must not matter.
    demo.set(COLORS, 250)
    demo.set(HOLD, 250)
    demo.limit = 3
    demo.presses, holds, sizes = 250, 250, {8: 0, 16: 0, 32: 0}
    # Writes to: D/C of the LCD, the SPI port, the counter in the loops, re^2, the number of passes
    places = [0x800A, 0x8003, COUNT, 0x800A, 0x24, 0xA4]
    for n in range(count):
        if n % 4 == 3:                  # anywhere
            demo.link.run()
            demo.port.sleep(rnd.random() * 0.01)
            demo.link.stop()
        else:
            demo.until(places[n % len(places)], step=0.001)
        demo.link.step(rnd.randrange(1, 12))
        demo.port.sleep(0.002)
        state = demo.link.state()
        if state.running:
            raise Wrong("the program does not go on after a press")
        sizes[8 if state.flags & 0x20 else 32 if state.flags & 0x100 else 16] += 1
        if rnd.random() < 0.4:
            demo.link.irq()
            demo.presses += 1
        else:
            demo.link.nmi()
            holds += 1
        demo.link.step(5)
        demo.port.sleep(0.002)
    if min(sizes.values()) < count // 9:
        raise RuntimeError("not enough places: %s" % sizes)
    if holds & 1:
        demo.link.nmi()
    demo.until(WAIT, "the program does not end its picture")
    if (demo.number(COLORS) - demo.presses) & 3 or demo.number(HOLD) & 1 or demo.number(PICTURE) != 1:
        raise Wrong("wrong counters after the presses")
    demo.compare("after %d presses" % count, counts(1))
    demo.lcd(1, True, False)
    demo.link.poll()
    demo.text.clear()

    press(demo, 0, 1)                   # hold
    demo.lcd(1, True, True)
    wait = demo.number(WAIT)
    press(demo, 1, 0)                   # other colors, and the picture still stays
    demo.lcd(1, True, True)
    demo.compare("other colors", counts(1))
    if demo.number(WAIT) != wait or demo.number(PICTURE) != 1:
        raise Wrong("the picture does not stay after S2")
    press(demo, 0, 1)                   # go on
    if demo.number(PICTURE) != 2:
        raise Wrong("S2 does not go on")
    demo.until(SIZE)
    demo.set(PICTURE, 11)               # after the last picture comes the first one
    demo.until(WAIT)
    demo.set(WAIT, 1)
    demo.until(PICTURE)
    if demo.number(PICTURE) != 0:
        raise Wrong("no first picture after the last one")
    demo.link.poll()
    demo.text.clear()
    demo.until(SIZE)
    demo.screen("the start of picture 0", [0] * 6144)
    demo.serial(title(0))
    return "%d presses at places with A of 8 bits: %d, 16 bits: %d, 32 bits: %d. Hold, colors, go on" % (
        count, sizes[8], sizes[16], sizes[32])


DEFECTS = [
    ("16 bits: the last bit of 2ab is lost", picture, (4, (8, 4)), [("  adc.w #0\n", "")]),
    ("32 bits: the last 2 bits of a digit are lost", picture, (4, (8, 4)), [("  and.l #0x0ffc\n", "  and.l #0x0ff0\n")]),
    ("a variable is not set after a reset", picture, (1, (8, 4)), [("  stz T+4\n", "")]),
    ("a variable is not set, opposite old RAM", picture, (1, (8, 4)), [("  sta AI+4\n", "")]),
    ("the IRQ handler loads A with 8 bits", buttons, (24,),
     [("irq_handler:\n  inc COLORS\n", "irq_handler:\n  pha\n  lda.b #1\n  pla\n  inc COLORS\n")]),
    ("S1 does not draw the LCD again", buttons, (24,), [("  sta COLORS_NOW\n  jsr draw_all\nsame", "  sta COLORS_NOW\nsame")]),
]


def main():
    if sys.argv[1:2] in (["-h"], ["--help"]):
        sys.exit(__doc__)
    wanted = " ".join(sys.argv[1:])
    # (text of the line, function, its arguments after the demo, change of the program)
    # The old RAM has the opposite bytes if the text has the word "opposite".
    jobs = [("numbers  the exact set against 16 and 32 bits", numbers, (), None),
            ("tables   made by make_tables.py", tables, (), None),
            ("picture  0 to 2, 5", pictures, (0, 1, 2, 5), None),
            ("picture  3, 4, opposite old RAM", pictures, (3, 4), None),
            ("picture  7 to 10", pictures, (7, 8, 9, 10), None),
            ("picture  11, opposite old RAM", picture, (11,), None),
            ("loop     clocks of one pass", loop, (), None),
            ("buttons  S1 and S2", buttons, (90,), None)]
    jobs += [("defect   " + name, function, arguments, change) for name, function, arguments, change in DEFECTS]
    jobs = [job for job in jobs if wanted in job[0]]
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_monitor_tb.WORK = WORK
    run_cpu_tests.SRC = os.path.join(WORK, "cpu")
    run_cpu_tests.prepare_sources()
    # One design for all jobs. Each job gets a copy, because the picture is a file.
    design = run_monitor_tb.monitor_folder("design", run_monitor_tb.DEMO, run_lcd_tb.OLD_PICTURE)
    verilate(design)

    def run(number, name, function, arguments, change):
        try:
            if function in (numbers, tables):
                return [], function()
            folder = os.path.join(WORK, str(number))
            shutil.copytree(design, folder, ignore=shutil.ignore_patterns("obj", "*.cpp", "*.o"))
            demo = None
            try:
                demo = Demo(folder, change, OPPOSITE_RAM if "opposite" in name else OLD_RAM)
                return [], function(demo, *arguments)
            finally:
                if demo:
                    demo.port.end()
        except Wrong as error:
            return [str(error)], ""
        except Exception as error:      # a job that breaks must not stop the others
            return None, "%s: %s" % (type(error).__name__, error)

    failures = 0
    with Pool(2) as pool:
        results = [pool.submit(run, n, *job) for n, job in enumerate(jobs)]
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
