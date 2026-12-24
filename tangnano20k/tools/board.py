#!/usr/bin/env python3
"""Load the CPU test build into the Tang Nano 20K and run programs on it.

  python board.py load build/cputest.fs
  python board.py klaus <6502_65C02_functional_tests folder>
  python board.py ram
  python board.py irq

The color LED is blue while klaus, ram or irq runs, then green after a pass and
red after a failure or an error, also when the build does not answer.

Needs pyserial. The FPGA is loaded with openFPGALoader into SRAM only, never
into flash, so a power cycle brings back what was on the board.
"""
import argparse
import collections
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import time

import serial
import serial.tools.list_ports

import klaus_images

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import build  # noqa: E402

LOADER = shutil.which("openFPGALoader") or r"C:\msys64\ucrt64\bin\openFPGALoader.exe"
CLOCK = 27e6
BLUE, GREEN, RED = (0, 0, 0x10), (0, 0x10, 0), (0x10, 0, 0)     # dim: the LED is bright


def find_port():
    ports = [p.device for p in serial.tools.list_ports.comports()
             if p.vid == 0x0403 and p.pid == 0x6010]
    if len(ports) != 1:
        sys.exit("expected one Tang Nano serial port, found %s: use --port" % ports)
    return ports[0]


def load(bitstream):
    result = subprocess.run([LOADER, "-b", "tangnano20k", "-m", bitstream],
                            capture_output=True, text=True)
    text = result.stdout + result.stderr
    if result.returncode or "CRC check : Success" not in text and "DONE" not in text.upper():
        sys.exit("load failed:\n" + text)
    print("loaded", bitstream)


def set_led(port, color):
    """Set the color LED, (red, green, blue), with the command 'L'."""
    port.write(b"L" + bytes(color))
    answer = port.read(1)
    if answer != b"K":
        raise IOError("the color LED command got no answer: %r" % answer)


def red_on_exit(port):
    """For a tool that stops with an error: make the LED red if the link still
    works. The FPGA ignores 'L' while it sends data, so first read until the link
    is quiet, at most 3 s. Never raises: the caller's error message must stay."""
    try:
        port.timeout = port.write_timeout = 0.2
        end = time.time() + 3
        while port.read(4096) and time.time() < end:
            pass
        set_led(port, RED)
    except BaseException:
        print("the color LED could not be set to red", file=sys.stderr)


class CpuTest:
    """The serial link of rtl/cputest_memory_bus.v."""

    def __init__(self, port=None):
        self.port = serial.Serial(port or find_port(), 1000000, timeout=3)
        time.sleep(0.1)
        self.port.reset_input_buffer()
        self.port.write(b"S")
        time.sleep(0.05)
        self.port.reset_input_buffer()
        self.port.write(b"?")
        answer = self.port.read(1)
        if answer != b"V":
            red_on_exit(self.port)          # the single step build takes 'L' too
            sys.exit("the CPU test build does not answer: %r" % answer)

    def _get(self, count):
        data = self.port.read(count)
        if len(data) != count:
            raise IOError("got %d of %d bytes" % (len(data), count))
        return data

    def _ok(self):
        answer = self._get(1)
        if answer != b"K":
            raise IOError("bad answer %r" % answer)

    def write(self, address, data):
        self.port.write(struct.pack("<cHH", b"W", address, len(data) & 0xffff) + data)
        self._ok()

    def read(self, address, count):
        # Small blocks: the USB bridge of the board can drop bytes when 64 KB
        # come in one stream.
        data = b""
        while len(data) < count:
            size = min(4096, count - len(data))
            self.port.write(struct.pack("<cHH", b"R", address + len(data), size))
            data += self._get(size)
        return data

    def go(self, address):
        self.port.write(struct.pack("<cH", b"G", address))
        self._ok()

    def stop(self):
        self.port.write(b"S")
        self._ok()

    def info(self):
        self.port.write(b"I")
        run, low, high, outside, clocks = struct.unpack("<BHHBI", self._get(10))
        return dict(run=run, low=low, high=high, outside=outside, clocks=clocks)

    def run(self, image, start, timeout, feedback=False):
        """Load 64 KB, check it, run until the program stops in a loop of one
        instruction (JMP * or a branch to itself) or with STP. Returns (address
        of the loop, "STP" or None at the timeout, seconds, accesses outside
        bank 0). The CPU is stopped at the end, so the RAM can be read.
        feedback: 0xBFFC drives the IRQ and NMI lines."""
        assert len(image) == 65536
        self.stop()
        self.write(0, image)
        if self.read(0, 65536) != image:
            raise IOError("the image read back is not the image written")
        self.port.write(b"P\1" if feedback else b"P\0")
        self._ok()
        self.go(start)
        begin = time.time()
        time.sleep(0.02)
        self.info()
        same, last, end = 0, None, None
        while same < 5 and time.time() - begin < timeout:
            time.sleep(0.02)
            i = self.info()
            if i["low"] > i["high"]:
                now = "STP"                 # no bus access at all
            elif i["high"] - i["low"] <= 2:
                now = i["low"]
            else:
                now = None
            same = same + 1 if now is not None and now == last else 0
            last = now
        self.stop()
        return last if same == 5 else None, time.time() - begin, i["outside"]


