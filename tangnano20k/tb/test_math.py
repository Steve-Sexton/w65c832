#!/usr/bin/env python3
"""Test of tools/math_asm.py, the library of the math unit, and the reference model math_model.py.

  python test_math.py                all: 15 seconds
  python test_math.py --cases 500    fewer cases for each library program
  python test_math.py --defects      only the planted defects

1. Operations: numbers calculated by hand, then edge values against a second definition.
2. Control: jumps, LOOP, CAL, wrong operations, time limit. Each exact rule of math_model.py.
3. Library: each program against floating point numbers, its clocks, and the registers it changes.
4. Assembler: the words, all error messages with their line, and back from the listing to the words.
5. Files: the committed files are new, naken_asm reads the .inc file, yosys puts math_program.txt in
   the block RAM as in math_init.vh.
6. Planted defects in the assembler, the model and the library: 1 to 5 must find each one.

Needs yosys (OSS CAD Suite) and naken_asm (or NAKEN_ASM). Exit code 1 = a check failed.
"""
import argparse
import concurrent.futures
import contextlib
import io
import json
import math
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
import time
import traceback
import types

sys.dont_write_bytecode = True
TB = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [TB, os.path.dirname(TB), os.path.join(os.path.dirname(TB), "tools")]
import math_asm  # noqa: E402
import math_model  # noqa: E402

USER = os.path.join(os.path.dirname(math_asm.LIBRARY), "math_user.math")
M32, ONE = 0xFFFFFFFF, 1 << 30
EDGES = [0, 1, 2, 3, 31, 32, 33, 0x7FFFFFFF, 0x80000000, 0x80000001, 0xFFFFFFFE, M32, ONE, 0xC0000000, 0x12345678, 0xFEDCBA98]


def signed(value):
    return value - (1 << 32) if value >> 31 else value


class Parts:
    """The parts under test. A planted defect changes one of them."""

    def __init__(self, asm=math_asm, model=math_model, library=None, user=None):
        self.asm, self.model = asm, model
        self.library_text = library or math_asm.read(math_asm.LIBRARY)
        self.user_text = user or math_asm.read(USER)
        self.library = asm.assemble(self.library_text)
        self.user = asm.assemble(self.user_text, self.library)
        self.image = asm.image(self.library, self.user)

    def run(self, words, registers=None, start=0, **more):
        """words: list of words from address 0, or {address: word}. All other words are 0 = END r0."""
        memory = [0] * 512
        for place, word in words.items() if isinstance(words, dict) else enumerate(words):
            memory[place] = word
        r = [0] * 32
        for number, value in (registers or {}).items():
            r[number] = value & M32
        return self.model.run(memory, start, r, **more)

    def text(self, source, registers=None, **more):
        return self.run(self.asm.assemble(".page user\n.program p\n" + source, self.library).words, registers, **more)


# ---- 1. operations ----

# Operation, A, B, D, OVERFLOW. Calculated by hand.
BY_HAND = """
MUL r3,r1,r2,0     3         -5         -15        0
MUL r3,r1,r2,30    1<<30     0x12345678 0x12345678 0
MUL r3,r1,r2,1     -1        1          -1         0
MUL r3,r1,r2,63    -1        1          -1         0
MUL r3,r1,r2,30    1<<31     1<<31      0          1
MUL r3,r1,r2,31    1<<31     1<<31      1<<31      1
MUL r3,r1,r2,32    1<<31     1<<31      1<<30      0
MUL r3,r1,r2,40    1<<31     1<<31      1<<22      0
MUL r3,r1,r2,63    1<<31     1<<31      0          0
MUL r3,r1,r2,0     1<<31     1          1<<31      0
MUL r3,r1,r2,0     1<<31     -1         1<<31      1
MUL r3,r1,r2,0     0x10000   0xffff     0xffff0000 1
MULU r3,r1,r2,0    0x10000   0xffff     0xffff0000 0
MULU r3,r1,r2,0    0x10000   0x10000    0          1
MULU r3,r1,r2,32   -1        -1         0xfffffffe 0
MULU r3,r1,r2,31   -1        -1         0xfffffffc 1
MULU r3,r1,r2,63   -1        -1         1          0
MULU r3,r1,r2,0    -1        -1         1          1
ADD r3,r1,r2       -1        2          1          0
ADD r3,r1,r2       0x7fffffff 1         1<<31      0
SUB r3,r1,r2       0         1          -1         0
SUB r3,r1,r2       1<<31     1          0x7fffffff 0
MOV r3,r2          7         9          9          0
SHR r3,r1,31       1<<31     0          -1         0
SHR r3,r1,1        -3        0          -2         0
SHR r3,r1,0        -3        0          -3         0
SHL r3,r1,31       3         0          1<<31      0
SHL r3,r1,0        3         0          3          0
SHRV r3,r1,r2,2    -8        4          -2         0
SHLV r3,r1,r2,2    5         6          80         0
SHLV r3,r1,r2,31   1         31         1          0
SHLV r3,r1,r2,0    1         31         1<<31      0
SHLV r3,r1,r2,1    1         0          1<<31      0
SHLV r3,r1,r2,0    5         32         5          0
SHRV r3,r1,r2,0    -16       34         -4         0
AND r3,r1,r2       0b1100    0b1010     0b1000     0
OR r3,r1,r2        0b1100    0b1010     0b1110     0
EOR r3,r1,r2       0b1100    0b1010     0b0110     0
ABS r3,r1          -5        0          5          0
ABS r3,r1          5         0          5          0
ABS r3,r1          1<<31     0          1<<31      0
MIN r3,r1,r2       -1        1          -1         0
MAX r3,r1,r2       -1        1          1          0
MIN r3,r1,r2       0x7fffffff 1<<31     1<<31      0
MAX r3,r1,r2       0x7fffffff 1<<31     0x7fffffff 0
CLZ r3,r1          0         0          32         0
CLZ r3,r1          1         0          31         0
CLZ r3,r1          -1        0          0          0
LDC r3,0xfedcba98  0         0          0xfedcba98 0
LDC r3,-2          0         0          -2         0
"""
CLOCKS = {"MUL": 6, "MULU": 6, "MACC": 6, "RND": 4, "ADD": 3, "SUB": 3, "CMP": 3, "MOV": 3, "SHR": 4, "SHL": 4,
          "SHRV": 4, "SHLV": 4, "CLZ": 3, "AND": 3, "OR": 3, "EOR": 3, "ABS": 3, "MIN": 3, "MAX": 3, "LDC": 5}


def bits(value):
    return format(value, "032b")


def cut(text):
    return int(text, 2)


# The second definition: with bits as text, or with a division. -> (exact number, OVERFLOW)
def right(x, k):
    return cut((x[0] * k + x)[:32])


def left(x, k):
    return cut((x + "0" * k)[k:])


