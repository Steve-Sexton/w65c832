#!/usr/bin/env python3
"""Simulate the two test builds for the board the way the PC uses them.

  python run_board_tb.py <SingleStepTests/65816/v1 folder>
  python run_board_tb.py <SingleStepTests/65816/v1 folder> tb_iotest    only the benches with this text in the name

  tb_cputest   serial link of the CPU test build: load, run, stop, read back
  tb_ramtest   asm/ramtest.asm, also with planted errors
  tb_irqtest   asm/irqtest.asm in the 4 CPU modes, IRQ, NMI and masked IRQ
  tb_sst       single step build with vectors from 28 files, mode switches, and damaged ones
  vectors      decimal_math and move of make_vectors.py against SingleStepTests
  tb_link      the PC tools on the two builds: write order, STP, and new vectors
               (width modes, decimal, block moves, page edges). Also with defects
               in the CPU, each of which must fail its own tests and no other
  test_led     color LED logic of the PC tools with a fake link; also with GREEN
               and RED swapped, which must fail
  tb_ws2812    color LED driver against the WS2812B times, at 27 MHz and at the clock of
               the system design; also with 6 defects
  tb_times     whole system design from the 27 MHz pin, with a model of the PLL: clock, reset,
               and the times of UART, SPI, SD card, speaker and color LED on the pins; also
               with 9 defects. The clock must be the one in tang20k.sdc
  build.py     it must stop when nextpnr did not check the clock of the design
  tb_iotest    whole design with SD card model, SPI, speaker, color LED, send buffer, multiplier,
               math unit; also with 32 defects, each of which must fail its own groups and no other
  tb_irqtest is also run with a defect that only an IRQ next to 42 FB can find.

Works in a temporary folder and deletes it.
"""
import collections
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import types

TB = os.path.dirname(os.path.abspath(__file__))
HERE = os.path.dirname(TB)
sys.path[:0] = [HERE, TB, os.path.join(HERE, "tools")]
try:
    import serial.tools.list_ports  # noqa: F401
except ImportError:                 # the simulation does not need pyserial
    for name in ("serial", "serial.tools", "serial.tools.list_ports"):
        sys.modules[name] = types.ModuleType(name)
    sys.modules["serial"].tools = sys.modules["serial.tools"]
    sys.modules["serial.tools"].list_ports = sys.modules["serial.tools.list_ports"]
import board  # noqa: E402
import build  # noqa: E402
import fast_build  # noqa: E402
import iotest_board  # noqa: E402
import make_vectors  # noqa: E402
import math_asm  # noqa: E402
import run_cpu_tests  # noqa: E402
import singlestep_board  # noqa: E402
from slots import Pool  # noqa: E402


# What build.py gives the system and iotest designs: the clock and the parts with a define.
SYSTEM_DEFINES = build.MORE_DEFINES["system"].split()
# iotest with a smaller send buffer: its test takes less time.
IO_DEFINES = ["-DUART_BUFFER=64" if x.startswith("-DUART_BUFFER") else x for x in SYSTEM_DEFINES]
FILL = 400                  # bytes to fill it, in place of 2300
ROUNDS = 500                # of the multiplier, in place of 20000
JOBS = 8                    # of the math unit, in place of 20000
PARTS = ["sd_cache.v", "math_unit.v"]       # in the system design, and not in run_cpu_tests.BOARD
SYSTEM = ["tang20k_system.v", "cpu_clock.v", "ws2812.v"]
RTL = ["cputest_top.v", "serial.v", "ws2812.v"]


def copy_sources(folder, name, changes):
    """changes: (file, text, new text) for a copy of the sources, in its own folder."""
    source = os.path.join(folder, name)
    shutil.copytree(run_cpu_tests.SRC, source)
    for file, old, new in changes:
        text = run_cpu_tests.read(os.path.join(source, file))
        if text.count(old) != 1:
            raise RuntimeError("%s: text found %d times in %s: %s" % (name, text.count(old), file, old))
        run_cpu_tests.write(os.path.join(source, file), text.replace(old, new))
    return source


def compile_bench(folder, bench, memory, name="", changes=()):
    out = os.path.join(folder, bench + name + ".vvp")
    source = copy_sources(folder, bench + name, changes) if changes else run_cpu_tests.SRC
    subprocess.run(["iverilog", "-g2012", "-DTANG_NANO", "-DRGB_LED", "-I.", "-s", bench, "-o", out,
                    os.path.join(TB, bench + ".v")] + RTL + [memory] + run_cpu_tests.CPU,
                   cwd=source, check=True)
    return out


def fast_bench(work, bench, sources, objects, *flags):
    """The bench in Verilator, for a design with a defect. It is about 10 times faster than vvp,
    but a signal that nobody set is 0 there, not x. So the design as it is runs in vvp."""
    shutil.copy(os.path.join(TB, bench + ".v"), work)
    return fast_build.compile_bench(work, bench, [bench + ".v", *sources], ["-DTANG_NANO", "-DRGB_LED", "-I.", *flags], objects)


