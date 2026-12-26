#!/usr/bin/env python3
"""Simulate monitor_control.v and buttons.v.

  python run_control_tb.py          everything
  python run_control_tb.py <text>   only jobs with this text in their name. All names start
                                    with "test: " or "defect: "

The real CPU runs tb_control.asm or tb_wait.asm. The bench tb_control.v does a script of
commands and writes a log of all events. This script checks each log against the rules of
the run control (class Rules), and compares the program with a run without stops
(function program): the same instructions, registers and writes.

Needs Icarus Verilog (OSS CAD Suite) and naken_asm (or NAKEN_ASM). Works in
tb/build/control and deletes it after a pass.
"""
import os
import random
import re
import shutil
import subprocess
import sys

sys.dont_write_bytecode = True
TB = os.path.dirname(os.path.abspath(__file__))
HERE = os.path.dirname(TB)
WORK = os.path.join(TB, "build", "control")
sys.path[:0] = [HERE, TB]
import build  # noqa: E402  (puts the OSS CAD Suite on the PATH)
import run_cpu_tests  # noqa: E402
from slots import Pool  # noqa: E402

CPU = ["w65c832.v", "addressing_mode.v", "reg_mode.v", "peripherals.v", "sd_card.v", "spi.v", "uart.v"]
OTHER = ["tb/monitor_run.v", "rtl/monitor_values.v", "tb/sd_card_model.v"]
OWN = ["monitor_control.v", "buttons.v", "monitor_memory_bus.v"]
CARD = "@14010\nea\nea\n6b\n"
KEY, OPCODE, BREAK, IRQ, NMI, COUNT = 1, 6, 7, 8, 9, 10


# ---- Run the bench ----

def read(path):
    with open(path) as fp:
        return fp.read()


def write(path, text):
    with open(path, "w", newline="\n") as fp:
        fp.write(text)


def prepare(folder, program, change=None):
    """Compile the bench in its own folder. change = (file, text, new text)."""
    work = os.path.join(WORK, folder)
    os.makedirs(work)
    for name in OWN:
        shutil.copy(os.path.join(HERE, "rtl", name), work)
    for name in CPU:
        shutil.copy(os.path.join(run_cpu_tests.SRC, name), work)
    if change:
        path = os.path.join(work, change[0])
        text = read(path)
        assert text.count(change[1]) == 1, change
        write(path, text.replace(change[1], change[2]))
    if program:
        base = os.path.join(work, "program")
        build.assemble(os.path.join(TB, program), base, 0xC000)
        build.memory_blocks(base)
    write(os.path.join(work, "card.txt"), CARD)
    return work


def compile_bench(work, bench, files):
    build.tool("iverilog", "-g2005-sv" if bench == "tb_buttons" else "-g2012", "-DTANG_NANO", "-DRGB_LED",
               "-DDEBUG_PORT", "-I", run_cpu_tests.SRC, "-s", bench,
               "-o", os.path.join(work, bench + ".vvp"), os.path.join(TB, bench + ".v"), *files)


def compile_control(work):
    compile_bench(work, "tb_control", [os.path.join(work, n) for n in CPU + OWN]
                  + [os.path.join(HERE, n) for n in OTHER])


def simulate(work, script, *args):
    """Runs a script. Returns the tests of the log: a list of lines for each."""
    write(os.path.join(work, "script.txt"), "".join(
        "%s %s\n" % (line.split()[0], " ".join((line.split()[1:] + ["0"] * 3)[:3])) for line in script))
    out = subprocess.run(["vvp", "-n", "tb_control.vvp", *args], cwd=work, capture_output=True, text=True).stdout
    assert "script done" in out, out[-500:]
    tests, now = [], []
    with open(os.path.join(work, "log.txt")) as fp:
        for line in fp:
            word = line.split()
            if word[0] == "N":
                now = []
                tests.append(now)
            else:
                now.append(word)
    return tests


def program(log):
    """The program without the interrupt handlers and the cuts of block moves: a list of
    (address, registers, [writes])."""
    units, stack = [], []
    unit = None
    opcode = {}
    for word in log:
        if word[0] == "S":
            kind = int(word[2])
            if kind:
                stack.append("hard")
            unit = [word[1], tuple(word[3:]), []]
            hidden = "hard" in stack
            last = units[-1] if units else None
            if hidden:
                pass
            elif last and opcode.get(id(last)) in ("44", "54") and last[0] == word[1]:
                unit = last
            else:
                units.append(unit)
        elif word[0] == "O":
            opcode[id(unit)] = word[1]
            if word[1] in ("00", "02"):
                stack.append("soft")
            if word[1] == "40" and stack:
                stack.pop()
        elif word[0] == "W":
            unit[2].append((word[1], word[2]))
    return units


