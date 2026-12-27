#!/usr/bin/env python3
"""Load the design dsptest at 4 clocks and judge what it sends: multiplier blocks and block RAM.

  python tools/dsptest_board.py --port COM9            all clocks, about 4 minutes
  python tools/dsptest_board.py --port COM9 --clocks 67.5
  python tools/dsptest_board.py --read results.txt     judge the lines of an earlier run again

Needs build/dsptest_*.fs from `python build.py dsptest`. --files build/dsptest_2 takes the files of
another placement. --save results.txt keeps the lines. The design needs no command: this program
only listens, so it cannot stop the USB chip.

The rules are from the plan of the math unit:
  products   0 wrong with 2 and 3 clocks at each clock, and with 1 clock at 27 and 40.5 MHz.
             1 clock at 54 and 67.5 MHz is only information: it may be wrong
  RAM        0 wrong bytes in at least 10^9 accesses at each clock
  the test   it must find all planted differences, at the right places

Exit code 0 only if all rules are met.
"""
import argparse
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

CLOCKS = [27, 40.5, 54, 67.5]
TICK = 2700000                      # clocks of the crystal in one count of the test clocks
BLOCKS, RAMS, CASES = 12, 4, 6
PAIRS, PLANT, ALONE = 28, 10, 27    # parameters of rtl/dsptest_top.v
LINE = re.compile(r"D((?: [0-9A-F]{8}){32})\r?\n")
MASK32, MASK64 = 0xFFFFFFFF, 0xFFFFFFFFFFFFFFFF
NAMES = ["bits of the file", "planted", "RAM alone", "3 clocks", "2 clocks", "1 clock"]


def operands(count):
    """The list of ../rtl/dsptest_multiply.v: kind, sign, a, b."""
    s = 0x9E3779B97F4A7C15
    values = [0, 1, MASK32, 0x80000000, 0x7FFFFFFF, 0x55555555, 0xAAAAAAAA]
    for n in range(count):
        kind = max(0, (n >> 5 & 3) - 1)
        if kind == 0:
            yield 0, (s >> 50 ^ s >> 20) & 1, s >> 32, s & MASK32
        elif kind == 1:
            some = n >> 2 & 3
            yield 1, n >> 4 & 1, MASK32 * (n & 1 or some == 3), MASK32 * (n & 1 or some == 2)
        else:
            a, b = ((values + [1 << (s >> low + 3 & 31)])[s >> low & 7] for low in (32, 0))
            yield 2, s >> 10 & 1, a, b
        s ^= s << 13 & MASK64
        s ^= s >> 7
        s ^= s << 17 & MASK64


def product(sign, a, b):
    if sign:
        a, b = (x - (x >> 31 << 32) for x in (a, b))
    return a * b & MASK64


def content(address, number):
    """One half word of the RAM, as in ../rtl/dsptest_ram.v, without the part of the block."""
    value = address << 6 ^ address << 3 ^ address ^ 0xA5C3
    if not address & 0x200:
        value ^= 0xFFFF * (number & 1) ^ (number >> 1 & 0xFF) * 0x101
    return value


def signature(number):
    """What the design must see when it reads all addresses: 2 blocks in each number."""
    result = []
    for low in (0, 2):
        value = 0
        for address in range(1024):
            half = content(address, number)
            both = (half ^ (low + 1) * 0x5555) << 16 | half ^ low * 0x5555
            value = ((value << 1 | value >> 31) & MASK32) + both & MASK32
        result.append(value)
    return result


class Case:
    def __init__(self, words):
        self.whole = 0
        for word in words:
            self.whole ^= word                  # 0 if the line is not damaged
        self.number, self.clocks, self.plant = words[0] >> 24, words[0] >> 16 & 3, words[0] >> 8 & 1
        self.blocks = words[0] & 255
        self.speed, self.pairs = words[1], words[2]
        self.sum = words[3] << 32 | words[4]
        self.bits = words[5] << 32 | words[6]
        self.kinds, self.wrong = words[7:10], words[10:22]
        self.accesses, self.writes, self.round = words[22:25]
        self.signature = words[25:27]
        self.ram = words[27:31]


def read_cases(text):
    return [Case([int(x, 16) for x in m.group(1).split()]) for m in LINE.finditer(text)]