def simulate(folder, vvp, *args):
    return subprocess.run(["vvp", "-n", vvp] + list(args), cwd=folder, capture_output=True,
                          text=True).stdout


class SimLink:
    """tb_link as the serial port of the PC tools. command: how to start the simulation."""
    CLOCKS = 250000         # for each second that a tool sleeps
    here = threading.local()

    def __init__(self, command):
        self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.seconds = 0        # that the tool slept
        SimLink.here.link = self

    def _send(self, *numbers):
        self.process.stdin.write(" ".join(map(str, numbers)) + "\n")

    def write(self, data):
        self._send(1, len(data), *data)

    def read(self, count):
        self._send(2, count)
        self.process.stdin.flush()
        return bytes(int(x, 16) for x in self.process.stdout.readline().split()[1:])

    def close(self):
        self.process.kill()
        self.process.communicate()

    @staticmethod
    def sleep(seconds):
        SimLink.here.link.seconds += seconds
        SimLink.here.link._send(3, int(seconds * SimLink.CLOCKS))

    @staticmethod
    def time():
        """The time for the timeouts of a tool. Not the time of the PC: then a test failed when the
        PC was busy, because the simulation needs longer than the board."""
        return SimLink.here.link.seconds


def hex_file(path, data):
    with open(path, "w") as fp:
        fp.write("".join("%02x\n" % b for b in data))


def led_tools(swap):
    """test_led.py, or the same with GREEN and RED swapped in the tools."""
    result = subprocess.run([sys.executable, "-B", os.path.join(TB, "test_led.py")]
                            + ["--swap"] * swap, capture_output=True, text=True)
    bad = [x for x in result.stdout.splitlines() if x.startswith("FAIL")]
    if swap:
        ok = result.returncode == 1 and bool(bad)
        return ok, "defect GREEN and RED swapped: %s" % ("found" if ok else "NOT found")
    return result.returncode == 0, ("colors of board.py and singlestep_board.py" if not result.returncode
                                    else " | ".join(bad) or result.stderr[-600:])


# name, text in rtl/ws2812.v, damaged text
LED_DEFECTS = [
    ("short 0", "T0_HIGH = 11", "T0_HIGH = 5"),
    ("long 1", "T1_HIGH = 22", "T1_HIGH = 28"),
    ("short reset", "GAP_CLKS = 8192", "GAP_CLKS = 2048"),
    ("low bit first", "shift <= shift << 1;", "shift <= shift >> 1;"),
    ("red first", "{ rgb[15:8], rgb[23:16], rgb[7:0] }", "rgb"),
    ("color not held", "out <= count < (shift[23] ?", "out <= count < (rgb[23 - bits] ?"),
]


def ws2812(folder, number, clock=build.CPU_CLOCK):
    """tb_ws2812 with the driver, or with a copy of it that has a defect."""
    with open(os.path.join(HERE, "rtl", "ws2812.v")) as fp:
        text = fp.read()
    name = "none"
    if number:
        name, old, new = LED_DEFECTS[number - 1]
        if text.count(old) != 1:
            return False, "defect %d does not fit ws2812.v" % number
        text = text.replace(old, new)
    path = os.path.join(folder, "ws2812_%d_%d.v" % (number, clock))
    with open(path, "w") as fp:
        fp.write(text)
    vvp = os.path.join(folder, "ws2812_%d_%d.vvp" % (number, clock))
    subprocess.run(["iverilog", "-g2012", "-s", "tb_ws2812", "-Ptb_ws2812.CLOCK=%d" % clock, "-o", vvp,
                    os.path.join(TB, "tb_ws2812.v"), path], check=True)
    out = simulate(folder, vvp)
    passed = "tb_ws2812: ALL TESTS PASSED" in out
    if number:
        return not passed and "FAIL" in out, "defect %s: %s" % (name, "NOT found" if passed else "found")
    return passed, "timing, bit order, color held in a frame at %g MHz" % (clock / 1e6) if passed else out[-600:]


def mode_tests():
    """FB, 42 FB and 42 EA from each mode, to each other E8 and E16. SingleStepTests has no E16 = 0."""
    for e16, e8 in ((1, 1), (1, 0), (0, 1), (0, 0)):
        for name, code in (("XCE", [0xfb]), ("XFE", [0x42, 0xfb]), ("WDM", [0x42, 0xea])):
            t = singlestep_board.Test()
            t.name, t.op, t.mode, t.stops = "%s from E16=%d E8=%d" % (name, e16, e8), code[0], "mode", False
            c, v = 1 - e8, 1 - e16
            p = 0x30 | v << 6 | c
            t.before = dict(a=0x12345678, x=0x9a, y=0xbc, s=0x0134, d=0x5678, dbr=0x12, pbr=0x34,
                            pc=0x8000, p=p, e8=e8, e16=e16)
            t.after = dict(t.before, pc=0x8000 + len(code))
            if name != "WDM":
                t.after.update(e8=c, p=p & 0xfe | e8)
            if name == "XFE":
                t.after.update(e16=v, p=0x30 | e16 << 6 | e8)
            t.memory = {0x348000 + i: b for i, b in enumerate(code)}
            t.expect = dict(t.memory)
            yield t