# ---- The rules of the run control ----

class Rules:
    """Reads the events of one test and tells what is wrong. exact: commands come only
    while the CPU is stopped, so the number of steps is also known."""

    def __init__(self, memory, exact=True):
        self.memory, self.exact = memory, exact
        self.errors = []
        self.slots = [(0, 0)] * 4
        self.op, self.sw = None, 0
        self.breaks = self.instructions = 0
        self.stops = []             # (status, reason, address, instructions)
        self.starts = 0
        self.irqs = self.nmis = 0
        self.goal = None            # what the present command must do: (kind, starts, instructions)
        self.cause = 0              # expected break
        self.wrote = set()
        self.last = None            # last start: kind, address
        self.move = None
        self.opcode = None
        self.arrival = None
        self.asked = [False, False] # an IRQ, an NMI waits
        self.requests = [0, 0]      # how many must be taken

    def bad(self, text):
        self.errors.append(text)

    def check(self, log):
        for word in log:
            getattr(self, "on_" + word[0])(word)
        return self.errors

    def on_X(self, word):
        self.bad(" ".join(word[1:]))

    def on_T(self, _):
        self.bad("timeout")

    def on_Z(self, word):
        # Only a request of the last instruction can still wait, or an IRQ with I = 1.
        if self.request and any(self.asked) and self.last[0] == 0:
            self.bad("a request was not taken")
        self.end = word[1:]

    def on_C(self, word):
        numbers = word[2:]
        if word[1] == "bp":
            self.slots[int(numbers[0])] = int(numbers[1]), int(numbers[2], 16)
        elif word[1] == "op":
            self.op = numbers[1] if numbers[0] == "1" else None
        elif word[1] == "sw":
            self.sw = int(numbers[0])
        elif word[1] == "run":
            self.goal = "run", self.starts, self.instructions
        elif word[1] == "stop":
            self.goal = "stop", self.starts, self.instructions
        elif word[1] == "step":
            self.goal = int(numbers[0]), self.starts, self.instructions
        elif word[1] == "reset":
            self.goal = "reset", 0, 0
            self.asked, self.requests = [False, False], [0, 0]
            self.breaks = self.instructions = self.starts = 0
            self.move = self.last = self.arrival = None
            self.cause = 0
            self.wrote = set()

    def on_K(self, word):
        kind = int(word[1]) - 1
        self.requests[kind] += not self.asked[kind]
        self.asked[kind] = True

    def on_A(self, word):
        address, request = int(word[1], 16), word[2] == "1"
        if self.cause:
            self.bad("no stop for reason %d at %s" % (self.cause, self.arrival))
        self.arrival = word[1]
        again = self.move == word[1]
        code = {i for i, (kind, at) in enumerate(self.slots) if kind == 1 and at == address}
        hits = self.wrote | (code if not request and not again else set())
        self.cause = 0
        kind = self.last[0] if self.last else 0
        if hits:
            self.cause = 2 + min(hits)
        elif kind == 0 and self.last and self.opcode in ("00", "02") and self.sw & 1:
            self.cause = BREAK
        elif kind == 1 and self.sw & 2:
            self.cause = IRQ
        elif kind == 2 and self.sw & 4:
            self.cause = NMI
        elif (self.op and not request and not again and address < 0x10000 and address >> 14 != 2
              and self.memory[address] == int(self.op, 16)):
            self.cause = OPCODE
        self.request, self.again = request, again
        self.wrote = set()

    def on_S(self, word):
        kind = int(word[2])
        # An NMI in the clocks of the opcode read comes first.
        if self.cause and not (self.cause == OPCODE and kind):
            self.bad("no stop for reason %d at %s" % (self.cause, word[1]))
        if word[1] != self.arrival:
            self.bad("start at %s, arrival at %s" % (word[1], self.arrival))
        self.cause = 0
        self.starts += 1
        self.irqs += kind == 1
        self.nmis += kind == 2
        if kind:
            if not self.asked[kind - 1]:
                self.bad("interrupt %d taken without a request at %s" % (kind, word[1]))
            self.asked[kind - 1] = False
        if kind == 0 and self.move != word[1]:
            self.instructions += 1
        self.last = kind, word[1]
        self.move = None
        self.opcode = None

    def on_O(self, word):
        self.opcode = word[1]
        if word[1] in ("44", "54"):
            self.move = self.last[1]

    def on_W(self, word):
        if self.wrote and self.opcode in ("44", "54"):
            self.bad("the block move goes on after the byte of a write breakpoint")
        self.wrote |= {i for i, (kind, at) in enumerate(self.slots) if kind == 2 and at == int(word[1], 16)}

    def on_H(self, word):
        status, reason, address = int(word[1]), int(word[2]), word[3]
        self.breaks += status == 3
        self.stops.append((status, reason, address, self.instructions))
        if address != self.arrival:
            self.bad("stopped at %s, arrival at %s" % (address, self.arrival))
        if int(word[4]) != self.breaks:
            self.bad("hits %s, not %d" % (word[4], self.breaks))
        if int(word[5]) != self.instructions:
            self.bad("%s instructions, not %d" % (word[5], self.instructions))
        if (status == 3) != (self.cause != 0) or status == 3 and reason != self.cause:
            self.bad("stop %d with reason %d at %s, not %d" % (status, reason, address, self.cause))
        self.cause = 0
        goal, starts, instructions = self.goal or ("run", 0, 0)
        starts, instructions = self.starts - starts, self.instructions - instructions
        if status == 2 and self.exact:
            if goal == "run":
                self.bad("stop with reason %d while it runs" % reason)
            elif goal == "stop" and (reason != KEY or starts > 1):
                self.bad("stop key: reason %d after %d starts" % (reason, starts))
            elif goal == "reset" and reason:
                self.bad("reason %d after a reset" % reason)
            elif goal == 1 and (reason != COUNT or starts != 1):
                self.bad("step: reason %d after %d starts" % (reason, starts))
            elif isinstance(goal, int) and goal > 1:
                if reason != COUNT or instructions != goal:
                    self.bad("count %d: reason %d after %d instructions" % (goal, reason, instructions))
                if self.again and not self.request:
                    self.bad("count %d: stop inside a block move" % goal)
        if status == 3 and isinstance(goal, int) and goal > 1 and self.exact and instructions > goal:
            self.bad("count %d: break after %d instructions" % (goal, instructions))


