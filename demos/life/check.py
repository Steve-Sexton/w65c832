#!/usr/bin/env python3
"""Test life.asm on the whole monitor design (without the HDMI signal) in Verilator.

  python check.py             everything. Exit code 0 only if all is right
  python check.py <text>      only the jobs with this text in their line

The real PC tool loads the program. A breakpoint stops the CPU after a generation. Then the cells in
RAM, all 6144 pixels of the color LCD, the generation in the text and the two LCD texts must be those
of the model below. The model counts the neighbors of each cell one by one.

  start      the 4 start patterns, and each of the first 12 generations. S1 and S2 bring the next pattern
  alone      a new pattern comes without a button when the old one only repeats itself
  reset      a reset in the middle of a picture starts all again
  clocks     the clocks of one generation, from the counter "Clocks" of the monitor. Between the
             measurements the program runs at full speed, with no stop
  defect     a planted defect must fail

Needs what tangnano20k/tb/run_lcd_tb.py needs: Verilator (OSS CAD Suite), g++ (or SST_GXX) and
naken_asm (or NAKEN_ASM). Works in demos/life/build and deletes it after a pass.
"""
import os
import re
import shutil
import subprocess
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
WORK = os.path.join(HERE, "build")
SOURCE = os.path.join(HERE, "life.asm")
sys.path.insert(0, os.path.join(REPO, "tangnano20k", "tb"))
import run_lcd_tb  # noqa: E402  (puts the other folders on the path)
import monitor  # noqa: E402
import run_cpu_tests  # noqa: E402
import run_monitor_tb  # noqa: E402
from lcd_models import TextArea, wide  # noqa: E402
from sim_link import FastLink, verilate  # noqa: E402
from slots import Pool  # noqa: E402

WIDTH, HEIGHT = 96, 64
WORKERS = 3                     # simulations at the same time
CLOCKS = 350000                 # about the time of one generation


# ---------------------------------------------------------------- the model

def next_cells(cells):
    """cells: a set of (x, y). Count the neighbors one by one. The field has no edge."""
    new = set()
    for y in range(HEIGHT):
        for x in range(WIDTH):
            neighbors = 0
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    if (dx or dy) and ((x + dx) % WIDTH, (y + dy) % HEIGHT) in cells:
                        neighbors += 1
            if neighbors == 3 or neighbors == 2 and (x, y) in cells:
                new.add((x, y))
    return new


def drawn(rows, left, top, scale=1):
    return {(left + x * scale + i, top + y * scale + j) for y, row in enumerate(rows) for x, c in enumerate(row)
            if c == "#" for i in range(scale) for j in range(scale)}


DIGITS = ["##### ##### ##### ##### #####",
          "#     #     #   #     #     #",
          "#     #     #   #     #     #",
          "##### ##### #####  #### #####",
          "#   #     # #   #     # #    ",
          "#   #     # #   #     # #    ",
          "##### ##### ##### ##### #####"]
GUN = ["                        #           ",
       "                      # #           ",
       "            ##      ##            ##",
       "           #   #    ##            ##",
       "##        #     #   ##              ",
       "##        #   # ##    # #           ",
       "          #     #       #           ",
       "           #   #                    ",
       "            ##                      "]
ACORN = [" #     ", "   #   ", "##  ###"]
NAMES = ["65832", "Gosper glider gun", "Acorn, 7 cells", "Random cells"]


