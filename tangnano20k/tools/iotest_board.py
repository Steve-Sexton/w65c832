#!/usr/bin/env python3
"""Run the iotest build on the board and check it.

  python iotest_board.py [--fs build/iotest.fs] [--port COM9]

The SD card, the SPI loops and the speaker counter are inside the FPGA
(rtl/iotest_top.v), so nothing has to be connected. The signals go through the pins:
take the SD card out, and connect nothing to the pins of tang20k.cst.
"""
import argparse
import os
import re
import sys
import time

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path[:0] = [HERE, os.path.join(HERE, "tools"), os.path.join(HERE, "tb")]
import build  # noqa: E402
import math_asm  # noqa: E402
import math_model  # noqa: E402

CLOCK = build.CPU_CLOCK      # the test device counts the period of a note in these clocks
VECTORS = (                 # bytes in A and X, then BRK COP IRQ NMI: slot = (address - 0xffd0) / 2
    "44 03 02 07 05 "       # 65832, E8 = 1    0xffd6 d4 de da
    "24 03 02 07 05 "       # 65832, E8 = 0
    "22 0B 0A 0F 0D "       # 65816            0xffe6 e4 ee ea
    "11 17 12 17 15 ")      # 6502             0xfffe f4 fe fa


def sd_byte(a):
    if 0x00ffd0 <= a <= 0x00ffff:
        return 0x4e if a & 1 else (a - 0xffd0 >> 1) * 4
    if 0x00c000 <= a <= 0x00c002:
        return (0x4c, 0x80, 0x4e)[a & 3]
    low, middle, high = a & 0xff, a >> 8 & 0xff, a >> 16
    return (low * 29 + middle * 7 + 0x35 ^ (high * (low * 2 + 1) >> 4) + (low & middle)) & 0xff


def checksum(first, count):
    s = 0
    for a in range(first, first + count):
        s = ((s << 1 | s >> 31) & 0xffffffff) + sd_byte(a) & 0xffffffff
    return s


def sector(n):
    return 0xc000 if n == 0 else 0xfe00 if n == 1 else 0x800000 >> n - 2 ^ 0x01c000


def multiplier_result(rounds):
    """The product after the rounds of asm/iotest.asm."""
    mask, a, b = 0xffffffff, 0x12345678, 0x9abcdef1
    for _ in range(rounds):
        p = a * b
        a = p + 0x9e3779b9 & mask
        p = a * b
        b = (p ^ p >> 32) & mask
        a = (a * b >> 16 & mask) + 1 & mask
        p = a * b
        b = b << 1 & mask
        b = (p ^ a * b >> 32) & mask
        byte = a * b >> 56
        b = b & 0xffff00ff | byte << 8
        a = a & 0xffffff | ((byte ^ a * b >> 24) & 0xff) << 24
        b = b & 0xffffff00 | a * b & 0xff
    return a * b


def math_result(jobs):
    """The three numbers after the jobs of asm/iotest.asm, by the model of the math unit."""
    library, mask = math_asm.load_library(), 0xffffffff
    words, rot, project = math_asm.image(library), library.names["rot"], library.names["project"]
    registers, a, b, c = [0] * 32, 0x12345678, 0x9abcdef1, 0x2468ace3
    for _ in range(jobs):
        registers[:3] = a, b, c
        registers = list(math_model.run(words, rot, registers).registers)
        registers[6], registers[10], registers[14] = 0x3000, 0xffffe000, 0x50000
        registers[29:] = 0x3c0000, 0x300000, 0x200000
        registers[:3] = a & 0xffff, b & 0xffff, c & 0xffff
        registers = list(math_model.run(words, project, registers).registers)
        a, b, c = registers[15] ^ b, registers[16] + c & mask, registers[17] ^ a * b >> 16 & mask
    return a, b, c