# ---- Tests ----

OFF = ["bp %d 0 0" % i for i in range(4)] + ["op 0 0", "sw 0"]


def begin(speed=5, *more):
    return ["reset", *OFF, "speed %d" % speed, "run", *more]


class Found(Exception):
    pass


class Session:
    """A compiled bench and its reference runs."""

    def __init__(self, folder, source="tb_control.asm", change=None, args=()):
        self.work = prepare(folder, source, change)
        self.args, self.change = args, change
        self.failed = []
        self.count = 0
        compile_control(self.work)
        with open(os.path.join(self.work, "program.bin"), "rb") as fp:
            data = bytes(0x4000) + fp.read()
        self.memory = data + bytes(65536 - len(data))

    def run(self, tests, exact=True, reference=None, name=""):
        """tests: lists of script lines. Returns the Rules object and the log of each."""
        logs = simulate(self.work, [line for test in tests for line in test], *self.args)
        if len(logs) != len(tests):
            self.failed.append("%s: %d tests of %d" % (name, len(logs), len(tests)))
        results = []
        for n, log in enumerate(logs):
            self.count += 1
            rules = Rules(self.memory, exact)
            errors = list(rules.check(log))
            if reference is not None:
                got = program(log)
                if got != reference:
                    k = next((i for i, (a, b) in enumerate(zip(got, reference)) if a != b), min(len(got), len(reference)))
                    errors.append("the program differs at instruction %d: %s, %d of %d" % (
                        k, got[k][:1] if k < len(got) else "-", len(got), len(reference)))
            if errors:
                self.failed.append("%s %d (%s): %s" % (name, n, "; ".join(
                    t for t in tests[n] if t not in OFF)[:150], "; ".join(errors[:2])))
            results.append((rules, log))
        self.found()
        return results

    def found(self):
        """One failure is enough to find a planted defect."""
        if self.change and self.failed:
            raise Found

    def need(self, truth, text):
        if not truth:
            self.failed.append(text)
            self.found()

    def reference(self):
        """The program at full speed without a command. Two runs must be equal."""
        (_, log), (_, second) = self.run([begin() + ["go 8000", "end"]] * 2, name="reference")
        self.units = program(log)
        self.need(self.units == program(second) and len(self.units) > 60, "reference: %d units" % len(self.units))
        self.log = log
        return self.units


