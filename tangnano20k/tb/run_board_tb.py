#!/usr/bin/env python3
"""Simulate the two test builds for the board the way the PC uses them.

  python run_board_tb.py <SingleStepTests/65816/v1 folder>

  tb_cputest   serial link of the CPU test build: load, run, stop, read back
  tb_ramtest   asm/ramtest.asm, also with planted errors
  tb_irqtest   asm/irqtest.asm in the 4 CPU modes, IRQ, NMI and masked IRQ
  tb_sst       single step build with vectors from 28 files, mode switches, and damaged ones
  test_led     color LED logic of the PC tools with a fake link; also with GREEN
               and RED swapped, which must fail
  tb_ws2812    color LED driver against the WS2812B times; also with 6 defects
  tb_iotest    whole design with SD card model, SPI, speaker, color LED; also
               with 18 defects, each of which must fail its own groups and no other

Works in a temporary folder and deletes it.
"""
import os
import subprocess
import sys
import tempfile
import types
from concurrent.futures import ThreadPoolExecutor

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
import iotest_board  # noqa: E402
import run_cpu_tests  # noqa: E402
import singlestep_board  # noqa: E402


def compile_bench(folder, bench, memory):
    out = os.path.join(folder, bench + ".vvp")
    files = [os.path.join(TB, bench + ".v")] + [os.path.join(HERE, "rtl", f) for f in
                                                ("cputest_top.v", memory, "serial.v", "ws2812.v")]
    subprocess.run(["iverilog", "-g2012", "-DTANG_NANO", "-DRGB_LED", "-I.", "-s", bench, "-o", out]
                   + files + run_cpu_tests.CPU, cwd=run_cpu_tests.SRC, check=True)
    return out


def simulate(folder, vvp, *args):
    return subprocess.run(["vvp", "-n", vvp] + list(args), cwd=folder, capture_output=True,
                          text=True).stdout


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


def ws2812(folder, number):
    """tb_ws2812 with the driver, or with a copy of it that has a defect."""
    with open(os.path.join(HERE, "rtl", "ws2812.v")) as fp:
        text = fp.read()
    name = "none"
    if number:
        name, old, new = LED_DEFECTS[number - 1]
        if text.count(old) != 1:
            return False, "defect %d does not fit ws2812.v" % number
        text = text.replace(old, new)
    path = os.path.join(folder, "ws2812_%d.v" % number)
    with open(path, "w") as fp:
        fp.write(text)
    vvp = os.path.join(folder, "ws2812_%d.vvp" % number)
    subprocess.run(["iverilog", "-g2012", "-s", "tb_ws2812", "-o", vvp,
                    os.path.join(TB, "tb_ws2812.v"), path], check=True)
    out = simulate(folder, vvp)
    passed = "tb_ws2812: ALL TESTS PASSED" in out
    if number:
        return not passed and "FAIL" in out, "defect %s: %s" % (name, "NOT found" if passed else "found")
    return passed, "timing, bit order, color held in a frame" if passed else out[-600:]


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
    tests = [t for t in singlestep_board.sst_tests(vectors, 1, 5) if t.op not in (0x44, 0x54)][::18]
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


# groups that must fail, file, text, damaged text. Group 11 also fails when the
# program sees an SPI error (red LED) or does not get to the end.
IO_DEFECTS = [
    ([1, 11], "peripherals.v", "(spi_tx_buffer_0),", "(spi_tx_buffer_0 & 8'h7f),"),
    ([2], "peripherals.v", "speaker_value_m <= ~speaker_toggle", "speaker_value_m <= speaker_toggle"),
    ([2], "peripherals.v", "speaker_value_m <= ~speaker_toggle", "speaker_value_m <= 0"),
    ([3], "sd_card.v", "<= address[23:16]", "<= { 1'b0, address[22:16] }"),
    ([3], "sd_card.v", "current_page == { 1'b0, page }", "{ current_page[15], current_page[13:0] } == page[13:0]"),
    ([4], "sd_card.v", "load_count <= load_count + 1", "load_count <= load_count + 2"),
    ([5], "iotest_top.v", "(a[7:0] & a[15:8])", "(a[7:0] & a[15:8]) + (a == 24'h123700)"),
    ([6], "w65c832.v", "16'hfffa, 16'hffea, 16'hffda", "16'hfffa, 16'hffe8, 16'hffda"),
    ([6], "w65c832.v", "flags[FLAG_E8] <= flag_c;", "flags[FLAG_E8] <= flag_c || (!flag_v && !is_emulation_8);"),
    ([3, 4, 5, 6, 7, 9, 11], "sd_card.v", "8'h95", "8'h00"),
    ([8], "peripherals.v", ".sclk     (spi_clk_0)", ".sclk     ()"),
    ([8], "spi.v", "assign step = divisor == 0 ||", "assign step = 1 ||"),
    ([9], "tang20k_top.v", "~{ ~sd_dat3, ioport }", "~{ ~sd_dat3, ioport[4:2], ioport[0], ioport[1] }"),
    ([9], "iotest_top.v", ".I(led_d),        .O(led_p),            .OEN(1'b0)", ".I(led_d), .O(led_p), .OEN(6'h20)"),
    # color LED: red and green swapped, bit order, timing, a register that reads wrong
    ([11], "ws2812.v", "{ rgb[15:8], rgb[23:16], rgb[7:0] }", "rgb"),
    ([11], "ws2812.v", "shift <= shift << 1;", "shift <= shift >> 1;"),
    ([11], "ws2812.v", "T0_HIGH = 11", "T0_HIGH = 5"),
    ([11], "peripherals.v", "data_out <= rgb_value[15:8];", "data_out <= rgb_value[23:16];"),
]