SECOND = {
    "MUL": lambda x, y, n: (p := signed(x) * signed(y) // 2 ** n, not -2 ** 31 <= p <= 2 ** 31 - 1),
    "MULU": lambda x, y, n: (p := x * y // 2 ** n, p >= 2 ** 32),
    "SHR": lambda x, y, n: (right(bits(x), int(bits(n)[-5:], 2)), 0),
    "SHL": lambda x, y, n: (left(bits(x), int(bits(n)[-5:], 2)), 0),
    "SHRV": lambda x, y, n: (right(bits(x), int(bits(y + 64 - n)[-5:], 2)), 0),
    "SHLV": lambda x, y, n: (left(bits(x), int(bits(y + 64 - n)[-5:], 2)), 0),
    "ADD": lambda x, y, n: (x + y, 0),
    "SUB": lambda x, y, n: (x - y, 0),
    "MOV": lambda x, y, n: (y, 0),
    "AND": lambda x, y, n: (cut("".join("1" if p + q == "11" else "0" for p, q in zip(bits(x), bits(y)))), 0),
    "OR": lambda x, y, n: (cut("".join("0" if p + q == "00" else "1" for p, q in zip(bits(x), bits(y)))), 0),
    "EOR": lambda x, y, n: (cut("".join("0" if p == q else "1" for p, q in zip(bits(x), bits(y)))), 0),
    "ABS": lambda x, y, n: (-x if x >= 2 ** 31 else x, 0),
    "MIN": lambda x, y, n: (sorted((signed(x), signed(y)))[0], 0),
    "MAX": lambda x, y, n: (sorted((signed(x), signed(y)))[1], 0),
    "CLZ": lambda x, y, n: (len(bits(x)) - len(bits(x).lstrip("0")), 0),
}
WITH_N = "MUL MULU SHR SHL SHRV SHLV".split()


def check_by_hand(parts):
    for line in BY_HAND.strip().splitlines():
        name, operands, *numbers = line.split()
        a, b, want, overflow = (eval(number) for number in numbers)
        got = parts.text("%s %s\nEND r7" % (name, operands), {1: a, 2: b, 3: 0x55555555})
        if (got.registers[3], got.overflow) != (want & M32, overflow):
            yield "%s with %x, %x: %x, OVERFLOW %d" % (line, a & M32, b & M32, got.registers[3], got.overflow)
        if (got.clocks, got.rp, got.flag, got.error) != (3 + CLOCKS[name], 7, 0, 0):
            yield "%s: %s" % (line, got)


def check_operations(parts):
    rnd = random.Random(1)
    encode = parts.asm.encode
    for name, second in SECOND.items():
        shifts = range(64) if name in WITH_N else [0]
        for n in shifts:
            cases = [(x, y) for x in EDGES for y in EDGES] if n in (0, 30, 31, 32, 33) else []
            cases += [(rnd.choice(EDGES), rnd.choice(EDGES)) for _ in range(8)]
            cases += [(rnd.getrandbits(32), rnd.getrandbits(32) >> rnd.randrange(32)) for _ in range(30 if len(shifts) > 1 else 500)]
            words = [encode(name, d=5, a=8, b=17) | n << 20, 0]
            for x, y in cases:
                got = parts.run(words, {8: x, 17: y})
                value, overflow = second(x, y, n)
                if (got.registers[5], got.overflow) != (value % 2 ** 32, int(overflow)):
                    yield "%s %x, %x, n = %d: %x, OVERFLOW %d" % (name, x, y, n, got.registers[5], got.overflow)
                    break
    for zeros in range(33):                                 # each result of CLZ, with all kinds of bits below
        for low in (0, M32, rnd.getrandbits(32)):
            x = (1 << 31 >> zeros | low & (1 << 31 >> zeros) - 1) if zeros < 32 else 0
            if parts.run([encode("CLZ", d=5, a=8), 0], {8: x}).registers[5] != zeros:
                yield "CLZ of %x" % x
    for x in EDGES:
        for y in EDGES:
            if parts.run([encode("CMP", a=1, b=2), 0], {1: x, 2: y}).flag != (signed(x) < signed(y)):
                yield "CMP %x, %x" % (x, y)
    for _ in range(3000):                                   # the sum: up to 6 products, then 2 times RND
        pairs = [(rnd.randrange(32), rnd.randrange(32)) for _ in range(rnd.randrange(7))]
        n, r = rnd.randrange(64), {k: rnd.choice([rnd.choice(EDGES), rnd.getrandbits(32)]) for k in range(32)}
        macc = [encode("MACC", a=a, b=b) for a, b in pairs]
        got = parts.run([*macc, encode("RND", d=3, n=n), encode("RND", d=4, n=0), 0], r)
        total = sum(signed(r[a]) * signed(r[b]) for a, b in pairs)
        value = ((total + 2 ** 63) % 2 ** 64 - 2 ** 63) // 2 ** n
        over = int(not -2 ** 31 <= value < 2 ** 31)
        if (got.registers[3], got.registers[4], got.overflow) != (value % 2 ** 32, 0, over):
            yield "MACC %s, n = %d: %s" % (pairs, n, got)
            break
        if got.clocks != 11 + 6 * len(pairs):
            yield "clocks of %d MACC: %d" % (len(pairs), got.clocks)
            break


# ---- 2. control ----

def check_control(parts):
    encode, text, run = parts.asm.encode, parts.text, parts.run

    def want(what, got, **values):
        for name, value in values.items():
            real = got.registers[int(name[1:])] if re.fullmatch(r"r\d+", name) else getattr(got, name)
            if real != value:
                yield "%s: %s is %s, not %s" % (what, name, real, value)

    count = "CNT %s\nnext: ADD r1,r1,r2\nLOOP next\nEND r1"
    for rounds in (1, 2, 64, 511):
        yield from want("CNT %d" % rounds, text(count % rounds, {2: 1}), r1=rounds, clocks=2 + 2 + 6 * rounds - 1 + 1)
    raw = [encode("ADD", d=1, a=1, b=2), encode("LOOP", t=0), 0]
    yield from want("LOOP without CNT", run(raw, {2: 1}), r1=512)
    yield from want("CNT 0", run([encode("CNT", c=0), encode("ADD", d=1, a=1, b=2), encode("LOOP", t=1), 0], {2: 1}), r1=512)
    yield from want("CNT with a jump into the loop", text("CNT 5\nJMP in\nnext: ADD r1,r1,r2\nin: LOOP next\nEND r0", {2: 1}), r1=4)

    for flag, a, b in ((1, 1, 2), (0, 2, 1)):
        for name, jumps in (("BF", flag), ("BNF", not flag), ("JMP", 1)):
            got = text("CMP r1,r2\n%s to\nMOV r3,r1\nto: END r9" % name, {1: a, 2: b, 3: 77})
            yield from want("%s, FLAG = %d" % (name, flag), got, r3=77 if jumps else a, flag=flag, rp=9,
                            clocks=2 + 3 + (3 if jumps else 2 + 3) + 1)
    yield from want("FLAG at the start", text("BF to\nMOV r3,r1\nto: END r0", {1: 5}), r3=5)
    yield from want("sum at the start", text("RND r3,0\nEND r0", {3: 5}), r3=0, clocks=7)

    got = text("CAL part\nADD r1,r1,r1\nCAL part\nEND r1\n.subroutine part\nADD r1,r1,r2\nRET", {1: 1, 2: 3})
    yield from want("CAL", got, r1=11, clocks=2 + 3 * 9 - 3 - 3 + 1)
    got = text("CAL part\nMOV r3,r1\nEND r1\n.subroutine part\nEND r4", {1: 1})
    yield from want("END in a subroutine", got, r3=0, rp=4, clocks=6)
    second = {0: encode("ADD", d=1, a=1, b=2), 1: encode("RET"), 8: encode("RET")}
    yield from want("RET without CAL goes to address 0", run(second, {2: 1}, start=8, limit=30), r1=4, error=1)
    # 0: CAL 4. 4: CAL 8. 8: RET -> 5 (the second CAL). 5: ADD, 6: BF 9, 7: RET -> 5 again, not 1
    words = {0: encode("CAL", t=4), 1: encode("MOV", d=9, b=2), 4: encode("CAL", t=8), 5: encode("ADD", d=1, a=1, b=2),
             6: encode("CMP", a=2, b=1), 7: encode("BF", t=9), 8: encode("RET"), 9: encode("END", d=3)}
    yield from want("CAL in a subroutine", run(words, {2: 1}), r1=2, r9=0, rp=3)

    for number in range(32):
        got = run([encode("MOV", d=3, b=4), number | M32 & ~31, encode("END", d=1)], {4: 9})
        if (got.error, got.rp, got.clocks) != (1, None, 6) if number in (26, 27, 30, 31) else (got.error and got.clocks < 1000):
            yield "operation number %d: %s" % (number, got)
    high = encode("ADD", d=1, a=1, b=2)
    yield from want("bits 31 to 20 of ADD", run([high | 0xFFF << 20, 7 << 29], {2: 3}), r1=3, rp=0, clocks=6, error=0)
    yield from want("bits 31 to 29 of JMP", run([encode("JMP", t=2) | 7 << 29, 0, encode("END", d=6)]), rp=6)
    yield from want("D = A = B", text("MUL r1,r1,r1,0\nSUB r2,r2,r1\nEND r0", {1: 5, 2: 5}), r1=25, r2=-20 & M32)
    yield from want("OVERFLOW stays 1", text("MUL r3,r1,r1,0\nMUL r4,r2,r2,0\nEND r0", {1: M32 >> 1, 2: 1}), overflow=1, error=0)

    number = encode("END", d=20)
    yield from want("a jump into the number of LDC", run([encode("JMP", t=2), encode("LDC", d=1), number, 0]), r1=0, rp=20)
    yield from want("LDC jumps over its number", run([encode("LDC", d=1), 31, encode("END", d=2)]), r1=31, rp=2, clocks=8)
    ends = {255: encode("MOV", d=1, b=2), 256: encode("END", d=5)}
    yield from want("from the user page into the library", run(ends, {2: 3}, start=255), r1=3, rp=5)
    yield from want("511, then 0", run({511: encode("MOV", d=1, b=2), 0: encode("END", d=6)}, {2: 3}, start=511), r1=3, rp=6)
    ends = {511: encode("LDC", d=1), 0: 99, 1: encode("END", d=7)}
    yield from want("LDC at 511", run(ends, start=511), r1=99, rp=7)

    got = run([encode("JMP", t=0)])
    yield from want("a program that never ends", got, error=1, clocks=1048576, rp=None)
    program = [encode("ADD", d=1, a=1, b=2), encode("ADD", d=1, a=1, b=2), encode("END", d=5)]   # 9 clocks
    yield from want("time limit: 1 clock left", run(program, {2: 1}, limit=10), r1=2, error=0, rp=5, clocks=9)
    yield from want("time limit in END", run(program, {2: 1}, limit=9), r1=2, error=1, rp=None, clocks=9)
    yield from want("time limit in ADD", run(program, {2: 1}, limit=8), r1=1, error=1, clocks=8)


# ---- 3. library ----

def turn(value):
    return value / 2 ** 32 * 2 * math.pi


def number(rnd, limit):
    """A number of the matrix, 2.30, from -limit to +limit (limit 2.0 without the last value)."""
    top = min(round(limit * ONE), M32 >> 1)
    return rnd.choice([rnd.randint(-top, top)] * 6 + [top, -top, 0, 1, -1])


def point(rnd):
    top = ONE - 1
    return rnd.choice([rnd.randint(-top, top)] * 4 + [rnd.randint(-1 << 20, 1 << 20)] * 2 + [top, -top, 0])


def sums(rows):
    """rows: {register: ([(x, y) for the sum], move)} -> what the program must give.
    The unit cuts, so the exact number is 0 to 1 unit higher. ADD wraps."""
    over = any(not -2 ** 31 <= sum(x * y for x, y in pairs) // 2 ** 30 < 2 ** 31 for pairs, _ in rows.values())
    values = {n: math.fsum(float(x) * float(y) for x, y in pairs) / 2 ** 30 + move for n, (pairs, move) in rows.items()}

    def check(got):
        worst = 0
        for n, value in values.items():
            off = (value - signed(got.registers[n]) + 2 ** 31) % 2 ** 32 - 2 ** 31
            if not -1e-4 < off < 1.0001:
                return off, "r%d is %d, not %f" % (n, signed(got.registers[n]), value)
            worst = max(worst, off)
        return worst, "" if got.overflow == over else "OVERFLOW is %d" % got.overflow
    return check


def matrix_point(size, step, first, out):
    def case(rnd, k):
        r = {n: point(rnd) for n in range(size)}
        limit, rows = (1.0, 2.0)[k % 2], {}
        for y in range(size):
            row = [number(rnd, limit) for _ in range(size)]
            r.update({first + step * y + x: value for x, value in enumerate(row)})
            move = 0
            if step > size:
                r[first + step * y + size] = move = point(rnd)
            rows[out + y] = [(value, r[x]) for x, value in enumerate(row)], move
        return r, sums(rows)
    return case


def matrix_matrix(columns, first, second, out):
    def case(rnd, k):
        limits = (1.0, 2.0) if k % 2 else (2.0, 1.0)
        a, b = ([[number(rnd, limit) if x < 3 else point(rnd) for x in range(columns)] for _ in range(3)] for limit in limits)
        r, rows = {}, {}
        for y in range(3):
            for x in range(columns):
                r[first + columns * y + x], r[second + columns * y + x] = a[y][x], b[y][x]
                rows[out + columns * y + x] = [(a[y][n], b[n][x]) for n in range(3)], a[y][3] if x == 3 else 0
        return r, sums(rows)
    return case


def near(values, limit):
    """values: {register: float}, 2.30. limit: the largest error, in units of the number 1.0."""
    def check(got):
        off, n = max((abs(signed(got.registers[n]) / ONE - value), n) for n, value in values.items())
        if off > limit:
            return off, "r%d is %f, not %f" % (n, signed(got.registers[n]) / ONE, values[n])
        return off, "OVERFLOW" if got.overflow else ""
    return check


def angle(rnd, k):
    """First the multiples of 1/16 turn and the numbers next to them."""
    return ((k // 3 << 28) + k % 3 - 1) % 2 ** 32 if k < 48 else rnd.getrandbits(32)


def case_sincos(rnd, k):
    a = angle(rnd, k)
    return {0: a}, near({1: math.sin(turn(a)), 2: math.cos(turn(a))}, 0.000001)


def product(p, q):
    return [[math.fsum(p[y][n] * q[n][x] for n in range(3)) for x in range(3)] for y in range(3)]


def rotation(angles):
    (sx, sy, sz), (cx, cy, cz) = zip(*((math.sin(turn(a)), math.cos(turn(a))) for a in angles))
    x, y = [[1, 0, 0], [0, cx, -sx], [0, sx, cx]], [[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]]
    return product([[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]], product(y, x))


def case_rot(rnd, k):
    angles = [angle(rnd, k), *(angle(rnd, rnd.randrange(96)) for _ in range(2))]
    rnd.shuffle(angles)
    want = {3 + 4 * y + x: value for y, row in enumerate(rotation(angles)) for x, value in enumerate(row)}
    check = near(want, 0.000003)

    def both(got):
        good = got.registers[24:27] == [round(48 / 17 * ONE), round(32 / 17 * ONE), 1 << 31]
        return check(got) if good else (0, "wrong constants for project")
    return dict(enumerate(angles)), both


def case_project(rnd, k):
    """Half of the cases: a camera that looks at an object, points 16.16. The others: the matrix does
    nothing, so the depth is exact and has any size, up to the limits of the rules."""
    behind = k % 10 == 9
    size = rnd.choice([60, 60, 360, 1000])
    if k % 2 == 0:
        near_z = rnd.uniform(1.8, 100)
        move = [rnd.uniform(-near_z / 2, near_z / 2) * 65536, rnd.uniform(-near_z / 2, near_z / 2) * 65536, near_z * 65536]
        rows = [[round(value * ONE) for value in row] for row in rotation([rnd.getrandbits(32) for _ in range(3)])]
        p = [rnd.uniform(-.57, .57) * 65536 for _ in range(3)]
    else:
        rows, p = [[(x == y) * ONE for x in range(3)] for y in range(3)], [0, 0, 0]
        next_to = min((2 << rnd.randrange(29)) + rnd.choice((-1, 1)), ONE - 1)
        z = rnd.choice([1, 2, 3, ONE - 1, ONE - 2, 1 << rnd.randrange(30), next_to] + [round(2 ** rnd.uniform(0, 29.999))] * 4)
        top = 199 * z // 100
        move = [rnd.choice([top, -top, 0] + [rnd.randint(-top, top)] * 5) for _ in range(2)] + [z]
        if behind:
            move[2] = rnd.choice([0, -1, -z])
    p, move = [round(x) for x in p], [round(x) for x in move]
    r = dict(enumerate(p))
    for y in range(3):
        r.update({3 + 4 * y + x: value for x, value in enumerate([*rows[y], move[y]])})
    r.update({24: round(48 / 17 * ONE), 25: round(32 / 17 * ONE), 26: 1 << 31})
    center = [rnd.randint(0, 1000) << 16, rnd.randint(0, 1000) << 16]
    r.update({29: size << 16, 30: center[0], 31: center[1]})
    x, y, z = (math.fsum(a * b for a, b in zip(row, p)) / ONE + d for row, d in zip(rows, move))

    def check(got):
        off = z - signed(got.registers[17])
        if not -1e-4 < off < 1.0001 or got.flag != (z > 0) or got.overflow:
            return off, "depth or FLAG or OVERFLOW"
        if z <= 0:
            return 0, ""
        worst = max(abs(signed(got.registers[n]) / 65536 - (v / z * size + c / 65536))
                    for n, v, c in ((15, x, center[0]), (16, y, center[1])))
        return worst, "place is wrong by %f pixels" % worst if worst > 0.05 else ""
    return r, check, 87 if z <= 0 else 170


def case_mandel(rnd, k):
    """The error of a step grows with the size of z. So the limit is calculated along the way:
    new error = 2 |z| x error + error^2 + 1.5 units of the last bit."""
    unit = 1 << 24
    c = complex(rnd.uniform(-2, 0.6), rnd.uniform(-1.2, 1.2))
    z = complex(rnd.uniform(-1.4, 1.4), rnd.uniform(-1.4, 1.4)) if k % 2 else 0j
    r = {n: round(value * unit) for n, value in enumerate((z.real, z.imag, c.real, c.imag))}
    r[7] = 4 * unit
    z, c = complex(r[0] / unit, r[1] / unit), complex(r[2] / unit, r[3] / unit)
    error, unsure, outside = 0.0, False, False
    for step in range(1, 65):
        size = 2 * abs(z) * error + error * error
        outside = abs(z) ** 2 > 4
        unsure |= abs(abs(z) ** 2 - 4) <= size + 3 / unit
        z, error = z * z + c, size + 1.5 / unit
        if outside or unsure:
            break

    def check(got):
        if unsure or error > 0.1:           # no float number can say the right answer here
            return 0, ""
        off = abs(complex(signed(got.registers[0]) / unit, signed(got.registers[1]) / unit) - z)
        bad = off > error or got.flag != outside or got.overflow
        text = "step %d: wrong by %g, limit %g, FLAG %d" % (step, off, error, got.flag)
        return off / error, text if bad else ""
    return r, check, None if unsure else 5 + 38 * (step - 1) + 36 if outside else 2436


def numbers(text):
    """"3-5 8" -> {3, 4, 5, 8}"""
    return {n for part in text.split() for n in range(int(part.split("-")[0]), int(part.split("-")[-1]) + 1)}


# Name: words and clocks of the plan, register of END, registers that it can change, unit of the
# error, cases.
PROGRAMS = {
    "m33p": (13, 69, 12, "12-14", "units of the last bit", matrix_point(3, 3, 3, 12)),
    "m34p": (16, 78, 15, "15-17", "units of the last bit", matrix_point(3, 4, 3, 15)),
    "m44p": (21, 115, 20, "20-23", "units of the last bit", matrix_point(4, 4, 4, 20)),
    "mm34": (61, 303, 3, "3-14 27-30", "units of the last bit", matrix_matrix(4, 3, 15, 3)),
    "mm33": (37, 201, 21, "21-29", "units of the last bit", matrix_matrix(3, 3, 12, 21)),
    "sincos": (17, 142, 1, "1-2 21-28", "", case_sincos),
    "rot": (58, 500, 3, "0 3-5 7-9 11-13 15-28", "", case_rot),
    "project": (37, 170, 15, "15-17 21-23 27", "pixels", case_project),
    "mandel": (12, 2436, 0, "0-1 4-6", "of the calculated limit", case_mandel),
}


def check_program(parts, name, cases):
    """-> (failures, largest error, clocks)"""
    _, plan_clocks, rp, changes, _, case = PROGRAMS[name]
    code = parts.user if name in parts.user.names else parts.library
    start, stays = code.names[name], set(range(32)) - numbers(changes)
    rnd, failures, worst, clocks = random.Random(name), [], 0, set()
    for k in range(cases):
        r, check, *want = case(rnd, k)
        before = [r[n] & M32 if n in r else rnd.getrandbits(32) for n in range(32)]
        got = parts.model.run(parts.image, start, before)
        off, text = check(got)
        worst = max(worst, off)
        clocks.add(got.clocks)
        want = want[0] if want else plan_clocks
        if not text and want and got.clocks != want:
            text = "%d clocks, not %d" % (got.clocks, want)
        if not text and (got.rp, got.error) != (rp, 0):
            text = "RP %s, ERROR %d" % (got.rp, got.error)
        if not text and any(got.registers[n] != before[n] for n in stays):
            text = "changes a register that must stay"
        if text:
            failures.append("%s, case %d: %s" % (name, k, text))
            if len(failures) > 3:
                break
    return failures, worst, clocks


def check_library(parts, cases=60):
    for name, (words, *_) in PROGRAMS.items():
        code = parts.user if name in parts.user.names else parts.library
        if code.programs[name][2] != words:
            yield "%s has %d words, not %d" % (name, code.programs[name][2], words)
        yield from check_program(parts, name, cases)[0]
    if len(parts.library.words) != 234:
        yield "the library has %d words, not 234" % len(parts.library.words)
    # A user program can call the subroutine of the library. The plan: 57 clocks with the call and
    # two MOV, so 51 without them.
    r = dict(zip([21, 24, 25, 26, 27, 28], [1 << 29, ONE, 0x6487D705, 0xD6A9B10A, 0x051573CA, 0xFFB901AF]))
    words = {**parts.library.words, **parts.asm.assemble(".page user\n.program p\nCAL cosine\nEND r21", parts.library).words}
    got = parts.run(words, r)
    if abs(got.registers[21] / ONE - math.sqrt(0.5)) > 1e-6 or got.clocks != 2 + 51 + 1:
        yield "cosine from the user page: %s" % (got,)


# ---- 4. assembler ----

# Words made by hand from the table of the plan.
GOLDEN = """
END r3              00000060
MACC r3,r0          00000c05
MUL r1,r2,r3,63     03f18821
RND r14,30          01e001c7
CLZ r31,r30         00007bf6
SHLV r22,r17,r21,31 01fac6d8
CNT 511             1ff0000d
LDC r9,0x6487d705   0000012f 6487d705
LDC r9,-1           0000012f ffffffff
LDC r9,q30(-0.5)    0000012f e0000000
LDC r9,(3+5)*2-1<<4 0000012f 000000f0
MOV r5,r6           000300a6
"""
# Source, line of the error, part of the message. In front of it: .page user, .program p.
ERRORS = [
    ("END r0\nADD r1,r2,r32\nEND r0", 4, "no register r32"),
    ("ADD r1,r2\nEND r0", 3, "needs 3 operands, not 2"),
    ("ADD r1,r2,5\nEND r0", 3, "'5' is not a register"),
    ("FOO r1\nEND r0", 3, "unknown operation 'FOO'"),
    ("MUL r1,r2,r3,64\nEND r0", 3, "range 0 to 63"),
    ("RND r1,-1\nEND r0", 3, "range 0 to 63"),
    ("SHR r1,r2,32\nEND r0", 3, "range 0 to 31"),
    ("SHLV r1,r2,r3,32\nEND r0", 3, "range 0 to 31"),
    ("CNT 0\nEND r0", 3, "range 1 to 511"),
    ("CNT 512\nEND r0", 3, "range 1 to 511"),
    ("LDC r1,0x100000000\nEND r0", 3, "range"),
    ("LDC r1,0.5\nEND r0", 3, "not a whole number"),
    ("LDC r1,q30(1e999)\nEND r0", 3, "too large"),
    ("LDC r1,q30(1e999-1e999)\nEND r0", 3, "too large"),
    ("LDC r1,1/0\nEND r0", 3, "division by 0"),
    ("LDC r1,2**9\nEND r0", 3, "cannot read"),
    ("LDC r1,1<<99\nEND r0", 3, "wrong shift"),
    ("LDC r1,HALF\nEND r0", 3, "unknown name 'HALF'"),
    ("JMP there\nEND r0", 3, "unknown name 'there'"),
    ("JMP 9\nEND r0", 3, "no operation at address 9"),
    ("JMP 2\nLDC r1,5\nEND r0", 3, "the number of LDC"),
    ("JMP 0x170\nEND r0", 3, "the number of LDC"),
    ("CMP r1,r2\nBF x\nEND r0\nx:", 6, "no operation after the label 'x'"),
    ("CMP r1,r2\nBF x\nEND r0\nx:\n.program q\nEND r0", 6, "no operation after the label 'x'"),
    ("BF x\nEND r0\nx:\n.org 9\n.program q\nEND r0", 5, "no operation after the label 'x'"),
    ("BF x\n" + "ADD r1,r1,r1\n" * 254 + "END r0\nx:", 259, "no operation after the label 'x'"),
    ("a: END r0\na: END r0", 4, "'a' is there already"),
    ("cosine: END r0", 3, "'cosine' is there already"),
    ("r5 = 3\nEND r0", 3, "has a meaning"),
    ("x = r32\nEND r0", 3, "no register r32"),
    ("ADD r1,r1,r1", 3, "past its last word"),
    ("LDC r1,5", 3, "past its last word"),
    ("BF p", 3, "past its last word"),
    ("ADD r1,r1,r1\n.program q\nEND r0", 3, "past its last word"),
    ("CAL cosine", 3, "nothing comes after CAL"),
    ("RET", 3, "RET in 'p' without CAL"),
    ("CAL s\nEND r0\n.subroutine s\nCAL t\nRET\n.subroutine t\nRET", 6, "only one level"),
    ("CAL s\nEND r0\n.subroutine s\nJMP u\n.program u\nCAL cosine\nEND r0", 8, "only one level"),
    ("LOOP p\nEND r0", 3, "LOOP without CNT"),
    ("BF x\nCNT 3\nx: LOOP x\nEND r0", 5, "LOOP without CNT"),
    ("CNT 3\na: LOOP a\nb: LOOP b\nEND r0", 5, "LOOP without CNT"),
    ("CNT 3\na: CNT 4\nb: LOOP b\nLOOP a\nEND r0", 6, "LOOP without CNT"),
    ("CNT 3\na: CAL s\nLOOP a\nEND r0\n.subroutine s\nCNT 4\nb: LOOP b\nRET", 5, "LOOP without CNT"),
    ("CAL s\nADD r1,r1,r1\n.subroutine s\nRET", 4, "past its last word"),
    ("BNF s\nEND r0\n.subroutine s\nRET", 6, "RET in 'p' without CAL"),
    ("a: JMP a", 3, "'p' has no way to END"),
    ("BF x\nCAL s\nx: END r0\n.subroutine s\nMOV r1,r2\nJMP s", 7, "'s' has no way to RET or END"),
    ("END r0\n.program q", 4, "'q' has no operation"),
    ("BF q\nEND r0\n.program q", 5, "'q' has no operation"),
    ("END r0\n.org 0\nEND r0", 4, "higher address"),
    ("END r0\n.org 9\nEND r0", 5, "write .program or .subroutine"),
    ("END r0\n.word 9", 4, "unknown word"),
    ("END r0\n.page user", 4, "one time"),
    ("ADD r1,r1,r1\n" * 256 + "END r0", 259, "the page is full"),
    ("ADD r1,r1,r1\n" * 255 + "LDC r1,5\nEND r0", 258, "the page is full"),
]


def words_of_listing(text):
    return {int(place, 16): int(word, 16) for place, word in re.findall(r"^ {9}([0-9a-f]{3})     ([0-9a-f]{8})  ", text, re.M)}


def operations_of_listing(code, text):
    """The source again, from the operations of the listing."""
    lines = [".page " + ("user" if code.page == 0 else "library")]
    programs = {first: (kind, name) for name, (kind, first, _) in code.programs.items()}
    for place, operation in re.findall(r"^ {9}([0-9a-f]{3})     [0-9a-f]{8}  (.*)$", text, re.M):
        if int(place, 16) in programs:
            lines.append("%s %s" % programs[int(place, 16)])
        value = re.fullmatch(r"number (-?\d+)", operation)
        if value:
            lines[-1] = lines[-1].replace("number", value[1])
        else:
            lines.append(operation)
    return "\n".join(lines)


def random_source(rnd, asm):
    """A program with each kind of operation. LOOP has its own CNT, and JMP goes forward: so there is
    always a way to END."""
    count = rnd.randrange(3, 60)
    lines = [".page user", ".org %d" % rnd.randrange(100), ".program p", "CNT 3"]
    for n in range(count):
        name = rnd.choice([name for name in asm.OPERATIONS if name not in ("RET", "END")])
        make = {"n": lambda: str(rnd.randrange(64)), "s": lambda: str(rnd.randrange(32)), "c": lambda: str(rnd.randrange(1, 512)),
                "w": lambda: str(rnd.choice([rnd.getrandbits(32), -rnd.getrandbits(31)])),
                "t": lambda: "s" if name == "CAL" else "l%d" % rnd.randrange(n + 1 if name == "JMP" else 0, count + 1)}
        operands = [make.get(kind, lambda: "r%d" % rnd.randrange(32))() for kind in asm.OPERATIONS[name][1]]
        lines.append("l%d: %s%s %s" % (n, "CNT 9; " if name == "LOOP" else "", name, ",".join(operands)))
    return "\n".join([*lines, "l%d: END r3" % count, ".subroutine s", "RET"])


def check_assembler(parts):
    asm = parts.asm
    for line in GOLDEN.strip().splitlines():
        text, want = re.fullmatch(r"(.*?)\s+((?:[0-9a-f]{8} ?)+)", line).groups()
        words = asm.assemble(".page user\n.program p\n%s\nEND r0" % text).words
        got = " ".join("%08x" % words[n] for n in range(len(words) - 1 or 1))
        if got != want:
            yield "%s is %s, not %s" % (text, got, want)
    constants = [parts.library.words.get(parts.library.names["sincos"] + n) for n in (1, 3, 5, 7, 9)]
    if constants != [0x40000000, 0x6487D705, 0xD6A9B10A, 0x051573CA, 0xFFB901AF]:
        yield "constants of sincos"
    for source, line, text in ERRORS:
        try:
            asm.assemble(".page user\n.program p\n" + source, parts.library)
            yield "no error for: " + source[:60]
        except asm.SourceError as error:
            if [n for n, _ in error.errors] != [line] or text not in error.errors[0][1]:
                yield "%s: %s" % (source[:60], error)
    try:
        asm.assemble("END r0\n.page user\n.program p\nADD r1\nEND r0\nFOO", name="x.math")
        yield "no error for 3 errors"
    except asm.SourceError as error:
        if not re.fullmatch(r"x.math:1: error: .*\nx.math:4: error: .*\nx.math:6: error: .*", str(error)):
            yield "3 errors: %s" % error
    source = ("HALF = 1 << 4  # comment\n.page user\nspeed=r5\n.org 0x20\n.program p\n"
              " go: add speed , r6,r7;LDC r1,HALF ; bf go; end speed # x")
    if asm.assemble(source).words != {0x20: 0x000398A2, 0x21: 0x2F, 0x22: 16, 0x23: 0x0200000B, 0x24: 0xA0}:
        yield "names, .org and spaces"

    rnd = random.Random(2)
    codes = [parts.library, parts.user, *(asm.assemble(random_source(rnd, asm)) for _ in range(200))]
    for code in codes:
        text = asm.listing_text(code, "x.math")
        if words_of_listing(text) != code.words:
            yield "the listing has other words"
            break
        again = operations_of_listing(code, text)
        if code.page == 0 and min(code.words):
            again = again.replace("\n", "\n.org %d\n" % min(code.words), 1)
        if asm.assemble(again).words != code.words:
            yield "the listing assembles to other words"
            break
        lines = re.findall(r"^ {0,4}\d+ {0,2}(.*)$", text.split("Programs")[0], re.M)
        if lines != [line.rstrip() for line in code.source]:
            yield "the listing has other source lines"
            break
    for word in [31, 26, 1 << 29, 0x05 | 1 << 5, 13, 0x00000008 | 40 << 20]:
        if asm.decode(word) != "?":
            yield "decode(%x) is %s" % (word, asm.decode(word))


# ---- 5. files ----

def check_texts(parts):
    asm = parts.asm
    code = asm.assemble(".page user\n.org 2\n.program go\nLDC r1,0x12345678\nEND r1\n"
                        ".org 9\n.program second\nRND r1,63\nEND r0")
    want = "@002\n0000002f\n12345678\n00000020\n@009\n03f00027\n00000000\n"
    if asm.hex_text(code, "x").split("\n", 1)[1] != want:
        yield "hex file"
    text = asm.include_text(code, "my-cube.math")
    want = ("MATH_GO equ 0x02\n", "MATH_SECOND equ 0x09\n", "MY_CUBE_FIRST equ 0x02\n", "MY_CUBE_BYTES equ 36\n",
            "my_cube_code:\n  .db 0x2f, 0x00, 0x00, 0x00, 0x78, 0x56, 0x34, 0x12, 0x20, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00\n")
    if not all(line in text for line in want):
        yield "include file"
    text = asm.include_text(parts.library, "x.math")
    if "MATH_MM34 equ 0x32\n" not in text or ".db" in text or "COSINE" in text:
        yield "include file of the library"
    init, program = asm.init_texts([0x11112222, 0x33334444, *range(510)])
    rows, halves = init.splitlines(), program.split()
    if not re.fullmatch(r"  \.INIT_RAM_00 \(256'h[0-9a-f]{36}0001000000003333444411112222\),", rows[0]) or len(rows) != 64 \
            or halves[:5] != ["2222", "1111", "4444", "3333", "0000"] or len(halves) != 1024:
        yield "contents of the block RAM"


def quiet(function, *arguments):
    with contextlib.redirect_stdout(io.StringIO()) as text:
        return function(*arguments), text.getvalue()


def check_files(parts):
    """Only with the real files: --check, naken_asm and yosys."""
    import build
    asm = parts.asm
    code, text = quiet(asm.main, ["--check"])
    if code:
        yield "the committed files: " + text
    with tempfile.TemporaryDirectory(prefix="math_") as folder:
        def path(name):
            return os.path.join(folder, name).replace("\\", "/")

        # --check finds a missing file, an old file, and a program with an error
        def make():
            quiet(asm.main, [path("cube.math")])

        def put(text, name="cube.math"):
            return lambda: asm.write(path(name), text)

        for step, change, want in (("missing", put(parts.user_text), 1), ("made", make, 0),
                                   ("old", put(parts.user_text.replace("CNT 64", "CNT 63")), 1), ("made again", make, 0),
                                   ("changed file", put("0", "cube.hex"), 1), ("error", put("FOO"), 1),
                                   ("library page", put(".page library\n.program x\nEND r0"), 1)):
            change()
            if quiet(asm.main, ["--check", path("cube.math")])[0] != want:
                yield "--check, %s" % step
        asm.write(path("cube.math"), parts.user_text)
        asm.write(path("cube.asm"), "")
        if quiet(asm.main, [path("cube.math")])[0] != 1:
            yield "no error for cube.asm next to cube.math"

        # naken_asm reads the .inc files. The bytes in its memory image are the words
        naken = os.environ.get("NAKEN_ASM") or shutil.which("naken_asm")
        if not naken:
            yield "naken_asm not found. Put it on the PATH or set NAKEN_ASM"
        else:
            for name in ("math_user.inc", "math_library.inc"):
                shutil.copy(os.path.join(os.path.dirname(asm.LIBRARY), name), folder)
            asm.write(path("load.asm"), '.65832\n.include "math_library.inc"\n.org 0x400\n  jmp start\n.include "math_user.inc"\n'
                      'start:\n  lda.b #MATH_MANDEL\n  ldx.b #MATH_PROJECT\n  ldy.w #MATH_USER_BYTES\n  lda.w math_user_code\n')
            subprocess.run([naken, "-type", "bin", "-o", "load.bin", "load.asm"], cwd=folder, capture_output=True)
            data = b""
            if os.path.exists(path("load.bin")):
                with open(path("load.bin"), "rb") as fp:
                    data = fp.read()
            words = b"".join(parts.user.words[n].to_bytes(4, "little") for n in range(49))
            if data != bytes([0x4C, 0xC7, 0x04]) + words + bytes([0xA9, 0x25, 0xA2, 0xBA, 0xA0, 196, 0, 0xAD, 0x03, 0x04]):
                yield "naken_asm makes other bytes from the .inc files"

        # yosys: the memory with math_program.txt must have the same contents as SP with math_init.vh.
        # yosys takes SPX9, with 18 bits for each number of 16 bits. SP has 16 bits.
        rnd = random.Random(3)
        for name, words in (("random", [rnd.getrandbits(32) for _ in range(512)]), ("library", None)):
            if words:
                for file, text in zip(("math_init.vh", "math_program.txt"), asm.init_texts(words)):
                    asm.write(path(file), text)
            else:
                asm.main(["--init", folder])
            asm.write(path("plain.v"), """module plain (input clk, we, input [9:0] a, input [15:0] d, output reg [15:0] q);
(* ram_style = "block" *) reg [15:0] m [1023:0];
initial $readmemh("%s", m);
always @(posedge clk) begin q <= m[a]; if (we) m[a] <= d; end
endmodule
""" % path("math_program.txt"))
            asm.write(path("block.v"), """module block (input clk, we, input [9:0] a, input [15:0] d, output [31:0] q);
SP #(
`include "math_init.vh"
  .BIT_WIDTH (16)) ram (.CLK (clk), .WRE (we), .AD ({ a, 4'b0011 }), .DI ({ 16'd0, d }), .DO (q));
endmodule
""")
            build.tool("yosys", "-q", "-p", "read_verilog %s; synth_gowin -family gw2a -top plain; write_json %s; design -reset; "
                       "read_verilog -I%s %s; write_json %s"
                       % (path("plain.v"), path("plain.json"), path("")[:-1], path("block.v"), path("block.json")))
            found = []
            for file in ("plain", "block"):
                with open(path(file + ".json")) as fp:
                    cells = json.load(fp)["modules"][file]["cells"].values()
                rams = [cell for cell in cells if cell["type"].startswith("SP")]
                if len(rams) != 1:
                    yield "%s: %d block RAMs" % (file, len(rams))
                    return
                rows = [rams[0]["parameters"]["INIT_RAM_%02X" % n][::-1] for n in range(64)]        # now bit 0 is first
                found.append([row[n:n + 16] for row in rows for n in range(0, len(row), len(row) // 16)])
            if len(found[0]) != 1024 or found[0] != found[1]:
                yield "yosys: %s contents of math_program.txt and math_init.vh are different" % name


# ---- 6. planted defects ----

# File, old text, new text. Each one must be found.
DEFECTS = [
    ("model", 'exact = signed(x) * signed(y) >> n', 'exact = x * y >> n'),
    ("model", 'exact = signed(x) * signed(y) >> n', 'exact = signed(x) * signed(y) + (1 << n >> 1) >> n'),
    ("model", 'exact = x * y >> n', 'exact = signed(x) * signed(y) >> n'),
    ("model", 'overflow |= exact > MASK', 'overflow |= not fits_signed(exact)'),
    ("model", 'return -1 << 31 <= value < 1 << 31', 'return -1 << 31 < value < 1 << 31'),
    ("model", 'return -1 << 31 <= value < 1 << 31', 'return -1 << 31 <= value <= 1 << 31'),
    ("model", 'signed(y), 64)', 'signed(y), 63)'),
    ("model", '            total = 0\n', ''),
    ("model", 'r[d] = 32 - x.bit_length()', 'r[d] = 32 - x.bit_length() + (x == 1 << 13)'),
    ("model", 'r[d] = signed(x) >> n % 32 & MASK', 'r[d] = x >> n % 32'),
    ("model", 'r[d] = signed(x) >> n % 32 & MASK', 'r[d] = signed(x) >> n & MASK'),
    ("model", 'r[d] = x << (y - n) % 32 & MASK', 'r[d] = x << (y - n) % 64 & MASK'),
    ("model", 'r[d] = signed(x) >> (y - n) % 32 & MASK', 'r[d] = signed(x) >> (n - y) % 32 & MASK'),
    ("model", 'flag = int(signed(x) < signed(y))', 'flag = int(x < y)'),
    ("model", 'flag = int(signed(x) < signed(y))', 'flag = int(signed(x) <= signed(y))'),
    ("model", 'abs(signed(x)) & MASK', 'min(abs(signed(x)), MASK >> 1)'),
    ("model", 'r[d] = min(signed(x), signed(y)) & MASK', 'r[d] = min(x, y)'),
    ("model", 'count = count - 1 & 511', 'count = max(count - 1, 0)'),
    ("model", 'name == "LOOP" and count != 1', 'name == "LOOP" and count > 1'),
    ("model", 'back = following', 'back = pc'),
    ("model", 'following = pc + 1 & 511', 'following = pc + 1 & 255 | pc & 256'),
    ("model", 'if clocks >= limit', 'if clocks > limit'),
    ("model", '7: ("RND", 4)', '7: ("RND", 3)'),
    ("model", 'JUMP_CLOCKS = 3', 'JUMP_CLOCKS = 2'),
    ("asm", '"SUB": (3, "dab"), "CMP": (4, "ab")', '"SUB": (3, "dba"), "CMP": (4, "ab")'),
    ("asm", '"MOV": (6, "db")', '"MOV": (6, "da")'),
    ("asm", '"b": 15', '"b": 16'),
    ("asm", 'if int(match[1]) > 31', 'if int(match[1]) > 32'),
    ("asm", '"s": (0, 31)', '"s": (0, 32)'),
    ("asm", 'if pc + size > code.page + 256', 'if pc + size > code.page + 257'),
    ("asm", 'if value in code.numbers or', 'if'),
    ("asm", 'enumerate(code.source, 1):\n        text = line', 'enumerate(code.source, 0):\n        text = line'),
    ("asm", 'library and value in library.numbers', 'False'),
    ("asm", 'elif not first <= code.names[name] < first + size:', 'elif code.names[name] not in code.words:'),
    ("asm", 'if back is not None:', 'if False:'),
    ("asm", 'elif back >= 0:', 'elif False:'),
    ("asm", 'operation in ("JMP", "LOOP", "BF", "BNF")', 'operation in ("JMP", "LOOP", "BF")'),
    ("asm", 'counted and not (ended and way == following)', 'counted'),
    ("asm", 'if not ends and not found:', 'if False:'),
    ("asm", 'word >> 8 * n & 255', 'word >> 24 - 8 * n & 255'),
    ("asm", 'for half in (word & 0xFFFF, word >> 16)', 'for half in (word >> 16, word & 0xFFFF)'),
    ("asm", 'reversed(row)', 'row'),
    ("library", 'MACC r3,r18; MACC r4,r22', 'MACC r3,r18; MACC r4,r21'),
    ("library", 'ADD r17,r17,r14\n  EOR', 'ADD r17,r17,r10\n  EOR'),
    ("library", 'C7 = q30(-0.004333', 'C7 = q30(-0.004343'),
    ("library", 'SUB r11,r23,sy ', 'SUB r11,sy,r23 '),
    ("library", 'MACC r22,cz; MACC sx,sz; RND r5,30', 'MACC r22,cz; MACC sx,sz; RND r6,30'),
    ("library", 'LDC r24,q30(48/17)', 'LDC r24,q30(47/17)'),
    ("library", 'CMP e,r17; BNF', 'CMP r17,e; BF'),
    ("library", 'SHLV r15,r15,zeros,2; SHLV r16,r16,zeros,2', 'SHLV r15,r15,zeros,1; SHLV r16,r16,zeros,1'),
    ("user", 'MUL r1,r0,r1,23', 'MUL r1,r0,r1,24'),
    ("user", 'MACC r9,r14; MACC r10,r17', 'MACC r9,r14; MACC r10,r16'),
]
QUICK = [check_by_hand, check_control, check_assembler, check_texts, check_library, check_operations]


def find_defect(number):
    """-> (True if a check found it, text)"""
    kind, old, new = DEFECTS[number]
    sources = {"model": math_model.__file__, "asm": math_asm.__file__, "library": math_asm.LIBRARY, "user": USER}
    text = math_asm.read(sources[kind])
    if text.count(old) != 1:
        return False, "%s: the text is there %d times: %s" % (kind, text.count(old), old)
    text, change = text.replace(old, new), {kind: text.replace(old, new)}
    if kind in ("model", "asm"):
        module = types.ModuleType("math_" + kind)
        module.__file__ = sources[kind]
        exec(compile(text, sources[kind], "exec"), module.__dict__)
        change = {kind: module}
    what = "%-7s %s -> %s" % (kind, " ".join(old.split()), " ".join(new.split()) or "(nothing)")
    try:
        parts = Parts(**change)
        for check in QUICK:
            failure = next(iter(check(parts)), None)
            if failure:
                return True, "%s  [%s]" % (what, check.__name__)
    except Exception as error:      # a defect can stop a check
        return True, "%s  [%s]" % (what, type(error).__name__)
    return False, what


# ---- all ----

def job(what, argument):
    """One piece of work for a process."""
    if what == "defect":
        return find_defect(argument)
    if what == "library":
        return check_program(Parts(), *argument)
    try:
        return list(globals()[argument](Parts()))
    except Exception:
        return [traceback.format_exc()]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cases", type=int, default=10000, help="cases for each library program")
    parser.add_argument("--defects", action="store_true", help="only the planted defects")
    options = parser.parse_args()
    begin, failed = time.time(), 0
    with concurrent.futures.ProcessPoolExecutor(2) as pool:         # other tests can run at the same time
        defects = [pool.submit(job, "defect", n) for n in range(len(DEFECTS))]
        if not options.defects:
            checks = [check_by_hand, check_operations, check_control, check_assembler, check_texts, check_library, check_files]
            checks = [(check.__name__, pool.submit(job, "check", check.__name__)) for check in checks]
            programs = [(name, pool.submit(job, "library", (name, options.cases))) for name in reversed(PROGRAMS)]
            for name, result in checks:
                failures = result.result()
                failed += bool(failures)
                print("%s  %s" % ("FAIL" if failures else "PASS", name))
                print("".join("      %s\n" % text for text in failures[:5]), end="")
            for name, result in reversed(programs):
                failures, worst, clocks = result.result()
                failed += bool(failures)
                clocks = sorted(clocks)
                clocks = " or ".join(map(str, clocks)) if len(clocks) < 3 else "%d to %d" % (clocks[0], clocks[-1])
                print("%s  %-8s %d cases, %d words, clocks %s, largest error %.4g %s" % (
                    "FAIL" if failures else "PASS", name, options.cases, PROGRAMS[name][0], clocks, worst, PROGRAMS[name][4]))
                print("".join("      %s\n" % text for text in failures[:5]), end="")
        missed = 0
        for result in defects:
            found, text = result.result()
            missed += not found
            if options.defects or not found:
                print("%s  %s" % ("found " if found else "MISSED", text))
    failed += bool(missed)
    print("%s  planted defects: %d of %d found" % ("FAIL" if missed else "PASS", len(DEFECTS) - missed, len(DEFECTS)))
    print("%s, %.0f s" % ("%d failed" % failed if failed else "all passed", time.time() - begin))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
