#!/usr/bin/env python3
"""Test life.asm on the whole monitor design (without the HDMI signal) in Verilator.

  python check.py             everything. Exit code 0 only if all is right
  python check.py <text>      only the jobs with this text in their line

The real PC tool loads the program. A breakpoint stops the CPU after a generation. Then the cells in
RAM, all 6144 pixels of the color LCD, the generation in the text and the two LCD texts must be those
of the model below. The model counts the neighbors of each cell one by one.

  start      the 4 start patterns, and each of the first 12 generations. S1 and S2 bring the next pattern
  alone      a new pattern comes without a button when the old one only repeats itself
  limit      a new pattern comes after generation 3000. The job sets the counter to 2998
  reset      a reset in the middle of a picture starts all again, with the same random cells
  buttons    IRQ and NMI about 1500 times, with 8 and with 32 bits in A. The program must go on
             at the same place with the same registers, and the picture must stay right
  press      IRQ, NMI and both together, in all parts of the program: the next pattern must come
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


class Lost(Exception):
    """The program does not come to the place where it must come."""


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
        self.moments = set()                        # of interrupts: (IRQ or NMI, bits of A, address)
        self.interrupts = 0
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

    def stop_at(self, *labels, limit=1000):
        """Run to one of these labels. limit: million clocks."""
        for n in range(4):
            self.link.breakpoint(n, *((monitor.CODE, self.at[labels[n]]) if n < len(labels) else (monitor.OFF,)))
        self.link.run()
        for _ in range(10 * limit):
            self.port.sleep(0.1)
            state = self.link.state()
            if state.status == monitor.BREAK:
                self.port.sleep(0.01)
                return state
        raise Lost("the program does not come to " + " or ".join(labels))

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
        self.advance()
        self.stop_at("pause")
        self.port.buttons(0, 0)

    def advance(self):
        """A button was pressed: the next pattern must come soon. The CPU stops before the first
        instruction of new_pattern."""
        self.stop_at("new_pattern", limit=3)
        while self.model.generation < self.generation():
            self.model.step()
        self.model.next_pattern()

    def halted(self, what):
        """Wait for the stop of the CPU, for 200,000 clocks at most."""
        for _ in range(100):
            state = self.link.state()
            if not state.running:
                return state
            self.port.sleep(0.002)
        raise Lost("%s: the program does not go on" % what)

    def interrupt(self, *keys, delay=None):
        """Send IRQ or NMI, or both. The CPU stands: before its next instruction. With a delay: it runs
        for this number of clocks first. After RTI the CPU must be at the same place, with the same
        registers and flags, and next must not be 0. Then next is 0 again, so the program goes on.
        Returns the bits of A at this moment."""
        link, first, waiting = self.link, None, len(keys)
        link.breakpoint(0, monitor.OFF)
        link.switches(7)                            # stop at the handler of BRK, IRQ and NMI
        if delay is not None:
            link.run()
            self.port.sleep((delay + 0.5) / 1e6)
        for key in keys:
            link.irq() if key == "IRQ" else link.nmi()
        what = " and ".join(keys)
        if delay is None:
            link.run()
        while True:
            state = self.halted(what)
            if state.status != monitor.BREAK:
                raise Lost("%s: the CPU stops with state %d" % (what, state.cpu))
            if state.reason == 7:
                raise Lost("%s: the CPU runs a BRK" % what)
            if state.reason not in (8, 9):
                break
            waiting -= 1
            if first is None:                       # the stack: P, PC and PBR (6502 mode: no PBR)
                first, native = state, state.flags >> 8 != 3
                frame = link.read(state.s + 1, 3 + native)
                back = int.from_bytes(frame[1:], "little")
                bits = 8 if frame[0] & 0x20 else 32
                what += " at %04x, A with %d bits" % (back, bits)
                self.moments.add((keys[0] if len(keys) == 1 else "both", bits, back))
                link.breakpoint(0, monitor.CODE, back)
            link.run()
        flags = 0xFF if native else 0xCF            # bits 4 and 5 of P are no flags in the 6502 mode
        good = (state.a, state.x, state.y, state.d) == (first.a, first.x, first.y, first.d)
        good = good and state.s == first.s + len(frame) and state.flags & flags == frame[0] & flags
        if not good or state.address != back or waiting:
            raise Lost("%s: the CPU does not come back with the same registers" % what)
        if not self.word(0x104):
            raise Lost("%s: the program does not see the button" % what)
        link.write(0x104, bytes(4))
        link.switches(0)
        self.interrupts += 1
        return bits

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


def limit(number, change=None):
    """The end after 3000 generations. The counter starts at 2998, so the job does not need 3000."""
    life = Life(number, change)
    try:
        life.link.write(0x100, (0x2998).to_bytes(4, "little"))
        life.model.generation = 2998
        for place in ("generation", "choose"):
            life.step()
            life.compare()
            if life.stop_at("generation", "choose").address != life.at[place]:
                life.failed.append("generation %d: the program does not go to %s" % (life.model.generation, place))
                break
        else:
            life.stop_at("pause")
            life.model.next_pattern()
            life.compare()
        return life.result("%s comes after generation 3000" % NAMES[1])
    finally:
        life.port.end()


# (label, number of instructions). At each of them comes IRQ, NMI and both together.
START_PLACES = [("lcd_start", 12), ("lcd_command", 9), ("lcd_wait", 4)]                 # IRQ waits here
PLACES = [("new_random", 8), ("load_clear", 6), ("load_copy", 18), ("print", 8), ("print_wait", 12), ("print_end", 3),
          ("print_lcd", 9), ("print_lcd_wait", 5), ("picture_row", 6), ("picture_text", 12), ("picture_next", 6),
          ("pause", 5)]
GENERATION_PLACES = [("generation", 3), ("add_row", 25), ("add_edges", 30), ("new_row", 40), ("calculated", 8),
                     ("make_line", 25), ("make_digit", 12), ("make_store", 5), ("picture_row", 4), ("draw_cells", 20),
                     ("picture_text", 14), ("picture_next", 4), ("picture_end", 6), ("generation_end", 6)]


def buttons(number, change=None):
    """An interrupt must change nothing but next, at each moment."""
    life = Life(number, change)

    def each(places, *kinds):
        for label, count in places:
            life.stop_at(label, limit=40)           # the pause is long
            for _ in range(count):
                for keys in kinds:
                    life.interrupt(*keys)
                life.link.step()
                life.halted("a step after " + label)

    try:
        running = [0, 0]                            # interrupts of the running CPU with 8 bits
        life.link.reset()
        life.model = Model()
        life.stop_at("start", limit=1)
        for _ in range(12):                         # the 6502 mode, and no stack yet
            life.interrupt("NMI")
            life.link.step()
            life.halted("a step after the reset")
        each(START_PLACES, ["NMI"])
        life.interrupt("IRQ")                       # it waits until CLI
        kinds = ["IRQ"], ["NMI"], ["IRQ", "NMI"]
        each(PLACES, *kinds)
        life.compare()
        each(GENERATION_PLACES, *kinds)
        life.fly(1)
        life.compare()

        # The same with a running CPU: the request comes at any clock of an instruction. First the
        # part with 8 bits in the picture. The rows at the top are black and need the same time.
        life.stop_at("picture")
        start = life.stop_at("picture_row", limit=1).clocks
        span = life.stop_at("picture_text", limit=1).clocks - start
        for n in range(170):
            life.stop_at("picture_row", limit=1)
            running[0] += life.interrupt(("IRQ", "NMI")[n % 2], delay=span - 110 + n) == 8
            if n % 10 == 9:                         # stay in the black rows
                life.fly(0)
                life.stop_at("picture")
        life.fly(0)
        life.compare()
        for n in range(200):                        # everywhere in a generation
            life.interrupt(*kinds[n % 3], delay=n * 1217 % 5003)
        life.fly(0)
        life.compare()
        life.link.irq()
        life.advance()                              # with the texts: 8 bits nearly all the time
        life.stop_at("print", limit=1)
        for n in range(200):
            running[1] += life.interrupt(*kinds[n % 3], delay=n * 7) == 8
        life.stop_at("pause", limit=3)
        life.compare()
        if min(running) < 20:                       # then this job does not test what it must
            life.failed.append("the running CPU had 8 bits only %d and %d times" % tuple(running))
    except Lost as error:
        life.failed.append(str(error))
    finally:
        life.port.end()
    counts = ["%d + %d for %s" % (*(sum(m[:2] == (key, bits) for m in life.moments) for bits in (8, 32)), key)
              for key in ("IRQ", "NMI", "both")]
    return life.failed, "%d times. Places with 8 + 32 bits: %s. Running CPU with 8 bits: %d times in the picture, %d in the text" % (
        life.interrupts, ", ".join(counts), *running)


def press(number, change=None):
    """One press in each part of the program brings the next pattern, one time."""
    life = Life(number, change)
    presses = 0
    try:
        for label in ("picture_text", "print_wait", "make_store", "print_lcd_wait", "add_row", "draw_right",
                      "load_clear", "pause", "generation_end"):
            for keys in (["IRQ"], ["NMI"], ["IRQ", "NMI"]):
                life.stop_at(label, limit=40)       # the pause is long
                life.link.step(1 + presses % 5)
                life.halted("some steps after " + label)
                for key in keys:
                    life.link.irq() if key == "IRQ" else life.link.nmi()
                life.advance()
                presses += 1
                if life.word(0x108) != 4 * life.model.number:
                    raise Lost("%s at %s: a wrong pattern" % (" and ".join(keys), label))
        life.stop_at("pause", limit=3)
        life.compare()

        # A second press after the program saw the first one, and before it clears next: both
        # together bring one new pattern. A press after the clear brings one more.
        life.link.irq()
        life.stop_at("choose", limit=3)
        life.link.nmi()
        life.advance()
        life.link.nmi()                             # the last moment before the clear
        if life.stop_at("calculated", "choose", limit=30).address != life.at["calculated"]:
            raise Lost("one press brings two patterns")
        life.link.irq()
        life.advance()
        life.link.step()                            # the clear
        life.halted("the clear of next")
        life.link.irq()
        life.advance()
        life.stop_at("pause", limit=3)
        life.compare()
    except Lost as error:
        life.failed.append(str(error))
    finally:
        life.port.end()
    return life.failed, "%d presses in all parts, and a second press before and after the clear of next" % presses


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
        for _ in range(RANDOM):                 # the count from before the reset must not change them
            life.button()
        life.compare()
        return life.result("the first pattern comes again, and later the same random cells")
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
OLD_BUTTON = ("  inc next\n  rti\n", "  pha\n  lda.l #1\n  sta next\n  pla\n  rti\n")
# (what is wrong, job, its arguments, change)
DEFECTS = [
    ("the left side does not touch the right side", start, (RANDOM, 12),
     ("  asl                      ; C = the first cell of the row", "  clc")),
    ("a cell with 2 neighbors dies", start, (0, 12), ("  ora MID + CELL + word\n", "")),
    ("the trail stays for ever", start, (0, 12), ("  and fade\n", "")),
    ("the generation is not decimal", start, (0, 12), ("  sed ", "  cld ")),
    ("the end is not after generation 3000", limit, (), ("equ 0x3000 ", "equ 0x13000 ")),
    ("a reset does not clear the counter", reset, (), ("  stz count                ; a reset", "  ; a reset")),
    ("the handler of the buttons needs 32 bits in A", buttons, (), OLD_BUTTON),
    ("the handler of the buttons needs 32 bits in A, one press", press, (), OLD_BUTTON),
    ("no NMI vector for the 6502 mode", buttons, (), (".org 0xfffa\n  .dw button", ".org 0xfffa\n  .dw 0")),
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
    verilate(run_monitor_tb.monitor_folder("design", run_monitor_tb.DEMO, run_lcd_tb.OLD_PICTURE))
    # (text of the line, function, its arguments after the number, a defect)
    jobs = [("alone    the next pattern", alone, (), False)]
    jobs += [("limit    3000 generations", limit, (), False)]
    jobs += [("reset    in the middle of a picture", reset, (), False)]
    jobs += [("buttons  IRQ and NMI at any moment", buttons, (), False)]
    jobs += [("press    the next pattern", press, (), False)]
    jobs += [("start    " + name, start, (n, 12), False) for n, name in enumerate(NAMES)]
    jobs += [("clocks   " + NAMES[n], clocks, (n, (0, 100, 500)), False) for n in (0, RANDOM)]
    jobs += [("clocks   the calculation with an A of 8 bits", clocks, (0, (0,), eight_bits), False)]
    jobs += [("defect   " + name, function, (*arguments, change), True) for name, function, arguments, change in DEFECTS]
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
