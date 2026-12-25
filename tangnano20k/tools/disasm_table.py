#!/usr/bin/env python3
"""Make the table of the disassembler (rtl/monitor_disasm.v) for its block RAM.

  python disasm_table.py [optable.txt] [output.hex]

The input is formal/optable.txt: name and operand form of each opcode. The output has
1024 words of 16 bits:

  000 to 0ff  one word for each opcode:
                6:0 name, 11:7 form, 13:12 size rule. 0 the form is right. 1 or 2: add 0, 1
                or 2 to the form for 8, 16 or 32 bits in A or in X and Y. 3: with 32 bit X and
                Y the form is 0 (MVN and MVP)
  100 to 17f  names: 3 letters, 5 bits each, the first in 4:0. The code of a letter is
                0x40 + these bits, or 0x20 + these bits if bit 15 is 1
  180 to 184  as an opcode: spaces, ???, -- IRQ --, -- NMI --, XFE
  200 to 3ff  32 forms with 16 words each:
                word 0        2:0 length of the instruction, 3 branch with 8 bits
                word 3 to 15  the characters in these columns. 7 = 0: ASCII code. 7 = 1: a digit,
                              3:0 = 0 to 7 a digit of the operand, low one first, 8 to 11 a
                              digit of the target address
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))

# Form: length, text of the operand. In the text, a letter from a to l is a digit: a to h
# are the digits 0 to 7 of the operand, i to l the digits 0 to 3 of the target address.
FORMS = [
    ("none", 1, ""),                # must be form 0
    ("im8", 2, "#ba"), ("im16", 3, "#dcba"), ("im32", 5, "#hgfedcba"),      # in this order
    ("d", 2, "ba"), ("dx", 2, "ba,X"), ("dy", 2, "ba,Y"),
    ("dix", 2, "(ba,X)"), ("diy", 2, "(ba),Y"), ("di", 2, "(ba)"),
    ("dl", 2, "[ba]"), ("dly", 2, "[ba],Y"),
    ("s", 2, "ba,S"), ("siy", 2, "(ba,S),Y"),
    ("a", 3, "dcba"), ("ax", 3, "dcba,X"), ("ay", 3, "dcba,Y"),
    ("al", 4, "fedcba"), ("alx", 4, "fedcba,X"),
    ("ai", 3, "(dcba)"), ("aix", 3, "(dcba,X)"), ("ail", 3, "[dcba]"),
    ("r8", 2, "lkji"), ("r16", 3, "lkji"),
    ("mv", 3, "dc,ba"),             # source bank, destination bank
    ("xfe", 2, ""), ("empty", 0, ""), ("irq", 0, "RQ --"), ("nmi", 0, "MI --"),
]
NUMBER = {name: n for n, (name, _, _) in enumerate(FORMS)}
# Forms of optable.txt that have another name here, and their size rule.
OTHER = {"acc": ("none", 0), "im": ("im8", 1), "ix": ("im8", 2), "i8": ("im8", 0), "i16": ("a", 0),
         "mv": ("mv", 3)}
SPECIAL = [("   ", "empty"), ("???", "none"), ("-- ", "irq"), ("-- ", "nmi"), ("XFE", "xfe")]


def make(optable):
    with open(optable) as fp:
        cells = [cell for line in fp if not line.startswith("#") for cell in line.split()]
    if len(cells) != 256:
        raise SystemExit("%s: %d opcodes" % (optable, len(cells)))
    table = [0] * 1024
    names = []

    def word(name, form, rule=0):
        if name not in names:
            names.append(name)
        return names.index(name) | NUMBER[form] << 7 | rule << 12

    for opcode, cell in enumerate(cells):
        name, form = cell.split(":")
        if name == "PEI":
            form = "di"             # written PEI (12)
        table[opcode] = word(name, *OTHER.get(form, (form, 0)))
    for n, (name, form) in enumerate(SPECIAL):
        table[0x180 + n] = word(name, form)
    if len(names) > 128 or len(FORMS) > 32:
        raise SystemExit("the table is full")
    for n, name in enumerate(names):
        special = not name.isalpha()
        base = 0x20 if special else 0x40
        table[0x100 + n] = sum((ord(c) - base) << 5 * k for k, c in enumerate(name)) | special << 15
    for n, (form, length, text) in enumerate(FORMS):
        line = 0x200 + 16 * n
        table[line] = length | (form == "r8") << 3
        # The I of IRQ and the N of NMI are in column 3, all other operands start in 4.
        text = {"irq": "I", "nmi": "N"}.get(form, " ") + text
        for column, c in enumerate(text.ljust(13), 3):
            table[line + column] = 0x80 | ord(c) - ord("a") if c.islower() else ord(c)
    return table


def main():
    optable = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "formal", "optable.txt")
    out = sys.argv[2] if len(sys.argv) > 2 else os.path.join(HERE, "..", "build", "disasm_table.hex")
    with open(out, "w") as fp:
        fp.write("".join("%04x\n" % w for w in make(optable)))


if __name__ == "__main__":
    main()