def stops_and_steps(s, seeds=6):
    """Steps, counts, slow speeds and random commands do not change the program."""
    ref = s.reference()
    tests = [begin(speed, "stop") + ["until 3000", *(["step %x" % n] if n else ["run"]), "go 10000 %x" % n, "end"]
             for speed in (3, 4, 5) for n in (0, 1, 2, 3, 7, 0x10)]
    results = s.run(tests, reference=ref, name="steps")
    total = s.instructions = len([1 for a in ref])
    for (rules, _), test in zip(results, tests):
        s.need(rules.instructions == total, "%d instructions, not %d" % (rules.instructions, total))
        s.need(rules.stops, "no stop")
    # The count is right for each start, also to the end of a block move.
    s.run([begin(speed) + ["stop", "until 3000", "step %x" % n, "until 100000", "step 1", "until 3000", "step 2",
                           "until 3000", "run", "go 10000", "end"]
           for speed in (4, 5) for n in range(1, total - 3)], reference=ref, name="count")
    for seed in range(seeds):
        # With breakpoints, interrupts, and a second module that holds the CPU (command W).
        args, s.args = s.args, ("+seed=%d" % (seed + 1), "+hold")[:1 + seed % 2]
        mix = random.Random(seed)
        codes, writes = sorted({u[0] for u in ref}), sorted({w[0] for u in ref for w in u[2]})
        s.run([begin(3 + n % 3, *([] if n % 4 == 0 else [
            "bp 0 1 " + mix.choice(codes), "bp 3 2 " + mix.choice(writes), "sw %d" % mix.randrange(8),
            "op %d %s" % (n & 1, mix.choice(("54", "00", "e6", "ca"))),
            "irq %x 400" % mix.randrange(400), "nmi %x 400" % mix.randrange(400)]))
            + ["random %x" % (3000 + 400 * n), "end"] for n in range(12)], exact=False, reference=ref, name="random")
        s.args = args
    return "%d instructions" % total


def breakpoints(s, speeds=(5, 4)):
    """Each address of an instruction, each address that the program writes and each
    opcode, at full speed and slow. Other slots have addresses that must not stop it."""
    ref = s.reference()
    codes = sorted({u[0] for u in ref})
    writes = sorted({w[0] for u in ref for w in u[2]})
    opcodes = sorted({w[1] for w in s.log if w[0] == "O"} | {"ff"})
    code_count = {a: sum(u[0] == a for u in ref) for a in codes}
    write_count = {a: sum(any(w[0] == a for w in u[2]) for u in ref) for a in writes}
    stops = 0
    for speed in speeds:
        finish = ["go 10000", "end"]
        found = s.run([begin(speed, "bp %d 1 %s" % (n % 4, a), "bp %d 1 01%s" % ((n + 1) % 4, a[2:]),
                             "bp %d 2 %s" % ((n + 2) % 4, a)) + finish for n, a in enumerate(codes)],
                      reference=ref, name="code")
        for a, (rules, _) in zip(codes, found):
            s.need([x[2] for x in rules.stops] == [a] * code_count[a], "code %s: stops %s" % (a, rules.stops))
        found = s.run([begin(speed, "bp %d 2 %s" % (n % 4, a), "bp %d 2 01%s" % ((n + 1) % 4, a[2:]),
                             "bp %d 1 %s" % ((n + 2) % 4, a)) + finish for n, a in enumerate(writes)],
                      reference=ref, name="write")
        for a, (rules, _) in zip(writes, found):
            s.need(len(rules.stops) == write_count[a], "write %s: %d stops" % (a, len(rules.stops)))
            stops += len(rules.stops)
        found = s.run([begin(speed, "op 1 " + op) + finish for op in opcodes], reference=ref, name="opcode")
        for op, (rules, _) in zip(opcodes, found):
            want = sum(s.memory[int(u[0], 16)] == int(op, 16) for u in ref)
            s.need(len(rules.stops) == want, "opcode %s: %d stops, not %d" % (op, len(rules.stops), want))
        # All at the same time, with steps after the stops too. The switch for BRK and COP.
        mix = random.Random(speed)
        tests = []
        for n in range(24):
            slots = ["bp %d %d %s" % (i, 1 + i % 2, mix.choice((codes, writes)[i % 2])) for i in range(4)]
            tests.append(begin(speed, *slots, "op %d %s" % (n & 1, mix.choice(opcodes)), "sw %d" % (n >> 1 & 1))
                         + ["go 10000 %x" % mix.choice((0, 0, 1, 2, 5)), "end"])
        s.run(tests, reference=ref, name="mix")
    (rules, _), = s.run([begin(5, "sw 1", "go 10000")], reference=ref, name="BRK and COP")
    s.need([x[1] for x in rules.stops] == [BREAK] * 4, "BRK and COP: %s" % rules.stops)
    return "%d code addresses, %d write addresses with %d stops, %d opcodes" % (
        len(codes), len(writes), stops, len(opcodes))