def sst(folder, vectors):
    tests = [t for t in singlestep_board.sst_tests(vectors, 1, 5, 0) if t.op not in (0x44, 0x54)][::18]
    tests += mode_tests()
    packets = [singlestep_board.packet(t) for t in tests]
    def led(fp, color):             # the command 'L', then wait for its 'K'
        fp.write("".join("%03x\n" % b for b in b"L" + bytes.fromhex(color)) + "101\n")

    with open(os.path.join(folder, "build", "sst_in.txt"), "w") as fp:
        led(fp, "123456")
        for data, addresses in packets:
            fp.write("".join("%03x\n" % b for b in data))
            fp.write("%03x\n" % (0x100 | singlestep_board.ANSWER + len(addresses)))     # wait for this many bytes
        led(fp, "8001a5")           # also after tests
        fp.write("200\n")
    out = simulate(folder, compile_bench(folder, "tb_sst", "sst_memory_bus.v"))
    with open(os.path.join(folder, "build", "sst_out.txt")) as fp:
        # The log of a test that stops (WAI, STP) was never written: x.
        answer = bytes(int(x, 16) if "x" not in x else 0 for x in fp.read().split())
    if answer[:1] != b"K" or answer[-1:] != b"K" or "LED 8001a5" not in out:
        return False, "the command 'L' failed: %r" % out[-200:]
    answer = answer[1:-1]
    good = caught = at = 0
    for t, (_, addresses) in zip(tests, packets):
        part = answer[at:at + singlestep_board.ANSWER + len(addresses)]
        at += len(part)
        if len(part) != singlestep_board.ANSWER + len(addresses):
            return False, "%d of %d tests answered" % (good, len(tests))
        good += not singlestep_board.judge(t, addresses, part)
        if t.stops:
            caught += 1
        else:
            t.after = dict(t.after, a=t.after["a"] ^ 0x10)
            caught += bool(singlestep_board.judge(t, addresses, part))
    ok = good == caught == len(tests)
    return ok, "%d of %d vectors right, %d of %d damaged ones found" % (
        good, len(tests), caught, len(tests))


def python_model(folder):
    """The expected values that make_vectors.py computes, against SingleStepTests."""
    counts, wrong = collections.Counter(), 0
    for name in ("54.n", "54.e", "44.n", "44.e", "69.n", "69.e", "e9.n", "e9.e"):
        with open(os.path.join(folder, name + ".json")) as fp:
            tests = json.load(fp)
        op = int(name[:2], 16)
        for v in tests:
            i, f = v["initial"], v["final"]
            ram, end = dict(i["ram"]), dict(f["ram"])
            operand = [ram.get(i["pbr"] << 16 | i["pc"] + k & 0xffff) for k in (1, 2)]
            if op in (0x44, 0x54):
                pairs, a, x, y = make_vectors.move(op, i["a"], i["x"], i["y"],
                                                   8 if i["e"] or i["p"] & 0x10 else 16)
                for source, target in pairs:
                    ram[operand[0] << 16 | target] = ram[operand[1] << 16 | source]
                counts["moves"] += 1
                wrong += (a, x, y, operand[0], ram) != (f["a"], f["x"], f["y"], f["dbr"], end)
            elif i["p"] & 8:
                size = 1 if i["e"] or i["p"] & 0x20 else 2
                a, b = i["a"] & (1 << 8 * size) - 1, int.from_bytes(bytes(operand[:size]), "little")
                if ("%x%x" % (a, b)).isdigit():         # valid BCD
                    q, n, o, z, c = make_vectors.decimal_math(op == 0xe9, a, b, i["p"] & 1, size)
                    counts["%d bit decimal" % (8 * size)] += 1
                    wrong += (i["a"] - a + q, i["p"] & 0x3c | n << 7 | o << 6 | z << 1 | c) != (f["a"], f["p"])
    return not wrong and len(counts) == 3, "%s, %d wrong" % (
        ", ".join("%d %s" % (n, k) for k, n in counts.items()), wrong)


# Short: 4 clocks for a serial bit, and a short wait after reset.
FAST = [("cputest_top.v", ".UART_CLKS_PER_BIT (27)", ".UART_CLKS_PER_BIT (4)"),
        ("w65c832.v", "delay_loop_next = 12000", "delay_loop_next = 100")]