def assemble(text, limit=4096):
    """Assemble in a temporary folder, returns the bytes."""
    with tempfile.TemporaryDirectory() as folder:
        base = os.path.join(folder, "code")
        with open(base + ".asm", "w") as fp:
            fp.write(text)
        build.assemble(base + ".asm", base, limit)
        with open(base + ".bin", "rb") as fp:
            return fp.read()


def ramtest_image(origin, mask, seed):
    """asm/ramtest.asm for one place of the program."""
    if origin not in ramtest_image.code:
        with open(os.path.join(build.HERE, "asm", "ramtest.asm")) as fp:
            text = fp.read().replace("ORIGIN", "0x%04x" % origin)
        ramtest_image.code[origin] = assemble(text)
    code = bytearray(ramtest_image.code[origin])
    code[3:7] = struct.pack("<HH", mask, seed)
    return code


ramtest_image.code = {}


def ram(cpu, args):
    """Every address of the 64 KB: a write must change only its own byte. See
    asm/ramtest.asm."""
    cpu.port.write(b"P\0")
    cpu._ok()
    errors = collections.Counter()
    runs = total = 0
    for origin in (0x0400, 0x8400):     # the program does not test its own 1 KB
        for bit in range(14):
            code = ramtest_image(origin, 1 << bit, 0x5a if bit & 1 else 0xa5)
            cpu.stop()
            cpu.write(origin, bytes(code) + bytes(0x400 - len(code)))
            cpu.go(origin)
            end = time.time() + 20
            low = None
            while time.time() < end:
                time.sleep(0.05)
                i = cpu.info()
                if i["high"] - i["low"] == 2 and i["low"] == low:
                    break
                low = i["low"]
            else:
                print("ram        FAIL: the program did not end")
                return 1
            cpu.stop()
            back = cpu.read(origin, 0x400)
            runs += 1
            count, size = struct.unpack("<HH", back[9:13])
            total += count
            log = len(code)
            for k in range(log, log + size, 4):
                t, got = struct.unpack("<HB", back[k:k + 3])
                errors["mask %04X, addresses %04X-%04X, data bits %02X" % (
                    1 << bit, t & 0xc000, t | 0x3fff, got ^ t >> 8)] += 1
    for name in sorted(errors):
        print("    %s: %d logged" % (name, errors[name]))
    print("ram        %s: %d of %d writes also changed the byte at the old address" %
          ("FAIL" if total else "PASS", total, runs * 63 * 1024))
    return total


IRQ_MODES = ["6502", "65816", "65832 E8=1", "65832 E8=0"]
IRQ_KINDS = ["IRQ", "NMI, I = 1", "IRQ, I = 1"]