def judge(text, first_note=60, sectors=17, fill=2300, rounds=20000, jobs=20000, show=print):
    """Shows a line for each group, returns the numbers of the failed groups."""
    lines = text.split("\r\n")
    failed, groups = [], []

    def check(name, ok, note=""):
        groups.append(name)
        if not ok:
            failed.append(len(groups))
        show("%s: %s%s" % ("PASS" if ok else "FAIL", name, note))

    def values(word):
        return [x.split()[1:] for x in lines if x.startswith(word + " ")]

    check("SPI 0 and SPI 1: 256 byte values with 8 clock settings each, data loop",
          values("spi") == [["00000000"]], "" if values("spi") == [["00000000"]] else " %s" % values("spi"))
    notes = values("note")
    worst, right = 0.0, len(notes) == 97 - first_note
    for i, (number, period) in enumerate(notes):
        n, p = int(number, 16), int(period, 16)
        error = abs(CLOCK / max(p, 1) / (440 * 2 ** ((n - 69) / 12)) - 1)
        worst = max(worst, error)
        right = right and n == first_note + i and error < 0.001     # a flag in bit 23 is an error too
    check("speaker: %d notes, both pins" % len(notes), right, ", worst pitch error %.3f %%" % (worst * 100))
    want = [["%08X" % sector(n), "%08X" % checksum(sector(n), 512)] for n in range(sectors)]
    got = values("sector")
    check("SD card: %d sectors of 512 bytes, every address bit" % len(got), got == want,
          "" if got == want else " first wrong: %s" % [x for x in zip(got, want) if x[0] != x[1]][:1])
    check("SD card: 20 loads for 5 sectors in turn, none for the last 4 or for a write", values("loads") == [["14"]],
          "" if values("loads") == [["14"]] else " %s" % values("loads"))
    want = [["%08X" % checksum(0x1235c1, 600)]]
    check("block move of 600 bytes from the SD card to RAM", values("move") == want)
    got = " ".join(sum(values("vectors"), []))
    check("BRK, COP, IRQ and NMI vectors from the SD card, 4 CPU modes", got == VECTORS.strip(),
          "" if got == VECTORS.strip() else " got %s" % got)
    check("start from the SD card", values("boot") == [["SD"]])
    # 8 pulses for each of 256 bytes (12 bit counter), and clocks between two pulses
    clocks = ["%08X" % ((2048 * (d + 1) & 0xfff) << 12 | (4 << d if d else 2)) for d in range(8)]
    want = [["%02X" % d, c, c] for d, c in enumerate(clocks)]
    check("SPI 0 and SPI 1 clocks: 2048 pulses and the right period with 8 settings",
          values("sclk") == want, "" if values("sclk") == want else " %s" % values("sclk"))
    check("LED pins: on and off seen on all 6, and as the README says", values("leds") == [["00FFF000"]],
          "" if values("leds") == [["00FFF000"]] else " %s" % values("leds"))
    check("the program started once", text.count("iotest") == 1)
    # Registers read back and the color on the pin. Different bytes and bits show
    # swapped colors and a wrong bit order. At the end: green, the program passed.
    want = [[c, "00" + c] for c in ("123456", "8001A5", "FFFE7F", "000000")]
    got = [values("rgb"), values("rgbbad"), values("lit")]
    ok = got == [want, [["00"]], [["00001000"]]]
    check("color LED: 4 colors, registers and pin, timing, green at the end", ok,
          "" if ok else " %s" % got)
    # Bytes that are written with no wait must all come, and bit 2 of 0x800D must be 1 as long as
    # they need. The clocks for a pass and for a bit are not known here, so compare 8 bytes with 1.
    dots, sent, waits = lines.count("." * 9), sum(values("sent"), []), sum(values("waits"), [])
    pattern = "".join(chr(48 + n % 75) for n in range(fill))
    one, eight, state = [int(x, 16) for x in sent] if len(sent) == 3 else (0, 0, 0)
    filled = values("fill") == [[pattern]]
    check("send buffer: %d bytes with no wait and %d with the wait for room, all sent" % (9, fill),
          dots == 1 and 0 < one * 6 < eight < one * 10 and state == 4 and filled and len(waits) == 1 and int(waits[0], 16) > 0,
          ", 8 bytes take %.2f times as long as 1, %s bytes had to wait" % (
              eight / max(one, 1), int(waits[0], 16) if waits else "?") + ("" if filled else ", bytes are wrong or missing"))
    want = [["%016X" % multiplier_result(rounds)]]
    check("multiplier: %d rounds with 32 bit, 8 bit and read-modify-write accesses" % rounds, values("mul") == want,
          "" if values("mul") == want else " %s, not %s" % (values("mul"), want))
    want = [["%08X%08X%08X" % math_result(jobs)]]
    check("math unit: %d jobs with rot and project, wait, WAI, and the multiplier at the same time" % jobs, values("math") == want,
          "" if values("math") == want else " %s, not %s" % (values("math"), want))
    # Entries of the handler, and how often it saw the pin and the unit.
    want = [["010001", "010101", "020101"]], [["0000"]]
    got = values("irqs"), values("after")
    check("math unit: its interrupt alone, together with the IRQ pin, and in a wait. A reset stops it", got == want,
          "" if got == want else " %s" % (got,))
    return failed


def main():
    import serial
    import board
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--port")
    parser.add_argument("--fs", default="build/iotest.fs")
    args = parser.parse_args()
    link = serial.Serial(args.port or board.find_port(), 115200, timeout=0.1)
    link.reset_input_buffer()
    board.load(args.fs)
    text, end = b"", time.time() + 30
    while time.time() < end and not re.search(rb"leds \w+\r\n", text):
        text += link.read(4096)
    return judge(text.decode("latin-1"))


if __name__ == "__main__":
    sys.exit(1 if main() else 0)