RMW = "is_store ? wb_count : size_imm - wb_count - 3'd1"
SIZE_X = "    size_x <= x == 0 ? SIZE_32 : SIZE_8;"
STP = "if (aaa == OP_STP)\n                      state_next = STATE_HALTED;"
AGAIN = "begin pc_next = pc - 1; state_next = STATE_FETCH_OP_0; end"
STACK_16 = "wire stack_16 = instruction == 8'h22"
MODES_832 = ["order 65832 E8=0", "order 65832 E8=1"]
STACK = ["edge %02X" % op for op in singlestep_board.STACK]
DP_X = ["edge %02X" % op for op in range(0x01, 0x100, 0x20)]

# build, name, what must fail (see link_groups), file, text, damaged text
CPU_DEFECTS = [
    ("cputest", "read-modify-write starts with the low byte", ["order 65816"] + MODES_832,
     "w65c832.v", RMW, "wb_count"),
    ("cputest", "read-modify-write of 32 bits in the order 2 3 1 0", ["order 65832 E8=1"], "w65c832.v", RMW,
     "is_store ? wb_count : size_imm == 4 && wb_count < 2 ? wb_count + 3'd2 : size_imm - wb_count - 3'd1"),
    ("cputest", "a store starts with the high byte", ["order 65816"] + MODES_832,
     "w65c832.v", RMW, "size_imm - wb_count - 3'd1"),
    ("cputest", "STP is a jump to itself, not in 6502 mode",
     ["stop 65816", "stop 65832 E8=1", "stop 65832 E8=0"], "w65c832.v", STP,
     "if (aaa == OP_STP && is_emulation_8) state_next = STATE_HALTED;\nelse if (aaa == OP_STP) " + AGAIN),
    ("cputest", "an interrupt ends STP in the 65832 modes", ["stop 65832 E8=1", "stop 65832 E8=0"], "w65c832.v",
     "          if (!button_halt) begin\n            state_next = STATE_FETCH_OP_0;",
     "          if (!button_halt || (!flag_e16 && interrupt_request)) begin\n            state_next = STATE_FETCH_OP_0;"),
    ("sst", "32 bit decimal stops after 4 digits", ["decimal cfg0", "decimal cfg1"], "w65c832.v",
     "== { size_m, 1'b0 } - 4'd1;", "== (size_m == SIZE_8 ? 4'd1 : 4'd3);"),
    ("sst", "16 bit decimal stops after 2 digits in the 65832 modes", ["decimal cfg3", "decimal cfg5"],
     "w65c832.v", "== { size_m, 1'b0 } - 4'd1;",
     "== (size_m == SIZE_16 && !flag_e16 ? 4'd1 : { size_m, 1'b0 } - 4'd1);"),
    ("sst", "MVN with 16 bit X/Y steps Y by 2", ["move cfg8", "move cfg10"], "w65c832.v",
     "reg_y_next[15:0] = reg_y[15:0] + 1;", "reg_y_next[15:0] = reg_y[15:0] + 2;"),
    ("sst", "MVP with 8 bit X/Y steps X by 2", ["move cfg9", "move cfg11", "move cfg12"], "w65c832.v",
     "reg_x_next[7:0] = reg_x[7:0] - 8'd1;", "reg_x_next[7:0] = reg_x[7:0] - 8'd2;"),
    ("sst", "E8 = 1, M = X = 1: X/Y have 32 bits", ["mode cfg4"], "reg_mode.v", SIZE_X,
     SIZE_X.replace("x == 0", "(x == 0 || (e8 && m))")),
    ("sst", "E8 = 0, M = 0, X = 1: X/Y have 32 bits", ["mode cfg5"], "reg_mode.v", SIZE_X,
     SIZE_X.replace("x == 0", "(x == 0 || (!e8 && !m))")),
    ("sst", "E8 = 0, M = 1, X = 0: A has 16 bits", ["mode cfg6", "decimal cfg6"], "reg_mode.v", SIZE_X,
     SIZE_X + "\n    if (!e8 && m && !x) size_m <= SIZE_16;"),
    ("sst", "E8 = 0, M = 1, X = 1: A has 16 bits", ["mode cfg7", "decimal cfg7"], "reg_mode.v", SIZE_X,
     SIZE_X + "\n    if (!e8 && m && x) size_m <= SIZE_16;"),
    ("sst", "the 65816 stack instructions stay in page 1", STACK, "w65c832.v",
     STACK_16, "wire stack_16 = 0;\nwire not_used = instruction == 8'h22"),
    ("sst", "(dp,X) takes the high byte from the next page", DP_X, "w65c832.v",
     "(addressing_mode == MODE_INDIRECT_X || dr[7:0] == 0)", "(dr[7:0] == 0)"),
]


# An IRQ (not an NMI) that comes during 42 FB splits it.
IRQ_DEFECT = ("w65c832.v", "if (mem_read == 8'hfb) exchange(1);",
              "if (irq && !irq_masked) pc_next = pc - 1; else if (mem_read == 8'hfb) exchange(1);")
XFE_DELAY = [570, 670, 80, 80]        # for each mode: 20 delays from here are next to a 42 FB


