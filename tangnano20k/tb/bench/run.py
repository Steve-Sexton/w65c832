#!/usr/bin/env python3
"""Benchmark: how many clocks fixed programs need on the real CPU core and memory bus.

  python run.py                     all programs, a table
  python run.py --only card         programs with this text in the name
  python run.py --profile           also where the clocks go: instruction addresses, targets,
                                    and the sector loads that other SD card buffers would need
  python run.py --json new.json     write the numbers to a file
  python run.py --compare old.json  print the numbers next to those of an earlier run. If that run had
                                    another RAW_CLK_HZ, it compares times and not clocks
  python run.py --repo <folder>     the sources (src) of another checkout of this repo
  python run.py --define SD_SECTORS=8   another setting of the sources (more than once is possible)
  python run.py --define SD_SECTORS=-   without this setting: the card reader with one sector
  python run.py --wait 400          a card that needs 400 bytes more for each sector

The design is the one of build.py system: same defines, clock and baud rate. All numbers are
counts of simulated clocks: they are the same on each PC and in each run.

  clocks        from the start mark to the end mark of the program
  instructions  that began in this time
  accesses      bytes that the CPU read or wrote on the bus
  bus           clocks with a bus access
  halt          clocks in which the bus stopped the CPU (SD card)
  loads         sectors read from the card

Each program must give the right result, or the benchmark fails. The result comes from a model
in Python, not from the CPU. The Klaus programs check themselves: they stop at the first error.
The number of instructions must also be right. serial and the Mandelbrot programs wait for a part in
a loop of 3 instructions. How often it runs depends on the speed, so the check leaves it out.

With SD_SECTORS the card model is strict: each command must end as the SD specification wants, or
the card does not answer any more. The reader with one sector does not do that, so it gets a card
that forgives it.

Needs Verilator (OSS CAD Suite), g++ (or SST_GXX), naken_asm (or NAKEN_ASM) and the Klaus
sources (or KLAUS_SRC). Works in tb/build/bench and deletes it after a pass.
"""
import argparse
import binascii
import glob
import json
import os
import random
import re
import shutil
import subprocess
import sys
import time
import zipfile
from concurrent.futures import ThreadPoolExecutor

sys.dont_write_bytecode = True
BENCH = os.path.dirname(os.path.abspath(__file__))
TB = os.path.dirname(BENCH)
HERE = os.path.dirname(TB)
REPO = os.path.dirname(HERE)
WORK = os.path.join(TB, "build", "bench")
sys.path[:0] = [HERE, TB, os.path.join(REPO, "tools"), os.path.join(HERE, "tools")]
import build  # noqa: E402  (puts the OSS CAD Suite on the PATH)
import divide_constant  # noqa: E402
import lcd_models  # noqa: E402
import math_asm  # noqa: E402
import run_cpu_tests  # noqa: E402

GXX = os.environ.get("SST_GXX", r"C:\altera_lite\25.1std\questa_fse\gcc-7.4.0-mingw64vc16\bin\g++.exe")
NUMBERS = ["clocks", "instructions", "accesses", "bus", "halt", "loads"]


# ---------------------------------------------------------------- the programs

def card(address, count):
    """Bytes of the card where no program is."""
    rnd = random.Random(1)
    data = [rnd.randrange(256) for _ in range(0x8000)]
    return bytes(data[(address - 0x10000 + n) % 0x8000] for n in range(count))


def words(data):
    return [data[n] | data[n + 1] << 8 for n in range(0, len(data), 2)]


def low_high(*values):
    return b"".join(v.to_bytes(2, "little") for v in values)


def add(value, data):
    """lda, clc, adc of 16 bits for each word."""
    return (value + sum(words(data))) & 0xFFFF


class Program:
    """rom, sd: memory images. more: arguments of bench_main.cpp. Expected: out, uart and spi are the
    bytes at 0x803e, on the serial port and on SPI 0. count: instructions, without
    those of a wait loop (see wait_loop). A CPU that is right needs the same number."""

    def __init__(self, rom, sd=b"", exe="system", out=b"", uart=b"", spi=b"", count=None, limit=200, **more):
        self.rom, self.sd, self.exe, self.count = rom, sd, exe, count
        self.want = {"out": out, "uart": uart, "spi": spi}
        self.more = {"mark": 1, "end": "0x803f,2", "max": limit * 1000000, **more}
        self.names = {}

    def wait_loop(self, label):
        """The 3 instructions (7 bytes) at this label wait for a part."""
        start = next(address for address, name in self.names.items() if name == label)
        self.more["skip"] = "%d,%d" % (start, start + 7)


