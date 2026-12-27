#!/usr/bin/env python3
"""Test of three_cpus.asm. Exit code 0 only if all is right. Needs no board.

  python -B check.py             everything
  python -B check.py <text>      only the jobs with this text in their line

  cpu      the CPU of src/ in Verilator with flat memory (bench.cpp). The bench compares all
           registers, the direct page and the stack of a task before and after each time that the
           kernel had the CPU. A Python model of the program gives the text, the text LCD, all
           6,144 dots of the color LCD, the color LED and the order of the tasks. Also S1 in the
           pause, S1 when one CPU is left, and a changed number, which must give the ERROR line
  sweep    the same, with S1 at each clock of a window: the start and the end of the kernel, and
           one step of each task. Then before each instruction of the tasks, and with S1 and S2 (NMI)
           at random clocks
  design   the whole monitor design, loaded by the real PC tool: buttons, page 1 and page 2
  defect   a planted defect in a copy of the program must be found

Needs Verilator (OSS CAD Suite), g++ (or SST_GXX) and naken_asm (or NAKEN_ASM). Works in
tangnano20k/tb/build/three_cpus and deletes it after a pass.
"""
import os
import random
import re
import shutil
import subprocess
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
TB = os.path.join(REPO, "tangnano20k", "tb")
WORK = os.path.join(TB, "build", "three_cpus")
sys.path[:0] = [os.path.join(REPO, "tangnano20k"), os.path.join(REPO, "tangnano20k", "tools"), TB]
import build  # noqa: E402  (puts the OSS CAD Suite on the PATH)
import fast_build  # noqa: E402
import monitor  # noqa: E402
import run_cpu_tests  # noqa: E402
import run_lcd_tb  # noqa: E402
import run_monitor_tb  # noqa: E402
from lcd_models import Ssd1331, TextLcd, wide  # noqa: E402
from sim_link import FLAGS, GXX, FastLink, verilate  # noqa: E402
from slots import Pool  # noqa: E402

PROGRAM = os.path.join(HERE, "three_cpus.asm")
# Short waits, so that a round takes less time. All else is the program as it is.
SHORT = {"WAIT_6502_Z": 1, "WAIT_6502_Y": 1, "WAIT_6502_X": 3, "WAIT_65816_Y": 1, "WAIT_65816_X": 4,
         "WAIT_65832_X": 5, "PAUSE": 2}
MIDDLE = {"WAIT_6502_Z": 1, "WAIT_6502_Y": 6, "WAIT_65816_Y": 1, "WAIT_65816_X": 1600, "WAIT_65832_X": 1600, "PAUSE": 3}


# ---------------------------------------------------------------- the model

FIBONACCI = [0, 1]
while len(FIBONACCI) < 48:
    FIBONACCI.append(FIBONACCI[-1] + FIBONACCI[-2])
assert FIBONACCI[47] < 2 ** 32 < FIBONACCI[46] + FIBONACCI[47]

NAMES, ADCS, WIDTHS, E16, E8 = ("6502", "65816", "65832"), (4, 2, 1), (8, 16, 32), (1, 1, 0), (1, 0, 1)
BRIGHT, DARK, NO_BAR = (0xF0, 0x1C, 0x1F), (0x44, 0x08, 0x09), 0x24
LED = (0x10, 0x04, 0), (0, 0x10, 0), (0, 0x08, 0x10)         # red, green, blue
NEW, SHOW, NEXT, DONE, IRQ, NMI = range(6)
FONT = {"0": "01110 10001 10011 10101 11001 10001 01110", "1": "00100 01100 00100 00100 00100 00100 01110",
        "2": "01110 10001 00001 00010 00100 01000 11111", "3": "11111 00010 00100 00010 00001 10001 01110",
        "5": "11111 10000 11110 00001 00001 10001 01110", "6": "00110 01000 10000 11110 10001 10001 01110",
        "8": "01110 10001 10001 01110 10001 10001 01110"}
TITLE = ["One chip, three CPUs: the W65C832 is a 6502, a 65816 and a 65832.",
         "One kernel serves all three. S1 stops a task, the next one goes on."]


def done_line(task, last=47):
    return "%-6s E16=%d E8=%d  A = %2d bits  %d x ADC  F(47) = %10d = 0x%08X" % (
        NAMES[task], E16[task], E8[task], WIDTHS[task], ADCS[task], FIBONACCI[last], FIBONACCI[last])


def irq_line(task, alone):
    return "S1: IRQ in %s mode. %s" % (NAMES[task], "The other two are done, so this task goes on." if alone else
                                       "This task waits, the next CPU goes on.")