def new_vectors(folder, sst_folder):
    """Some of the vectors that the PC tool sends: [(group, tests)]."""
    path = os.path.join(folder, "build", "vectors.txt")
    source = run_cpu_tests.SRC
    make_vectors.make(path, 1, None, os.path.join(folder, "make"))
    run_cpu_tests.SRC = source
    groups = collections.defaultdict(list)
    for t in singlestep_board.vector_tests(path):
        k = int(t.name.split()[1])
        # Opcodes that show the widths: PHA, PHX, LDA #, LDX #, STA abs, INC abs
        if k <= 8 * 256:
            if t.op in (0x48, 0xda, 0xa9, 0xa2, 0x8d, 0xee):
                groups["mode " + t.mode].append(t)
        else:
            groups[("move " if t.op in (0x44, 0x54) else "decimal ") + t.mode].append(t)
    for t in singlestep_board.sst_tests(sst_folder, 0, 1, 2):
        if "edge %02X" % t.op in STACK + DP_X:
            groups["edge %02X" % t.op].append(t)
    return groups


def link_groups(link, build, vectors):
    """Runs the tools of the PC. -> the groups that fail, number of tests."""
    failed, count = set(), 0
    if build == "sst":
        for name, tests in vectors.items():
            count += len(tests)
            # One by one: at this speed a CPU that hangs would fill the receive buffer.
            if any(singlestep_board.run_tests(link, [t], 0)[1] for t in tests):
                failed.add(name)
        return failed, count
    cpu = board.CpuTest.__new__(board.CpuTest)
    cpu.port = link
    for name, test in (("order", board.write_order), ("stop", board.stop_test)):
        for ok, mode, tests in test(cpu):
            count += tests
            if not ok:
                failed.add("%s %s" % (name, mode))
    return failed, count


def tb_link(folder, build, vectors, number):
    """The PC tools on a build, or on one with a defect in the CPU."""
    _, name, expected, *change = CPU_DEFECTS[number] if number >= 0 else (0, "", [])
    memory, full_name = build + "_memory_bus.v", "%s%d" % (build, number)
    changes = FAST + ([tuple(change)] if change else [])
    if change and fast_build.has_msvc():
        work = copy_sources(folder, "tb_link" + full_name, changes)
        link = SimLink([fast_bench(work, "tb_link", RTL + [memory] + run_cpu_tests.CPU, folder)])
    else:
        link = SimLink(["vvp", "-n", compile_bench(folder, "tb_link", memory, full_name, changes)])
    try:
        failed, count = link_groups(link, build, vectors)
    finally:
        link.close()
    if number < 0:
        return not failed, "%s: %d tests%s" % (build, count, ", FAIL: " + ", ".join(sorted(failed)) if failed else "")
    return failed == set(expected), "defect %s: fails %s" % (name, ", ".join(sorted(failed)) or "nothing")