class Model:
    """The program from its reset on."""

    def __init__(self):
        self.pictures, self.number, self.random = 0, 0, 0x65832
        self.generation = 0
        self.start(0)

    def next_random(self):
        x = self.random
        x ^= x << 13 & 0xFFFFFFFF
        x ^= x >> 17
        x ^= x << 5 & 0xFFFFFFFF
        self.random = x
        return x

    def start(self, number):
        self.number = number
        self.random = self.random ^ int(str(self.generation), 16) or 1      # the counter is decimal
        if number == 0:
            self.cells = set()
            for n in range(5):
                self.cells |= drawn([row[n * 6:n * 6 + 5] for row in DIGITS], 6 + 17 * n, 20, 3)
        elif number == 1:
            self.cells = drawn(GUN, 2, 4)
        elif number == 2:
            self.cells = drawn(ACORN, 44, 30)
        else:
            self.cells = set()
            for y in range(HEIGHT):
                bits = "".join(format(self.next_random(), "032b") for _ in range(3))
                self.cells |= {(x, y) for x in range(WIDTH) if bits[x] == "1"}
        self.trail = set(self.cells)
        self.generation = 0
        self.draw()

    def step(self):
        self.cells = next_cells(self.cells)
        self.generation += 1
        self.draw()

    def draw(self):
        """The picture. Then each cell on one of 16 diagonals loses its trail."""
        self.picture = []
        for y in range(HEIGHT):
            for x in range(WIDTH):
                lives, trail = (x, y) in self.cells, (x, y) in self.trail
                self.picture.append(wide((0x5C if trail else 0xFF) if lives else 0x02 if trail else 0))
        self.trail = {(x, y) for x, y in self.trail if (x + 3 * y + self.pictures) % 16 != 15} | self.cells
        self.pictures += 1

    def next_pattern(self):
        self.start((self.number + 1) % 4)

    def runs_out(self):
        """The generation where the program must see that nothing new comes."""
        last = None
        while self.generation < 3000:
            if self.generation % 6 == 0 and self.generation:
                if self.cells == last:
                    break
                last = self.cells
            self.step()


# ---------------------------------------------------------------- the program in the design

def symbols(source):
    """The addresses of the labels."""
    listing = subprocess.run([os.environ.get("NAKEN_ASM") or "naken_asm", "-dump_symbols", "-type", "hex", "-o",
                              os.path.join(os.path.dirname(source), "life.hex"), source], capture_output=True, text=True).stdout
    return {name: int(at, 16) for name, at in re.findall(r"^ *(\w+) ([0-9a-f]{8}) 0", listing, re.M)}