def judge(text, clock, pairs=1 << PAIRS, plant=PLANT, alone=1 << ALONE, tick=TICK, enough=10 ** 9, out=print):
    """Prints the results of one file. Returns the names of the rules that are not met."""
    cases, failed = read_cases(text), []

    def rule(name, ok, note=""):
        out("  %s: %s%s" % ("PASS" if ok else "FAIL", name, " (%s)" % note if note else ""))
        if not ok:
            failed.append(name)

    out("%g MHz" % clock)
    if any(c.whole for c in cases) or [c.number for c in cases] != list(range(CASES)):
        rule("all lines came", False, "cases %s, damaged %d" % ([c.number for c in cases], sum(c.whole != 0 for c in cases)))
        return failed
    out("  case                 products    wrong  random  worst  edges | RAM accesses     writes  wrong bytes")
    for c in cases:
        out("  %d %-16s %11d %8d %7d %6d %6d | %12d %10d  %d" % (
            (c.number, NAMES[c.number], c.pairs * c.blocks, sum(c.wrong)) + tuple(c.kinds)
            + (c.accesses * RAMS, c.writes * RAMS, sum(c.ram))))
        if c.number != 1 and any(c.wrong):
            out("      wrong in block 0 to 11: %s, product bits %016X" % (" ".join(map(str, c.wrong)), c.bits))
        if c.number != 1 and any(c.ram):
            out("      wrong bytes in RAM block 0 to 3: %s" % " ".join(map(str, c.ram)))

    want = clock * 1e6 * tick / 27e6
    speeds = [c.speed * 27 / tick for c in cases]
    rule("the test clock is %g MHz" % clock, all(abs(c.speed - want) <= max(3, want / 1e5) for c in cases),
         "%.3f to %.3f MHz" % (min(speeds), max(speeds)))

    # The test itself. Case 1 has one planted wrong bit for each bit of each block, and 16 wrong bytes
    # in each block for each VERIFY of the RAM.
    start, control, ram, *long = cases
    rule("the settings of the cases", [(c.clocks, c.plant, c.blocks) for c in cases]
         == [(3, 0, BLOCKS), (3, 1, BLOCKS), (3, 0, BLOCKS), (3, 0, BLOCKS), (2, 0, BLOCKS), (1, 0, BLOCKS)]
         and [c.pairs for c in cases] == [0, 1 << plant + 10, 0] + [pairs] * 3)
    rule("all planted differences found, and no other", control.wrong == [64] * BLOCKS and control.bits == MASK64
         and control.round > start.round and control.ram == [16 * (control.round - start.round)] * RAMS,
         "%d products, %d bytes" % (sum(control.wrong), sum(control.ram)))
    rule("the counts for each kind and for each block agree", all(sum(c.kinds) == sum(c.wrong) for c in cases))
    rule("the right products are the ones of Python", control.sum == sum(product(*x[1:]) for x in operands(control.pairs)) & MASK64,
         "%d pairs" % control.pairs)
    rule("the right products are the same in all long cases", len({c.sum for c in long}) == 1 and long[0].sum != 0)
    rule("the RAM worked in all cases", all(-10 <= c.accesses - n * c.clocks <= 12000 and c.writes > c.accesses // 40
                                            for c, n in zip(cases[1:], [1 << plant + 10, alone // 3] + [pairs] * 3)))

    # The answers.
    rule("the RAM starts with the bits of the file", start.round == 0 and start.accesses == 1024 and start.writes == 0
         and not any(start.ram) and start.signature == signature(0))
    others = [c for c in cases if c is not control]
    total = sum(c.accesses for c in others)
    rule("the RAM keeps its data", not any(sum(c.ram) for c in others) and total >= enough
         and all(c.signature == signature(c.round) for c in cases), "%d accesses of each block" % total)
    for c in long:
        name = "products with %d clock%s = %.1f ns" % (c.clocks, "s" * (c.clocks > 1), c.clocks * 1000 / clock)
        note = "%d wrong of %d" % (sum(c.wrong), c.pairs * c.blocks)
        if c.clocks > 1 or clock <= 40.5:
            rule(name, not any(c.wrong) and not c.bits, note)
        else:
            out("  only information: %s: %s" % (name, note))
    return failed


def file_name(base, clock):
    return "%s_%gMHz.fs" % (base, clock)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--port")
    parser.add_argument("--clocks", default=",".join("%g" % c for c in CLOCKS))
    parser.add_argument("--files", default="build/dsptest", help="the names of the files up to the clock")
    parser.add_argument("--save", help="keep the lines in this file")
    parser.add_argument("--read", help="no board: judge the lines of this file")
    options = parser.parse_args()
    clocks = [float(x) for x in options.clocks.split(",")]
    if set(clocks) - set(CLOCKS):
        parser.error("the clocks are " + ", ".join("%g" % c for c in CLOCKS))
    texts = {}
    if options.read:
        with open(options.read) as fp:
            parts = re.split(r"^# ([\d.]+) MHz\n", fp.read(), flags=re.M)
        texts = {float(c): text for c, text in zip(parts[1::2], parts[2::2])}
        clocks = [c for c in clocks if c in texts]
        if not clocks:
            sys.exit("no results in " + options.read)
    else:
        import serial
        import board
        names = {clock: file_name(options.files, clock) for clock in clocks}
        for name in names.values():
            if not os.path.exists(name):
                sys.exit("%s is not there: run python build.py dsptest" % name)
        port = options.port or board.find_port()
    begin, failed = time.time(), {}
    for clock in clocks:
        if not options.read:
            # The longest case has 3 * 2^PAIRS clocks. No line for a longer time: the design does not work.
            limit = 10 + 3 * (1 << PAIRS) / clock / 1e6
            with serial.Serial(port, 115200, timeout=0.5) as link:
                link.reset_input_buffer()
                board.load(names[clock])
                text, last = "", time.time()
                while len(read_cases(text)) < CASES and time.time() < last + limit:
                    more = link.read(4096).decode("latin-1")
                    if "\n" in more:
                        last = time.time()
                    text += more
            texts[clock] = "".join(m.group(0).replace("\r", "") for m in LINE.finditer(text))
            if options.save:
                with open(options.save, "w" if clock == clocks[0] else "a", newline="\n") as fp:
                    fp.write("# %g MHz\n%s" % (clock, texts[clock]))
        failed[clock] = judge(texts[clock], clock)
        print(flush=True)
    print("%.0f s" % (time.time() - begin))
    for clock, names in failed.items():
        for name in names:
            print("FAIL at %g MHz: %s" % (clock, name))
    if any(failed.values()):
        return 1
    print("RESULT: PASS at %s MHz%s" % (", ".join("%g" % c for c in clocks),
                                        "" if clocks == CLOCKS else ". This is only a part of the test"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