# groups that must fail, file, text, damaged text. Group 11 also fails when the
# program sees an SPI error (red LED) or does not get to the end.
IO_DEFECTS = [
    ([1, 11], "peripherals.v", "(spi_tx_buffer_0),", "(spi_tx_buffer_0 & 8'h7f),"),
    ([2], "peripherals.v", "speaker_value_m <= ~speaker_toggle", "speaker_value_m <= speaker_toggle"),
    ([2], "peripherals.v", "speaker_value_m <= ~speaker_toggle", "speaker_value_m <= 0"),
    ([3], "sd_cache.v", "{ 16'h5100, page", "{ 16'h5100, 1'b0, page[13:0]"),
    ([3], "sd_cache.v", "pages[i*15 +: 15] == page", "pages[i*15 +: 14] == page[13:0]"),
    ([4], "sd_cache.v", "load_count <= load_count + 1", "load_count <= load_count + 2"),
    ([4], "sd_cache.v", "oldest <= oldest + 1;", ""),
    ([4], "memory_bus.v", "(flash_rom_enable && !write_enable)", "(flash_rom_enable)"),
    ([5], "iotest_top.v", "(a[7:0] & a[15:8])", "(a[7:0] & a[15:8]) + (a == 24'h123700)"),
    ([6], "w65c832.v", "16'hfffa, 16'hffea, 16'hffda", "16'hfffa, 16'hffe8, 16'hffda"),
    ([6], "w65c832.v", "flags_next[FLAG_E8] = flag_c;", "flags_next[FLAG_E8] = flag_c || (!flag_v && !is_emulation_8);"),
    # The card never answers, so the program stops at group 3 and does not begin the later ones.
    ([3, 4, 5, 6, 7, 9, 11, 12, 13, 14, 15], "sd_cache.v", "48'h400000000095", "48'h400000000000"),
    ([8], "peripherals.v", ".sclk     (spi_clk_0)", ".sclk     ()"),
    # not divisor 3: the program reads the measured values with it
    ([8], "spi.v", "assign step = divisor == 0 ||", "assign step = divisor < 3 ||"),
    ([9], "tang20k_system.v", "~{ ~sd_dat3, ioport }", "~{ ~sd_dat3, ioport[4:2], ioport[0], ioport[1] }"),
    ([9], "iotest_top.v", ".I(led_d),        .O(led_p),            .OEN(1'b0)", ".I(led_d), .O(led_p), .OEN(6'h20)"),
    # color LED: red and green swapped, bit order, timing, a register that reads wrong
    ([11], "ws2812.v", "{ rgb[15:8], rgb[23:16], rgb[7:0] }", "rgb"),
    ([11], "ws2812.v", "shift <= shift << 1;", "shift <= shift >> 1;"),
    ([11], "ws2812.v", "T0_HIGH = 11", "T0_HIGH = 5"),
    ([11], "peripherals.v", "data_out <= rgb_value[15:8];", "data_out <= rgb_value[23:16];"),
    # send buffer: no room is not shown, the last byte does not count, the bytes that wait do not count
    ([12], "uart_buffer.v", "assign full   = count_in == {", "assign full   = 0 && count_in == {"),
    ([12], "peripherals.v", "tx_busy || !tx_empty", "!tx_empty"),
    ([12], "peripherals.v", "rx_ready, tx_full }", "rx_ready, tx_busy }"),
    # multiplier: the top bit is lost, the operands have a sign, the product is one clock too late,
    # and a read-modify-write (high byte first) clears the high bytes. The math test uses it too
    ([13], "multiplier.v", "product <= a * b;", "product <= a * b & ~(64'd1 << 63);"),
    ([13, 14], "multiplier.v", "product <= a * b;", "product <= $signed(a) * $signed(b);"),
    ([13], "multiplier.v", "reg [63:0] product = 0;\nalways @(posedge clk) product <= a * b;",
     "reg [63:0] product = 0, late = 0, later = 0;\nalways @(posedge clk) { product, late, later } <= { late, later, { 32'd0, a } * b };"),
    ([13], "multiplier.v", "0: a[7:0]   <= data_in;", "0: a <= data_in;"),
    # math unit: the CPU does not wait for it, its interrupt is lost, the pin is lost, no reset
    ([14, 15], "memory_bus.v", "  || math_halt ", "  || 1'b0 "),
    ([14, 15], "math_unit.v", "can_wait <= enable && !never_waits;", "can_wait <= 0;"),
    ([14, 15], "tang20k_system.v", "irq_sync[1] || math_irq", "irq_sync[1]"),
    ([6, 15], "tang20k_system.v", "irq_sync[1] || math_irq", "math_irq"),
    ([15], "peripherals.v", "math_unit_0\n(\n  .clk          (raw_clk),\n  .reset        (reset),",
     "math_unit_0\n(\n  .clk          (raw_clk),\n  .reset        (1'b0),"),
]
# Defects with a pin that nothing drives. Only Icarus Verilog knows the value z.
OPEN_PINS = [n for n, defect in enumerate(IO_DEFECTS, 1) if defect[3] in (".sclk     ()", ".I(led_d), .O(led_p), .OEN(6'h20)")]
assert len(OPEN_PINS) == 2


def iotest(folder, number):
    """The iotest build, or a copy with a defect. A copy needs its own folder."""
    work = os.path.join(folder, "iotest%d" % number)
    os.makedirs(work)
    rtl = ["iotest_top.v"] + SYSTEM
    names = rtl + run_cpu_tests.BOARD + PARTS
    expected, *changed = IO_DEFECTS[number - 1] if number else ([], "", "", "")
    for name in names:
        with open(os.path.join(HERE, "rtl", name) if name in rtl
                  else os.path.join(run_cpu_tests.SRC, name)) as fp:
            text = fp.read()
        if name == changed[0]:
            if text.count(changed[1]) != 1:
                return False, "defect %d does not fit %s" % (number, name)
            text = text.replace(*changed[1:])
        with open(os.path.join(work, name), "w") as fp:
            fp.write(text)
    math_asm.main(["--init", work])         # the library of the math unit
    prims = os.path.join(TB, "gowin_prims_sim.v")
    rom = "=\"../build/iotest.txt\""
    if number and number not in OPEN_PINS and fast_build.has_msvc():
        # Verilator looks for a source in the -I folders first, so the files without the defect
        # must not be in one of them.
        for path in glob.glob(os.path.join(run_cpu_tests.SRC, "*.vinc")):
            shutil.copy(path, work)
        command = [fast_bench(work, "tb_iotest", [prims, *names], folder, *IO_DEFINES, "-GROM" + rom)]
    else:
        subprocess.run(["iverilog", "-g2012", "-DTANG_NANO", "-DRGB_LED", *IO_DEFINES, "-I", run_cpu_tests.SRC, "-s", "tb_iotest",
                        "-Ptb_iotest.ROM" + rom, "-o", "io.vvp",
                        os.path.join(TB, "tb_iotest.v"), prims] + names, cwd=work, check=True)
        command = ["vvp", "-n", "io.vvp"]
    subprocess.run(command, cwd=work, capture_output=True, text=True)
    with open(os.path.join(work, "iotest_out.txt"), encoding="latin-1", newline="") as fp:
        text = fp.read()
    lines = []
    failed = iotest_board.judge(text, 95, 3, FILL, ROUNDS, JOBS, lines.append)
    if number:
        return failed == expected, "defect %d: groups %s fail" % (number, failed)
    return not failed, "15 of 15 groups right" if not failed else " | ".join(lines)