def irq(cpu, args):
    """asm/irqtest.asm: an interrupt at every clock of a program, in every mode."""
    with open(os.path.join(build.HERE, "asm", "irqtest.asm")) as fp:
        code = assemble(fp.read(), 65536)

    def one(mode, kind, feedback=True):
        image = bytearray(0x400) + bytearray(code)
        image[0x403], image[0x404] = mode, kind
        end, seconds, outside = cpu.run(bytes(image), 0x400, 60, feedback)
        last, errors, first, code_, inside, wai = struct.unpack("<HHHBHB", cpu.read(0x405, 10))
        return end not in (None, "STP"), last, errors, first, code_, inside, wai, outside

    failed = 0
    for mode, mode_name in enumerate(IRQ_MODES):
        for kind, kind_name in enumerate(IRQ_KINDS):
            ended, last, errors, first, code_, inside, wai, outside = one(mode, kind)
            # An IRQ with I = 1 must not come inside the program. The others must,
            # and the last ones after it: then every clock of it had its turn.
            ok = ended and not errors and not wai and (
                inside == 0 if kind == 2 else 1000 < inside < last + 1)
            # The program reads K1,Y with Y = 0x20000 (0 with 16 bit registers):
            # only the 32 bit index leaves bank 0 (the count stops at 255).
            ok = ok and outside == (255 if mode >= 2 else 0)
            failed += not ok
            print("irq        %s: %-10s %-10s at %d clocks, %d inside the program, %d errors%s" %
                  ("PASS" if ok else "FAIL", mode_name, kind_name, last + 1, inside, errors,
                   "" if ok else ", first at %d code %d, WAI %d, ended %s" % (first, code_, wai, ended)))
    ended, last, errors, first, code_, inside, wai, outside = one(1, 0, False)
    ok = errors == last + 1 & 0xffff and inside == 0
    failed += not ok
    print("negative   %s: without interrupt lines %d of %d runs are errors" %
          ("PASS" if ok else "FAIL", errors, last + 1))
    return failed


def show(end):
    return {None: "no end", "STP": "STP"}.get(end) or "%04X" % end


def klaus(cpu, args):
    failed = 0
    with tempfile.TemporaryDirectory() as folder:
        suites = klaus_images.build(args.dir, folder)
    # The checker must be able to fail: one wrong expected value.
    image, start, success, info, value = suites["extended"]
    at = image.index(bytes([0xc0, 0xaa, 0xd0, 0xfe]))   # cpy #$aa / bne *
    bad = image[:at + 1] + b"\xab" + image[at + 2:]
    end, seconds, outside = cpu.run(bad, start, args.timeout)
    ok = end == at + 2
    failed += not ok
    print("%-10s %s: damaged image stopped at %s (its trap is %04X)" %
          ("negative", "PASS" if ok else "FAIL", show(end), at + 2))
    # Without the interrupt lines the interrupt test must fail.
    image, start, success, info, value = suites["interrupt"]
    end, seconds, outside = cpu.run(image, start, args.timeout)
    ok = end not in (success, None)
    failed += not ok
    print("%-10s %s: interrupt test without interrupt lines stopped at %s" %
          ("negative", "PASS" if ok else "FAIL", show(end)))
    for name, (image, start, success, info, value) in suites.items():
        end, seconds, outside = cpu.run(image, start, args.timeout, name == "interrupt")
        got = cpu.read(info, 1)[0]
        ok = end == success and outside == 0 and value in (None, got)
        failed += not ok
        print("%-10s %s: stopped at %s (success is %s), byte %04X = %02X, %.1f s, "
              "%d accesses outside bank 0" % (name, "PASS" if ok else "FAIL", show(end),
                                              show(success), info, got, seconds, outside))
    return failed


def with_led(port, test):
    """Runs test(), which returns the number of failures, with the color LED as
    the header says."""
    try:
        set_led(port, BLUE)
        failed = test()
        set_led(port, RED if failed else GREEN)
    except BaseException:
        red_on_exit(port)
        raise
    return failed


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--port")
    parser.add_argument("--timeout", type=float, default=120)
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("load")
    p.add_argument("bitstream")
    p = sub.add_parser("klaus")
    p.add_argument("dir")
    sub.add_parser("ram")
    sub.add_parser("irq")
    args = parser.parse_args()
    if args.command == "load":
        load(args.bitstream)
        return 0
    cpu = CpuTest(args.port)
    test = {"klaus": klaus, "ram": ram, "irq": irq}[args.command]
    return with_led(cpu.port, lambda: test(cpu, args))


if __name__ == "__main__":
    sys.exit(1 if main() else 0)