def assembled(source, name, change=()):
    """-> ROM and card images of an .asm file, and its labels."""
    text = run_cpu_tests.read(source)
    for old, new in change:
        assert text.count(old) == 1, "text found %d times: %s" % (text.count(old), old)
        text = text.replace(old, new)
    base = os.path.join(WORK, name)
    run_cpu_tests.write(base + ".asm", text)
    shutil.copy(os.path.join(BENCH, "bench.inc"), WORK)
    result = subprocess.run([run_cpu_tests.NAKEN, "-l", "-type", "bin", "-I", REPO, "-o", name + ".bin", name + ".asm"],
                            cwd=WORK, capture_output=True, text=True)
    if result.returncode or "rror" in result.stdout:
        raise RuntimeError(name + ": " + result.stdout[-1500:] + result.stderr)
    with open(base + ".bin", "rb") as fp:
        data = fp.read()
    start = int(re.search(r"\.org (0x\w+)", text)[1], 0)
    memory = bytes(start) + data
    labels, label = {}, None
    for line in run_cpu_tests.read(base + ".lst").splitlines():
        found = re.match(r"(\w+):", line)
        if found and not line.startswith("0x"):
            label = found[1]
        found = re.match(r"0x([0-9a-f]+):", line)
        if found and label:
            labels[int(found[1], 16)] = label
            label = None
    return memory[0x4000:0x5000], bytes(0xC000) + memory[0xC000:] if len(memory) > 0xC000 else b"", labels


def simple(name, file=None, change=(), sd=lambda rom, sd: sd, out=lambda rom, sd: b"", **more):
    rom, image, labels = assembled(os.path.join(BENCH, (file or name) + ".asm"), name, change)
    image = sd(rom, image)
    program = Program(rom, image, out=out(rom, image), **more)
    program.names = labels
    return program


def move(rom, sd):
    memory = bytearray(0x1000)
    for _ in range(8):
        memory[0x400:0x800] = (rom + bytes(0x1000))[:0x400]
        memory[0x800:0xC00] = memory[0x400:0x800]
        memory[0x900:0xD00] = memory[0x800:0xC00]
    return low_high(add(0, memory[0x900:0xD00]))


def table(address):
    def result(rom, sd):
        value = 0
        for _ in range(16):
            value = add(value, sd[address:address + 16])
        return low_high(value)
    return result


def with_data(rom, sd):
    """The image, with data where it has no code."""
    return (sd + bytes(0x10000))[:0x10000] + card(0x10000, 0x8000)


def with_table(rom, sd):
    return sd[:0xC100].ljust(0xC100, b"\0") + card(0x10000, 0x200)


def calls(rom, sd):
    a = 1
    for x in range(100, 0, -1):
        a = (a << 1) ^ (0x11021 if a & 0x8000 else 0)
        a = (a + x + 1) & 0xFFFF
    return low_high(a)


def straight():
    """8 KB of code on the card that runs straight through, then RTL. A has 16 bits."""
    rnd, code, a, count = random.Random(2), bytearray(), 0, 0
    while len(code) < 0x2000 - 8:
        value = rnd.randrange(65536)
        kind = rnd.randrange(4)
        if kind == 0:
            code += b"\x18\x69" + low_high(value)           # clc, adc #
            a = (a + value) & 0xFFFF
            count += 2
        elif kind == 1:
            code += b"\x49" + low_high(value)               # eor #
            a ^= value
            count += 1
        elif kind == 2:
            code += b"\x85\x10\x0a\x45\x10"                 # sta 0x10, asl, eor 0x10
            a = (a << 1 & 0xFFFF) ^ a
            count += 3
        else:
            code += b"\x1a\xeb"                             # inc, xba
            a = (a + 1) & 0xFFFF
            a = a >> 8 | (a & 255) << 8
            count += 2
    code += b"\x6b"
    text = ".65832\n.include \"bench.inc\"\n.org 0x4000\n  begin\n  rep #0x30\n  lda.w #0\n  jsl 0x010000\n  result\n  finish\n"
    source = os.path.join(WORK, "card_code_source.asm")
    run_cpu_tests.write(source, text)
    rom, _, labels = assembled(source, "card_code")
    program = Program(rom, bytes(0x10000) + bytes(code), out=low_high(a), count=count + 12)
    program.names = labels
    return program


