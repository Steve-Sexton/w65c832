#!/usr/bin/env python3
"""Test prime.asm in the simulation. No board.

  python -B check.py             everything
  python -B check.py <text>      only jobs with this text in their line

  small      the program with 2^127 - 1 and 2^113 - 1: all numbers after each step, and the text
  cases      one step from special numbers: 0, 1, only ones, single bits, the ends of the carries
  program    the program as it is: all 1040 numbers, the text, the time, the color LED together with its text
  width      the same with 16 bit registers. Its time must be the one in the text of the program
  reset      S1 at many different clocks. After it, the program must start again and be right
  buttons    S2 and bytes from the PC at the right and at the wrong time, with an IRQ that never ends
  defect     a planted defect in a copy of the program must be found

The program runs in the design "system" (sim_top.v) in Verilator, with the parts and the clock that
build.py gives to the design "prime". The expected numbers are calculated here, with Python. The
times come from the clocks of the simulation. Exit code 0 only if all is right.

The RAM of the simulation starts with random bytes, as after a reset on a board that was in use.

Needs OSS CAD Suite, g++ (or SST_GXX) and naken_asm (or NAKEN_ASM), as tb/run_lcd_tb.py does. Works in
tangnano20k/tb/build/prime and deletes it after a pass.
"""
import os
import random
import re
import shutil
import subprocess
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
BOARD = os.path.join(os.path.dirname(os.path.dirname(HERE)), "tangnano20k")
TB = os.path.join(BOARD, "tb")
WORK = os.path.join(TB, "build", "prime")
sys.path[:0] = [TB, BOARD]
import build  # noqa: E402
import fast_build  # noqa: E402
import run_cpu_tests  # noqa: E402
from sim_link import FLAGS, GXX  # noqa: E402
from slots import Pool  # noqa: E402

CLOCK = build.CPU_CLOCK
BIT = (CLOCK + 57600) // 115200         # clocks for a bit of the serial port
NUM_BYTES = 68                          # NUM is at 0, 17 words
CASES_AT = 0x200                        # the numbers of the job "cases" in the RAM
BLUE, GREEN, YELLOW = 0x000010, 0x001000, 0x101000
NAMES = {521: "2^521 - 1", 523: "2^523 - 1"}    # what the text says, also in the small program
SMALL = [("P1        equ 521", "P1        equ 127"), ("P2        equ 523", "P2        equ 113"),
         ("WORDS     equ 17 ", "WORDS     equ 4 "), ("SQ_WORDS  equ 34 ", "SQ_WORDS  equ 8 "),
         ("ODD       equ 1 ", "ODD       equ 0 "),
         ("HOLD      equ 7500000", "HOLD      equ 75000")]     # 0.01 s, to save time
WIDTH_16 = [("WIDTH     equ 32", "WIDTH     equ 16")]


class Wrong(Exception):
    """The program does not do what this file calculates."""


# ---------------------------------------------------------------- what must come out

def step(number, p):
    return (number * number - 2) % (2**p - 1)


def numbers(p):
    """The number after each step of the test."""
    found, number = [], 4
    for _ in range(p - 2):
        number = step(number, p)
        found.append(number)
    return found


def digits(number):
    text = str(number)
    return "".join("  %s\n" % text[n:n + 64] for n in range(0, len(text), 64))


def text_of(primes, time_16):
    """The complete text of one run, as a pattern. Each (time) is a group."""
    first, second = primes
    rule = ("Start with 4. Square it, subtract 2, divide by this number, keep the remainder.\n"
            "Do this again and again. If the last remainder is 0, the number is prime.\n"
            "The last remainder:\n")

    def answer(name, p, steps):
        last = numbers(p)[-1]
        return re.escape(digits(2**p - 1) + rule + digits(last) + "%s is %s. %d steps in " % (
            name, "NOT prime" if last else "PRIME", steps)) + r"(\d\.\d{3}) s\.\n"

    return (re.escape("\nW65C832: a 6502 with 32 bit registers. It was never made as a chip.\n"
                      "\nIs 2^521 - 1 a prime number? It has 157 digits:\n") + answer(NAMES[521], first, 519)
            + re.escape("In 1952 the computer SWAC found this prime number.\n"
                        "\nIs 2^523 - 1 a prime number? It has 158 digits:\n") + answer(NAMES[523], second, 521)
            + re.escape("\nThe same program with 16 bit registers needs %s s for 2^521 - 1.\n"
                        "Press S2, or a key on the PC, to start again.\n" % time_16))