ERROR_LINE = "ERROR: a number or a register is not right."


def end_line(pressed):
    return "3 CPUs, the same number. S1 came %04d times, and nothing is lost." % pressed


def script(last):
    """The calls of a task, in an endless loop."""
    while True:
        yield NEW, 0
        for n in range(1, last + 1):
            yield SHOW, n
            if n == last:
                yield DONE, n
            elif n % 8 == 0:
                yield NEXT, n


class Model:
    """What the program must do. Only the time of each interrupt comes from the bench. What S1 does
    is the table in README.md. last: a copy with shorter rounds. equal = False: a copy in which a
    number is changed, so its last line must be the ERROR line."""

    def __init__(self, last=47, equal=True):
        self.last, self.equal, self.s1 = last, equal, []       # s1: (moment, task, a line came) of each press
        self.calls = [script(last) for _ in range(3)]
        self.n, self.done, self.now = [0] * 3, [False] * 3, 0
        self.open, self.pressed, self.lines, self.rounds = False, 0, 0, 0
        self.text = ""

    def next(self):
        for step in (1, 2, 3):
            task = (self.now + step) % 3
            if not self.done[task]:
                self.now = task
                return

    def call(self, task, kind):
        """The kernel gets the CPU. kind None: what this task does next. Returns an error or None."""
        if task != self.now:
            return "task %d runs, not %d" % (task, self.now)
        if kind == NMI:
            return None
        if kind == IRQ:
            self.pressed += 1
            if not self.open:           # the pause: only the counter
                self.s1.append(("pause", task, False))
                return None
            alone = self.done.count(False) == 1
            self.lines += 1
            if self.lines <= 3:
                self.text += irq_line(task, alone) + "\r\n"
            self.s1.append(("alone" if alone else "waits", task, self.lines <= 3))
            if not alone:
                self.next()
            return None
        want, n = next(self.calls[task])
        if kind not in (want, None):
            return "task %d calls %d, not %d" % (task, kind, want)
        if want == NEW and not self.open:
            self.open, self.lines, self.n = True, 0, [0] * 3
            self.text += "\f" + "\r\n".join(TITLE) + "\r\n"
        elif want == SHOW:
            self.n[task] = n
        elif want == NEXT:
            self.next()
        elif want == DONE:
            self.done[task] = True
            self.text += done_line(task, self.last) + "\r\n"
            if all(self.done):
                self.text += (end_line(self.pressed) if self.equal else ERROR_LINE) + "\r\n"
                self.done, self.now, self.open = [False] * 3, 0, False
                self.rounds += 1
            else:
                self.next()
        return None

    def lcd(self):
        """The 4 lines of the text LCD."""
        return [" CPU  ADC   S1: %04d" % self.pressed] + [
            "%s%-5s %d  %10s" % (">" if task == self.now else " ", NAMES[task], ADCS[task],
                                 FIBONACCI[self.n[task]] if self.n[task] else "") for task in range(3)]

    def picture(self):
        """The 6,144 colors of the color LCD."""
        out = [0] * 6144
        for task in range(3):
            above, color = 21 * task, wide((BRIGHT if task == self.now else DARK)[task])
            for y in range(14):
                line = (above + 2 + y) * 96
                dots = "0".join(FONT[c].split()[y // 2] for c in NAMES[task])
                for x, dot in enumerate(dots):
                    if dot == "1":
                        out[line + 1 + 2 * x] = out[line + 2 + 2 * x] = color
                for block in range(WIDTHS[task] // 8):
                    out[line + 64 + 8 * block:line + 71 + 8 * block] = [color] * 7
            for y in range(above + 18, above + 21):
                for x in range(1, 95):
                    out[y * 96 + x] = wide(BRIGHT[task] if x <= 2 * self.n[task] else NO_BAR)
        return out


# ---------------------------------------------------------------- the program

class Program:
    """A copy of the program with other constants and with a defect: its bytes and addresses."""

    def __init__(self, folder, constants=(), change=None):
        text = run_cpu_tests.read(PROGRAM)
        for name, value in dict(constants).items():
            text, count = re.subn(r"(?m)^%s( +)equ \d+" % name, lambda m: "%s%sequ %d" % (name, m[1], value), text)
            assert count == 1, name
        for old, new in change or []:
            assert text.count(old) == 1, "defect text: " + old
            text = text.replace(old, new)
        self.path = os.path.join(folder, "copy.asm")
        run_cpu_tests.write(self.path, text)
        self.memory = monitor.assemble(self.path)
        naken = os.environ.get("NAKEN_ASM") or shutil.which("naken_asm")
        out = subprocess.run([naken, "-l", "-dump_symbols", "-type", "hex", "-o", "copy.hex", "copy.asm"], cwd=folder,
                             capture_output=True, text=True).stdout
        self.labels = {m[1]: int(m[2], 16) for m in re.finditer(r"(?m)^\s*(\w+) ([0-9a-f]{8}) \d+\s*$", out)}
        # The instructions of the tasks. The listing has the COP as data: it is what stands between them.
        code = [(int(at, 16), len(data.split())) for at, data in re.findall(
            r"0x([0-9a-f]{4}): ((?:[0-9a-f]{2} )+)", run_cpu_tests.read(os.path.join(folder, "copy.lst")))]
        listed = {at: size for at, size in code if self.task_of(at) is not None}
        calls = {at + size for at, size in listed.items()} | {self.labels["task_65816"], self.labels["task_65832"]}
        self.instructions = sorted({*listed, *(at for at in calls - {*listed} if self.memory.get(at) == 2
                                               and self.task_of(at) is not None)})

    def task_of(self, address):
        starts = [self.labels[name] for name in ("task_6502", "task_65816", "task_65832", "tasks_end")]
        return next((n for n in range(3) if starts[n] <= address < starts[n + 1]), None)

    def adds(self):
        """How many times each task has the 10 bytes of ADD, for the parts 0 to 3 of a number."""
        first = bytes((0xA4, 0x14, 0xA5, 0x10, 0x65, 0x14, 0x85, 0x14, 0x84, 0x10))
        parts = [bytes(b + part * (i % 2) for i, b in enumerate(first)) for part in range(4)]
        code = [bytes(self.memory.get(a, 0) for a in range(self.labels[name], self.labels[end])) for name, end in (
            ("task_6502", "task_65816"), ("task_65816", "task_65832"), ("task_65832", "tasks_end"))]
        return tuple(sum(part in text for part in parts) for text in code)


# ---------------------------------------------------------------- cpu, sweep

def compile_cpu():
    """The bench: src/ as it is, bench.cpp and the flat memory of the other benches."""
    work = os.path.join(WORK, "bench")
    os.makedirs(work)
    root = os.path.join(build.SUITE, "share", "verilator")
    env = dict(os.environ, VERILATOR_ROOT=root.replace("\\", "/"),
               PATH=os.pathsep.join([os.path.dirname(GXX), os.environ["PATH"]]))

    def tool(*command):
        result = subprocess.run(command, cwd=work, env=env, capture_output=True, text=True, errors="replace")
        if result.returncode:
            raise RuntimeError("%s\n%s" % (command[0], (result.stdout + result.stderr)[-3000:]))

    sources = [os.path.join(run_cpu_tests.SRC, name) for name in ("w65c832.v", "addressing_mode.v", "reg_mode.v")]
    tool("verilator_bin", "--cc", "-O3", "--threads", "1", "--x-assign", "fast", "-Wno-fatal", "-Wno-lint", "-Wno-style",
         "-Wno-MULTIDRIVEN", "-DTANG_NANO", "-DDEBUG_PORT", "-I" + run_cpu_tests.SRC, "--public-flat-rw",
         "--top-module", "w65c832", "--Mdir", "obj", *sources, os.path.join(TB, "cpu_memory.v"))
    shutil.copy(os.path.join(HERE, "bench.cpp"), work)
    fast_build.compile_model(lambda command, _: tool(*command), GXX, FLAGS, work, "bench.cpp", "bench.exe", WORK)


def run_cpu(number, plan, rounds, limit, lcd, constants=SHORT, change=None, equal=True):
    """Run the program and follow its log with the model. Returns (errors, facts)."""
    work = os.path.join(WORK, str(number))
    os.makedirs(work)
    p = Program(work, constants, change)
    with open(os.path.join(work, "memory.txt"), "w") as fp:
        fp.write("".join("%x %x\n" % item for item in p.memory.items()))
    with open(os.path.join(work, "plan.txt"), "w") as fp:
        fp.write("".join("%d %d %d\n" % (what, p.labels.get(place, place), wait) for what, place, wait in plan))
    a = p.labels
    subprocess.run([os.path.join(WORK, "bench", "bench.exe"), "memory.txt", "plan.txt", "log.txt",
                    "%x,%x,%x" % (a["task_6502"], a["task_65816"], a["task_65832"]), "%x" % a["tasks_end"],
                    "%x" % a["leave"], "%x" % a["round_end"], str(rounds), str(limit), str(int(lcd))], cwd=work, check=True)
    model, color, text_lcd, got = Model(dict(constants).get("LAST", 47), equal), Ssd1331(), TextLcd(), bytearray()
    facts = {"program": p, "points": set(), "irqs": 0, "nmis": 0, "switches": 0, "screens": 0, "shows": [[], [], []],
             "kernel": {}, "frames": {}, "clocks": 0, "taken": 0, "turn": [0, 0, 0], "s1": model.s1}
    want_frames = {0: "65023c96 0000005c 000000a7 01ff 0000 65 330", 1: "6581c3a5 00005a3c 00008165 03ff 0300 81 200",
                   2: "c3965aa5 83265cab 65832bad 04ff 0400 83 100"}
    entered, left, led = None, 0, [None] * 3
    with open(os.path.join(work, "log.txt")) as fp:
        for line in fp:
            what, *v = line.split()
            if what == "U":
                got.append(int(v[0], 16))
            elif what in "CD":
                color.send(what == "D", int(v[0], 16))
            elif what == "L":
                led[int(v[0])] = int(v[1], 16)
            elif what == "T":
                text_lcd.send(int(v[0], 16))
            elif what == "F":
                facts["frames"][int(v[0])] = " ".join(v[1:])
                if " ".join(v[1:]) != want_frames[int(v[0])]:
                    return ["task %s starts with %s" % (v[0], v[1:])], facts
            elif what == "E":
                clock, task, kind, pc = int(v[0]), int(v[1]), int(v[2]), int(v[3], 16)
                error = model.call(task, kind)
                if error:
                    return ["clock %d: %s" % (clock, error)], facts
                if kind == IRQ:
                    facts["points"].add(pc)
                facts["irqs"] += kind == IRQ
                facts["nmis"] += kind == NMI
                if kind == SHOW:
                    facts["shows"][task].append((clock, model.n[task]))
                entered = clock, task, kind
                facts["turn"][task] = max(facts["turn"][task], clock - left)
            elif what == "X":
                clock, task = left, _ = int(v[0]), int(v[1])
                if task != model.now:
                    return ["clock %d: the kernel gives the CPU to task %d, not %d" % (clock, task, model.now)], facts
                if tuple(led) != LED[task]:
                    return ["clock %d: the color LED is %s for task %d" % (clock, led, task)], facts
                if got.decode("latin-1") != model.text:
                    return ["clock %d: the text is %r, not %r" % (clock, bytes(got[-90:]), model.text[-90:])], facts
                if lcd:
                    if [s.rstrip() for s in text_lcd.lines()] != [s.rstrip() for s in model.lcd()]:
                        return ["clock %d: the text LCD shows %s" % (clock, text_lcd.lines())], facts
                    wrong = sum(x != y for x, y in zip(color.ram, model.picture()))
                    if wrong:
                        return ["clock %d: %d dots of the color LCD are wrong" % (clock, wrong)], facts
                    facts["screens"] += 1
                if entered:
                    facts["switches"] += 1
                    facts["kernel"].setdefault((entered[2], entered[1]), []).append(clock - entered[0])
            elif what == "BAD":
                return [line.strip()], facts
            elif what == "END":
                facts["clocks"], facts["taken"] = int(v[0]), int(v[1])
                if int(v[2]):
                    return ["only %d of %d rounds" % (rounds - int(v[2]), rounds)], facts
    if facts["taken"] != len(plan):
        return ["only %d of %d interrupts of the plan" % (facts["taken"], len(plan))], facts
    if not facts["clocks"]:
        return ["the bench did not end"], facts
    return [], facts


def cpu_job(number):
    failed, f = run_cpu(number, [], 2, 10 ** 8, True)
    adds = f["program"].adds()
    if adds != ADCS:
        failed.append("the tasks have %s parts of an addition" % (adds,))
    return failed, "%d switches of the CPU and %d screens right, %s parts of an addition with the same bytes" % (
        f["switches"], f["screens"], "%d, %d and %d" % adds)


def round_job(number):
    """The program as it is, with its long waits: one round."""
    failed, f = run_cpu(number, [], 1, 10 ** 9, True, constants={})
    return failed, "%d screens right, %.1f s at 27 MHz with its pause (LCDs and serial port take no time here)" % (
        f["screens"], f["clocks"] / 27e6)


# Rounds with 3 numbers for each CPU, so that a test can have many of them. The text still says F(47).
SMALL = dict(SHORT, WAIT_6502_X=1, PAUSE=1, LAST=3)


def pause_job(number):
    """S1 at each clock of the pause, one clock for each round, and a second press after it. The clocks
    go past the end of the pause: there the new round must get the S1. Before that, S1 while the kernel
    ends a round."""
    ends, clocks = (0, 1, 100, 1000, 10000), 180
    plan = [(6, 2, wait) for wait in ends]
    plan += [item for wait in range(clocks) for item in ((5, 0, wait), (2, 0, wait // 2))]
    failed, f = run_cpu(number, plan, 1, 2 * 10 ** 9, True, constants=SMALL)
    moments = [moment for moment, _, _ in f["s1"]]
    first = moments[len(ends)::2]
    pause = first.count("pause")
    if not failed and (moments[:len(ends)] != ["pause"] * len(ends) or pause < 50 or clocks - pause < 20
                       or first != ["pause"] * pause + ["waits"] * (clocks - pause)):
        failed.append("S1 did not come at each clock of the pause: %s" % moments)
    return failed, "%d S1 in the pause, the results stay and the counter goes up. %d S1 in the rounds, %d screens right" % (
        moments.count("pause"), len(moments) - moments.count("pause"), f["screens"])


def alone_job(number):
    """S1 when one or two CPUs are done. A task that S1 stops one time is the last one of the round."""
    plan, rnd = [], random.Random(number)
    for wait in range(0, 100, 5):
        for task in range(3):
            address = {0: "add_6502", 1: "add_65816"}.get(task)
            plan += [(4, address, 0)] if address else [(6, 1, rnd.randrange(3000))]      # 2: while task 1 ends its run
            plan += [(2, task, wait), (2, task, rnd.randrange(100))]
    failed, f = run_cpu(number, plan, 1, 2 * 10 ** 9, True, constants=SMALL)
    lines = [sum(item == ("alone", task, True) for item in f["s1"]) for task in range(3)]
    if not failed and min(lines) < 20:
        failed.append("only %s lines of S1 with one CPU left" % lines)
    return failed, "%d, %d and %d lines of S1 when only the 6502, 65816 or 65832 has work, %d screens right" % (*lines, f["screens"])


def error_job(number):
    """One changed bit in the number of one CPU: the last line of the round must be the ERROR line."""
    notes = []
    for task, bit in enumerate((0, 31, 16)):
        old = "round_end:\n"
        new = old + "  lda.l #0x%08x\n  eor K_NUMBER + %d\n  sta K_NUMBER + %d\n" % (1 << bit, 4 * task, 4 * task)
        failed, _ = run_cpu("%d_%d" % (number, task), [], 1, 10 ** 8, True, change=[(old, new)], equal=False)
        if failed:
            return ["bit %d of the %s: %s" % (bit, NAMES[task], failed[0])], ""
        notes.append("bit %d of the %s" % (bit, NAMES[task]))
    return [], "%s: ERROR each time" % ", ".join(notes)


STEP = 400, 300, 270        # more clocks than a task has the CPU between two calls, with SHORT


def sweep_job(number, task, nmi):
    """An interrupt at each clock of the start of the kernel, of its end, and of a step of the task."""
    plan = [(what + 10 * nmi, task, wait) for what, count in ((0, 320), (1, 160), (2, STEP[task])) for wait in range(count)]
    rnd = random.Random(number)
    plan += [(10 * nmi, task, rnd.randrange(320, 250000)) for _ in range(100)]
    rnd.shuffle(plan)
    failed, f = run_cpu(number, plan, 1, 2 * 10 ** 9, False)
    if task and f["turn"][task] >= STEP[task]:      # the 6502 task also has its long pause
        failed.append("the task has the CPU for %s clocks" % f["turn"])
    POINTS.update(f["points"])
    return failed, "%d %s, %d switches of the CPU, all registers right each time" % (
        len(plan), "NMI (S2)" if nmi else "IRQ (S1)", f["switches"])


def random_job(number):
    """S1 and S2 at random clocks. All screens."""
    rnd = random.Random(number)
    plan = [(rnd.choice((3, 3, 13)), 0, int(10 ** rnd.uniform(0, 5.8))) for _ in range(300)]
    failed, f = run_cpu(number, plan, 1, 2 * 10 ** 9, True)
    POINTS.update(f["points"])
    return failed, "%d IRQ and %d NMI at random clocks, %d screens right" % (
        f["irqs"], sum(what > 9 for what, _, _ in plan), f["screens"])


def each_job(number):
    """S1 just before each instruction of the tasks, also those that run one time in a round."""
    os.makedirs(os.path.join(WORK, "each"))
    p = Program(os.path.join(WORK, "each"), SHORT)
    plan = [(4, a, 0) for a in p.instructions]
    failed, f = run_cpu(number, plan, 1, 2 * 10 ** 9, True)
    POINTS.update(f["points"])
    return failed, "%d IRQ, %d screens right" % (f["irqs"], f["screens"])


POINTS = set()              # addresses of the instructions in the tasks that an IRQ came before


# ---------------------------------------------------------------- design

def text_row(frame, row, first=0, last=80):
    """Characters of the picture, read with the font. Any color on black."""
    font = {tuple(run_monitor_tb.glyph(code)): chr(code) for code in reversed(range(32, 127))}
    width, w, h = run_monitor_tb.WIDTH, run_monitor_tb.CELL_W, run_monitor_tb.CELL_H
    out = ""
    for column in range(first, last):
        starts = [(row * h + y) * width + column * w for y in range(h)]
        out += font.get(tuple(tuple(int(c != 0) for c in frame[at:at + w]) for at in starts), "?")
    return out.rstrip()


class Design:
    """The whole monitor design in Verilator with the program, loaded by the real PC tool."""

    def __init__(self, number, constants):
        self.work = run_monitor_tb.monitor_folder(number, run_monitor_tb.DEMO, run_lcd_tb.OLD_PICTURE)
        self.program = Program(self.work, constants)
        self.port, self.text = FastLink(verilate(self.work)), bytearray()
        self.link = monitor.Link(self.port, text=self.text.extend, sleep=self.port.sleep)
        self.link.speed(5)
        monitor.load(self.link, self.program.memory)
        self.link.page(1)
        self.text.clear()

    def run_to(self, address, seconds=400):
        """Run until the CPU is before the instruction at this address."""
        self.link.breakpoint(0, monitor.CODE, address)
        self.link.run()
        for _ in range(seconds):
            self.port.sleep(0.2)
            state = self.link.state()
            if not state.running:
                assert state.pc == address, "it stopped at %04X" % state.pc
                return state
        raise RuntimeError("the program does not come to %04X" % address)

    def errors(self, model):
        """Page 2 of the screen against the model."""
        self.port.sleep(1.5)
        frame, failed = self.port.frame(), []
        lines, want = run_lcd_tb.lcd_lines(frame), [line.rstrip() for line in model.lcd()]
        if lines != want:
            failed.append("the text LCD shows %s, not %s" % (lines, want))
        wrong = run_lcd_tb.window_errors(frame, model.picture())
        if wrong:
            failed.append("%d dots of the color LCD window are wrong, first at %d, %d" % (len(wrong), *wrong[0]))
        self.link.poll()
        if self.text.decode("latin-1") != model.text:
            failed.append("the text is %r, not %r" % (bytes(self.text[-200:]), model.text[-200:]))
        rows = [text_row(frame, row, 1, 79) for row in range(3, 12)]
        shown = model.text.split("\f")[-1].split("\r\n")[:-1][-9:]
        if rows != [""] * (9 - len(shown)) + shown:
            failed.append("page 2 shows the text %s" % rows)
        self.frame = frame
        return failed


def save(frame, name):
    """With the variable THREE_CPUS_PICTURES: some screens as .ppm files in this folder."""
    folder = os.environ.get("THREE_CPUS_PICTURES")
    if folder:
        with open(os.path.join(folder, name + ".ppm"), "wb") as fp:
            fp.write(b"P6 1280 720 255\n" + b"".join(c.to_bytes(3, "big") for c in frame))


def run_round(model):
    end = model.rounds + 1
    while model.rounds < end:
        model.call(model.now, None)


def design_job(number):
    """Page 1 and page 2, and S1 on its pin."""
    d = Design(number, MIDDLE)
    a, link, port, model, notes = d.program.labels, d.link, d.port, Model(), []
    try:
        d.run_to(a["pause"])
        failed = ["start: " + e for e in d.errors(model)]
        # The MODE box of page 1 while each task runs.
        link.page(0)
        for task, label in enumerate(("add_6502", "add_65816", "add_65832")):
            state = d.run_to(a[label])
            port.sleep(1.5)
            frame = port.frame()
            row = next((r for r in (text_row(frame, y, 50) for y in range(2, 6)) if "E16" in r), "")
            want = [NAMES[task], "E16", str(E16[task]), "E8", str(E8[task])]
            if row.split()[:1] != want[:1] or row.split()[-4:] != want[1:] or state.flags >> 8 != E16[task] * 2 + E8[task]:
                failed.append("page 1 shows the mode %r, not %s" % (row, want))
            notes.append(row.split()[0])
        link.page(1)
        save(frame, "page1")
        # The model comes to the same place: the 65832 task showed F(1).
        while model.n[2] < 1:
            model.call(model.now, None)
        failed += ["first numbers: " + e for e in d.errors(model)]
        # S1 on its pin. The CPU stops at the first instruction of the handler: all registers are
        # still those of the task. Then the next task runs. Later the task comes back.
        link.breakpoint(0, monitor.OFF)
        link.switches(2)
        link.run()
        port.buttons(1, 0)
        for _ in range(100):
            port.sleep(0.1)
            before = link.state()
            if not before.running:
                break
        port.buttons(0, 0)
        link.switches(0)
        frame = link.read(before.s + 1, 4)          # P, PC, program bank
        place, task = frame[1] | frame[2] << 8, d.program.task_of(frame[1] | frame[2] << 8)
        if before.pc != a["irq_entry"] or task is None:
            return failed + ["S1: the CPU is at %04X, and came from %04X" % (before.pc, place)], ""
        shown = [link.read(0x0224 + 4 * n, 1)[0] for n in range(3)]
        for _ in range(200):
            if (model.now, model.n) == (task, shown):
                break
            model.call(model.now, None)
        model.call(task, IRQ)
        d.run_to(a["leave"])
        failed += ["after S1: " + e for e in d.errors(model)]
        save(d.frame, "s1")
        after = d.run_to(place)
        # The 6502 pushes no program bank, and bit 4 of the pushed P is 0 (IRQ, not BRK).
        old = (before.a, before.x, before.y, before.s + (4 if task else 3), before.d, before.dbr,
               frame[0] | (0 if task else 0x10), before.flags >> 8)
        new = (after.a, after.x, after.y, after.s, after.d, after.dbr, after.flags & 255, after.flags >> 8)
        if old != new:
            failed.append("registers before and after S1: %s %s" % (old, new))
        d.run_to(a["pause"])
        run_round(model)
        failed += ["end of the round: " + e for e in d.errors(model)]
        # The next round with 5 more S1, from the button and from the PC. The order of the lines
        # depends on the time, so the text gives the task of each S1.
        link.breakpoint(0, monitor.OFF)
        link.run()
        rnd = random.Random(1)
        for n in range(5):
            port.sleep(rnd.uniform(0.6, 1.6))
            if n % 2:
                link.irq()
            else:
                port.buttons(1, 0)
                port.sleep(0.35)
                port.buttons(0, 0)
        d.run_to(a["pause"])
        run_round(model)
        model.pressed += 5
        text = d.text.decode("latin-1").split("\f")
        lines = [line for line in text[-1].split("\r\n") if not line.startswith("S1: ")]
        want = TITLE + sorted(map(done_line, range(3))) + [end_line(6), ""]
        if lines[:2] + sorted(lines[2:5]) + lines[5:] != want or len(text) != 3:
            failed.append("the text of the round with 5 S1: %s" % lines)
        model.text = d.text.decode("latin-1")
        failed += ["after 6 S1: " + e for e in d.errors(model)]
        # The CPU is in the pause now. One more S1 on its pin: the results stay, and the pause goes on.
        port.buttons(1, 0)
        port.sleep(0.35)
        port.buttons(0, 0)
        d.run_to(a["pause"])
        model.call(0, IRQ)
        failed += ["S1 in the pause: " + e for e in d.errors(model)]
        if link.state().irqs != 7 or link.read(0x0238, 4) != bytes(4):
            failed.append("%d IRQ, errors %s" % (link.state().irqs, link.read(0x0238, 4)))
        save(d.frame, "end")
        return failed, "MODE box %s. S1 stopped the %s, and its registers came back. 7 S1, 6 screens of page 2 right" % (
            ", ".join(notes), NAMES[task])
    finally:
        port.end()


def time_job(number):
    """The program as it is: how long a number, an addition and the pause take. Clocks of the CPU."""
    d = Design(number, {})
    a, notes = d.program.labels, []
    try:
        for task, (label, wait) in enumerate((("add_6502", "wait_6502"), ("add_65816", "wait_65816"), ("add_65832", "wait_65832"))):
            first = d.run_to(a[label]).clocks
            add = d.run_to(a[label] + 1 + 10 * ADCS[task]).clocks - first
            number = d.run_to(a[label]).clocks - first
            called = d.run_to(a["step_" + NAMES[task]]).clocks
            show = d.run_to(a[wait]).clocks - called
            notes.append("%s: addition %d clocks, number %.1f ms, SHOW %.2f ms" % (NAMES[task], add, number / 27e3, show / 27e3))
        return [], ". ".join(notes)
    finally:
        d.port.end()


# ---------------------------------------------------------------- defects

# (what is wrong, old text, new text)
DEFECTS = [
    ("RTI without XFE, so in the wrong mode", "  plp\n  XFE\n  rti", "  plp\n  rti"),
    ("no CLV before XFE: wrong only if the task has V = 1", "  sec\n  clv\n  XFE                    ; now", "  sec\n  XFE                    ; now"),
    ("the kernel saves only 16 bits of A", "  pha                    ; all 32 bits", "  and.l #0x0000ffff\n  pha"),
    ("X and Y come back in the wrong order", "  ply\n  plx\n  pla", "  plx\n  ply\n  pla"),
    ("the 65816 task loses the carry between its two ADC", "  ADD(0)\n  ADD(2)", "  ADD(0)\n  clc\n  ADD(2)"),
    ("the check in the program wants another D", "0x00030081", "0x00030181"),
]


def defect_job(number, old, new):
    """The defect must make a check fail: with S1 at some clocks of each task, and all screens."""
    plan = [(2, n % 3, n * 7 % 250) for n in range(150)]
    failed, _ = run_cpu(number, plan, 1, 10 ** 8, True, change=[(old, new)])
    return failed, ""


def main():
    if sys.argv[1:2] in (["-h"], ["--help"]):
        sys.exit(__doc__)
    wanted = " ".join(sys.argv[1:])
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_monitor_tb.WORK = WORK
    run_cpu_tests.SRC = os.path.join(WORK, "cpu")
    run_cpu_tests.prepare_sources()
    jobs = [("design   page 1 and page 2, S1 on its pin", design_job, (), False),
            ("design   the times of the program as it is", time_job, (), False),
            ("cpu      the program as it is, one round", round_job, (), False),
            ("cpu      two rounds without S1, short waits", cpu_job, (), False),
            ("cpu      S1 at each clock of the pause", pause_job, (), False),
            ("cpu      S1 when one CPU is left", alone_job, (), False),
            ("cpu      one changed number gives the ERROR line", error_job, (), False)]
    jobs += [("sweep    %s in the %s task and in the kernel" % ("S2" if nmi else "S1", NAMES[task]), sweep_job, (task, nmi), False)
             for nmi in (False, True) for task in range(3)]
    jobs += [("sweep    S1 and S2 at random clocks", random_job, (), False),
             ("sweep    S1 before each instruction of the tasks", each_job, (), False)]
    jobs += [("defect   " + name, defect_job, change, True) for name, *change in DEFECTS]
    jobs = [job for job in jobs if wanted in job[0]]
    if any(job[1] not in (design_job, time_job) for job in jobs):
        compile_cpu()
    failures = 0

    def run(number, function, arguments):
        try:
            return function(number, *arguments)
        except Exception as error:      # a job that breaks must not stop the others
            return None, "%s: %s" % (type(error).__name__, error)

    with Pool(3) as pool:
        results = [pool.submit(run, n, job[1], job[2]) for n, job in enumerate(jobs)]
        for (name, _, _, defect), result in zip(jobs, results):
            failed, note = result.result()
            # A defect counts only if a check found it, not if the run broke.
            good = failed is not None and bool(failed) == defect
            failures += not good
            note = "found: " + failed[0] if defect and failed else ". ".join(filter(None, [note, *(failed or [])[:3]]))
            print("%s %s: %s" % ("PASS" if good else "FAIL", name, note[:400]), flush=True)
    if not wanted:                      # an IRQ came before each instruction of the tasks
        os.makedirs(os.path.join(WORK, "all"))
        p = Program(os.path.join(WORK, "all"), SHORT)
        places = set(p.instructions)
        missing = sorted(places - POINTS)
        failures += bool(missing)
        jobs.append(None)
        print("%s sweep    an IRQ came before %d of %d different instructions of the tasks%s" % (
            "FAIL" if missing else "PASS", len(places & POINTS), len(places),
            ", not before " + ", ".join("%04X" % a for a in missing) if missing else ""))
    print("%d of %d jobs passed" % (len(jobs) - failures, len(jobs)))
    if not failures:
        shutil.rmtree(WORK)
        if not os.listdir(os.path.dirname(WORK)):
            os.rmdir(os.path.dirname(WORK))
    return failures


if __name__ == "__main__":
    sys.exit(main())
