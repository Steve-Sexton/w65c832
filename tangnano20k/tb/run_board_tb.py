#!/usr/bin/env python3
"""Simulate the two test builds for the board the way the PC uses them.

  python run_board_tb.py <SingleStepTests/65816/v1 folder>

  tb_cputest   serial link of the CPU test build: load, run, stop, read back
  tb_ramtest   asm/ramtest.asm, also with planted errors
  tb_irqtest   asm/irqtest.asm in the 4 CPU modes, IRQ, NMI and masked IRQ
  tb_sst       single step build with vectors from 28 files, and damaged ones
  tb_iotest    whole design with SD card model, SPI, speaker; also with 14
               defects, each of which must fail its own group and no other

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
                                                ("cputest_top.v", memory, "serial.v")]
    subprocess.run(["iverilog", "-g2012", "-DTANG_NANO", "-I.", "-s", bench, "-o", out]
                   + files + run_cpu_tests.CPU, cwd=run_cpu_tests.SRC, check=True)
    return out


def simulate(folder, vvp, *args):
    return subprocess.run(["vvp", "-n", vvp] + list(args), cwd=folder, capture_output=True,
                          text=True).stdout


def hex_file(path, data):
    with open(path, "w") as fp:
        fp.write("".join("%02x\n" % b for b in data))


def sst(folder, vectors):
    tests = [t for t in singlestep_board.sst_tests(vectors, 1, 5) if t.op not in (0x44, 0x54)][::18]
    packets = [singlestep_board.packet(t) for t in tests]
    with open(os.path.join(folder, "build", "sst_in.txt"), "w") as fp:
        for data, addresses in packets:
            fp.write("".join("%03x\n" % b for b in data))
            fp.write("%03x\n" % (0x100 | 22 + len(addresses)))     # wait for this many bytes
        fp.write("200\n")
    simulate(folder, compile_bench(folder, "tb_sst", "sst_memory_bus.v"))
    with open(os.path.join(folder, "build", "sst_out.txt")) as fp:
        # The log of a test that stops (WAI, STP) was never written: x.
        answer = bytes(int(x, 16) if "x" not in x else 0 for x in fp.read().split())
    good = caught = at = 0
    for t, (_, addresses) in zip(tests, packets):
        part = answer[at:at + 22 + len(addresses)]
        at += len(part)
        if len(part) != 22 + len(addresses):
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


# groups that must fail, file, text, damaged text
IO_DEFECTS = [
    ([1], "peripherals.v", "(spi_tx_buffer_0),", "(spi_tx_buffer_0 & 8'h7f),"),
    ([2], "peripherals.v", "speaker_value_m <= ~speaker_toggle", "speaker_value_m <= speaker_toggle"),
    ([2], "peripherals.v", "speaker_value_m <= ~speaker_toggle", "speaker_value_m <= 0"),
    ([3], "sd_card.v", "<= address[23:16]", "<= { 1'b0, address[22:16] }"),
    ([3], "sd_card.v", "current_page == { 1'b0, page }", "{ current_page[15], current_page[13:0] } == page[13:0]"),
    ([4], "sd_card.v", "load_count <= load_count + 1", "load_count <= load_count + 2"),
    ([5], "iotest_top.v", "(a[7:0] & a[15:8])", "(a[7:0] & a[15:8]) + (a == 24'h123700)"),
    ([6], "w65c832.v", "16'hfffa, 16'hffea, 16'hffda", "16'hfffa, 16'hffe8, 16'hffda"),
    ([6], "w65c832.v", "flags[FLAG_E8] <= flag_c;", "flags[FLAG_E8] <= flag_c || (!flag_v && !is_emulation_8);"),
    ([3, 4, 5, 6, 7, 9], "sd_card.v", "8'h95", "8'h00"),
    ([8], "peripherals.v", ".sclk     (spi_clk_0)", ".sclk     ()"),
    ([8], "spi.v", "assign step = divisor == 0 ||", "assign step = 1 ||"),
    ([9], "tang20k_top.v", "~{ ~sd_dat3, ioport }", "~{ ~sd_dat3, ioport[4:2], ioport[0], ioport[1] }"),
    ([9], "iotest_top.v", ".I(led_d),        .O(led_p),            .OEN(1'b0)", ".I(led_d), .O(led_p), .OEN(6'h20)"),
]


def iotest(folder, number):
    """The iotest build, or a copy with a defect. A copy needs its own folder."""
    work = os.path.join(folder, "iotest%d" % number)
    os.makedirs(work)
    names = ["iotest_top.v", "tang20k_top.v"] + run_cpu_tests.BOARD
    expected, *changed = IO_DEFECTS[number - 1] if number else ([], "", "", "")
    for name in names:
        with open(os.path.join(HERE, "rtl", name) if name in names[:2]
                  else os.path.join(run_cpu_tests.SRC, name)) as fp:
            text = fp.read()
        if name == changed[0]:
            if text.count(changed[1]) != 1:
                return False, "defect %d does not fit %s" % (number, name)
            text = text.replace(*changed[1:])
        with open(os.path.join(work, name), "w") as fp:
            fp.write(text)
    subprocess.run(["iverilog", "-g2012", "-DTANG_NANO", "-I", run_cpu_tests.SRC, "-s", "tb_iotest",
                    "-Ptb_iotest.ROM=\"../build/iotest.txt\"", "-o", "io.vvp",
                    os.path.join(TB, "tb_iotest.v")] + names, cwd=work, check=True)
    simulate(work, "io.vvp")
    with open(os.path.join(work, "iotest_out.txt"), encoding="latin-1", newline="") as fp:
        text = fp.read()
    lines = []
    failed = iotest_board.judge(text, 95, 3, lines.append)
    if number:
        return failed == expected, "defect %d: groups %s fail" % (number, failed)
    return not failed, "10 of 10 groups right" if not failed else " | ".join(lines)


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