class Life:
    """The program in the simulated design, and the model next to it."""

    def __init__(self, number, change=None):
        self.work = os.path.join(WORK, str(number))
        shutil.copytree(os.path.join(WORK, "design"), self.work)
        text = run_cpu_tests.read(SOURCE)
        if callable(change):
            text = change(text)
        elif change:
            assert text.count(change[0]) == 1, "defect text: " + change[0]
            text = text.replace(*change)
        source = os.path.join(self.work, "life.asm")
        run_cpu_tests.write(source, text)
        self.at = symbols(source)
        self.serial = TextArea()
        self.port = FastLink(os.path.join(self.work, "fast.exe"))
        self.model = Model()
        self.compared = 0
        self.failed = []
        try:
            self.link = monitor.Link(self.port, text=lambda data: [self.serial.send(c) for c in data], sleep=self.port.sleep)
            self.link.speed(5)
            monitor.load(self.link, monitor.assemble(source))
            self.link.page(1)
            self.stop_at("pause")
        except Exception:
            self.port.end()
            raise

    def stop_at(self, *labels):
        """Run to one of these labels."""
        for n in range(4):
            self.link.breakpoint(n, *((monitor.CODE, self.at[labels[n]]) if n < len(labels) else (monitor.OFF,)))
        self.link.run()
        for _ in range(10000):
            self.port.sleep(0.1)
            state = self.link.state()
            if state.status == monitor.BREAK:
                self.port.sleep(0.01)
                return state
        raise RuntimeError("the program does not come to " + " or ".join(labels))

    def word(self, address):
        return int.from_bytes(self.link.read(address, 4), "little")

    def compare(self):
        """The CPU stands. Its picture and its memory must be those of the model."""
        self.compared += 1
        if not self.model.generation:
            self.port.sleep(14)         # the design copies the text to the screen 4 times each second
        where = "pattern %d, generation %d: " % (self.model.number, self.model.generation)
        memory = self.link.read(0x0400 + 80, 64 * 80)
        cells = {(x, y) for y in range(HEIGHT) for x in range(WIDTH)
                 if int.from_bytes(memory[y * 80 + 24 + x // 32 * 4:][:4], "little") >> 31 - x % 32 & 1}
        count = self.generation()
        if count != self.model.generation:
            self.failed.append(where + "the program is at generation %d" % count)
        if cells != self.model.cells:
            self.failed.append(where + "%d cells wrong" % len(cells ^ self.model.cells))
        frame = self.port.frame()
        wrong = run_lcd_tb.window_errors(frame, self.model.picture)
        if wrong:
            self.failed.append(where + "%d dots of the picture wrong" % len(wrong))
        text = run_lcd_tb.lcd_lines(frame)
        if text != ["    GAME OF LIFE", "32 cells at one time", "Pattern:", NAMES[self.model.number]]:
            self.failed.append(where + "the text LCD shows %s" % text)
        if not self.generation_text():
            self.failed.append(where + "the text ends with %r" % self.serial.lines()[-1])
        return not self.failed

    def generation_text(self):
        """The text goes out one character at a time. So its last line can have the start of a new
        number and the end of the number before."""
        shown = self.serial.lines()[-1]
        last = ["Generation %8d" % n for n in range(max(0, self.model.generation - 3), self.model.generation + 1)]
        return any(shown == new[:n] + old[n:] for old, new in zip(last[:1] + last, last) for n in range(len(new) + 1))

    def step(self):
        self.stop_at("generation_end")
        self.model.step()

    def generation(self):
        digits = "%x" % self.word(0x100)            # the counter is decimal
        return int(digits) if digits.isdigit() else -1

    def fly(self, generations):
        """Full speed with no stop, for about this number of generations. Then the model does the same."""
        for n in range(4):
            self.link.breakpoint(n, monitor.OFF)
        self.link.run()
        self.port.sleep(generations * CLOCKS / 1e6)
        self.stop_at("generation_end")
        while self.model.generation < self.generation():
            self.model.step()

    def button(self):
        """Press S1, S2, S1 and so on: the next pattern."""
        self.port.sleep(1)                          # longer than the switch can bounce
        self.port.buttons(1 - self.model.number % 2, self.model.number % 2)
        self.stop_at("new_pattern")
        self.stop_at("pause")
        self.port.buttons(0, 0)
        self.model.next_pattern()

    def result(self, note):
        self.port.end()
        return self.failed, note


# ---------------------------------------------------------------- jobs

def start(number, pattern, generations, change=None):
    life = Life(number, change)
    try:
        for _ in range(pattern):
            life.button()
        good = life.compare()
        while good and life.model.generation < generations:
            life.step()
            good = life.compare()
        return life.result("%d times all 6144 cells and pixels%s" % (life.compared, "" if life.failed else " right"))
    finally:
        life.port.end()


def alone(number, change=None):
    """The first pattern repeats itself some time. The program must find the right moment."""
    life = Life(number, change)
    try:
        life.stop_at("choose")
        life.model.runs_out()
        life.compare()
        note = "after generation %d" % life.model.generation
        life.stop_at("pause")
        life.model.next_pattern()
        life.compare()
        return life.result("%s comes %s, with no button" % (NAMES[1], note))
    finally:
        life.port.end()


def reset(number, change=None):
    life = Life(number, change)
    try:
        life.button()
        life.fly(20)
        life.compare()
        life.stop_at("draw_last")               # in the middle of a row
        life.link.reset()
        life.model = Model()
        life.stop_at("pause")
        life.compare()
        life.step()
        life.compare()
        return life.result("the first pattern comes again")
    finally:
        life.port.end()


def eight_bits(text):
    """The same calculation with an A of 8 bits: 12 steps for each row in place of 3."""
    def between(text, start, end, new):
        a = text.index(start) + len(start)
        return text[:a] + new + text[text.index(end, a):]
    order = [3, 2, 1, 0, 7, 6, 5, 4, 11, 10, 9, 8]      # the bytes of a row from left to right
    text = between(text, "add_row:\n", "  next_row(FIELD_END)\n", "  sep #0x20\n  lda CELL + 8\n  lsr\n" + "".join(
        "  lda CELL + %d\n  ror\n  sta SIDE1 + %d\n" % (n, n) for n in order) + "  lda CELL + 3\n  asl\n" + "".join(
        "  add_word(%d)\n" % n for n in reversed(order)) + "  rep #0x20\n")
    text = between(text, "new_row:\n", "  next_row(ROW_64)\n", "  sep #0x20\n" + "".join(
        "  new_word(%d)\n" % n for n in range(12)) + "  rep #0x20\n")
    assert text.count("eor.l #0xffffffff") == 1
    return text.replace("eor.l #0xffffffff", "eor.b #0xff")


def clocks(number, pattern, flights, change=None):
    """How many clocks the calculation and the picture need, after some flights at full speed."""
    life = Life(number, change)
    try:
        for _ in range(pattern):
            life.button()
        notes = []
        for generations in flights:
            if generations:
                life.fly(generations)
                life.compare()
            at = [life.stop_at(label).clocks for label in ("generation", "calculated", "generation_end")]
            life.model.step()
            life.compare()
            notes.append("generation %d: %d cells, calculation %d, picture %d" % (
                life.model.generation, len(life.model.cells), at[1] - at[0], at[2] - at[1]))
        return life.result("Clocks: " + ". ".join(notes))
    finally:
        life.port.end()


RANDOM = 3
# (what is wrong, pattern, change)
DEFECTS = [
    ("the left side does not touch the right side", RANDOM, ("  asl                      ; C = the first cell of the row", "  clc")),
    ("a cell with 2 neighbors dies", 0, ("  ora MID + CELL + word\n", "")),
    ("the trail stays for ever", 0, ("  and fade\n", "")),
    ("the generation is not decimal", 0, ("  sed ", "  cld ")),
]


def main():
    if sys.argv[1:2] in (["-h"], ["--help"]):
        sys.exit(__doc__)
    wanted = " ".join(sys.argv[1:])
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_monitor_tb.WORK = WORK
    run_cpu_tests.SRC = os.path.join(WORK, "cpu")
    run_cpu_tests.prepare_sources()
    verilate(run_monitor_tb.monitor_folder("design", run_monitor_tb.DEMO, None))
    # (text of the line, function, its arguments after the number, a defect)
    jobs = [("alone    the next pattern", alone, (), False)]
    jobs += [("reset    in the middle of a picture", reset, (), False)]
    jobs += [("start    " + name, start, (n, 12), False) for n, name in enumerate(NAMES)]
    jobs += [("clocks   " + NAMES[n], clocks, (n, (0, 100, 500)), False) for n in (0, RANDOM)]
    jobs += [("clocks   the calculation with an A of 8 bits", clocks, (0, (0,), eight_bits), False)]
    jobs += [("defect   " + name, start, (n, 12, change), True) for name, n, change in DEFECTS]
    jobs = [job for job in jobs if wanted in job[0]]
    failures = 0

    def run(number, function, arguments):
        try:
            return function(number, *arguments)
        except Exception as error:      # a job that breaks must not stop the others
            return None, "%s: %s" % (type(error).__name__, error)

    with Pool(WORKERS) as pool:
        results = [pool.submit(run, n, job[1], job[2]) for n, job in enumerate(jobs)]
        for (name, _, _, defect), result in zip(jobs, results):
            failed, note = result.result()
            # A defect counts only if a check found it, not if the run broke.
            good = failed is not None and bool(failed) == defect
            failures += not good
            note = "found: " + failed[0] if defect and failed else ". ".join(filter(None, [note, *(failed or [])[:3]]))
            print("%s %s: %s" % ("PASS" if good else "FAIL", name, note[:300]), flush=True)
    print("%d of %d jobs passed" % (len(jobs) - failures, len(jobs)))
    if not failures:
        shutil.rmtree(WORK)
    return failures


if __name__ == "__main__":
    sys.exit(main())