PERIOD = 400                    # clocks from one request to the next, longer than a handler


def interrupts(s, kinds=(0, 1), step=1, part=(0, 1)):
    """IRQs or NMIs while the program runs in single steps, one test for each delay of the
    first: so there is one at each clock. Each is taken one time, and the program does the
    same as without them."""
    ref = s.reference()
    seen, total = set(), 0
    for kind in kinds:
        name = ("irq", "nmi")[kind]
        delays = range(part[0], PERIOD, step * part[1])
        tests = [begin(5, "%s %x %x" % (name, d, PERIOD), "stop", "sw %d" % (0 if d % 5 else 6)) + [
            "until 3000", "go 10000 1 1", "end"] for d in delays]
        for d, (rules, log) in zip(delays, s.run(tests, reference=ref, name=name)):
            taken, handler = rules.nmis if kind else rules.irqs, int(rules.end[1 + kind], 16)
            s.need(rules.requests[kind] - 1 <= taken <= rules.requests[kind] and handler == taken > 2,
                   "%s at clock %d: %d requests, taken %d times, handler %d" % (
                       name, d, rules.requests[kind], taken, handler))
            total += taken
            seen |= {w[1] for w in log if w[0] == "S" and w[2] != "0"}
    s.need(len(seen) > (40 if step == 1 else 15), "interrupts only at %d addresses" % len(seen))
    # At full speed, with breakpoints, the switches and random commands.
    mix = random.Random(5)
    codes, writes = sorted({u[0] for u in ref}), sorted({w[0] for u in ref for w in u[2]})
    tests = []
    for n in range(60 if step == 1 else 10):
        tests.append(begin(5 - n % 2, "irq %x" % mix.randrange(1500), "nmi %x" % mix.randrange(1500),
                           "sw %d" % mix.randrange(8), "bp 0 1 " + mix.choice(codes), "bp 2 2 " + mix.choice(writes),
                           "op %d %02x" % (n % 3 == 0, mix.choice((0x54, 0x00, 0xA9, 0xE6))))
                     + ["go 10000 %x" % mix.choice((0, 0, 1, 3)), "end"])
    both = 0
    for rules, _ in s.run(tests, reference=ref, name="breaks"):
        both += rules.irqs == 1 and rules.nmis == 1
        s.need(rules.irqs < 2 and rules.nmis < 2, "breaks: %d IRQ, %d NMI" % (rules.irqs, rules.nmis))
    s.need(both > len(tests) // 2, "only %d runs with both" % both)
    # The count of instructions while an interrupt comes, also in a block move.
    s.run([begin(4 + n % 2, "irq %x" % (n * 9), "nmi %x" % (n * 13 + 5), "stop")
           + ["until 3000", "go 10000 %x" % (2 + n % 5), "end"] for n in range(120 if step == 1 else 20)],
          reference=ref, name="count")
    return "%d delays, %d interrupts in steps, at %d addresses" % (len(delays) * len(kinds), total, len(seen))


def waiting(s):
    """WAI, the SD card with and without a card, and reset. The addresses are in
    tb_wait.asm: 4004 and 4030 WAI, 4008 CLI, 4038 JSL to the card, 403E write to it."""
    def stops(rules, wanted, name):
        got = [x[:3] for x in rules.stops]
        wanted = [(status, reason, "%06x" % address) for status, reason, address in wanted]
        s.need(got == wanted, "%s: stops %s" % (name, got))

    # A stop and two steps in the WAI, then an IRQ. With I = 1 the program goes on after
    # the WAI, and the IRQ comes one instruction after the CLI.
    for speed in (4, 5):
        (rules, _), = s.run([begin(speed) + ["wait 300", "stop", "wait 200", "step 1", "step 1", "wait 200",
                                             "press 1", "until 3000", *["step 1", "until 3000"] * 4, "end"]],
                            exact=False, name="WAI")
        stops(rules, [(2, KEY, 0x4005), (2, COUNT, 0x4008), (2, COUNT, 0x4009), (2, COUNT, 0x400A),
                      (2, COUNT, 0x4013)], "WAI")
        s.need(rules.irqs == 1, "WAI: %d IRQ" % rules.irqs)

    s.args = ("+card",)
    logs = s.run([begin(5) + ["wake 100", "go 80000", "end"],
                  # Code at 0x014010, and not at 0x4010. A write to 0x010202, not to 0x0202
                  begin(5, "bp 0 1 14010", "bp 1 2 10202", "bp 2 1 14012") + ["wake 100", "go 80000", "end"],
                  begin(5, "bp 3 1 4011", "op 1 ea") + ["wake 100", "go 80000", "end"],
                  begin(4, "stop") + ["wake 100", "until 3000", "go 80000 1", "end"],
                  # A stop while the card is read for the instruction at 0x014010
                  begin(5) + ["wake 100", "wait 2000", "stop", "until 80000", "step 2", "go 80000", "end"]],
                 name="SD card")
    ref = program(logs[0][1])
    s.need(len(ref) == 23, "SD card: the program has %d instructions" % len(ref))
    for n, (rules, log) in enumerate(logs):
        s.need(program(log) == ref and rules.end[0] == "63", "SD card, test %d: the program differs" % n)
    stops(logs[1][0], [(3, 2, 0x14010), (3, 4, 0x14012), (3, 3, 0x4042)], "breakpoints on the SD card")
    stops(logs[2][0], [(3, OPCODE, 0x4009), (3, OPCODE, 0x400A), (3, OPCODE, 0x4010), (3, 5, 0x4011)], "opcode")
    stops(logs[4][0], [(2, KEY, 0x14011), (2, COUNT, 0x403C)], "stop while the card is read")
    s.args = ()

    # No card: the CPU waits for ever, only a reset helps. It keeps the breakpoint, and a
    # stopped CPU stays stopped. A CPU that runs goes on.
    (rules, _), = s.run([begin(5, "bp 1 1 4002") + [
        "until 3000", "wake 100", "run", "wait 4000", "stop", "wait 3000", "step 1", "wait 900",
        "keep", "until 3000", "step 1", "until 3000", "step 1", "until 3000",
        "keep", "until 3000", "bp 1 0 0", "run", "wait 40", "keep", "wait 1000", "end"]], exact=False, name="no card")
    stops(rules, [(3, 3, 0x4002), (2, 0, 0x4000), (3, 3, 0x4002), (2, COUNT, 0x4003), (2, 0, 0x4000)], "no card")
    s.need(rules.starts > 10, "a running CPU does not run after a reset: %d starts" % rules.starts)
    return "%d instructions with the card" % len(ref)


def fast_steps(s, runs=60):
    """Steps that come while the CPU waits for the painter are not lost."""
    s.reference()
    tests = [begin(5, "stop") + ["until 3000", "wait %x" % (40 * n), *["step 1"] * 6, "wait 1500", "end"]
             for n in range(runs)]
    for n, (rules, _) in enumerate(s.run(tests, exact=False, name="fast steps")):
        s.need(rules.starts == 6 and rules.stops[-1][:2] == (2, COUNT), "6 steps: %d starts" % rules.starts)
    return "%d x 6 steps" % runs


def ends(s):
    """STP: the CPU never comes back. A stop and steps do nothing bad, a reset helps."""
    s.reference()
    (rules, _), = s.run([begin(5) + ["go 8000", "stop", "step 1", "step 1", "wait 700", "keep", "until 3000",
                                     "step 1", "until 3000", "end"]], exact=False, name="STP")
    s.need([x[2] for x in rules.stops] == ["004000", "004001"], "STP: %s" % rules.stops)
    return "stops %s" % rules.stops


def control_job(folder, test, source, change=None, **options):
    s = Session(folder, source, change)
    try:
        note = test(s, **options)
    except Found:
        note = ""
    except (AssertionError, AttributeError, IndexError, StopIteration, ValueError, KeyError, TypeError) as error:
        if not change:
            raise
        s.failed.append("the test ends with %r" % error)
        note = ""
    return s.failed, "%d runs, %s" % (s.count, note)


def same_job(folder, change=None):
    work = prepare(folder, "tb_control.asm", change)
    write(os.path.join(work, "script.txt"), "")
    compile_control(work)
    text = subprocess.run(["vvp", "-n", "tb_control.vvp", "+same"], cwd=work, capture_output=True, text=True).stdout
    good = re.search("same: ALL TESTS PASSED, (.*)", text)
    return [] if good else [text.strip()[-300:]], good[1] if good else ""


def buttons_job(folder, change=None):
    work = prepare(folder, None, change)
    compile_bench(work, "tb_buttons", [os.path.join(work, "buttons.v")])
    text = subprocess.run(["vvp", "-n", "tb_buttons.vvp"], cwd=work, capture_output=True, text=True).stdout
    failed = re.findall("FAIL: (.*)", text)
    good = re.search("tb_buttons: ALL TESTS PASSED, (.*)", text)
    return failed or ([] if good else ["no result"]), good[1] if good else ""


C, B, M = OWN
MAIN, WAIT = "tb_control.asm", "tb_wait.asm"
few = dict(kinds=(0, 1), step=20)
# (what is wrong, (file, text, new text), test that must find it)
DEFECTS = [
    ("code breakpoint compares 16 bits", (C, "bp_addresses[24 * i +: 24] == address", "bp_addresses[24 * i +: 16] == address[15:0]"), breakpoints),
    ("write breakpoint compares 16 bits", (C, "bp_addresses[24 * i +: 24] == bus_address", "bp_addresses[24 * i +: 16] == bus_address[15:0]"), breakpoints),
    ("the first instruction after a stop is checked again", (C, "wire       arrive = fetch && !seen && !reset;",
        "reg twice = 0;\nwire arrive = fetch && (!seen || (!stop_on && !twice)) && !reset;\n"
        "always @(posedge clk) twice <= !start && (twice || (arrive && seen));"), breakpoints),
    ("the CPU stops one instruction late", (C, "stop_here = breaks || counted || look ||", "stop_here = look ||"), breakpoints),
    ("the stop comes one clock late", (C, "stop = stop_on || stop_here ||", "stop = stop_on ||"), breakpoints),
    ("a write breakpoint does not end a block move", (C, "stop_here || at_write != 0 ||", "stop_here ||"), breakpoints),
    ("only the last byte of a write is checked", (C, "wrote | at_write;", "at_write;"), breakpoints),
    ("a breakpoint stops between the bytes of a block move", (C, "is_new = !request && !again", "is_new = !request"), breakpoints),
    ("the opcode is taken one clock early", (C, "look_end = looking && granted", "look_end = mem_grant && looking"), breakpoints),
    ("the CPU goes on before the opcode is known", (C, "stop_on <= looking && !look_end;", "stop_on <= 0;"), breakpoints),
    ("a write breakpoint ends a block move one byte late", (C, "stop_here || at_write != 0 ||", "stop_here || wrote != 0 ||"), breakpoints),
    ("breaks are counted at each stop", (C, "clk, reset, breaks || breaks_op, hits", "clk, reset, breaks || breaks_op || counted, hits"), breakpoints),
    ("no reason for BRK", (C, "from_brk && sw_state[0] ? BREAK", "from_brk && sw_state[1] ? BREAK"), breakpoints),
    ("a breakpoint stops before an interrupt", (C, "is_new = !request && !again", "is_new = !again"), interrupts),
    ("IRQ and NMI switches exchanged", (C, "from_irq && sw_state[1]", "from_irq && sw_state[2]"), interrupts),
    ("the IRQ request is not cleared", (B, "else if (irq_taken) irq <= 0;", ""), interrupts),
    ("irq_taken comes with an NMI too", (C, "irq_taken = start && request && !nmi_pending", "irq_taken = start && request"), interrupts),
    ("the count has the bytes of a block move", (C, "if (is_new) count <= count - 1", "if (!request) count <= count - 1"), stops_and_steps),
    ("the count has the interrupts", (C, "if (is_new) count <= count - 1", "if (!again) count <= count - 1"), interrupts),
    ("the count stops inside a block move", (C, "count == 0 && (request || !again)", "count == 0"), stops_and_steps),
    ("one instruction too many in a count", (C, "    count <= cmd_count;", "    count <= cmd_count + 1;"), stops_and_steps),
    ("a step does not wait for the painter", (C, "fresh && go && !busy && !frame", "fresh && go"), stops_and_steps),
    ("a step is lost while the painter works", (C, "steps <= steps + !start;", "steps <= 1;"), fast_steps),
    ("a step for a CPU in WAI is kept", (C, "(running || !waiting)", "1"), waiting),
    ("the opcode of the SD card is checked", (C, "&& is_new && block_ram", "&& is_new"), waiting),
    ("a reset lets a stopped CPU run", (C, "    counting <= 0;\n    steps <= 0;\n    seen <= 0;", "    running <= 1;\n    counting <= 0;\n    steps <= 0;\n    seen <= 0;"), waiting),
    ("a reset keeps the reason", (C, "      broke <= 0;\n      why <= 0;", ""), waiting),
    ("the SD card is fast: the CPU does not wait", (M, "bus_fast = bank_0 && !is_io;", "bus_fast = !is_io;"), waiting),
    ("the old reset of the screen is missing", (C, "    first <= 1;\n", ""), same_job),
    ("the copy waits one clock", (C, "held && !fresh && !full && !look", "held && seen && !fresh && !full && !look"), same_job),
    ("no debounce", (B, "count == CLOCK / 100 - 1", "count == 3"), buttons_job),
    ("an IRQ for press and release", (B, "press <= sync[1];", "press <= 1;"), buttons_job),
    ("the IRQ request is not cleared", (B, "else if (irq_taken) irq <= 0;", ""), buttons_job),
    ("a reset keeps the IRQ", (B, "if (reset) irq <= 0;\n  else if", "if"), buttons_job),
    ("both buttons reset again and again", (B, "else if (both_count != CLOCK) both_count", "else if (both_count == CLOCK) both_count <= 0;\n  else both_count"), buttons_job),
    ("one button is enough for the reset", (B, "both = s1_down && s2_down", "both = s1_down"), buttons_job),
    ("S1 is also an IRQ in the system mode", (B, "(s1_press && !mode_system)", "s1_press"), buttons_job),
    ("button_0 has the wrong level", (B, "button_0 = !(", "button_0 = ("), buttons_job),
]
FEW = {interrupts: few, stops_and_steps: dict(seeds=1), breakpoints: dict(speeds=(5, 4))}


def main():
    if len(sys.argv) > 2 or sys.argv[1:2] in (["-h"], ["--help"]):
        sys.exit(__doc__)
    only = sys.argv[1] if len(sys.argv) == 2 else ""
    jobs = [("test: same as monitor_run.v", lambda f: same_job(f), False), ("test: buttons", lambda f: buttons_job(f), False)]
    for name, test, source, options in (
            ("stops and steps", stops_and_steps, MAIN, {}), ("breakpoints", breakpoints, MAIN, {}),
            ("fast steps", fast_steps, MAIN, {}), ("STP", ends, MAIN, {}), ("WAI, SD card, reset", waiting, WAIT, {}),
            *(("%s at each clock, part %d of 2" % (("IRQ", "NMI")[k], p + 1), interrupts, MAIN,
               dict(kinds=(k,), part=(p, 2))) for k in (0, 1) for p in (0, 1))):
        jobs.append(("test: " + name, lambda f, t=test, s=source, o=options: control_job(f, t, s, **o), False))
    for name, change, test in DEFECTS:
        if test in (same_job, buttons_job):
            job = lambda f, t=test, c=change: t(f, c)  # noqa: E731
        else:
            job = lambda f, t=test, c=change: control_job(  # noqa: E731
                f, t, WAIT if t is waiting else MAIN, c, **FEW.get(t, {}))
        jobs.append(("defect: %s (%s)" % (name, test.__name__), job, True))
    jobs = [job for job in jobs if only in job[0]]
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_cpu_tests.SRC = os.path.join(WORK, "cpu")
    run_cpu_tests.prepare_sources()
    failures = 0
    with Pool(10) as pool:
        for (name, _, defect), (failed, note) in zip(jobs, pool.map(lambda x: x[1][1]("%d" % x[0]), enumerate(jobs))):
            ok = bool(failed) == defect
            failures += not ok
            print("%s  %s: %s" % ("PASS" if ok else "FAIL", name, "; ".join(failed[:1 if defect else 4])[:300 if defect else 1500]
                                  if failed else note), flush=True)
    if failures:
        print("%d failed. See %s" % (failures, WORK))
        return 1
    shutil.rmtree(WORK)
    if not os.listdir(os.path.dirname(WORK)):
        os.rmdir(os.path.dirname(WORK))
    print("passed (only a part was run)" if only else "all passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
