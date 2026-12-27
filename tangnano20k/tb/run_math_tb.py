#!/usr/bin/env python3
"""Simulate src/math_unit.v and compare it with the models math_model.py and math_port.py.

  python run_math_tb.py                    everything, 100,000 random programs
  python run_math_tb.py --programs 10000   fewer random programs
  python run_math_tb.py --defects          only the planted defects

1. Programs: random ones, half of them with loops, branches and CAL. Each shift distance, each result of
   CLZ, each exact rule of math_model.py, the time limit, the library. Compared: registers, FLAG,
   OVERFLOW, ERROR, RP and clocks.
2. Bus port, as the CPU uses it: each kind of access at each clock around the start and the end of a
   program. Then random accesses. Compared: each byte, the clocks of each wait, each change of irq.
3. The same bus port with the block RAM of the chip (math_sp.v), with the register for halt of the system
   design (HALT_REGISTER), and with other MUL_CLOCKS and TIME_BITS.
4. Netlist: yosys must make one block RAM in the safe form and one multiplier block without registers.
5. Planted defects: 1 and 2 must find each one.

Verilator runs all of it. Icarus Verilog runs a part: it shows a signal that nobody set. Needs both and
yosys (OSS CAD Suite), and MSVC. Without MSVC, Icarus Verilog runs all: that is much slower. Works in tb/build/math and deletes it after a pass.
"""
import argparse
import array
import json
import os
import random
import shutil
import subprocess
import sys
import time

sys.dont_write_bytecode = True
TB = os.path.dirname(os.path.abspath(__file__))
HERE = os.path.dirname(TB)
WORK = os.path.join(TB, "build", "math")
SOURCE = os.path.join(os.path.dirname(HERE), "src", "math_unit.v")
sys.path[:0] = [HERE, TB, os.path.join(HERE, "tools")]
import build  # noqa: E402, F401  (puts the OSS CAD Suite on the PATH)
import check_netlist  # noqa: E402
import fast_build  # noqa: E402
import math_asm  # noqa: E402
import math_model  # noqa: E402
import math_port as port  # noqa: E402
from math_asm import encode  # noqa: E402
from slots import Pool  # noqa: E402

M32 = 0xFFFFFFFF
EDGES = [0, 1, M32, 1 << 31, (1 << 31) - 1, (1 << 31) + 1, 1 << 30, 3 << 30, 31, 32, 33, 0xFFFF, 0x10000]
CONTROL = ("END", "LOOP", "BF", "BNF", "JMP", "CNT", "CAL", "RET")
CALCULATE = [number for name, (number, _) in math_asm.OPERATIONS.items() if name not in CONTROL]
WRONG = (26, 27, 30, 31)

# Folder: MUL_CLOCKS, TIME_BITS, HALT_REGISTER, defines. "chip" has the block RAM of the chip, "system" has
# the register for halt, as in the system design at 67.5 MHz. No access may need another number of clocks with it.
MODELS = {"unit": (3, 20, 0, []), "short": (4, 7, 0, []), "two": (2, 9, 0, []), "chip": (3, 20, 0, ["-DSYNTHESIS"]),
          "system": (3, 20, 1, [])}


# ---- programs ----

def any_number(rnd):
    kind = rnd.random()
    if kind < .3:
        return rnd.choice(EDGES)
    if kind < .4:
        return 1 << rnd.randrange(32)
    return (rnd.getrandbits(32) >> (rnd.randrange(32) if kind < .7 else 0)) ^ (M32 if kind < .55 else 0)


def operation(rnd, few):
    """One calculation. All bits above the operation are random, also the ones that it does not use.
    few: it uses only registers 0 to 7, so that results are used again."""
    number = rnd.choice(CALCULATE)
    word = number | rnd.getrandbits(27) << 5
    if few:
        word &= ~(24 << 5 | 24 << 10 | 24 << 15)
    return [word, any_number(rnd)] if number == 15 else [word]


def jump(rnd, name, target=0):
    """The fields that are not used are random."""
    return encode(name) | (target & 511) << 20 | rnd.getrandbits(3) << 29 | rnd.getrandbits(15) << 5


