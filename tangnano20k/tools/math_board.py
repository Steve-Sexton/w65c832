#!/usr/bin/env python3
"""Test the math unit of the monitor design on the Tang Nano 20K. No person is needed.

  python tools/math_board.py --port COM9               all tests, about 1 minute
  python tools/math_board.py --port COM9 --minutes 10  numbers for this time
  python tools/math_board.py --sim FOLDER              the same in a simulation (tb/run_math_board_tb.py)

  memory    1 KB of random bytes goes into the user page of the program memory, and both pages come back
  numbers   random angles and points: the programs rot and project against tb/math_model.py
  stops     stops, steps and resets while the unit works. Then the numbers must be right
  irq       the interrupt of the unit, WAI, and the IRQ of the PC (as S1) at the same time
  memory    again: did the RAM keep its data?

The FPGA needs the design monitor. At least 0.2 s are between two requests: the USB chip needs that.
"""
import argparse
import os
import random
import sys
import time

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path[:0] = [HERE, os.path.join(HERE, "tools"), os.path.join(HERE, "tb")]
import math_asm  # noqa: E402
import math_model  # noqa: E402
import monitor  # noqa: E402

LIBRARY = math_asm.load_library()
WORDS = math_asm.image(LIBRARY)
ROT, PROJECT = (LIBRARY.names[name] for name in ("rot", "project"))
MASK = 0xFFFFFFFF


def pack(values):
    return b"".join((v & MASK).to_bytes(4, "little") for v in values)


def unpack(data):
    return [int.from_bytes(data[n:n + 4], "little") for n in range(0, len(data), 4)]


class Bench:
    def __init__(self, port, sleep, pause):
        self.link, self.sleep, self.pause = monitor.Link(port, sleep=sleep), sleep, pause
        self.random = random.Random(65832)

    def rest(self):
        self.sleep(self.pause)

    def start(self, name):
        self.link.stop()
        self.rest()
        monitor.load(self.link, monitor.assemble(os.path.join(HERE, "asm", name)))
        self.rest()
        self.link.speed(5)
        self.rest()

    def write(self, address, data):
        self.link.write(address, data)
        self.rest()

    def read(self, address, count):
        data = self.link.read(address, count)
        self.rest()
        return data

    def run(self, seconds):
        """From the reset for this time, then stop."""
        self.link.reset(0x4000)
        self.rest()
        self.link.run()
        self.sleep(max(seconds, self.pause))
        self.link.stop()
        self.rest()


def memory(bench, seconds):
    data = bench.random.randbytes(1024)
    bench.start("mathmem.asm")
    bench.write(0x0400, data)
    bench.write(0x0020, bytes(4))
    bench.run(0.2)
    assert unpack(bench.read(0x0020, 4)) == [1], "the program does not end"
    user, library = bench.read(0x0800, 1024), bench.read(0x0C00, 1024)
    assert user == data, "%d bytes of the user page are wrong" % sum(a != b for a, b in zip(user, data))
    want = pack(WORDS[256:])
    assert library == want, "%d bytes of the library are wrong" % sum(a != b for a, b in zip(library, want))
    return "1024 bytes of the user page and 1024 bytes of the library"


def stops(bench, seconds):
    return numbers(bench, 0, True)


def numbers(bench, seconds, stops=False):
    rnd, cases, rounds, end = bench.random, 0, 0, time.time() + seconds
    bench.start("mathtest.asm")
    while not cases or time.time() < end:
        angles = [rnd.randrange(1 << 32) for _ in range(3)]
        move = [rnd.randrange(-20000, 20000), rnd.randrange(-20000, 20000), 5 << 16]
        view = [60 << 16, 48 << 16, 32 << 16]
        points = [rnd.randrange(-65536, 65537) for _ in range(192)]
        registers = list(math_model.run(WORDS, ROT, angles + [0] * 29).registers)
        registers[6], registers[10], registers[14] = (m & MASK for m in move)
        registers[29:32] = view
        want = []
        for n in range(0, 192, 3):
            registers[:3] = [p & MASK for p in points[n:n + 3]]
            registers = list(math_model.run(WORDS, PROJECT, registers).registers)
            want += registers[15:18]
        bench.write(0x0100, pack(angles + move + view))
        bench.write(0x0200, pack(points))
        bench.write(0x0600, bytes(768))
        bench.write(0x0020, bytes(8))
        if stops:                       # stop, some steps and resets at any time, also while the CPU waits for the unit
            bench.link.run()
            for n in range(24):
                bench.sleep(bench.pause + rnd.random() * 0.001)
                if n % 4 == 3:
                    bench.link.reset(0x4000)
                    bench.rest()
                else:
                    bench.link.stop()
                    bench.rest()
                    bench.link.step(rnd.randrange(1, 40))
                    bench.rest()
                bench.link.run()
            bench.link.stop()
            bench.rest()
            bench.write(0x0600, bytes(768))
        bench.run(0.2)
        count, unit = unpack(bench.read(0x0020, 8))
        assert unit & 255 == 0x31, "the ID is %02X, not 31" % (unit & 255)
        assert count, "the program does not run"
        got = unpack(bench.read(0x0600, 768))
        wrong = [n for n in range(192) if got[n] != want[n] & MASK]
        assert not wrong, "case %d: %d of 192 numbers wrong, number %d is %08x, not %08x" % (
            cases, len(wrong), wrong[0], got[wrong[0]], want[wrong[0]])
        cases, rounds = cases + 1, rounds + count
    return "%d cases with 192 numbers, all right. The unit made %d points" % (cases, rounds * 64)


def irq(bench, seconds):
    presses = 40
    bench.start("mathirq.asm")
    bench.link.run()
    bench.rest()
    for _ in range(presses):
        bench.link.irq()
        bench.sleep(bench.pause + bench.random.random() * 0.003)
    bench.link.stop()
    bench.rest()
    jobs, unit, seen, empty, wrong, waits = unpack(bench.read(0x0020, 24))
    text = "%d jobs, %d interrupts of the unit, %d of %d presses, %d without a cause, %d wrong results" % (
        jobs, unit, seen, presses, empty, wrong)
    # Without the interrupt of the unit, a job goes on only at a press.
    assert jobs > 3 * presses and unit - jobs in (0, 1) and waits - jobs in (0, 1) and (seen, empty, wrong) == (presses, 0, 0), text
    return text


def test(bench, seconds):
    failed = 0
    for name, function in (("memory", memory), ("numbers", numbers), ("stops", stops), ("irq", irq), ("memory", memory)):
        try:
            print("%-8s PASS: %s" % (name, function(bench, seconds)), flush=True)
        except AssertionError as error:
            failed += 1
            print("%-8s FAIL: %s" % (name, error), flush=True)
    print("%d of 5 tests passed" % (5 - failed))
    return 1 if failed else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--port", default="COM9")
    parser.add_argument("--minutes", type=float, default=0.3)
    parser.add_argument("--sim", metavar="FOLDER", help=argparse.SUPPRESS)
    options = parser.parse_args()
    if options.sim:
        from sim_link import FastLink
        port = FastLink(os.path.join(options.sim, "fast.exe"))
        try:
            return test(Bench(port, port.sleep, 0.005), 0)
        finally:
            port.end()
    bench = Bench(monitor.open_port(options.port), time.sleep, 0.22)
    bench.link.connect()
    try:
        return test(bench, options.minutes * 60)
    finally:
        bench.link.close()


if __name__ == "__main__":
    sys.exit(main())