def clock_report():
    """build.py must stop when nextpnr did not check the clock of the design."""
    line = "Info: Max frequency for clock %14s: 80.00 MHz (PASS at %.2f MHz)\n"
    fast = build.CPU_CLOCK / 1e6
    logs = [("system", [27], [fast], True), ("iotest", [], [fast], True), ("system", [], [27], False),
            ("cputest", [], [27], True), ("cputest", [], [], False), ("monitor", [], [27, 64.8], True),
            ("monitor", [], [27, 27], False), ("monitor", [], [27], False), ("hdmitest", [], [27, 64.8], True),
            ("hdmitest", [], [27, 27], False)]
    wrong = []
    for name, before, after, right in logs:     # before: the report before the routing
        log = "".join(line % ("'clk%d'" % n, f) for needs in (before, after) for n, f in enumerate(needs))
        try:
            good = [n for _, n in build.clock_report(name, log)] == after
        except RuntimeError:
            good = False
        if good != right:
            wrong.append("%s with %s" % (name, after))
    try:
        build.clock_report("system", "Warning: get_nets argument 'x' matched no objects.\n" + line % ("'clk'", fast))
        wrong.append("a limit without a clock")
    except RuntimeError:
        pass
    return not wrong, "a lost limit in the .sdc file stops the build" if not wrong else "; ".join(wrong)


# text in the output of tb_times, file, text, damaged text
TIME_DEFECTS = [
    ("CPU clock, MHz", "cpu_clock.v", "/ 13500000 - 1", "/ 13500000"),
    ("VCO 500 to 1250 MHz", "cpu_clock.v", "(16)", "(32)"),
    ("the CPU is in reset", "tang20k_system.v", "(~(s1_sync[1] || reset))", "(~s1_sync[1])"),
    ("reset ends at an edge", "cpu_clock.v", "assign reset = unlocked[1];", "assign reset = !locked;"),
    ("UART baud rate", "tang20k_system.v", "(CLOCK + 57600) / 115200", "234"),
    ("SD clock while the card starts, ns", "sd_cache.v", "SLOW = CLOCK / 200000 + 2", "SLOW = 62"),
    ("time for the answer of the card", "sd_cache.v", "(CLOCK + 24999999) / 25000000", "2"),
    ("pitch of the note", "peripherals.v", "assign tone_step = phase < 12000;", "assign tone_step = 1;"),
    ("LED high time", "tang20k_system.v", "ws2812 #(.CLOCK (CLOCK))", "ws2812"),
]


def times(folder, number):
    """tb_times with the system design, or with a copy of it that has a defect."""
    work = os.path.join(folder, "times%d" % number)
    os.makedirs(work)
    rtl = ["tang20k_top.v"] + SYSTEM
    names = rtl + run_cpu_tests.BOARD + PARTS
    expected, *changed = TIME_DEFECTS[number - 1] if number else ("", "", "", "")
    for name in names:
        text = run_cpu_tests.read(os.path.join(HERE, "rtl" if name in rtl else run_cpu_tests.SRC, name))
        if name == changed[0]:
            if text.count(changed[1]) != 1:
                return False, "defect %s does not fit %s" % (expected, name)
            text = text.replace(*changed[1:])
        run_cpu_tests.write(os.path.join(work, name), text)
    build.assemble(os.path.join(TB, "tb_times.asm"), os.path.join(work, "times"))
    math_asm.main(["--init", work])
    hex_file(os.path.join(work, "times_sd.txt"), bytes((a * 29 + (a >> 8) * 7 + 53) & 255 for a in range(97 * 512)))
    subprocess.run(["iverilog", "-g2012", "-DTANG_NANO", "-DRGB_LED", *SYSTEM_DEFINES, "-I", run_cpu_tests.SRC, "-s", "tb_times",
                    "-o", "times.vvp"] + [os.path.join(TB, name) for name in (
                        "tb_times.v", "gowin_prims_sim.v", "sd_card_model.v")] + names, cwd=work, check=True)
    out = simulate(work, "times.vvp")
    if number:
        found = re.search("FAIL: [^\n]*" + re.escape(expected), out) is not None and "ALL TESTS PASSED" not in out
        return found, "defect in %s: %s %s" % (changed[0], expected, "is found" if found else "is NOT found")
    with open(os.path.join(HERE, "tang20k.sdc")) as fp:
        limit = float(re.search(r"-name clk_cpu -period ([\d.]+)", fp.read()).group(1))
    if abs(limit * build.CPU_CLOCK / 1e9 - 1) > 0.0001:
        return False, "the clock in tang20k.sdc is %.3f MHz" % (1e3 / limit)
    passed = "tb_times: ALL TESTS PASSED" in out
    return passed, " | ".join(re.findall("INFO: (.*)", out)) if passed else out[-1500:]