def program(rnd, jumps, size=40):
    """-> ({address: word}, start). It ends. The addresses can go over the end of a page."""
    base, few, words = rnd.randrange(512), rnd.random() < .6, {}

    def calculate(count):
        return [word for _ in range(count) for word in operation(rnd, few)]

    def put(place, new):
        words.update(((place + n) % 512, word) for n, word in enumerate(new))
        return place + len(new)

    end = encode("END", d=rnd.randrange(32)) | rnd.getrandbits(22) << 10
    if rnd.random() < .04:
        end = rnd.choice(WRONG) | rnd.getrandbits(27) << 5
    if not jumps:
        put(base, [*calculate(rnd.randrange(1, size)), end])
        return words, base
    parts = [base + 300, base + 340]
    for part in parts:
        put(part, [*calculate(rnd.randrange(1, 5)), jump(rnd, "RET")])
    place = base
    for _ in range(rnd.randrange(3, size // 2)):
        kind = rnd.random()
        if kind < .3:
            body = calculate(rnd.randrange(4))
            place = put(place, [jump(rnd, rnd.choice(("BF", "BNF", "JMP")), place + 1 + len(body)), *body])
        elif kind < .45:
            rounds = rnd.choice((1, 2, 3, 7)) if rnd.random() < .99 else rnd.choice((0, 511))
            body = calculate(rnd.randrange(1, 4)) if rounds in range(1, 8) else []
            if body and rnd.random() < .3:
                body.append(jump(rnd, "CAL", rnd.choice(parts)))
            place = put(place, [jump(rnd, "CNT", rounds), *body, jump(rnd, "LOOP", place + 1)])
        elif kind < .65:
            place = put(place, [jump(rnd, "CAL", rnd.choice(parts))])
        else:
            place = put(place, calculate(1))
    put(place, [end])
    return words, base


def special_programs():
    """Each shift distance, each result of CLZ, and the rules that random programs seldom meet.
    -> (words, start, {register: value})"""
    rnd = random.Random(5)
    end = encode("END", d=5)
    numbers = [(x, y) for x in (0x80000001, 0x7FFFFFFF, M32, 0x12345678) for y in (0xC0000001, 3)] + [(1 << 31, 1 << 31)]
    for n in range(64):
        for x, y in numbers:
            words = [encode(name, d=8 + k, a=1, b=2) | n << 20 for k, name in enumerate(("MUL", "MULU", "SHR", "SHL"))]
            words += [encode(name, d=12 + k, a=1, b=3) | n << 20 for k, name in enumerate(("SHRV", "SHLV"))]
            words += [encode(name, d=14 + k, a=1, b=3) for k, name in enumerate(("SHRV", "SHLV"))]
            words += [encode("MACC", a=1, b=2), encode("MACC", a=2, b=2), encode("RND", d=16, n=n), encode("RND", d=17, n=n), end]
            yield words, 0, {1: x, 2: y, 3: n + rnd.choice((0, 64, 1 << 31))}
            for name in ("MUL", "MULU"):    # OVERFLOW of one operation alone
                yield [encode(name, d=4, a=1, b=2, n=n), end], 0, {1: x, 2: y}
            yield [encode("MACC", a=1, b=2), encode("RND", d=4, n=n), end], 0, {1: x, 2: y}
        for name, x, y in (("MUL", 1 << 30, 2 << n), ("MUL", 1 << 31, 1 << n), ("MULU", M32, 1 << n), ("MULU", 1 << 31, 2 << n)):
            if y <= M32:                    # the same limits: 2^31, -2^31, 2^32 - 1, 2^32
                yield [encode(name, d=4, a=1, b=2, n=n), end], 0, {1: x, 2: y}
        for exact in (1 << 31, (1 << 31) - 1, -1 << 31, (-1 << 31) - 1, 1 << 32, (1 << 32) - 1):
            # The first numbers that do not fit, and the last ones that fit. exact * 2^n as a sum
            total, words, values, k = exact << n, [], {}, 1
            if not -1 << 62 < total < 1 << 62:
                continue
            for part in (total >> 31, 1 << 31), (total & (1 << 31) - 1, 1):
                x = part[0]                 # MACC with x in two halves: it must fit in 32 bits with sign
                for piece in (x >> 1, x - (x >> 1)):
                    if -1 << 31 <= piece < 1 << 31:
                        for y in ([1 << 30, 1 << 30] if part[1] > 1 else [1]):
                            values.update({k: piece & M32, k + 1: y})
                            words.append(encode("MACC", a=k, b=k + 1))
                            k += 2
            yield [*words, encode("RND", d=31, n=n), end], 0, values
    for zeros in range(33):
        for low in (0, M32, rnd.getrandbits(32)):
            x = 1 << 31 >> zeros | low & (1 << 31 >> zeros) - 1 if zeros < 32 else 0
            yield [encode("CLZ", d=4, a=1), end], 0, {1: x}
    for x in EDGES:
        for y in EDGES:
            yield ([encode(name, d=8 + k, a=1, b=2) for k, name in enumerate(("ADD", "SUB", "AND", "OR", "EOR", "ABS", "MIN", "MAX", "MOV"))]
                   + [encode("CMP", a=1, b=2), end]), 0, {1: x, 2: y}
    for number in range(32):
        if number not in (10, 11, 25, 28, 29) or number in WRONG:       # no loops without an end
            yield [encode("MOV", d=3, b=4), number | 2 << 20 | 4 << 10, encode("END", d=1), 0], 0, {4: 9}
    # Only the top bit of 64 shows that these do not fit in 32 bits.
    yield [encode("MULU", d=3, a=1, b=2, n=0), end], 0, {1: M32, 2: 0x80000001}
    yield [encode("MACC", a=1, b=1), encode("MACC", a=1, b=2), encode("RND", d=3, n=0), end], 0, {1: 1 << 31, 2: 0x80000001}
    add = encode("ADD", d=1, a=1, b=2)
    yield [encode("MACC", a=1, b=1)] * 2 + [encode("RND", d=3, n=32), end], 0, {1: 1 << 31}     # the sum wraps
    yield [encode("CNT", c=0), add, encode("LOOP", t=1), end], 0, {2: 1}
    # A loop that ends leaves the count at 0, so the next LOOP without CNT has 512 rounds.
    yield [encode("CNT", c=2), encode("LOOP", t=1), add, encode("LOOP", t=2), end], 0, {2: 1}
    # CAL does not change the count, and RET does not change the return address: the second RET goes to 2 again.
    yield [encode("CNT", c=3), encode("CAL", t=4), encode("LOOP", t=1), end, add, encode("RET")], 0, {2: 1}
    yield [encode("ADD", d=3, a=3, b=2), encode("CAL", t=6), add, encode("CMP", a=2, b=1), encode("BF", t=7),
           encode("JMP", t=6), encode("RET"), end], 0, {1: 0, 2: 1, 3: 0}
    # What the program before leaves must not come into the next one: sum, FLAG, count, return address.
    yield [encode("CNT", c=99), encode("MACC", a=1, b=1), encode("CMP", a=2, b=1), encode("CAL", t=4), end], 0, {1: 1 << 31, 2: 5}
    yield {0: end, 8: encode("BF", t=0), 9: encode("RND", d=3, n=0), 10: add, 11: encode("LOOP", t=10), 12: encode("RET"), 5: 31}, 8, {2: 1}
    yield {0: encode("CAL", t=4), 1: encode("MOV", d=9, b=2), 4: encode("CAL", t=8), 5: add, 6: encode("CMP", a=2, b=1),
           7: encode("BF", t=9), 8: encode("RET"), 9: end}, 0, {2: 1}
    yield [encode("JMP", t=2), encode("LDC", d=1), encode("END", d=20)], 0, {}
    yield {511: encode("LDC", d=1), 0: 99, 1: encode("END", d=7)}, 511, {}
    yield {255: encode("MOV", d=1, b=2), 256: end}, 255, {2: 3}


def last_clock(more):
    """A program that ends in clock 1,048,575 + more: a loop of 9 clocks, and operations of 2 and 3 clocks before it."""
    rest = math_model.TIME_LIMIT - 1 + more - (2 + 1 - 1)
    for twos in range(20):
        if (rest - 2 * twos) % 9 == 0:
            rounds = (rest - 2 * twos) // 9
            loop = [encode("ADD", d=1, a=1, b=2), encode("CMP", a=1, b=3), encode("BF", t=twos)]
            return [encode("CNT", c=1)] * twos + loop + [encode("END", d=5)], 0, {1: 0, 2: 1, 3: rounds}


def program_record(words, start, registers, limit, memory):
    """A program and what it must give -> the numbers for tb_math_unit.v. memory: 512 words, for the model."""
    words = words if isinstance(words, dict) else {start + n: word for n, word in enumerate(words)}
    old = {place: memory[place] for place in words}
    for place, word in words.items():
        memory[place] = word
    got = math_model.run(memory, start, registers, limit)
    known = [1] * 32
    flags = [1, 1]
    if got.error and got.clocks == limit:
        # The rules do not say if the operation that the limit cuts has an effect. LDC has it 2 clocks
        # before its end.
        more = math_model.run(memory, start, registers, limit + 3)
        known = [x == y for x, y in zip(got.registers, more.registers)]
        flags = [got.flag == more.flag, got.overflow == more.overflow]
    memory[:] = [old.get(place, word) for place, word in enumerate(memory)]
    result = (got.flag | got.error << 1 | got.overflow << 2 | (got.rp or 0) << 8
              | flags[0] << 16 | flags[1] << 18 | (got.rp is not None) << 24)
    record = [1, start, got.clocks, result, sum(bit << n for n, bit in enumerate(known)), *registers, *got.registers]
    blocks = []
    for place in sorted(words):
        if blocks and place == blocks[-1][0] + len(blocks[-1][1]):
            blocks[-1][1].append(words[place])
        else:
            blocks.append((place, [words[place]]))
    for place, block in blocks:
        record += [place << 16 | len(block), *block]
    return record


def make_programs(seed, count, limit):
    """seed 0: the special programs and the library, and then random ones."""
    rnd, library = random.Random(seed), math_asm.image(math_asm.load_library())
    memory = [0] * 512
    if seed == 0:
        fixed = list(special_programs())
        if limit == math_model.TIME_LIMIT:
            fixed += [last_clock(0), last_clock(1), ([encode("JMP", t=0)], 0, {})]
        for words, start, values in fixed:
            background = rnd.getrandbits(32)
            yield program_record(words, start, [values.get(n, background) for n in range(32)], limit, memory)
        words = {n: word for n, word in enumerate(library) if n >= 256}
        for name, (kind, start, _) in math_asm.load_library().programs.items():
            if kind == ".program":
                for _ in range(30):
                    yield program_record(words, start, [any_number(rnd) >> rnd.choice((0, 2, 8)) for _ in range(32)], limit, memory)
    for k in range(count):
        words, start = program(rnd, k % 2)
        yield program_record(words, start, [any_number(rnd) for _ in range(32)], limit, memory)


# ---- bus port ----

SHORT = [encode("CMP", a=1, b=2), encode("MUL", d=3, a=4, b=4, n=0), encode("ADD", d=5, a=1, b=2), encode("END", d=6)]
SHORT_CLOCKS = 15


def sweep(unit):
    """Each kind of access, at each clock from the start of a program to the 7th clock after its end."""
    unit.load(0x10, SHORT)
    unit.load(0x20, [encode("ADD", d=7, a=1, b=2), encode("END", d=8)])
    unit.write(port.REG, 0)
    for n in range(32):
        unit.number(0x01010101 * n + 0x30201000)
    data = {port.CONTROL: 0x27, port.REG: 0x0C, port.START: 0x20, port.START_LIB: 0x00, port.AUTO_PC: 0x55, port.PADDR: 0x31}
    kinds = [(0, address, 0) for address in range(16)] + [(1, address, data.get(address, 0x5A)) for address in range(16)]
    kinds += [(1, port.STATUS, value) for value in (0x80, 0x40, 0x04, 0x02, 0x01, 0x00, 0xC6, 0x84, 0xFF)]
    kinds += [(1, 6, 0xFF), ("auto", 3, 0x77), ("reset", 1, 0), ("reset", 3, 0), ("long", 3, 0x66), ("long", port.START, 0x20)]
    kinds += [("cut", port.REG, 0x1F), ("cut", port.PROGRAM, 0x99), ("read cut", 3, 0)]
    unit.write(port.CONTROL, port.IRQ_ON)
    for how, address, value in kinds:
        for offset in range(3, SHORT_CLOCKS + 8):
            unit.repair(0x10203040)
            unit.write(port.STATUS, 0x46)
            unit.write(port.PADDR, 0x40)
            unit.write(port.AUTO_PC, 0x20)
            unit.write(port.CONTROL, port.IRQ_ON | (0x80 | 9 if how == "auto" else 3))
            unit.write(port.REG, 9)
            unit.write(port.START, 0x10)
            at = unit.first + offset
            if how == "reset":
                unit.reset(address, at=at)
            elif how == "long":
                unit.write(address, value, at=at, more=5)
            elif how in ("cut", "read cut"):
                unit.access(how == "cut", address, value, at=at, cut=3)
            else:
                unit.access(how != 0, address, value, at=at)
            unit.read(port.STATUS)
            unit.read(port.STATUS, gap=20)
            unit.compare((3, 5, 7, 9))
            unit.read(port.PROGRAM)
            unit.write(port.CONTROL, port.IRQ_ON)


def random_accesses(unit, rnd, steps, junk):
    """Accesses in any order. junk: programs of random words too. Then a program can use all clocks up to
    the time limit, so this limit must be small."""
    library = [place for kind, place, _ in math_asm.load_library().programs.values() if kind == ".program"]
    good = {}                               # start address -> addresses of its words

    def when():
        choice = {"gap": rnd.choice((1, 1, 1, 2, 3, rnd.randrange(1, 30)))}
        if unit.first is not None and rnd.random() < .5 and unit.end - unit.last < 3000:
            choice["at"] = unit.end + rnd.randrange(-6, 6)
        if rnd.random() < .1:
            choice["more"] = rnd.randrange(1, 6)
        elif rnd.random() < .05:
            choice["cut"] = rnd.randrange(1, 9)
        return choice

    def load():
        words, start = program(rnd, rnd.random() < .5, 12)
        if all(place < 256 for place in words):
            for place in [place for place, used in good.items() if used & set(words)]:
                del good[place]
            for place, word in words.items():
                if unit.place != place << 2:
                    unit.write(port.PADDR, place, gap=rnd.choice((1, 2)))
                for n in range(4):
                    unit.write(port.PROGRAM, word >> 8 * n & 255, gap=rnd.choice((1, 1, 2)))
            good[start] = set(words)

    def start():
        unit.repair(any_number(rnd))
        if junk and rnd.random() < .3:
            unit.write(rnd.choice((port.START, port.START_LIB)), rnd.randrange(256), **when())
        elif good and rnd.random() < .6:
            unit.write(port.START, rnd.choice(list(good)), **when())
        else:
            unit.write(port.START_LIB, rnd.choice(library) & 255, **when())

    def automatic():
        unit.repair(any_number(rnd))
        user = good and rnd.random() < .7
        last, count = rnd.randrange(32), rnd.randrange(1, 4)
        unit.write(port.AUTO_PC, rnd.choice(list(good)) if user else rnd.choice(library) & 255, **when())
        unit.write(port.CONTROL, port.AUTO | (0 if user else port.LIBRARY_PAGE) | rnd.getrandbits(1) << 5 | last)
        unit.write(port.REG, last - count + 1 & 31, gap=2)
        for _ in range(rnd.randrange(1, 3)):
            for _ in range(count):
                unit.number(any_number(rnd), gap=rnd.choice((1, 1, 2)))
            unit.read(port.STATUS, **when())
            unit.read(port.REG, **when())
            unit.repair(any_number(rnd), last - count + 1 & 31)
        unit.write(port.CONTROL, rnd.getrandbits(7))

    def numbers():
        unit.write(port.REG, rnd.getrandbits(8), **when())
        for _ in range(rnd.randrange(1, 4)):
            for n in range(4):
                unit.read(n, **when())
            if rnd.random() < .5 and not unit.control & port.AUTO:
                unit.number(any_number(rnd))

    def status():
        unit.read(rnd.randrange(4, 8), **when())
        if rnd.random() < .5:
            unit.write(port.STATUS, rnd.choice((0x80, 0x40, 4, 2, 1, 0xC6, 0x46, rnd.getrandbits(8))), **when())

    def pages():
        unit.write(port.CONTROL, rnd.choice((0, 0x40, 0x60, 0x20)) | rnd.randrange(32), **when())
        unit.write(port.PADDR, rnd.randrange(256), **when())
        for _ in range(rnd.randrange(1, 7)):
            unit.read(port.PROGRAM, **when())

    def other():
        if rnd.random() < .1:
            unit.reset(rnd.randrange(1, 5), **{k: v for k, v in when().items() if k in ("gap", "at")})
        address = rnd.choice((0, 1, 2, 5, 6, 7, port.ID, port.AUTO_PC, port.CONTROL, port.REG))
        value = rnd.getrandbits(8) & (0x7F if address == port.CONTROL else 0xFF)
        unit.access(rnd.random() < .5, address, value, **when())

    for _ in range(steps):
        rnd.choice((load, start, start, start, automatic, numbers, status, status, pages, other))()
        if rnd.random() < .1:
            unit.compare([rnd.randrange(32) for _ in range(3)])
    unit.compare()


def make_accesses(seed, steps, limit):
    library = math_asm.image(math_asm.load_library())
    unit = port.Unit(library, limit)
    if seed == 0:
        unit.compare()                      # the state after the power comes on
        unit.write(port.CONTROL, 0x40)
        for n in range(2048):               # both pages, and over the end: the library, 0, the library again
            unit.read(port.PROGRAM, gap=1 + n % 2)
        unit.load(0xFE, [0x12345678, 0x9ABCDEF0, 0x55AA55AA])                   # does not reach the library
        for page in (0x40, 0):
            unit.write(port.CONTROL, page)
            unit.write(port.PADDR, 0xFE)
            for _ in range(16):
                unit.read(port.PROGRAM)
        sweep(unit)
        # Reset sets the automatic start and the byte number of PROGRAM to 0.
        for what, value in ((port.CONTROL, 0xE3), (port.AUTO_PC, 0x20), (port.REG, 3), (port.PADDR, 0x40), (port.PROGRAM, 0x99)):
            unit.write(what, value)
        unit.reset()
        unit.read(port.CONTROL)
        unit.read(port.AUTO_PC)
        for value in (0x12, 0x34, 0x56, 0x78):
            unit.write(port.PROGRAM, value)
        unit.write(port.PADDR, 0)
        for _ in range(4):
            unit.read(port.PROGRAM)
        unit.number(0x13579BDF)             # register 0 = LAST: it must not start a program
        unit.read(port.STATUS)
        unit.compare()
        if limit == math_model.TIME_LIMIT:
            unit.load(0x30, [encode("JMP", t=0x30)])
            for first in (port.DATA, port.STATUS):
                unit.write(port.START, 0x30)
                unit.read(port.STATUS)
                unit.read(first, at=0 if first == port.DATA else unit.end)      # the CPU waits for the limit
                unit.compare((1,))
                unit.write(port.STATUS, 0x46)
    random_accesses(unit, random.Random(seed), steps, limit < 1 << 12)
    unit.settle(unit.last + 100)
    unit.records.append((3, unit.last + 100, 1))                                # the clocks for the last irq
    return unit.records, [clock for clock in unit.irqs if clock <= unit.last + 100]


# ---- run ----

def make(kind, seed, count, model, path):
    """The file with the records, and the changes of irq."""
    clocks, bits, *_ = MODELS[model]
    for name in ("MUL", "MULU", "MACC"):    # the clocks of math_model.py are for MUL_CLOCKS = 3
        math_model.OPERATIONS[math_asm.OPERATIONS[name][0]] = (name, 3 + clocks)
    irqs = []
    if kind == "bus":
        records, irqs = make_accesses(seed, count, 1 << bits)
    else:
        records = make_programs(seed, count, 1 << bits)
    data, total = array.array("I"), 0
    for record in records:
        data.append(record[0] << 24 | len(record) - 1)
        data.extend(record[1:])
        total += 1
    data.append(0)
    data.byteswap()
    with open(path, "wb") as fp:
        data.tofile(fp)
    with open(path + ".json", "w") as fp:
        json.dump([total, irqs], fp)


def simulate(command, path):
    """-> (True if all is right, text)"""
    with open(path + ".json") as fp:
        total, irqs = json.load(fp)
    out = subprocess.run([*command, "+file=" + path.replace("\\", "/")], capture_output=True, text=True,
                         cwd=os.path.dirname(command[-1])).stdout       # it has the library, math_program.txt
    lines = out.splitlines()
    got = [int(line.split()[1]) for line in lines if line.startswith("irq ")]
    wrong = [line for line in lines if line.startswith("WRONG") or line.startswith("      ")]
    if irqs != got:
        first = next((k for k, pair in enumerate(zip(irqs, got)) if pair[0] != pair[1]), min(len(irqs), len(got)))
        wrong.append("irq change %d: clocks %s, not %s" % (first, got[first:first + 1], irqs[first:first + 1]))
    if not any(line == "%d records, 0 wrong" % (total + 1) for line in lines) and not wrong:
        wrong.append("no result: " + out[-300:])
    return not wrong, "%d records, %d changes of irq" % (total, len(got)) if not wrong else "\n      ".join(wrong[:6])


def compile_unit(folder, model, change=None, icarus=False):
    """The bench with this model of MODELS. change: (text, damaged text). Returns the command."""
    os.makedirs(folder)
    clocks, bits, register, defines = MODELS[model]
    with open(SOURCE) as fp:
        text = fp.read()
    if change:
        if text.count(change[0]) != 1:
            raise RuntimeError("the text is there %d times: %s" % (text.count(change[0]), change[0]))
        text = text.replace(*change)
    with open(os.path.join(folder, "math_unit.v"), "w") as fp:
        fp.write(text)
    math_asm.main(["--init", folder])
    for name in ("tb_math_unit.v", "math_sp.v", "fast_math.cpp"):
        shutil.copy(os.path.join(TB, name), folder)
    files = ["tb_math_unit.v", "math_unit.v", *(["math_sp.v"] if defines else [])]
    icarus = icarus or not fast_build.has_msvc()
    place = "-Ptb_math_unit." if icarus else "-G"
    values = [place + "MUL_CLOCKS=%d" % clocks, place + "TIME_BITS=%d" % bits, place + "HALT_REGISTER=%d" % register]
    if icarus:
        vvp = os.path.join(folder, "bench.vvp")
        run_tool(["iverilog", "-g2012", *values, *defines, "-s", "tb_math_unit", "-o", vvp, *files], folder)
        return ["vvp", "-n", vvp]
    return [fast_build.compile_bench(folder, "tb_math_unit", files, [*values, *defines], WORK, "fast_math.cpp")]


def run_tool(command, folder):
    result = subprocess.run(command, cwd=folder, capture_output=True, text=True)
    if result.returncode:
        raise RuntimeError("%s failed:\n%s" % (command[0], (result.stdout + result.stderr)[-2000:]))


# ---- netlist ----

def check_unit_netlist():
    """What yosys makes for the chip."""
    folder = os.path.join(WORK, "netlist")
    os.makedirs(folder)
    math_asm.main(["--init", folder])
    run_tool(["yosys", "-q", "-p", "read_verilog %s; synth_gowin -top math_unit -family gw2a; write_json unit.json"
              % SOURCE.replace("\\", "/")], folder)
    path = os.path.join(folder, "unit.json")
    with open(path) as fp:
        cells = json.load(fp)["modules"]["math_unit"]["cells"].values()
    count = {}
    for cell in cells:
        count[cell["type"]] = count.get(cell["type"], 0) + 1
    wrong = []
    blocks = [cell for cell in cells if cell["type"] in check_netlist.RAM]
    if [cell["type"] for cell in blocks] != ["SP"]:
        wrong.append("block RAMs: %s" % [cell["type"] for cell in blocks])
    else:
        # check_netlist.py looks at the byte enables, at CE and OCE, and at READ_MODE.
        values = blocks[0]["parameters"]
        if [int(values[name], 2) for name in ("BIT_WIDTH", "WRITE_MODE", "READ_MODE")] != [16, 2, 0]:
            wrong.append("the block RAM is not 16 bits wide with write mode 2")
        words = [half for n in range(64) for half in range(16) for half in [int(values["INIT_RAM_%02X" % n], 2) >> 16 * half & 0xFFFF]]
        if words != [half for word in math_asm.image(math_asm.load_library()) for half in (word & 0xFFFF, word >> 16)]:
            wrong.append("the library is not in the block RAM")
    multipliers = [cell for cell in cells if cell["type"].startswith("MULT")]
    if [cell["type"] for cell in multipliers] != ["MULT36X36"]:
        wrong.append("multiplier blocks: %s" % [cell["type"] for cell in multipliers])
    elif any(int(value, 2) for name, value in multipliers[0]["parameters"].items() if name.endswith("REG")):
        wrong.append("the multiplier block uses a register of its own")
    if any("LATCH" in name for name in count) or any(name.startswith("DL") for name in count):
        wrong.append("a latch")
    errors = [error for error in check_netlist.check(path)[0] if "takes data from the clock" not in error]
    lut = sum(count.get("LUT%d" % n, 0) for n in range(1, 5)) + count.get("ALU", 0) + 8 * count.get("RAM16SDP4", 0)
    return not wrong + errors, "; ".join(wrong + errors) or "%d LUT4, %d flip-flops, one SP with write mode 2, one MULT36X36" % (
        lut, sum(number for name, number in count.items() if name.startswith("DFF")))


# ---- planted defects ----

# What is wrong, text, damaged text
DEFECTS = [
    # bus
    ("the write that starts a program waits for its end", "assign halt = enable && !taken && (", "assign halt = enable && ("),
    ("a long access has its effect two times", "taken <= enable && (taken || act);", "taken <= 0;"),
    ("STATUS waits", "address[3:2] == 1 || address == ID", "address == ID"),
    ("ID waits", "address[3:2] == 1 || address == ID", "address[3:2] == 1"),
    ("a wait ends one clock too early for PROGRAM", "busy_last <= { busy_last[0], busy };", "busy_last <= { 1'b0, busy };"),
    ("register for halt: it stays 0", "can_wait <= enable && !never_waits;", "can_wait <= 0;"),
    # Not a defect: can_wait <= enable. STATUS and ID have their effect in the first clock, so taken holds halt at 0 after it.
    ("register for halt: only STATUS and ID wait", "can_wait <= enable && !never_waits;", "can_wait <= enable && never_waits;"),
    ("the wait does not hold a write", "wire act = enable && !taken && (never_waits || idle);", "wire act = enable && !taken;"),
    ("a CPU write reaches the library page", "auto_page && !write_enable", "auto_page"),
    ("PROGRAM always reads the user page", "auto_page && !write_enable", "1'b0"),
    ("only the high half of PROGRAM is stored", "put_program && pbyte[0]", "put_program && pbyte == 3"),
    ("a write to STATUS + 2 is a command", "put && address == STATUS;", "put && address[3:2] == 1;"),
    ("a read of START starts a program", "|| put && address[3:1] == 5", "|| act && address[3:1] == 5"),
    ("the automatic start is always on", "put_register && auto_on && wp == last", "put_register && wp == last"),
    ("WP does not go back to 0", "start_auto ? 5'd0 : wp + 1'd1", "wp + 1'd1"),
    ("the automatic start uses the user page only", "{ auto_page, auto_pc } :", "{ 1'b0, auto_pc } :"),
    ("RP does not move", "if (address == DATA_3)  rp <= rp + 1'd1;", ""),
    ("REG does not set RP", "wp <= data_in[4:0]; rp <= data_in[4:0];", "wp <= data_in[4:0];"),
    ("PADDR leaves the byte number", "{ paddr, pbyte } <= { data_in, 2'd0 };", "paddr <= data_in;"),
    # DONE, interrupt, STOP, reset
    ("a start leaves DONE", "    back <= 0;\n    done <= 0;", "    back <= 0;"),
    ("STOP leaves DONE", "  if (stop) begin\n    done <= 0;", "  if (stop) begin"),
    ("STOP does not stop", "    done <= 0;\n    state <= IDLE;\n  end else if", "    done <= 0;\n  end else if"),
    ("STOP in the last clock is lost", "if (stop) begin", "if (stop && word[4:0] != END) begin"),
    ("STOP and an OVERFLOW in the same clock", "too_large && !stop", "too_large"),
    ("the interrupt is not a level", "assign irq = done && irq_on;", "assign irq = done && irq_on && busy_last != 0;"),
    ("the interrupt is always on", "assign irq = done && irq_on;", "assign irq = done;"),
    ("a clear in the last clock loses DONE", "END:  begin rp <= word[9:5]; done <= 1;", "END:  begin rp <= word[9:5]; done <= !(clear && data_in[6]);"),
    ("reset leaves the interrupt on", "{ auto_on, auto_page, irq_on, last } <= 0;", "{ auto_on, auto_page, last } <= 0;"),
    ("reset leaves the automatic start on", "{ auto_on, auto_page, irq_on, last } <= 0;", "{ auto_page, irq_on, last } <= 0;"),
    ("reset leaves the byte number of PROGRAM", "    pbyte <= 0;", ""),
    ("reset does not stop the program", "error, flag } <= 0;\n    state <= IDLE;", "error, flag } <= 0;"),
    # program control
    ("the sum of the program before stays", "    sum <= 0;\n    flag <= 0;", "    flag <= 0;"),
    ("FLAG of the program before stays", "    sum <= 0;\n    flag <= 0;", "    sum <= 0;"),
    ("count of the program before stays", "    count <= 0;\n    back <= 0;", "    back <= 0;"),
    ("the return address of the program before stays", "    count <= 0;\n    back <= 0;", "    count <= 0;"),
    ("the time limit works after the end", "busy && &clocks", "&clocks"),
    ("the time limit is one clock early", "busy && &clocks", "&clocks[TIME_BITS-1:1]"),
    ("operation 26 is not an error", "word[4:3] == 3 && word[1]", "word[4:2] == 7 && word[1]"),
    ("LOOP with count 0 ends", "if (count != 1)", "if (count > 1)"),
    ("LOOP does not count down when it ends", "count <= count - 1'd1;", "if (count != 1'd1) count <= count - 1'd1;"),
    ("CAL sets the count to 0", "back <= pc_next;", "back <= pc_next; count <= 0;"),
    ("RET sets the return address to 0", "pc <= back;", "pc <= back; back <= 0;"),
    ("CAL returns to itself", "back <= pc_next;", "back <= pc;"),
    ("a program cannot go over the end of a page", "wire [8:0] pc_next = pc + 1'd1;", "wire [8:0] pc_next = { pc[8], pc[7:0] + 8'd1 };"),
    ("the number of LDC is executed", "if (op == LDC) begin pc <= pc_next; state <= FETCH_LOW; end", "if (op == LDC) state <= FETCH_LOW;"),
    # calculation
    ("CLZ is wrong for one bit", "zeros = 31 - k;", "zeros = 31 - k + (k == 13);"),
    ("SHR has no sign", "{ { 32{ a[31] } }, a };", "{ 32'd0, a };"),
    ("SHRV and SHLV take the wrong bits of B", "wire [4:0]  small_distance = by_register ? b[4:0]", "wire [4:0]  small_distance = by_register ? b[5:1]"),
    ("the distance of MUL has 5 bits", "op == RND ? now[25:20] :", "op == RND ? { 1'b0, now[24:20] } :"),
    ("MULU has a sign", "with_sign && a[31], a }", "a[31], a }"),
    ("OVERFLOW of MULU is the one of MUL", "high != { 32{ with_sign && result[31] } }", "high != { 32{ result[31] } }"),
    ("OVERFLOW does not see the top bit", "high <= moved[63:32];", "high <= { moved[62], moved[62:32] };"),
    ("CMP has no sign", "$signed(a) < $signed(b)", "a < b"),
    ("RND leaves the sum", "if (op == RND) sum <= 0;", ""),
    ("product is taken one clock too early", "multiplies && wait_clocks == 1", "multiplies && wait_clocks == 2"),
]


# ---- all ----

def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--programs", type=int, default=100000, help="random programs for the unit as it is")
    parser.add_argument("--defects", action="store_true", help="only the planted defects")
    parser.add_argument("--make", nargs=5, help=argparse.SUPPRESS)      # one file, in a process of its own
    options = parser.parse_args()
    if options.make:
        kind, seed, count, model, path = options.make
        make(kind, int(seed), int(count), model, path)
        return 0
    begin, failed = time.time(), 0
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)

    def file_of(kind, seed, count, model):
        path = os.path.join(WORK, "%s_%s_%d.bin" % (model, kind, seed))
        run_tool([sys.executable, "-B", os.path.abspath(__file__), "--make", kind, str(seed), str(count), model, path], WORK)
        return path

    def one(command, *what):
        path = file_of(*what)
        good, text = simulate(command, path)
        if good:
            os.remove(path)
        return good, text

    def defect(number, files):
        what, *change = DEFECTS[number]
        model = "system" if "can_wait" in change[0] else "unit"
        command = compile_unit(os.path.join(WORK, "defect_%d" % number), model, change)
        for path in files:
            good, text = simulate(command, path)
            if not good:
                shutil.rmtree(os.path.join(WORK, "defect_%d" % number), ignore_errors=True)
                return True, "%s [%s]" % (what, text.splitlines()[0])
        return False, what

    with Pool(3) as pool:
        quick = [pool.submit(file_of, "programs", 0, 600, "unit"), pool.submit(file_of, "bus", 0, 600, "unit")]
        commands = {}
        if not options.defects:
            commands = {name: pool.submit(compile_unit, os.path.join(WORK, name), name) for name in MODELS}
            commands["icarus"] = pool.submit(compile_unit, os.path.join(WORK, "icarus"), "unit", None, True)
            netlist = pool.submit(check_unit_netlist)
        quick = [job.result() for job in quick]
        commands = {name: job.result() for name, job in commands.items()}
        jobs = []

        def add(name, function, *arguments):
            jobs.append((name, pool.submit(function, *arguments)))

        if not options.defects:
            for kind, path in zip(("programs", "bus"), quick):
                add("%s, special cases" % kind, simulate, commands["unit"], path)
                add("%s, special cases, Icarus Verilog" % kind, simulate, commands["icarus"], path)
            part = 5000
            for seed in range((options.programs + part - 1) // part):
                add("programs, part %d" % (seed + 1), one, commands["unit"], "programs", seed + 1, part, "unit")
            for seed in (1, 2):
                add("bus, random accesses, part %d" % seed, one, commands["unit"], "bus", seed, 6000, "unit")
                add("bus, register for halt, part %d" % seed, one, commands["system"], "bus", seed - 1, 6000, "system")
                add("bus, block RAM of the chip, part %d" % seed, one, commands["chip"], "bus", seed - 1, 3000, "chip")
            for name in ("short", "two"):
                text = "MUL_CLOCKS %d, limit 2^%d" % MODELS[name][:2]
                add("programs, " + text, one, commands[name], "programs", 0, 5000, name)
                add("bus, " + text, one, commands[name], "bus", 1, 6000, name)
        defects = [pool.submit(defect, number, quick) for number in range(len(DEFECTS))]
        if not options.defects:
            jobs.append(("netlist", netlist))
        for name, job in jobs:
            good, text = job.result()
            failed += not good
            print("%s  %s: %s" % ("PASS" if good else "FAIL", name, text), flush=True)
        missed = 0
        for job in defects:
            found, text = job.result()
            missed += not found
            if options.defects or not found:
                print("%s  %s" % ("found " if found else "MISSED", text), flush=True)
    failed += bool(missed)
    print("%s  planted defects: %d of %d found" % ("FAIL" if missed else "PASS", len(DEFECTS) - missed, len(DEFECTS)))
    print("%s, %.0f s" % ("%d failed. The files are in %s" % (failed, WORK) if failed else "all passed", time.time() - begin))
    if not failed:
        shutil.rmtree(WORK)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
