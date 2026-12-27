#!/usr/bin/env python3
"""Load the system build and check what asm/selftest.asm prints.

  python selftest_board.py [--fs build/system.fs] [--sd] [--math 60]
  python selftest_board.py --buttons 240    (a person has to press them)

--math: seconds for the test of the math unit and the multiplier, 60 if you do not say it. The
CPU calculates the places of 64 points and a chain of 256 products, 1500 times for each set of
random numbers. The first results must be those of tb/math_model.py, and all others the same as
the first. Do this for each new placement: nextpnr does not check the time through the multiplier
blocks.

--sd also reads the first bytes of the SD card (needs a card; without one the
CPU waits for it until reset, and this is reported).
"""
import argparse
import os
import random
import re
import sys
import time

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path[:0] = [os.path.join(HERE, "tools"), os.path.join(HERE, "tb"), HERE]
import math_asm  # noqa: E402
import math_model  # noqa: E402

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


MULTIPLICATIONS = 256            # MUL_STEPS in asm/selftest.asm
ROUNDS = 1500                    # of one set of numbers: about 1.4 s
MASK = 0xffffffff


def checksum(data):
    """As the program makes it: rotate left by one bit, exclusive or with the byte."""
    total = 0
    for b in data:
        total = (total << 1 | total >> 31) & MASK ^ b
    return total


def words_of(numbers):
    return b"".join((n & MASK).to_bytes(4, "little") for n in numbers)


def wait_for(link, pattern, seconds):
    """Reads until the pattern is there. -> the match, or None"""
    end, seen = time.time() + seconds, b""
    while time.time() < end:
        seen += link.read(link.in_waiting or 1)
        found = re.search(pattern, seen, re.S)
        if found:
            return found
    return None


def math_numbers(rnd):
    """Random input: 3 angles, move, view, 64 points."""
    return [rnd.randrange(1 << 32) for _ in range(3)] + [rnd.randrange(-20000, 20000), rnd.randrange(-20000, 20000), 5 << 16] + \
        [60 << 16, 48 << 16, 32 << 16] + [rnd.randrange(-65536, 65537) for _ in range(192)]


def math_results(library, numbers):
    """-> the 194 results by the model, and what STATUS and ID must be"""
    words, numbers = math_asm.image(library), [n & MASK for n in numbers]
    unit = math_model.run(words, library.names["rot"], numbers[:3] + [0] * 29)
    registers, state, results = list(unit.registers), 0x3140 | unit.overflow << 2, []
    registers[6], registers[10], registers[14], registers[29:] = *numbers[3:6], numbers[6:9]
    for n in range(9, len(numbers), 3):
        registers[:3] = numbers[n:n + 3]
        unit = math_model.run(words, library.names["project"], registers)
        registers = list(unit.registers)
        results += registers[15:18]
        state |= unit.flag | unit.overflow << 2
    a, b = numbers[9:11]
    for _ in range(MULTIPLICATIONS):
        a = a * b + 0x9e3779b9 & MASK
        b = (a * b ^ a * b >> 32) & MASK
        byte = a * b >> 56
        a = a & ~0xff | byte
        byte ^= a * b >> 56
        b = b & ~0xff | byte
        byte ^= a * b >> 56
        a = a & ~0xff00 | byte << 8
    return results + [a * b & MASK, a * b >> 32], state


def math_test(link, seconds, check, rounds=ROUNDS, seed=65832, patience=15):
    """Sets of random numbers, for this time and at least one set."""
    rnd, library, sets, wrong, end = random.Random(seed), math_asm.load_library(), 0, [], time.time() + seconds
    library_sum = checksum(words_of(math_asm.image(library)[256:]))
    while not wrong and (not sets or time.time() < end):
        numbers = math_numbers(rnd)
        data = words_of([rounds] + numbers)
        link.write(b"\x02")
        if not wait_for(link, rb"ready\n", patience):
            wrong.append("no answer to Ctrl-B")
            break
        link.write(data)
        found = wait_for(link, rb"bytes (\w{8}) sum (\w{8})\r\n", patience)
        if not found or (int(found[1], 16), int(found[2], 16)) != (len(data), checksum(data)):
            wrong.append("the numbers did not come to the program")
            break
        link.write(b"\x01")
        found = wait_for(link, rb"math\r\n([0-9A-F\r\n]*)rounds (\w{8}) wrong (\w{8}) state (\w{8})\r\nbytes 00000400 sum (\w{8})\r\n",
                         patience)
        if not found:
            wrong.append("no results of the math test")
            break
        text = found[1].decode().replace("\r\n", "")
        got = [int(text[n:n + 8], 16) for n in range(0, len(text), 8)]
        results, state = math_results(library, numbers)
        bad = [n for n in range(194) if got[n:n + 1] != results[n:n + 1]]
        if bad:
            wrong.append("%d of 194 results, first number %d: %s, not %08X" % (
                len(bad), bad[0], "%08X" % got[bad[0]] if bad[0] < len(got) else "none", results[bad[0]]))
        for name, value, want in zip(("rounds", "wrong numbers", "ID and STATUS", "checksum of the library"),
                                     (int(found[n], 16) for n in range(2, 6)), (rounds, 0, state, library_sum)):
            if value != want:
                wrong.append("%s: %X, not %X" % (name, value, want))
        sets += 1
    count = sets * rounds
    check("math unit and multiplier: %d sets of numbers, %d rounds, %d points and %d products%s" % (
        sets, count, count * 64, count * 5 * MULTIPLICATIONS, "".join(", " + w for w in wrong)), not wrong)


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
    parser.add_argument("--math", type=float, default=60, metavar="SECONDS")
    parser.add_argument("--buttons", type=float, metavar="SECONDS")
    args = parser.parse_args()
    import serial
    import board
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
        total = checksum(data)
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

    # Every byte value comes back, except the commands Ctrl-S, Ctrl-B and Ctrl-A. The UART holds one byte, so
    # one at a time; tick lines may be mixed in.
    lost = []
    for value in [v for v in range(256) if v not in (0x13, 0x02, 0x01)]:
        link.reset_input_buffer()
        link.write(bytes([value]))
        end, seen = time.time() + 0.5, b""
        while bytes([value]) not in seen and time.time() < end:
            seen += link.read(link.in_waiting or 1)
        if bytes([value]) not in seen:
            lost.append(value)
    check("253 byte values echoed" + (", lost %s" % lost if lost else ""), not lost)

    math_test(link, args.math, check)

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
