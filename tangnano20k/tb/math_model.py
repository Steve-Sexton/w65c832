#!/usr/bin/env python3
"""Reference model of the math unit, for the test of the library and of src/math_unit.v.

  result = run(words, start, registers)

It uses whole numbers of Python and does one operation after the other. It has no states of the
hardware. It was written from the tables of the plan, not from Verilog and not from the assembler.

One word of the program memory
  bits 4:0 operation, 9:5 D, 14:10 A, 19:15 B, 25:20 shift n, 28:20 jump address or count

Exact rules
The plan does not say these things exactly. Here they are decided: the simplest rule for hardware.

| No. | Case | Rule |
|---|---|---|
| 1 | Start of a program | Sum, FLAG, count and return address are 0. The 32 registers, OVERFLOW and ERROR stay |
| 2 | Bits 31:29, and all fields that an operation does not use | The unit ignores them |
| 3 | A word with a wrong operation: 26, 27, 30, 31 | ERROR = 1, DONE = 1, stop, 1 clock. RP stays |
| 4 | D is the same register as A or B | A and B are read first |
| 5 | MUL, MULU, RND: n | 0 to 63. MUL and RND shift with sign, MULU without. D = the low 32 bits |
| 6 | OVERFLOW of MUL, MULU, RND | 1 if the shifted number does not fit in 32 bits: with sign for MUL and RND, without for MULU. The same rule for all n, also 0. With n = 32 or more it always fits |
| 7 | All other operations | They never change OVERFLOW. ADD, SUB, SHL, SHLV lose the high bits. ABS of 0x80000000 is 0x80000000 |
| 8 | The sum | 64 bits. It wraps, with no sign of it |
| 9 | SHR, SHL: distance | n modulo 32: only bits 24:20. The assembler accepts 0 to 31 |
| 10 | SHRV, SHLV: distance | (B - n) modulo 32: only the low 5 bits of B and of n |
| 11 | CLZ of 0 | 32 |
| 12 | LOOP | count = count - 1 with 9 bits, then jump if it is not 0. So CNT 0 gives 512 rounds, and LOOP without CNT too. Only CNT and LOOP change the count |
| 13 | CAL | The return address is the next address. There is one register for it: a second CAL writes over it |
| 14 | RET | Jump to the return address. The register stays. RET without CAL jumps to address 0 |
| 15 | END in a subroutine | The program ends, as in all other places |
| 16 | Addresses | 9 bits, for both pages. After 511 comes 0, also for the number of LDC. A program can run from one page into the other |
| 17 | A jump into the number of LDC | The number is executed as an operation. There is no check |
| 18 | Time limit | In clock 1,048,576 of a program the unit stops with ERROR = 1 and DONE = 1, also if the program ends in this same clock. RP can have any value. The operation that is cut has no effect in the model. In hardware its register, FLAG and OVERFLOW can be changed: do not compare them |

Clocks: 2 for the start, then the sum of the operations. This is the time with BUSY = 1.
"""
from typing import NamedTuple

TIME_LIMIT = 1 << 20
MASK = (1 << 32) - 1


class Result(NamedTuple):
    registers: list
    flag: int
    overflow: int       # 1: this program set it. In the unit it stays until the CPU clears it
    error: int          # the same
    clocks: int
    rp: object          # register number of END. None: the program did not come to END


def signed(value, bits=32):
    """The number with sign that these low bits mean."""
    value &= (1 << bits) - 1
    return value - (1 << bits) if value >> bits - 1 else value


def fits_signed(value):
    return -1 << 31 <= value < 1 << 31


# Name of each operation number, and its clocks (without a jump).
OPERATIONS = {
    0: ("END", 1), 1: ("MUL", 6), 2: ("ADD", 3), 3: ("SUB", 3), 4: ("CMP", 3), 5: ("MACC", 6),
    6: ("MOV", 3), 7: ("RND", 4), 8: ("SHR", 4), 9: ("SHL", 4), 10: ("LOOP", 2), 11: ("BF", 2),
    12: ("JMP", 3), 13: ("CNT", 2), 14: ("MULU", 6), 15: ("LDC", 5), 16: ("AND", 3), 17: ("OR", 3),
    18: ("EOR", 3), 19: ("ABS", 3), 20: ("MIN", 3), 21: ("MAX", 3), 22: ("CLZ", 3), 23: ("SHRV", 4),
    24: ("SHLV", 4), 25: ("BNF", 2), 28: ("CAL", 3), 29: ("RET", 3),
}
JUMP_CLOCKS = 3


def run(words, start, registers, limit=TIME_LIMIT):
    """words: 512 words. start: 0 to 511, the library begins at 256. registers: 32 numbers."""
    r = [value & MASK for value in registers]
    total = flag = overflow = count = back = 0
    pc, clocks = start, 2
    while True:
        word = words[pc]
        d, a, b = word >> 5 & 31, word >> 10 & 31, word >> 15 & 31
        n, target = word >> 20 & 63, word >> 20 & 511
        following = pc + 1 & 511
        name, cost = OPERATIONS.get(word & 31, ("wrong", 1))

        # Where does the program continue? A jump costs 3 clocks.
        if name == "LDC":
            to = pc + 2 & 511
        elif name in ("JMP", "CAL") or name == "BF" and flag or name == "BNF" and not flag \
                or name == "LOOP" and count != 1:
            to, cost = target, JUMP_CLOCKS
        elif name == "RET":
            to = back
        else:
            to = following

        clocks += cost
        if clocks >= limit:
            return Result(r, flag, int(overflow), 1, limit, None)

        x, y = r[a], r[b]                       # without sign
        if name == "MACC":
            total = signed(total + signed(x) * signed(y), 64)
        elif name == "MUL":
            exact = signed(x) * signed(y) >> n
            overflow |= not fits_signed(exact)
            r[d] = exact & MASK
        elif name == "RND":
            exact = total >> n
            overflow |= not fits_signed(exact)
            r[d] = exact & MASK
            total = 0
        elif name == "MULU":
            exact = x * y >> n
            overflow |= exact > MASK
            r[d] = exact & MASK
        elif name == "ADD":
            r[d] = x + y & MASK
        elif name == "SUB":
            r[d] = x - y & MASK
        elif name == "MOV":
            r[d] = y
        elif name == "CMP":
            flag = int(signed(x) < signed(y))
        elif name == "LDC":
            r[d] = words[following]
        elif name == "SHR":
            r[d] = signed(x) >> n % 32 & MASK
        elif name == "SHL":
            r[d] = x << n % 32 & MASK
        elif name == "SHRV":
            r[d] = signed(x) >> (y - n) % 32 & MASK
        elif name == "SHLV":
            r[d] = x << (y - n) % 32 & MASK
        elif name == "CLZ":
            r[d] = 32 - x.bit_length()
        elif name == "AND":
            r[d] = x & y
        elif name == "OR":
            r[d] = x | y
        elif name == "EOR":
            r[d] = x ^ y
        elif name == "ABS":
            r[d] = abs(signed(x)) & MASK
        elif name == "MIN":
            r[d] = min(signed(x), signed(y)) & MASK
        elif name == "MAX":
            r[d] = max(signed(x), signed(y)) & MASK
        elif name == "CNT":
            count = target
        elif name == "LOOP":
            count = count - 1 & 511
        elif name == "CAL":
            back = following
        elif name == "END":
            return Result(r, flag, int(overflow), 0, clocks, d)
        elif name == "wrong":
            return Result(r, flag, int(overflow), 1, clocks, None)
        pc = to