def main():
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__)
    with tempfile.TemporaryDirectory() as folder:
        os.makedirs(os.path.join(folder, "build"))
        run_cpu_tests.SRC = os.path.join(folder, "src")
        run_cpu_tests.prepare_sources()
        for name in RTL + ["cputest_memory_bus.v", "sst_memory_bus.v"]:
            shutil.copy(os.path.join(HERE, "rtl", name), run_cpu_tests.SRC)
        code = board.ramtest_image(0x0400, 1, 0xA5)
        hex_file(os.path.join(folder, "build", "ramtest.txt"), bytes(code) + bytes(1024 - len(code)))
        with open(os.path.join(HERE, "asm", "irqtest.asm")) as fp:
            hex_file(os.path.join(folder, "build", "irqtest.txt"), board.assemble(fp.read(), 65536))
        with open(os.path.join(folder, "build", "iotest.asm"), "w") as fp:
            fp.write(build.iotest_source(95, 13400, 3, FILL, ROUNDS, JOBS))
        build.assemble(os.path.join(folder, "build", "iotest.asm"), os.path.join(folder, "build", "iotest"))
        plain = {b: compile_bench(folder, b, "cputest_memory_bus.v")
                 for b in ("tb_cputest", "tb_ramtest", "tb_irqtest")}
        split_xfe = compile_bench(folder, "tb_irqtest", "cputest_memory_bus.v", "defect", [IRQ_DEFECT])
        vectors = new_vectors(folder, sys.argv[1])
        # The tools run here on tb_link: its clock for sleep, and no output for each group.
        board.time = types.SimpleNamespace(time=SimLink.time, sleep=SimLink.sleep)
        board.print = singlestep_board.print = lambda *args, **kwargs: None

        def bench(name, *args, vvp=None):
            out = simulate(folder, vvp or plain[name], *args)
            lines = [x for x in out.splitlines() if x.startswith(("mode", "pass", "FAIL"))]
            return name + ": ALL TESTS PASSED" in out, " | ".join(lines)

        def irq_test(mode, kind, defect=False):
            first, count = (XFE_DELAY[mode], 20) if kind == 3 else (300, 2)
            ok, note = bench("tb_irqtest", "+mode=%d" % mode, "+kind=%d" % kind, "+first=%d" % first,
                             "+last=%d" % (first + count - 1), vvp=split_xfe if defect else None)
            return ok != defect, ("defect IRQ splits 42 FB: " if defect else "") + note

        jobs = [("tb_cputest", lambda: bench("tb_cputest")),
                ("tb_ramtest", lambda: bench("tb_ramtest")),
                ("tb_sst", lambda: sst(folder, sys.argv[1]))]
        jobs += [("test_led", lambda s=s: led_tools(s)) for s in (False, True)]
        jobs += [("tb_ws2812", lambda n=n: ws2812(folder, n)) for n in range(len(LED_DEFECTS) + 1)]
        jobs += [("tb_ws2812", lambda: ws2812(folder, 0, 27000000))]
        jobs += [("build.py", clock_report)]
        jobs += [("tb_times", lambda n=n: times(folder, n)) for n in range(len(TIME_DEFECTS) + 1)]
        jobs += [("tb_iotest", lambda n=n: iotest(folder, n)) for n in range(len(IO_DEFECTS) + 1)]
        jobs += [("tb_irqtest", lambda m=m, k=k: irq_test(m, k)) for m in range(4) for k in range(4)]
        jobs += [("tb_irqtest", lambda m=m: irq_test(m, 3, True)) for m in range(4)]
        jobs += [("vectors", lambda: python_model(sys.argv[1]))]
        jobs += [("tb_link", lambda b=b: tb_link(folder, b, vectors, -1)) for b in ("cputest", "sst")]
        jobs += [("tb_link", lambda n=n: tb_link(folder, CPU_DEFECTS[n][0], vectors, n))
                 for n in range(len(CPU_DEFECTS))]
        jobs = [job for job in jobs if "".join(sys.argv[2:]) in job[0]]
        if not jobs:
            sys.exit("no bench has such a name")
        failed = 0
        with Pool(8) as pool:
            for (name, _), (ok, note) in zip(jobs, pool.map(lambda j: j[1](), jobs)):
                failed += not ok
                print("%s  %-11s %s" % ("PASS" if ok else "FAIL", name, note), flush=True)
    print("%d failed" % failed if failed else "all benches passed")
    return failed


if __name__ == "__main__":
    sys.exit(main())
