#!/usr/bin/env python3
"""Test fibonacci.asm in the simulation. No board.

  python -B check.py             everything
  python -B check.py <text>      only jobs with this text in their line

  lines      F(1) to F(346): the text of each number, and pictures of the color LCD
  pages      F(346) to F(2757): 8 pages of text, all pixels, all digits in the RAM
  race       the bars with 8, 16 and 32 bits as a visitor sees them, then the start of the next round
  clocks     measures the clocks of one addition, and compares them with the texts
  buttons    S1 and S2 on the pins, then many IRQ and NMI at random clocks in all parts
  start      NMI while the program starts, with 6502 emulation and 8 bit registers
  defect     a planted defect in a copy of the program must be found

The real PC tool (tools/monitor.py) loads the program into the complete monitor design in Verilator.
All digits come from the numbers of Python. The texts, the colors and the places are written here
again, so a wrong table in the program is found. Exit code 0 only if all is right.

The RAM of the simulation starts with 0, the RAM of a used board does not. So each job fills the 8 KB
with other bytes before the reset. The program must set each variable itself.

The program waits so that a visitor can read. The jobs make these waits shorter: they write the
variable WAIT. They also write a pair of numbers to the RAM to jump to a later part.

Needs OSS CAD Suite, g++ (or SST_GXX) and naken_asm (or NAKEN_ASM), as tb/run_lcd_tb.py does. Works in
tangnano20k/tb/build/fibonacci and deletes it after a pass.
"""
import os
import random
import shutil
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
TB = os.path.join(os.path.dirname(os.path.dirname(HERE)), "tangnano20k", "tb")
WORK = os.path.join(TB, "build", "fibonacci")
sys.path[:0] = [TB]
import run_lcd_tb  # noqa: E402  (also sets the paths of the modules below)
import layout  # noqa: E402
import monitor  # noqa: E402
import run_cpu_tests  # noqa: E402
import run_monitor_tb  # noqa: E402
from lcd_models import TextArea, wide  # noqa: E402
from sim_link import FastLink, verilate  # noqa: E402
from slots import Pool  # noqa: E402

CLOCK = 27000000
OLD_RAM = random.Random(65832).randbytes(0x2000)    # the same bytes in each run

# Addresses in fibonacci.asm.
HOLD, COLORS, NEWEST, INDEX, PAGE, WAIT, STEPS = 0x10, 0x14, 0x18, 0x1C, 0x20, 0x24, 0x40
NUMBERS, SIZE = (0x0200, 0x0400), 288
NAMES = ["add_8_start", "add_8_end", "add_16_start", "add_16_end", "add_32_start", "add_32_end",
         "add_8_start_b", "add_8_end_b", "add_16_start_b", "add_16_end_b", "add_32_start_b", "add_32_end_b",
         "page_ready", "lane_ready", "intro", "drawn", "begin", "first_pixel", "second_pixel", "third_pixel"]

FIB = [0, 1]
while len(FIB) < 2760:
    FIB.append(FIB[-1] + FIB[-2])
# The last number with 72, 144, ... 576 digits.
ENDS = [max(n for n in range(1, 2760) if len(str(FIB[n])) == 72 * lines) for lines in range(1, 9)]

# Digits 0 to 9, RRRGGGBB: normal, fire, green, blue.
PALETTES = [bytes.fromhex(x) for x in ("49 03 13 1f 1c fc f0 e0 e3 ff", "20 40 80 c0 e4 ec f4 fc fe ff",
                                       "04 08 0c 10 14 18 1c 5d 9e ff", "01 02 03 07 0b 0f 13 17 1f ff")]

# ---- What the program must show ----

CLOCKS = {8: 15586, 16: 9538, 32: 6514}             # for one addition of 576 digits, see job clocks
BARS = {8: 40, 16: 25, 32: 17}                      # one # for each 0.04 s, see job race
LCD = ["576 + 576 DIGITS:"] + ["%2d bit: %5d clocks" % item for item in CLOCKS.items()]
INTRO = ("\r\n\fW65C832: a 6502 with 32 bit registers. One ADC adds 8 decimal digits.\r\n"
         "Fibonacci: each number is the sum of the two numbers before it.\r\n"
         "COLOR LCD: each square is one digit.   S1: stop / go on   S2: other colors\r\n")