def iotest(folder, number):
    """The iotest build, or a copy with a defect. A copy needs its own folder."""
    work = os.path.join(folder, "iotest%d" % number)
    os.makedirs(work)
    rtl = ["iotest_top.v", "tang20k_top.v", "ws2812.v"]
    names = rtl + run_cpu_tests.BOARD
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
    subprocess.run(["iverilog", "-g2012", "-DTANG_NANO", "-DRGB_LED", "-I", run_cpu_tests.SRC, "-s", "tb_iotest",
                    "-Ptb_iotest.ROM=\"../build/iotest.txt\"", "-o", "io.vvp",
                    os.path.join(TB, "tb_iotest.v")] + names, cwd=work, check=True)
    simulate(work, "io.vvp")
    with open(os.path.join(work, "iotest_out.txt"), encoding="latin-1", newline="") as fp:
        text = fp.read()
    lines = []
    failed = iotest_board.judge(text, 95, 3, lines.append)
    if number:
        return failed == expected, "defect %d: groups %s fail" % (number, failed)
    return not failed, "11 of 11 groups right" if not failed else " | ".join(lines)


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    with tempfile.TemporaryDirectory() as folder:
        os.makedirs(os.path.join(folder, "build"))
        run_cpu_tests.SRC = os.path.join(folder, "src")
        run_cpu_tests.prepare_sources()
        code = board.ramtest_image(0x0400, 1, 0xA5)
        hex_file(os.path.join(folder, "build", "ramtest.txt"), bytes(code) + bytes(1024 - len(code)))
        with open(os.path.join(HERE, "asm", "irqtest.asm")) as fp:
            hex_file(os.path.join(folder, "build", "irqtest.txt"), board.assemble(fp.read(), 65536))
        with open(os.path.join(folder, "build", "iotest.asm"), "w") as fp:
            fp.write(build.iotest_source(95, 5000, 3))
        build.assemble(os.path.join(folder, "build", "iotest.asm"), os.path.join(folder, "build", "iotest"))
        plain = {b: compile_bench(folder, b, "cputest_memory_bus.v")
                 for b in ("tb_cputest", "tb_ramtest", "tb_irqtest")}

        def bench(name, *args):
            out = simulate(folder, plain[name], *args)
            lines = [x for x in out.splitlines() if x.startswith(("mode", "pass", "FAIL"))]
            return name + ": ALL TESTS PASSED" in out, " | ".join(lines)

        jobs = [("tb_cputest", lambda: bench("tb_cputest")),
                ("tb_ramtest", lambda: bench("tb_ramtest")),
                ("tb_sst", lambda: sst(folder, sys.argv[1]))]
        jobs += [("test_led", lambda s=s: led_tools(s)) for s in (False, True)]
        jobs += [("tb_ws2812", lambda n=n: ws2812(folder, n)) for n in range(len(LED_DEFECTS) + 1)]
        jobs += [("tb_iotest", lambda n=n: iotest(folder, n)) for n in range(len(IO_DEFECTS) + 1)]
        jobs += [("tb_irqtest", lambda m=m, k=k: bench("tb_irqtest", "+mode=%d" % m, "+kind=%d" % k,
                                                       "+first=300", "+last=301"))
                 for m in range(4) for k in range(3)]
        failed = 0
        with ThreadPoolExecutor(6) as pool:
            for (name, _), (ok, note) in zip(jobs, pool.map(lambda j: j[1](), jobs)):
                failed += not ok
                print("%s  %-11s %s" % ("PASS" if ok else "FAIL", name, note), flush=True)
    print("%d failed" % failed if failed else "all benches passed")
    return failed


if __name__ == "__main__":
    sys.exit(main())