def cases(p):
    """Numbers less than 2^p - 1 for one step."""
    top, rnd = 2**p - 1, random.Random(p)
    root = 2**((p + 1) // 2)            # its square is 2 modulo 2^p - 1
    found = [0, 1, 2, 3, top - 1, top - 2, top - 3, root, top - root, root + 1, root - 1]
    for bit in (15, 16, 31, 32, 63, 64, 255, 256, p - 32, p - 2, p - 1):
        found += [1 << bit, top - (1 << bit)]
    for word in (0x80000000, 0xFFFF0000, 0x0000FFFF, 0x00010001, 0xFFFFFFFE):
        found.append(sum(word << n for n in range(0, 544, 32)) % top)
    count = (0x1000 - CASES_AT) // NUM_BYTES
    assert len(found) < count
    return found + [rnd.randrange(top) for _ in range(count - len(found))]


# ---------------------------------------------------------------- the simulation

def compile_design():
    """-> the program that simulates the design"""
    run_cpu_tests.SRC = os.path.join(WORK, "src")
    run_cpu_tests.prepare_sources()
    root = os.path.join(build.SUITE, "share", "verilator")
    env = dict(os.environ, VERILATOR_ROOT=root.replace("\\", "/"),
               PATH=os.pathsep.join([os.path.dirname(GXX), os.environ["PATH"]]))

    def tool(*command):
        result = subprocess.run(command, cwd=WORK, env=env, capture_output=True, text=True, errors="replace")
        if result.returncode:
            raise RuntimeError("%s\n%s" % (command[0], (result.stdout + result.stderr)[-3000:]))

    sources = [os.path.join("src", os.path.basename(name)) for name in build.SYSTEM + build.CPU]
    sources += [os.path.join(BOARD, "rtl", name) for name in ("tang20k_system.v", "ws2812.v")]
    tool("verilator_bin", "--cc", "-O3", "--threads", "1", "--x-assign", "fast", "-Wno-fatal", "-Wno-lint", "-Wno-style",
         "-Wno-MULTIDRIVEN", *(build.DEFINES + build.MORE_DEFINES["prime"]).split(), "-Isrc", "--top-module", "sim_top",
         "--Mdir", "obj", os.path.join(HERE, "sim_top.v"), *sources)
    shutil.copy(os.path.join(HERE, "sim_main.cpp"), WORK)
    fast_build.compile_model(lambda command, _: tool(*command), GXX, FLAGS, WORK, "sim_main.cpp", "prime.exe", WORK)


class Program:
    """prime.asm with changes, in its own folder."""

    def __init__(self, folder, changes=(), ram=b"", more=""):
        text = run_cpu_tests.read(os.path.join(BOARD, build.OTHER_ROM["prime"]))
        for old, new in changes:
            assert text.count(old) == 1, "%d times: %s" % (text.count(old), old)
            text = text.replace(old, new)
        os.makedirs(folder)
        self.folder = folder
        run_cpu_tests.write(os.path.join(folder, "prime.asm"), text + more)
        result = subprocess.run([run_cpu_tests.NAKEN, "-l", "-type", "bin", "-o", "prime.bin", "prime.asm"],
                                cwd=folder, capture_output=True, text=True)
        if result.returncode or "rror" in result.stdout:
            raise RuntimeError("naken_asm: " + " ".join(x for x in result.stdout.splitlines() if "rror" in x))
        with open(os.path.join(folder, "prime.bin"), "rb") as fp:
            rom = fp.read()
        if len(rom) > 4096:
            raise RuntimeError("the program has %d bytes" % len(rom))
        self.size = len(rom)
        old = random.Random(folder[-3:]).randbytes(4096)
        ram = old[:CASES_AT] + ram + old[CASES_AT + len(ram):]
        for name, data in (("rom.txt", rom.ljust(4096, b"\xff")), ("ram.txt", ram)):
            run_cpu_tests.write(os.path.join(folder, name), "".join("%02x\n" % b for b in data))
        self.labels, label = {}, None
        for line in run_cpu_tests.read(os.path.join(folder, "prime.lst")).splitlines():
            found = re.match(r"(\w+):", line)
            if found and not line.startswith("0x"):
                label = found[1]
            found = re.search(r"(?:^|\))0x([0-9a-f]+): ", line)     # it can stand behind a macro
            if found and label:
                self.labels[label] = int(found[1], 16)
                label = None

    def run(self, end, count, clocks, dump=(), at=(), pins=()):
        """Run until the label end came count times and the serial port is quiet. count = 0: always
        until clocks. Sets text, times, dumps {label: [number]}, seen {label: [clock]}, colors."""
        orders = ["ram %d" % NUM_BYTES, "bit %d" % BIT]
        orders += ["dump %d" % self.labels[name] for name in dump] + ["at %d" % self.labels[name] for name in at]
        orders += list(pins) + ["end %d %d %d" % (self.labels[end], count, clocks)]
        result = subprocess.run([os.path.join(WORK, "prime.exe")], cwd=self.folder, input="\n".join(orders) + "\n",
                                capture_output=True, text=True)
        lines = [line.split() for line in result.stdout.splitlines()]
        if result.returncode or not lines or lines[-1][0] != "end":
            raise RuntimeError("the simulation stopped with code %d" % result.returncode)
        names = {self.labels[name]: name for name in (*dump, *at)}
        self.seen, self.dumps = {name: [] for name in names.values()}, {name: [] for name in dump}
        self.sent, self.colors = [], []
        for line in lines[:-1]:
            if line[0] == "at":
                self.seen[names[int(line[1])]].append(int(line[2]))
                if len(line) == 4:
                    self.dumps[names[int(line[1])]].append(int.from_bytes(bytes.fromhex(line[3]), "little"))
            elif line[0] == "tx":
                self.sent.append((int(line[1]), int(line[2])))
            else:
                self.colors.append((int(line[1]), int(line[2], 16)))
        if any(value < 0 for _, value in self.sent):
            raise Wrong("a byte on the serial port has no stop bit")
        if count and int(lines[-1][1]) >= clocks:
            raise Wrong("the program does not come to its end")
        # What a terminal shows. The carriage returns of the clock must come at the start of a line.
        text = bytes(value for _, value in self.sent).decode("latin-1").replace("\r\n", "\n")
        if re.search(r"[^\r\n]\r", text):
            raise Wrong("a carriage return in the middle of a line")
        self.text = text.replace("\r", "")
        self.end = int(lines[-1][1])


def compare(got, want, name):
    for n, (a, b) in enumerate(zip(got, want)):
        if a != b:
            raise Wrong("%s: number %d is %x, not %x" % (name, n + 1, a, b))
    if len(got) != len(want):
        raise Wrong("%s: %d numbers, not %d" % (name, len(got), len(want)))


def printed_time_16():
    """The time in the text of the program. The job "width" measures if it is right."""
    text = run_cpu_tests.read(os.path.join(BOARD, build.OTHER_ROM["prime"]))
    return re.search(r"16 bit registers needs (\d\.\d{3}) s", text)[1]


def check_led(program, hold):
    """The colors of the LED. The color of an answer must come when its line is complete on the serial
    port, and both must stay for hold clocks. -> the clocks that each answer stays"""
    # A color between two stores stays for less than 100 clocks.
    after = [clock for clock, _ in program.colors[1:]] + [10**12]
    colors = [(clock, color, end) for (clock, color), end in zip(program.colors, after) if end - clock >= 100]
    if [color for _, color, _ in colors] != [BLUE, GREEN, BLUE, YELLOW]:
        raise Wrong("the colors of the LED are %s" % ["%06x" % color for _, color, _ in colors])
    stays = []
    for start, color, end in colors[1::2]:
        before = [(clock, value) for clock, value in program.sent if clock < start]
        lines = bytes(value for _, value in before).decode("latin-1").replace("\r\n", "\n").replace("\r", "")
        answer = re.search(r"\n2\^\d+ - 1 is (PRIME|NOT prime)\. \d+ steps in \d\.\d{3} s\.\n\Z", lines)
        if not answer or color != {"PRIME": GREEN, "NOT prime": YELLOW}[answer[1]]:
            raise Wrong("the LED gets the color %06x when the text is ...%r" % (color, lines[-60:]))
        wait = start - before[-1][0] - 10 * BIT         # after the stop bit of the last byte
        if not -5 < wait < BIT:
            raise Wrong("the LED gets the color %06x %d clocks after the text" % (color, wait))
        stays.append(min([end] + [clock for clock, _ in program.sent if clock > start]) - start)
        if not hold <= stays[-1] < 1.05 * hold:
            raise Wrong("the color %06x and its text stay for %d clocks, not %d" % (color, stays[-1], hold))
    return stays


def whole(folder, primes, changes=(), width_time=False, hold=CLOCK):
    """One run of the program from the reset to its end, and all comparisons."""
    program = Program(folder, changes)
    program.run("wait_up", 1, 400000000, ["square_end"], ["squarings", "square", "check_zero"])
    mask = (1 << 32 * (primes[0] // 32 + 1)) - 1
    want = [numbers(p) for p in primes]
    compare([n & mask for n in program.dumps["square_end"]], want[0] + want[1], "steps")
    found = re.fullmatch(text_of(primes, printed_time_16()), program.text)
    if not found:
        raise Wrong("the text is %r" % program.text)
    if max(map(len, program.text.split("\n"))) > 79:
        raise Wrong("a line has more than 79 characters")
    # The clocks of each calculation, from its first step to its end.
    starts, ends, clocks = program.seen["squarings"], program.seen["check_zero"], []
    count = primes[0] - 2
    ends = [next(e for e in ends if e > s) for s in (starts[0], starts[count])]
    for start, end, shown in zip((starts[0], starts[count]), ends, found.groups()):
        clocks.append(end - start)
        if abs(clocks[-1] / CLOCK - float(shown)) > 0.0008:
            raise Wrong("%d clocks are %.4f s, but the text says %s s" % (clocks[-1], clocks[-1] / CLOCK, shown))
    if width_time and found[1] != printed_time_16():
        raise Wrong("%s s, but the text of the program says %s s" % (found[1], printed_time_16()))
    stays = check_led(program, hold)
    squares = [e - s for s, e in zip(program.seen["square"], program.seen["square_end"])][:count]
    return "%d numbers. ROM %d bytes. 2^%d - 1: %d clocks (%.4f s, the text says %s), %.0f for a step without the clock on " \
           "the serial port. 2^%d - 1: %d clocks (%.4f s, %s). The answers with their colors " \
           "stay for %.3f s and %.3f s. All text is out after %.2f s" % (
               len(program.dumps["square_end"]), program.size, primes[0], clocks[0], clocks[0] / CLOCK, found[1],
               sum(squares) / len(squares), primes[1], clocks[1], clocks[1] / CLOCK, found[2],
               *(n / CLOCK for n in stays), program.end / CLOCK)


def small(folder, changes=()):
    return whole(folder, (127, 113), [*SMALL, *changes], hold=CLOCK // 100)


CASES = """
cases:
  exponent(P1)
  ldy.l #0
cases_next:
  ldx.l #0
cases_copy:
  lda 0x%x,y
  sta NUM,x
  iny
  iny
  iny
  iny
  inx
  inx
  inx
  inx
  cpx.l #%d
  bne cases_copy
  phy
  jsr square
cases_end:
  ply
  cpy.l #%d
  bne cases_next
cases_done:
  bra cases_done
"""


def one_step(folder, p, changes=()):
    """One step from each number of cases()."""
    table = cases(p)
    ram = b"".join(n.to_bytes(NUM_BYTES, "little") for n in table)
    program = Program(folder, [("again:\n", "again:\n  jmp cases\n"), *changes], ram,
                      (CASES % (CASES_AT, NUM_BYTES, len(ram))).replace("P1", {521: "P1", 523: "P2"}[p]))
    program.run("cases_done", 1, 10000000, ["cases_end"])
    compare(program.dumps["cases_end"], [step(n, p) for n in table], "one step")
    return "%d numbers" % len(table)


def reset(folder, seed):
    """S1 again and again, at random clocks of a run. Then one complete run."""
    program = Program(folder, SMALL)
    rnd, now, pins = random.Random(seed), 20000, []
    for _ in range(12):
        now += rnd.randrange(3900000)
        pins += ["pin %d s1 1" % now, "pin %d s1 0" % (now + rnd.randrange(3, 3000))]
    program.run("wait_down", 0, now + 45000000, ["square_end"], ["again"], pins)
    if len(program.seen["again"]) != 13:
        raise Wrong("%d starts of the program, not 13" % len(program.seen["again"]))
    want = numbers(127) + numbers(113)
    compare([n & (1 << 128) - 1 for n in program.dumps["square_end"]][-len(want):], want, "steps after the last reset")
    if not re.search(text_of((127, 113), printed_time_16()) + r"\Z", program.text):
        raise Wrong("the text after the last reset is %r" % program.text[-1500:])
    return "12 resets, then a complete run"


def buttons(folder):
    """IRQ is low all the time. S2 and a byte while the program calculates must do nothing. S2 that
    is still down at the end must do nothing. After that, S2 and a byte start the program again."""
    program = Program(folder, SMALL)
    million = 1000000
    pins = ["pin 0 irq 1", "pin %d s2 1" % million, "pin %d s2 0" % (million + 200000), "key %d 65" % (2 * million),
            "pin %d s2 1" % (3 * million), "pin %d s2 0" % (40 * million),
            "pin %d s2 1" % (42 * million), "pin %d s2 0" % (42 * million + 300000), "key %d 13" % (80 * million)]
    program.run("wait_down", 0, 118 * million, (), ["again"], pins)
    starts = program.seen["again"]
    if [n // 100000 for n in starts[1:]] != [420, 800]:
        raise Wrong("the program starts at the clocks %s" % starts)
    if not re.fullmatch(text_of((127, 113), printed_time_16()) * 3, program.text):
        raise Wrong("the text is not three complete runs: %r" % program.text)
    return "3 starts: reset, S2, a byte. The text of a run stays until its end"


DEFECTS = [
    ("the last carry of a chain is lost", one_step, (521,), [("  adc.l #0\n  sta SQ+4*WORDS,x", "  sta SQ+4*WORDS,x")]),
    ("bit P of the sum does not count", one_step, (523,), [("  sec\n  subtract(1)\n", "  sec\n  subtract(2)\n")]),
    ("the borrow stops after one word", one_step, (521,), [("  compare_x(4*WORDS)\n", "  compare_x(8)\n")]),
    ("one step is missing", small, (), [("  lda.l #p-2\n", "  lda.l #p-3\n")]),
    ("TIME is not set after a reset", small, (), [("  stz TIME ", "; stz TIME ")]),
    ("the clock misses bytes", small, (), [("square_end:\n  jsr fill\n", "square_end:\n")]),
    ("only 7 of 8 decimal digits", small, (), [("  adc SQ,x\n  sta SQ,x\n  inx", "  adc SQ,x\n  and.l #0xfffffff\n  sta SQ,x\n  inx")]),
    ("the LED does not wait for the text", small, (), [("  and.b #5 ", "  and.b #1 ")]),
]


def main():
    if sys.argv[1:2] in (["-h"], ["--help"]):
        sys.exit(__doc__)
    wanted = " ".join(sys.argv[1:])
    # (text of the line, function, its arguments after the folder, changes of the program)
    jobs = [("small    2^127 - 1 and 2^113 - 1", small, (), ()),
            ("small    the same with 16 bit registers", small, (), WIDTH_16),
            ("cases    2^521 - 1", one_step, (521,), ()),
            ("cases    2^523 - 1", one_step, (523,), ()),
            ("cases    2^521 - 1 with 16 bit registers", one_step, (521,), WIDTH_16),
            ("cases    2^523 - 1 with 16 bit registers", one_step, (523,), WIDTH_16),
            ("program  2^521 - 1 and 2^523 - 1", whole, ((521, 523),), ()),
            ("width    the same with 16 bit registers", lambda folder, primes, changes: whole(folder, primes, changes, True),
             ((521, 523),), WIDTH_16),
            ("reset    S1 at 12 clocks", reset, (1,), None),
            ("reset    S1 at 12 other clocks", reset, (2,), None),
            ("buttons  S2, bytes from the PC, IRQ", buttons, (), None)]
    checks = len(jobs)
    jobs += [("defect   " + name, *rest) for name, *rest in DEFECTS]
    jobs = [(*job, n >= checks) for n, job in enumerate(jobs) if wanted in job[0]]
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    compile_design()

    def run(number, function, arguments, changes, _):
        try:
            more = () if changes is None else (changes,)
            return [], function(os.path.join(WORK, "job%02d" % number), *arguments, *more)
        except Wrong as error:
            return [str(error)], ""
        except Exception as error:      # a job that breaks must not stop the others
            return None, "%s: %s" % (type(error).__name__, error)

    failures = 0
    with Pool(2) as pool:
        results = [pool.submit(run, n, *job[1:]) for n, job in enumerate(jobs)]
        for (name, *_, defect), result in zip(jobs, results):
            failed, note = result.result()
            # A defect counts only if a comparison found it, not if the run broke.
            good = failed is not None and bool(failed) == defect
            failures += not good
            shown = failed[0] if failed else note
            print("%s %s: %s" % ("PASS" if good else "FAIL", name, "found: " + shown[:150] if defect and failed else shown), flush=True)
    print("%d of %d jobs passed" % (len(jobs) - failures, len(jobs)))
    if not failures:
        shutil.rmtree(WORK)
        if not os.listdir(os.path.dirname(WORK)):
            os.rmdir(os.path.dirname(WORK))
    return failures or not jobs


if __name__ == "__main__":
    sys.exit(main())