def lines_of_serial(rom, sd):
    crc, text, rom = 0, b"", rom + bytes(20)
    for _ in range(12):
        a = 0xFFFF
        for x in range(16):
            a ^= crc ^ (rom[x] | rom[x + 1] << 8)
            for _ in range(16):
                a = (a << 1) ^ (0x11021 if a & 0x8000 else 0)
        crc = a
        text += b"crc of 16 bytes = %04X\r\n" % crc
    return crc, text


def serial():
    program = simple("serial", drain=400, count=17777)
    program.wait_loop("wait")
    crc, text = lines_of_serial(program.rom, b"")
    program.want.update(out=low_high(crc), uart=text)
    return program


def dc32(values):
    return "".join("  .dc32 0x%08x\n" % v for v in values)


def numbers_for(divisors, count):
    """Numbers to divide: the ends, about the powers of 2, about multiples of each divisor, and random ones."""
    rnd, top = random.Random(4), 2**32 - 1
    found = [0, 1, 9, 10, 11, top]
    found += [2**k + n for k in range(1, 32) for n in (-1, 0, 1)]
    for d in divisors:
        for multiple in (d, rnd.randrange(1, top // d + 1) * d, top // d * d):
            found += [multiple - 1, multiple, multiple + 1]
    found = list(dict.fromkeys(n for n in found if 0 <= n <= top))
    return found + [rnd.randrange(2**32) >> rnd.choice((0, 0, 8, 16, 24)) for _ in range(count)]


def divide(name, divisors, how, count, instructions):
    """tb/bench/divide.asm. how: mul (test/divide.inc), soft (shift and subtract) or none (no division,
    OUT gets the number two times)."""
    numbers = numbers_for(divisors, count)
    code = ""
    for d in divisors:
        if how == "mul":
            code += ("  lda NUMBER\n  %s\n  sta QUOTIENT\n  jsr out\n  lda QUOTIENT\n  remainder(NUMBER, 0x%x)\n"
                     "  jsr out\n" % (divide_constant.macro(d), d))
        elif how == "soft":
            code += ("  lda.l #0x%x\n  sta DIVISOR\n  lda NUMBER\n  jsr divide_soft\n  sta TEMP\n  lda QUOTIENT\n"
                     "  jsr out\n  lda TEMP\n  jsr out\n" % d)
        else:
            code += "  lda NUMBER\n  jsr out\n  lda NUMBER\n  jsr out\n"
    results = [(n, n) if how == "none" else divmod(n, d) for n in numbers for d in divisors]
    out = b"".join(v.to_bytes(4, "little") for pair in results for v in pair)
    return simple(name, "divide", [(";NUMBERS\n", dc32(numbers)), (";DIVISIONS\n", code)], out=lambda rom, sd: out,
                  count=instructions)


# Divisors with constants of 32 and of 33 bits (7, 19, 641 ...), powers of 2 and large ones.
DIVISORS = [2, 3, 7, 10, 19, 641, 1000, 0x10000, 1000000007, 0x7FFFFFFF, 0x80000000, 0x80000001, 0xFFFFFFFF]


def print_decimal(name, soft, instructions):
    """test/print_decimal.asm with more numbers. soft: the shift and subtract routine of divide.asm in
    place of the multiplier."""
    numbers = numbers_for([10], 0)[:6] + [99, 100, 12345, 999999999, 1000000000] + numbers_for([], 100)[-100:]
    text = run_cpu_tests.read(os.path.join(REPO, "test", "print_decimal.asm"))
    table = text[text.index("numbers:\n") + 9:text.index("numbers_end:")]
    changes = [(table, dc32(numbers)), ("start:\n", "start:\n  lda.b #1\n  sta 0x803f\n"),
               ("forever:\n", "  sep #0x20\n  lda.b #2\n  sta 0x803f\nforever:\n")]
    if soft:
        routine = run_cpu_tests.read(os.path.join(BENCH, "divide.asm"))
        routine = routine[routine.index("divide_soft:\n"):]
        changes += [
            ("QUOTIENT   equ 0x14\n", "QUOTIENT   equ 0x14\nDIVISOR    equ 0x18\n"),
            ("  divide_short(0xcccccccd, 3)          ; A = NUMBER / 10\n  sta QUOTIENT\n  remainder(NUMBER, 10)\n",
             "  jsr divide_soft\n"),
            ("  ldy.l #0\nsplit:", "  ldx.l #10\n  stx DIVISOR\n  ldy.l #0\nsplit:"),
            # Y counts the digits.
            (";; Sends the byte in A.", routine.replace("ldy", "ldx").replace("dey", "dex")
             .replace("Changes Y", "Changes X") + "\n;; Sends the byte in A."),
            ("  jsr print_decimal\n", "  phx\n  jsr print_decimal\n  plx\n")]
    rom, _, labels = assembled(os.path.join(REPO, "test", "print_decimal.asm"), name, changes)
    lines = "".join("%d\r\n" % n for n in numbers).encode()
    program = Program(rom, uart=lines, count=instructions, drain=len(lines))
    program.names = labels
    program.wait_loop("wait")
    return program


def mandelbrot(name, rows, org, count, columns=96, source="winbond_lcd.asm"):
    """The middle of the picture of a program in test/. The LCD gets its pixels."""
    first, left = 32 - rows // 2, 48 - columns // 2
    rom, sd, labels = assembled(os.path.join(REPO, "test", source), name, [
        (".org 0xc000" if source == "winbond_lcd.asm" else ".org 0x4000", ".org 0x%x" % org),
        ("main:\n  jsr lcd_init\n  jsr lcd_clear\nwhile_1:",
         "main:\n  lda.b #1\n  sta 0x803f\n  jsr mandelbrot\n  lda.b #2\n  sta 0x803f\nforever:\n  jmp forever\nwhile_1:"),
        ("  lda.w #64\n  sta curr_y", "  lda.w #%d\n  sta curr_y" % rows),
        ("  lda.w #0xfc00\n  sta curr_i", "  lda.w #0x%x\n  sta curr_i" % (0xFC00 + 32 * first & 0xFFFF)),
        ("  lda.w #96\n  sta curr_x", "  lda.w #%d\n  sta curr_x" % columns),
        ("  lda.w #0xf800\n  sta curr_r", "  lda.w #0x%x\n  sta curr_r" % (0xF800 + 32 * left & 0xFFFF))])
    colors = [c for n, c in enumerate(lcd_models.mandelbrot(96 * (first + rows), REPO))
              if n >= 96 * first and left <= n % 96 < left + columns]
    program = Program(rom, sd, spi=b"".join(c.to_bytes(2, "big") for c in colors), limit=1000, select=int(org < 0xC000), count=count)
    program.names = labels
    program.wait_loop("lcd_send_data_wait")
    return program


def card_test():
    """The test for a real card, asm/cardtest.asm, with random bytes on the card. It must print the
    lines that tools/card_board.py wants."""
    sys.path.insert(0, os.path.join(HERE, "tools"))
    import card_board
    rom, _, labels = assembled(os.path.join(HERE, "asm", "cardtest.asm"), "card_test")
    image = random.Random(3).randbytes(card_board.SIZE)
    text, after = ("\r\n".join(card_board.expected(image, n)) for n in (0, 1))
    program = Program(rom, image, uart=text.encode(), mark=0, first=0x4000, end="0x800b,33", count=627851, drain=2100)
    program.after = b"\r\n" + after.encode()     # the program goes on, and its bytes leave the send buffer later
    program.names = labels
    program.wait_loop("putc_wait")
    return program


def klaus(name, change):
    """The functional test of Klaus Dormann. -> 64 KB image. It writes the number of each test to
    0x0200, and 0xf0 when all have passed. After an error it stays in one place."""
    work = os.path.join(WORK, name)
    os.makedirs(work, exist_ok=True)
    with zipfile.ZipFile(os.path.join(run_cpu_tests.KLAUS_SRC, "as65_142.zip")) as z:
        z.extract("as65.exe", work)
    text = run_cpu_tests.read(os.path.join(run_cpu_tests.KLAUS_SRC, "6502_functional_test.a65"))
    for setting, value in change:
        text, count = re.subn(r"^(%s\s*=\s*)\S+" % setting, lambda m: m[1] + value, text, count=1, flags=re.M)
        assert count == 1, setting
    run_cpu_tests.write(os.path.join(work, "f.a65"), text)
    result = subprocess.run([os.path.join(work, "as65.exe"), "-lf.lst", "-m", "-w", "-h0", "-z", "-of.bin", "f.a65"],
                            cwd=work, capture_output=True, text=True)
    found = re.search(r"Wrote binary from address \$([0-9a-f]+) through", run_cpu_tests.read(os.path.join(work, "f.lst")))
    if result.returncode or not found:
        raise RuntimeError(name + ": as65 failed\n" + result.stdout[-1000:])
    with open(os.path.join(work, "f.bin"), "rb") as fp:
        data = bytes(int(found[1], 16)) + fp.read()
    # With load_data_direct = 0 the vectors are the last bytes of the program.
    return data if len(data) == 0x10000 else data.ljust(0xFFFA, b"\0") + data[-6:]


def klaus_ram():
    image = klaus("klaus", [])
    program = Program(b"\x4c\x00\x04", bytes(0xC000) + image[0xC000:], exe="klaus", mark=0, first=0x400, end="0x200,0xf0",
                      limit=2000, count=30648048)
    program.ram = image[:0x4000]
    return program


def klaus_card():
    """The same test, all of its code on the card, until test 20 (KLAUS_TEST) begins."""
    image = klaus("klaus_card", [("code_segment", "$c000"), ("disable_selfmod", "1"), ("load_data_direct", "0")])
    return Program(b"\xea", bytes(0xC000) + image[0xC000:], select=0, mark=0, first=0xC000, end="0x200,%d" % KLAUS_TEST,
                   limit=2000, count=3688)


KLAUS_TEST = 20
PROGRAMS = {
    # name: (what it shows, a function that makes it)
    "klaus": ("8 bit code, all in RAM", klaus_ram),
    "mandelbrot": ("16 and 32 bit code in ROM, 2 rows", lambda: mandelbrot("mandelbrot", 2, 0x4000, 870628)),
    # Both need the define MULTIPLIER. The pixels must be those of the program without it.
    "mandelbrot_mul": ("the same picture with test/lcd_multiplier.asm", lambda: mandelbrot(
        "mandelbrot_mul", 2, 0x4000, 150084, source="lcd_multiplier.asm")),
    "mandelbrot_whole": ("test/lcd_multiplier.asm, all 6144 pixels", lambda: mandelbrot(
        "mandelbrot_whole", 64, 0x4000, 3117012, source="lcd_multiplier.asm")),
    "move": ("block moves in RAM", lambda: simple("move", out=move, count=3197)),
    "serial": ("a short computation, then a line of text", serial),
    # The three need the define MULTIPLIER or compare with one that does.
    "divide_none": ("302 numbers, the loop with no division", lambda: divide("divide_none", [10], "none", 200, 11181)),
    "divide_soft": ("the same, divided by 10 with shift and subtract", lambda: divide("divide_soft", [10], "soft", 200, 86993)),
    "divide_mul": ("the same with test/divide.inc", lambda: divide("divide_mul", [10], "mul", 200, 15409)),
    "divide_all": ("test/divide.inc with 13 divisors", lambda: divide("divide_all", DIVISORS, "mul", 100, 169264)),
    "print_soft": ("test/print_decimal.asm, but shift and subtract", lambda: print_decimal("print_soft", True, 194856)),
    "print_mul": ("test/print_decimal.asm, 111 numbers", lambda: print_decimal("print_mul", False, 25114)),
    "card_near": ("code and data in one sector of the card", lambda: simple(
        "card_near", "sd_near", sd=with_table, out=table(0xC100), count=861)),
    "card_far": ("code in one sector, data in another, in turn", lambda: simple(
        "card_far", "sd_near", [("TABLE equ 0xc100", "TABLE equ 0xc200")], sd=with_table, out=table(0xC200), count=861)),
    "card_calls": ("code in 3 sectors and a vector in a fourth", lambda: simple("card_calls", "sd_calls", out=calls, count=1566)),
    "card_code": ("code straight through 16 sectors", straight),
    "card_read": ("ROM code reads data straight through 32 sectors", lambda: simple(
        "card_read", "sd_read", sd=with_data,
        out=lambda rom, sd: low_high(add(0, sd[0x10000:0x12000]), add(0, sd[0x13800:0x14000])), count=30767)),
    "card_write": ("ROM code writes to the card area, without effect", lambda: simple(
        "card_write", "sd_write", sd=with_data, out=lambda rom, sd: low_high(sum(words(sd[0x10000:0x10002]) * 32) & 0xFFFF), count=363)),
    "card_mandelbrot": ("test/winbond_lcd.asm from the card, 16 pixels", lambda: mandelbrot("card_mandelbrot", 1, 0xC000, 91744, 16)),
    "card_test": ("asm/cardtest.asm: 128 loads from all over the card", card_test),
    "card_klaus": ("the first tests of Klaus from the card", klaus_card),
}


# ---------------------------------------------------------------- the simulation

def defines(changes):
    """The defines of build.py for system, with changes."""
    found = dict(re.findall(r"-D(\w+)=?(\S*)", build.DEFINES + build.MORE_DEFINES["system"]))
    found.update(c.partition("=")[::2] for c in changes)
    found = {name: value for name, value in found.items() if value != "-"}
    clock = int(found.get("RAW_CLK_HZ") or 12000000)
    found["BENCH_CLKS_PER_BIT"] = str((clock + 57600) // 115200)
    return found


def copy_sources(repo):
    """The sources as the other simulations use them, in WORK/src."""
    was = run_cpu_tests.REPO, run_cpu_tests.SRC
    run_cpu_tests.REPO, run_cpu_tests.SRC = repo, os.path.join(WORK, "src")
    run_cpu_tests.prepare_sources()
    run_cpu_tests.REPO, run_cpu_tests.SRC = was


def compile_bench(exe, options):
    """exe: system, or klaus with bench_ram.v. -> the program"""
    work = os.path.join(WORK, "exe_" + exe)
    shutil.copytree(os.path.join(WORK, "src"), work)
    if exe == "klaus":
        path = os.path.join(work, "memory_bus.v")
        text = run_cpu_tests.read(path)
        # early_address: the RAM gets the address one clock early. A checkout before that has address.
        text, count = re.subn(r"(ram ram_0\(\n  \.address      \((?:early_)?address\[)11:0\]", r"\g<1>13:0]", text)
        assert count == 1
        run_cpu_tests.write(path, text)
        shutil.copy(os.path.join(BENCH, "bench_ram.v"), os.path.join(work, "ram.v"))
    fetch = re.search(r"STATE_FETCH_OP_0\s*=\s*(\d+)", run_cpu_tests.read(os.path.join(work, "w65c832.v")))
    options = dict(options, BENCH_FETCH=fetch[1] if fetch else "0")
    root = os.path.join(build.SUITE, "share", "verilator")
    env = dict(os.environ, VERILATOR_ROOT=root.replace("\\", "/"),
               PATH=os.pathsep.join([os.path.dirname(GXX), os.environ["PATH"]]))

    def tool(*command):
        result = subprocess.run(command, cwd=work, env=env, capture_output=True, text=True, errors="replace")
        if result.returncode:
            raise RuntimeError("%s\n%s" % (command[0], (result.stdout + result.stderr)[-3000:]))

    tool("verilator_bin", "--cc", "-O3", "--threads", "1", "--x-assign", "0", "--x-initial", "0", "-Wno-fatal", "-Wno-lint",
         "-Wno-style", *("-D%s%s" % (n, "=" + v if v else "") for n, v in options.items()), "--top-module", "bench_top",
         "--Mdir", "obj", "-I.", os.path.join(BENCH, "bench_top.v"))
    include = os.path.join(root, "include")
    files = [os.path.join(BENCH, "bench_main.cpp"), *glob.glob(os.path.join(work, "obj", "*.cpp")),
             *(os.path.join(include, name) for name in ("verilated.cpp", "verilated_threads.cpp"))]
    objects = ["%d.o" % n for n in range(len(files))]
    flags = ["-O3", "-std=gnu++17", "-w", "-DVERILATOR=1", "-DVM_COVERAGE=0", "-DVM_SC=0", "-DVM_TRACE=0", "-Iobj",
             "-I" + include, "-I" + os.path.join(include, "vltstd")]
    for source, name in zip(files, objects):
        tool(GXX, *flags, "-c", source, "-o", name)
    tool(GXX, "-static", "-o", exe + ".exe", *objects, "-lpthread", "-lpsapi", "-lbcrypt")
    return os.path.join(work, exe + ".exe")


def run(name, program, exe, options, wait, profile):
    work = os.path.join(WORK, "run_" + name)
    os.makedirs(work)
    images = {"rom.txt": program.rom.ljust(0x1000, b"\0")}
    if hasattr(program, "ram"):
        images["ram.txt"] = program.ram
    for file, data in images.items():
        run_cpu_tests.write(os.path.join(work, file), "".join("%02x\n" % b for b in data))
    with open(os.path.join(work, "sd.bin"), "wb") as fp:
        fp.write(program.sd)
    if "MATH_UNIT" in options:
        math_asm.main(["--init", work])         # the library of the math unit
    more = dict(program.more, bit=options["BENCH_CLKS_PER_BIT"], wait=2 + wait, trace=int(profile), strict=int("SD_SECTORS" in options))
    began = time.time()
    result = subprocess.run([exe] + ["%s=%s" % item for item in more.items()], cwd=work, capture_output=True, text=True)
    lines = [line.split() for line in result.stdout.splitlines()]
    got = {line[0]: line[1:] for line in lines if line and line[0] not in ("at", "cache")}
    if result.returncode or "spi" not in got:
        raise RuntimeError("%s: the simulation failed, code %d\n%s" % (name, result.returncode, result.stderr[-500:]))
    numbers = {n: int(got[n][0]) for n in ("clocks", "instructions", "bus", "halt", "halt_read", "halt_write", "loads")}
    numbers["reads"], numbers["writes"] = [list(map(int, got[n])) for n in ("reads", "writes")]
    numbers["accesses"] = sum(numbers["reads"] + numbers["writes"])
    bad = [] if got["ended"] == ["1"] else ["it did not end"]
    for part, want in program.want.items():
        value = binascii.unhexlify("".join(got[part]))
        after = getattr(program, "after", b"") if part == "uart" else b""
        if not (value.startswith(want) and (want + after).startswith(value)):
            bad.append("%s is %s, not %s" % (part, value[:40].hex(), want[:40].hex()))
    counted = numbers["instructions"] - int(got["waiting"][0])
    if counted != program.count:
        bad.append("%d instructions, not %d" % (counted, program.count))
    if more["strict"] and got["too_early"] != ["0"]:
        bad.append("%s commands to the SD card without 8 clocks before them" % got["too_early"][0])
    numbers["seconds"] = time.time() - began
    if profile:
        numbers["phase"] = list(map(int, got["phase"]))
        numbers["cache"] = {" ".join(line[1:3]): int(line[3]) for line in lines if line and line[0] == "cache"}
        numbers["at"] = [(int(line[1], 16), int(line[2]), int(line[3])) for line in lines if line and line[0] == "at"]
    return numbers, bad


# ---------------------------------------------------------------- the report

def show_profile(name, program, got):
    clocks = got["clocks"]

    def part(n):
        return "%13d %5.1f %%" % (n, 100 * n / clocks)
    print("\n%s: %d clocks" % (name, clocks))
    print("  no bus access          " + part(clocks - got["bus"]))
    print("  bus access, no halt    " + part(got["bus"] - got["halt"]))
    print("  halt in a read         " + part(got["halt_read"]))
    print("  halt in a write        " + part(got["halt_write"]))
    print("    of these: card start %d, read command and wait %d, data %d" % tuple(got["phase"]))
    print("  accesses: " + ", ".join("%s %d read %d written" % row for row in zip(
        ("RAM", "ROM", "I/O", "card"), got["reads"], got["writes"])))
    if got["reads"][3]:
        print("  loads with a buffer of n sectors, " + "; ".join("%s: %s" % (kind, ", ".join(
            "%s: %d" % (key.split()[1], n) for key, n in got["cache"].items() if key.startswith(kind))) for kind in ("fifo", "lru")))
    # clocks from each label to the next one
    labels, parts = sorted(program.names), {}
    for address, spent, halted in got["at"]:
        before = [a for a in labels if a <= address]
        key = program.names[before[-1]] if before else "0x%06x" % (address & ~0xFF)
        old = parts.get(key, (0, 0))
        parts[key] = old[0] + spent, old[1] + halted
    print("  by code (clocks, and those in a halt):")
    for key, (spent, halted) in sorted(parts.items(), key=lambda p: -p[1][0])[:10]:
        print("    %-32s %s   %d" % (key, part(spent), halted))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only", default="", help="programs with this text in the name")
    ap.add_argument("--repo", default=REPO, help="the checkout with the sources")
    ap.add_argument("--define", action="append", default=[], help="NAME=VALUE for the sources. NAME=- takes it away")
    ap.add_argument("--wait", type=int, default=0, help="bytes that the card needs more for each sector")
    ap.add_argument("--profile", action="store_true")
    ap.add_argument("--json", help="write the numbers to this file")
    ap.add_argument("--compare", help="a file of --json")
    ap.add_argument("--jobs", type=int, default=2)
    ap.add_argument("--keep", action="store_true", help="keep tb/build/bench after a pass")
    a = ap.parse_args()
    began = time.time()
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    options = defines(a.define)
    names = [n for n in PROGRAMS if a.only in n]
    if not names:
        sys.exit("no program has such a name")
    old, scale = {}, 1
    if a.compare:
        with open(a.compare) as fp:
            old = json.load(fp)
        clocks = [int(o.get("RAW_CLK_HZ") or 12000000) for o in (options, old["defines"])]
        old, scale = old["programs"], clocks[0] / clocks[1]
    programs = {n: PROGRAMS[n][1]() for n in names}
    print("sources: %s\ndefines: %s" % (os.path.join(a.repo, "src"), " ".join("%s=%s" % d for d in options.items())), flush=True)
    if scale != 1:
        print("The earlier run had another clock: %g in place of %g MHz. \"faster\" compares times." % (
            clocks[1] / 1e6, clocks[0] / 1e6))
    copy_sources(a.repo)
    results, failed = {}, 0
    with ThreadPoolExecutor(a.jobs) as pool:
        exes = {e: pool.submit(compile_bench, e, options) for e in sorted({p.exe for p in programs.values()})}
        for job in exes.values():
            job.result()
        jobs = {n: pool.submit(run, n, p, exes[p.exe].result(), options, a.wait, a.profile) for n, p in programs.items()}
        print("\n%-16s%13s%13s%8s%13s%13s%8s%7s" % ("program", "clocks", "instructions", "each", "accesses", "halt", "%", "loads")
              + ("%15s%8s" % ("clocks before", "faster") if old else ""))
        for name, job in jobs.items():
            got, bad = job.result()
            results[name] = got
            line = "%-16s%13d%13d%8.2f%13d%13d%8.1f%7d" % (
                name, got["clocks"], got["instructions"], got["clocks"] / max(1, got["instructions"]), got["accesses"],
                got["halt"], 100 * got["halt"] / max(1, got["clocks"]), got["loads"])
            if name in old:
                line += "%15d%7.2fx" % (old[name]["clocks"], old[name]["clocks"] * scale / max(1, got["clocks"]))
            print(line + "".join("\n  FAIL " + b for b in bad), flush=True)
            failed += bool(bad)
    if a.profile:
        for name in names:
            show_profile(name, programs[name], results[name])
    if a.json:
        for got in results.values():
            for key in ("seconds", "at"):
                got.pop(key, None)
        with open(a.json, "w") as fp:
            json.dump({"defines": options, "wait": a.wait, "programs": results}, fp, indent=1)
    print("\n%d programs, %d failed, %.0f s" % (len(names), failed, time.time() - began))
    if not failed and not a.keep:
        shutil.rmtree(WORK, ignore_errors=True)
    return failed


if __name__ == "__main__":
    sys.exit(main())