def race_text(bars=True):
    return ("\r\n\fThe same CPU adds with 8, 16 and 32 bits, live. Shorter is faster.\r\n"
            "Each bar: 2756 additions of 576 digits. Each # is 0.04 s.\r\n\n"
            + "\r\n".join("%2d bit ADC %s %d clocks" % (n, "#" * BARS[n] * bars, CLOCKS[n]) for n in BARS)
            + "\r\n\nClocks for one addition of 576 digits. All bars calculate the same number.")


def lines_text(last, first=1):
    return "\r\n".join(str(FIB[n]) for n in range(first, last + 1))


def page_text(n):
    digits = str(FIB[n])
    return "\r\n\f" + "".join(digits[k:k + 72] + "\r\n" for k in range(0, len(digits), 72)) + (
        "Fibonacci number %d: %d digits. One 32 bit ADC adds 8 of them at a time." % (n, len(digits)))


def picture(n, colors=0):
    """The 6144 pixels for F(n): 18 lines of 32 digits, 3 x 3 pixels each, 5 black lines above and below."""
    digits = str(FIB[n]).rjust(576)
    cells = [0 if c == " " else wide(PALETTES[colors % 4][int(c)]) for c in digits]
    black = [0] * (5 * 96)
    return black + [cells[y // 3 * 32 + x // 3] for y in range(54) for x in range(96)] + black


class Wrong(Exception):
    """The program does not do what it must do."""


def check(good, text, *values):
    if not good:
        raise Wrong(text % values)


def packed(n):
    """A number as decimal digits in the RAM."""
    return int(str(n), 16)


class Demo:
    """The program in the simulated design, stopped at its start."""

    def __init__(self, folder, change=None):
        text = run_cpu_tests.read(os.path.join(HERE, "fibonacci.asm"))
        for old, new in change or ():
            assert text.count(old) == 1, old
            text = text.replace(old, new)
        source = os.path.join(folder, "fibonacci.asm")
        run_cpu_tests.write(source, text)
        self.sent = bytearray()
        self.port = FastLink(os.path.join(folder, "fast.exe"))
        self.link = monitor.Link(self.port, self.sent.extend, sleep=self.port.sleep)
        self.link.speed(5)
        self.link.stop()
        self.link.write(0x0000, OLD_RAM)
        memory = monitor.assemble(source)
        monitor.load(self.link, memory)             # with a reset at its end
        self.link.page(1)
        self.at = {name: memory[0xFF00 + 2 * n] | memory[0xFF01 + 2 * n] << 8 for n, name in enumerate(NAMES)}
        self.want = ""                              # the text that the program must have sent
        self.rnd = random.Random(576)

    def sleep(self, clocks):
        self.port.sleep(clocks / self.port.CLOCKS)

    def go(self, kind=None, address=0, limit=40000000):
        """Run to a breakpoint. kind: monitor.CODE or monitor.WRITE, or None for the one before."""
        if kind is not None:
            self.link.breakpoint(0, kind, address)
            self.place = address
        self.link.run()
        start = self.port.clocks()
        while self.port.clocks() < start + limit:
            self.sleep(20000)
            state = self.link.state()
            if state.status == monitor.BREAK:
                return state
        raise RuntimeError("the program does not stop at %04X, it is at %s" % (self.place, state.line()))

    def to(self, name, limit=40000000):
        return self.go(monitor.CODE, self.at[name], limit)

    def value(self, address):
        return int.from_bytes(self.link.read(address, 4), "little")

    def set(self, address, value):
        self.link.write(address, value.to_bytes(4, "little"))

    def to_picture(self):
        """Run until a wait is there, make it short, and stop after its last picture."""
        self.go(monitor.WRITE, WAIT)
        if self.value(WAIT):
            self.set(WAIT, 1)
            self.go()
        check(self.value(WAIT) == 0, "the variable WAIT is not 0")

    def jump(self, n, page=None):
        """F(n) is the present number."""
        self.link.write(NUMBERS[0], packed(FIB[n - 1]).to_bytes(SIZE, "little"))
        self.link.write(NUMBERS[1], packed(FIB[n]).to_bytes(SIZE, "little"))
        self.set(NEWEST, NUMBERS[1])
        self.set(INDEX, packed(n))
        if page is not None:
            self.set(PAGE, page * 4)

    def compare_numbers(self, n, index=True):
        """All digits of F(n) and F(n - 1) in the RAM."""
        newest = self.value(NEWEST)
        check(newest in NUMBERS, "NEWEST is %x", newest)
        for address, k in ((newest, n), (sum(NUMBERS) - newest, n - 1)):
            got = "%x" % int.from_bytes(self.link.read(address, SIZE), "little")
            check(got == str(FIB[k]), "F(%d) in the RAM is %s", k, got)
        if index:
            check(self.value(INDEX) == packed(n), "INDEX is %x, not %d", self.value(INDEX), n)

    def compare_picture(self, n, colors=0, frame=None):
        frame = frame or self.port.frame()
        wrong = run_lcd_tb.window_errors(frame, picture(n, colors))
        check(not wrong, "F(%d): %d of %d dots of the color LCD wrong, first at %s", n, len(wrong),
              run_lcd_tb.WINDOW_W * run_lcd_tb.WINDOW_H, wrong[:1])
        return frame

    def compare_text(self):
        """All bytes on the serial port since the start."""
        self.sleep(10000)                           # the last byte is on its way
        self.link.poll()
        got = self.sent.decode("latin-1")
        if got != self.want:
            at = len(os.path.commonprefix([got, self.want]))
            raise Wrong("byte %d of the text is wrong: %r, not %r" % (at, got[max(at - 20, 0):at + 40], self.want[at:at + 40]))

    def compare_screen(self):
        """The 9 lines of text and the text LCD on page 2, each dot. The program is stopped."""
        self.compare_text()
        self.sleep(1000000)                         # the screen needs up to 0.25 s of the board for a new page
        area, page = TextArea(), layout.Page()
        for c in self.want.encode("latin-1"):
            area.send(c)
        for n, line in enumerate(area.lines()):
            page.line(3 + n, 1, 78, line, layout.VALUE)
        for n, line in enumerate(LCD):
            page.line(14 + n, 2, 20, line, layout.LCD_TEXT)
        frame = self.port.frame()
        wrong = [(row, column) for row, column in run_monitor_tb.characters(frame, run_monitor_tb.drawn(page))
                 if 3 <= row <= 11 and 1 <= column <= 78 or 14 <= row <= 17 and 2 <= column <= 21]
        check(not wrong, "%d characters on the screen are wrong, first at row and column %s", len(wrong), wrong[:1])
        return frame

    def first_picture(self):
        self.go(monitor.WRITE, WAIT)
        check(self.value(HOLD) == self.value(COLORS) == 0, "HOLD and COLORS are not 0 after the reset")
        self.set(WAIT, 1)
        self.go()
        self.want = INTRO
        self.compare_numbers(1)
        self.compare_picture(1, frame=self.compare_screen())


# ---- Jobs ----

def lines(demo):
    demo.first_picture()
    for n in range(2, 20):                          # these numbers wait
        demo.to_picture()
        demo.want = INTRO + lines_text(n)
        demo.compare_numbers(n)
        if n in (2, 7, 12, 19):
            demo.compare_picture(n, frame=demo.compare_screen())
    first = demo.link.state().clocks
    last = demo.to("page_ready", 300000000).clocks
    demo.want = INTRO + lines_text(ENDS[0]) + page_text(ENDS[0])
    demo.compare_numbers(ENDS[0])
    demo.compare_picture(ENDS[0], frame=demo.compare_screen())
    return "346 numbers with up to 72 digits, 6 pictures. %.1f s from F(19) to F(346)" % ((last - first) / CLOCK)


def to_page(demo, page, run=None):
    """To the page with this many lines of digits, over the last numbers before it. Page 1 comes
    after the start, the others come after page_ready."""
    end, run = ENDS[page - 1], run or demo.to
    if page == 1:
        demo.first_picture()
        demo.go(monitor.WRITE, INDEX)               # F(2)
        demo.jump(end - 20)
        demo.want += "1\r\n" + lines_text(end, end - 20)
    else:
        demo.jump(end - 9, page - 2)
    run("page_ready")
    demo.want += page_text(end)
    demo.compare_numbers(end)
    demo.compare_screen()


def pages(demo):
    to_page(demo, 1)
    first = demo.link.state().clocks
    for before, end in zip(ENDS, ENDS[1:]):
        last = demo.to("page_ready", 100000000).clocks
        demo.want += page_text(end)
        demo.compare_numbers(end)
        # The last picture before the page. The program draws if the last digit of the index is 0, 4 or 8.
        shown = max(n for n in range(before + 1, end) if n % 10 in (0, 4, 8))
        demo.compare_picture(shown, frame=demo.compare_screen())
    demo.to_picture()
    demo.compare_picture(ENDS[-1], frame=demo.compare_screen())
    return "2411 additions, 8 pages, %d digits. %.1f s from F(346) to F(2757)" % (
        len(str(FIB[ENDS[-1]])), (last - first) / CLOCK)


def race(demo):
    to_page(demo, 1)
    to_page(demo, 8)
    demo.to_picture()
    times = []
    for bits in CLOCKS:
        start = demo.to("add_%d_start" % bits).clocks       # the first addition of a bar goes to number A
        times.append((demo.to("lane_ready", 100000000).clocks - start) / CLOCK)
        demo.compare_numbers(ENDS[-1], False)
        check(BARS[bits] == round(times[-1] / 0.04), "the bar for %d bits has %d marks for %.3f s", bits, BARS[bits], times[-1])
    demo.want += race_text()
    demo.compare_picture(ENDS[-1], frame=demo.compare_screen())
    demo.to_picture()
    demo.compare_picture(ENDS[-1])
    demo.to("intro")                                # the next round
    demo.to_picture()
    demo.want += INTRO
    demo.compare_numbers(1)
    demo.compare_picture(1, frame=demo.compare_screen())
    return "2756 additions with 8, 16, 32 bits: %s s, all with the same digits" % ", ".join("%.2f" % t for t in times)


def clocks(demo):
    first, gaps = demo.to("first_pixel").clocks, []
    for name in ("second_pixel", "third_pixel", "first_pixel"):
        now = demo.to(name).clocks
        gaps.append(now - first)
        first = now
    to_page(demo, 1)
    to_page(demo, 8)
    demo.go(monitor.WRITE, WAIT)
    first = demo.go().clocks
    one_picture = demo.go().clocks - first
    demo.set(WAIT, 1)
    demo.go()
    for bits, want in CLOCKS.items():
        for loop in ("", "_b"):                     # A = A + B and B = B + A
            first = demo.to("add_%d_start%s" % (bits, loop)).clocks
            got = demo.to("add_%d_end%s" % (bits, loop)).clocks - first
            check(got == want, "one addition with %d bits needs %d clocks, not %d", bits, got, want)
        demo.set(STEPS, 1)                          # the bar ends here
        demo.to("lane_ready")
    demo.want += race_text(False)
    demo.compare_screen()
    return "%s. A picture: %d. From pixel to pixel: %s" % (
        ", ".join("%d bit: %d" % item for item in CLOCKS.items()), one_picture, gaps)


def press(demo, s1, s2):
    demo.port.buttons(s1, s2)
    demo.sleep(300000)
    demo.port.buttons(0, 0)
    demo.sleep(300000)


def noise(demo, name, count):
    """Run to a place, with IRQ and NMI at random clocks on the way."""
    demo.link.breakpoint(0, monitor.CODE, demo.at[name])
    demo.link.run()
    for _ in range(count):
        demo.sleep(demo.rnd.randrange(100, 25000))
        if demo.link.state().status == monitor.BREAK:
            break
        if demo.rnd.randrange(2):
            demo.link.irq()
            demo.presses += 1
        else:
            demo.link.nmi()
    if demo.presses % 2:                            # after an odd number of S1 the program stops
        demo.sleep(5000)
        demo.link.irq()
        demo.presses += 1
    if demo.link.state().status != monitor.BREAK:
        demo.to(name, 100000000)


def buttons(demo):
    demo.presses = 0
    to_page(demo, 1)
    demo.jump(1500, 3)                              # in the middle of the way to page 5
    demo.link.breakpoint(0, monitor.OFF)
    demo.link.run()
    demo.sleep(1000000)
    press(demo, 1, 0)
    demo.to("drawn")
    n = int("%x" % demo.value(INDEX))
    check(1500 < n < ENDS[4], "S1 comes at F(%d)", n)
    for colors in range(5):                         # S1 holds the number, S2 changes the colors
        if colors:
            demo.link.breakpoint(0, monitor.OFF)
            demo.link.run()
            press(demo, 0, 1)
            demo.to("drawn")
        demo.go()                                   # a complete picture after the press
        demo.compare_numbers(n)
        demo.compare_picture(n, colors, demo.compare_screen())
    demo.link.breakpoint(0, monitor.OFF)
    demo.link.run()
    press(demo, 1, 0)
    demo.to("page_ready", 100000000)                # it goes on
    demo.want += page_text(ENDS[4])
    demo.compare_numbers(ENDS[4])

    to_page(demo, 8, lambda name: noise(demo, name, 100))
    demo.to_picture()
    for bits in CLOCKS:
        demo.to("add_%d_start" % bits)
        noise(demo, "lane_ready", 100)
        demo.compare_numbers(ENDS[-1], False)
    demo.want += race_text()
    demo.compare_screen()
    demo.to_picture()
    demo.to_picture()                               # the next round
    demo.want += INTRO
    demo.go(monitor.WRITE, INDEX)
    demo.jump(ENDS[0] - 60)
    noise(demo, "page_ready", 250)
    demo.want += "1\r\n" + lines_text(ENDS[0], ENDS[0] - 60) + page_text(ENDS[0])
    demo.compare_numbers(ENDS[0])
    demo.compare_picture(ENDS[0], demo.value(COLORS), demo.compare_screen())
    state = demo.link.state()
    # INC changes 8, 16 or 32 bits, so only the low byte counts all presses.
    check(demo.value(HOLD) & 255 == state.irqs & 255, "HOLD is %d after %d IRQ", demo.value(HOLD), state.irqs)
    check(demo.value(COLORS) & 255 == state.nmis & 255, "COLORS is %d after %d NMI", demo.value(COLORS), state.nmis)
    return "S1 and S2 at F(%d), then %d IRQ and %d NMI in all parts" % (n, state.irqs, state.nmis)


def start(demo):
    count = 36
    for steps in range(count):
        demo.link.stop()
        demo.link.breakpoint(0, monitor.CODE, demo.at["begin"])
        demo.link.write(0x0000, OLD_RAM)
        demo.link.reset()
        demo.sleep(20000)                           # the CPU needs 0.45 ms for a reset
        if demo.link.state().status != monitor.BREAK:
            demo.go()
        if steps < 24:                              # after each of the first instructions
            if steps:
                demo.link.step(steps)
                demo.sleep(10000)
        else:                                       # and later, while it sets up the LCDs
            demo.link.breakpoint(0, monitor.OFF)
            demo.link.run()
            demo.sleep(demo.rnd.randrange(100, 60000))
        demo.link.nmi()
        demo.to_picture()
        check(demo.link.state().nmis == 1, "%d NMI, not 1", demo.link.state().nmis)
        demo.want += INTRO
        demo.compare_text()
        demo.compare_numbers(1)
        demo.compare_picture(1, demo.value(COLORS))
    demo.compare_screen()
    return "%d starts, each with one NMI" % count


def short(demo):
    """For the defects: few additions, but with all digits."""
    to_page(demo, 1)
    to_page(demo, 8)
    demo.to_picture()
    demo.compare_picture(ENDS[-1])
    return "no defect found"


def interrupts(demo):
    """For a defect: 20 numbers and a page, with many IRQ and NMI."""
    demo.presses = 0
    to_page(demo, 1, lambda name: noise(demo, name, 150))
    return "no defect found"


DEFECTS = [
    ("the carry is lost between two ADC", short, [("add_32_loop_a:\n", "add_32_loop_a:\n  clc\n")]),
    ("the loop does not add the first 8 digits", short, [
        ("add_32_start_b:\n  sed                    ; decimal mode\n  clc\n  ldx.l #0\n  ldy.l #SIZE/4\n",
         "add_32_start_b:\n  sed\n  clc\n  ldx.l #0\n  ldy.l #SIZE/4-1\n")]),
    ("one loop adds binary numbers", short, [("add_32_start:\n  sed ", "add_32_start:\n  cld ")]),
    ("two digits have the wrong color", short, [("0x200f0, 0x200e0, 0x200e3", "0x200e0, 0x200f0, 0x200e3")]),
    ("the SPI clock is too slow: pixels are lost", short, [("  stz SPI_DIV_0  ", "  lda.b #1\n  sta SPI_DIV_0  ")]),
    ("a variable is not set after a reset", short, [("  stz HOLD\n", "")]),
    ("the old picture stays on the color LCD", short, [("  bne clear_lcd\n", "")]),
    ("the text LCD shows a wrong number of clocks", short, [('"32 bit:  6514 clocks"', '"32 bit:  6414 clocks"')]),
    ("the IRQ handler changes A", interrupts, [("  inc HOLD\n  rti", "  lda HOLD\n  inc\n  sta HOLD\n  rti")]),
]


def main():
    if sys.argv[1:2] in (["-h"], ["--help"]):
        sys.exit(__doc__)
    wanted = " ".join(sys.argv[1:])
    # (text of the line, function, change of the program)
    jobs = [("pages    F(346) to F(2757)", pages, None), ("race     8, 16 and 32 bits", race, None),
            ("buttons  S1 and S2, IRQ and NMI", buttons, None), ("lines    F(1) to F(346)", lines, None),
            ("clocks   of one addition", clocks, None), ("start    with NMI", start, None)]
    jobs += [("defect   " + name, function, change) for name, function, change in DEFECTS]
    jobs = [job for job in jobs if wanted in job[0]]
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_monitor_tb.WORK = WORK
    run_cpu_tests.SRC = os.path.join(WORK, "cpu")
    run_cpu_tests.prepare_sources()
    # One design for all jobs. Each job gets a copy, because the picture is a file.
    design = run_monitor_tb.monitor_folder("design", run_monitor_tb.DEMO, run_lcd_tb.OLD_PICTURE)
    verilate(design)

    def run(number, function, change):
        demo = None
        try:
            folder = os.path.join(WORK, str(number))
            shutil.copytree(design, folder, ignore=shutil.ignore_patterns("obj", "*.cpp", "*.o"))
            demo = Demo(folder, change)
            return [], function(demo)
        except Wrong as error:
            return [str(error)], ""
        except Exception as error:      # a job that breaks must not stop the others
            return None, "%s: %s" % (type(error).__name__, error)
        finally:
            if demo:
                demo.port.end()

    run_monitor_tb.glyph(32)    # load the font now: two jobs must not load it at the same time
    failures = 0
    with Pool(2) as pool:
        results = [pool.submit(run, n, *job[1:]) for n, job in enumerate(jobs)]
        for (name, _, change), result in zip(jobs, results):
            failed, note = result.result()
            # A defect counts only if a comparison found it, not if the run broke.
            good = failed is not None and bool(failed) == bool(change)
            failures += not good
            print("%s %s: %s" % ("PASS" if good else "FAIL", name, ("found: " if change and failed else "") + (
                failed[0][:300] if failed else note)), flush=True)
    print("%d of %d jobs passed" % (len(jobs) - failures, len(jobs)))
    if not failures:
        shutil.rmtree(WORK)
        if not os.listdir(os.path.dirname(WORK)):
            os.rmdir(os.path.dirname(WORK))
    return failures or not jobs


if __name__ == "__main__":
    sys.exit(main())
