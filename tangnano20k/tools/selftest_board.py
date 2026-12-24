#!/usr/bin/env python3
"""Load the system build and check what asm/selftest.asm prints.

  python selftest_board.py [--fs build/system.fs] [--sd]
  python selftest_board.py --buttons 240    (a person has to press them)

--sd also reads the first bytes of the SD card (needs a card; without one the
CPU waits for it until reset, and this is reported).
"""
import argparse
import random
import re
import sys
import time

import serial

import board

LINES = [
    "W65C832 (Mike Kohn core) on Tang Nano 20K",
    "65C832 native mode, A/X/Y = 32 bit",
    "fib(47)     = B11924E1 exp B11924E1 PASS",
    "crc32(1-9)  = CBF43926 exp CBF43926 PASS",
    "123456*7890 = 3A0F1880 exp 3A0F1880 PASS",
    "ram stop    = 00001000 exp 00001000 PASS",
    "ram blocks  = 00000000 exp 00000000 PASS",
    "RESULT: ALL 5 TESTS PASSED",
]
TICK = r"tick ([0-9A-F]{8}) S2=([01])"


def buttons(link, seconds):
    """The self test runs. S2 shows as S2=1 in the tick lines, S1 restarts the
    program: the first line comes again and the count starts at 1."""
    end = time.time() + seconds
    text, pressed, released, restarted = "", False, False, False
    while time.time() < end and not (pressed and released and restarted):
        text = (text + link.read(4096).decode("latin-1"))[-4000:]
        values = [m.group(2) for m in re.finditer(TICK + "\r\n", text)]
        if not pressed and "1" in values:
            pressed = True
            print("S2 pressed", flush=True)
        if pressed and not released and values[-1:] == ["0"]:
            released = True
            print("S2 released", flush=True)
        if not restarted and LINES[0] in text and "tick 00000001 " in text[text.find(LINES[0]):]:
            restarted = True
            print("S1 pressed: the program started again", flush=True)
    print("%s: button S1" % ("PASS" if restarted else "FAIL"))
    print("%s: button S2" % ("PASS" if pressed and released else "FAIL"))
    return not (pressed and released and restarted)


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--port")
    parser.add_argument("--fs", default="build/system.fs")
    parser.add_argument("--seconds", type=float, default=6)
    parser.add_argument("--sd", action="store_true")
    parser.add_argument("--buttons", type=float, metavar="SECONDS")
    args = parser.parse_args()
    link = serial.Serial(args.port or board.find_port(), 115200, timeout=0.1)
    link.reset_input_buffer()
    if args.buttons:
        return buttons(link, args.buttons)
    board.load(args.fs)

    def read(seconds):
        end, data = time.time() + seconds, b""
        while time.time() < end:
            data += link.read(4096)
        return data.decode("latin-1")

    text = read(args.seconds)
    print(text)
    failed = 0

    def check(name, ok):
        nonlocal failed
        failed += not ok
        print("%s: %s" % ("PASS" if ok else "FAIL", name))

    start = text.find(LINES[0])         # bytes before it are from the load
    lines = text[max(start, 0):].split("\r\n")
    check("the self test lines", lines[:len(LINES)] == LINES)
    ticks = [re.fullmatch(TICK, x) for x in lines[len(LINES):-1]]
    numbers = [int(m.group(1), 16) for m in ticks if m]
    check("the tick lines count by 4 (%d lines)" % len(numbers),
          len(numbers) >= 3 and all(ticks) and
          all(b - a == 4 for a, b in zip(numbers, numbers[1:])))

    # 3072 bytes without a gap, three times.
    for n in range(3):
        data = random.Random(n).randbytes(3072)
        total = 0
        for b in data:
            total = (total << 1 | total >> 31) & 0xffffffff ^ b
        link.reset_input_buffer()
        link.write(b"\x02")
        end, seen = time.time() + 2, b""
        while b"ready\n" not in seen and time.time() < end:
            seen += link.read(link.in_waiting or 1)
        link.write(data)
        text = read(1.2)
        m = re.search(r"bytes ([0-9A-F]{8}) sum ([0-9A-F]{8})\r\n", text)
        got = m.groups() if m else ("none", "none")
        check("%d bytes received without a gap (%s, sum %s)" % ((len(data),) + got),
              got == ("%08X" % len(data), "%08X" % total) and total != 0)

    # Every byte value comes back, except the commands Ctrl-S and Ctrl-B. The UART holds one byte, so
    # one at a time; tick lines may be mixed in.
    lost = []
    for value in [v for v in range(256) if v not in (0x13, 0x02)]:
        link.reset_input_buffer()
        link.write(bytes([value]))
        end, seen = time.time() + 0.5, b""
        while bytes([value]) not in seen and time.time() < end:
            seen += link.read(link.in_waiting or 1)
        if bytes([value]) not in seen:
            lost.append(value)
    check("254 byte values echoed" + (", lost %s" % lost if lost else ""), not lost)

    if args.sd:
        link.reset_input_buffer()
        link.write(b"\x13")
        text = read(4)
        m = re.search(r"sd ([0-9A-F]{32}) loads ([0-9A-F]{8})", text)
        print("SD card:", m.group(0) if m else "no answer: no card, or a card "
              "that this SD module does not support (%r)" % text[-60:])
    return failed


if __name__ == "__main__":
    sys.exit(1 if main() else 0)
