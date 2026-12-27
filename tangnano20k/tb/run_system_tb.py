#!/usr/bin/env python3
"""The math test of tools/selftest_board.py on the simulated system design: the real CPU, src/memory_bus.v, the
math unit with its wait and its interrupt, and the multiplier at 0x8020, with the program of the ROM.

  python run_system_tb.py            the design, and planted defects that must be found
  python run_system_tb.py <text>     only jobs with this text in their line

S1 resets the CPU while the unit works. Then the test must pass again. The program is asm/selftest.asm with shorter
pauses. Verilator shows a signal that nobody set as 0. For such a signal, run_board_tb.py runs iotest in Icarus Verilog.

Needs Verilator (OSS CAD Suite), MSVC and naken_asm (or NAKEN_ASM). Works in tb/build/system and deletes it after a pass.
"""
import os
import shutil
import subprocess
import sys

sys.dont_write_bytecode = True
TB = os.path.dirname(os.path.abspath(__file__))
HERE = os.path.dirname(TB)
WORK = os.path.join(TB, "build", "system")
sys.path[:0] = [HERE, os.path.join(HERE, "tools"), TB]
import build  # noqa: E402
import fast_build  # noqa: E402
import math_asm  # noqa: E402
import run_cpu_tests  # noqa: E402
import selftest_board  # noqa: E402
from sim_link import SimLink  # noqa: E402
from slots import Pool  # noqa: E402

RTL = ["tang20k_system.v", "ws2812.v", "serial.v"]
SOURCES = RTL + run_cpu_tests.BOARD + ["sd_cache.v", "math_unit.v"]
DEFINES = (build.DEFINES + build.MORE_DEFINES["system"]).replace(" -Ibuild", "").split()
# Shorter pauses in the program: they are for a person and for the USB chip.
PAUSES = [("TICK_DELAY equ 321000", "TICK_DELAY equ 3000"), ("GAP_DELAY  equ 2520", "GAP_DELAY  equ 4"),
          ("  ldy.l #187500", "  ldy.l #300")]
PATIENCE = 25               # seconds without an answer
BUS, UNIT, MULTIPLIER = "memory_bus.v", "math_unit.v", "multiplier.v"
# what is wrong, file, text, damaged text
DEFECTS = [
    ("the CPU does not wait for the unit", BUS, "  || math_halt ", "  || 1'b0 "),
    ("halt has a register, but not its inside: RP has moved", BUS, "  || math_halt ", "  || math_late "),
    ("the register for halt stays 0", UNIT, "can_wait <= enable && !never_waits;", "can_wait <= 0;"),
    ("the interrupt does not come to the CPU", "tang20k_system.v", "irq_sync[1] || math_irq", "irq_sync[1]"),
    ("a bit of the matrix product", UNIT, "sum <= sum + product;", "sum <= sum + (product & ~(64'd1 << 40));"),
    ("a CPU write reaches the library", UNIT, "auto_page && !write_enable", "auto_page || write_enable"),
    ("the operands of 0x8020 have a sign", MULTIPLIER, "product <= a * b;", "product <= $signed(a) * $signed(b);"),
    ("the product of 0x8020 is 2 clocks late", MULTIPLIER, "reg [63:0] product = 0;\nalways @(posedge clk) product <= a * b;",
     "reg [63:0] product = 0;\nreg [127:0] late = 0;\nalways @(posedge clk) { product, late } <= { late, { 32'd0, a } * b };"),
    ("the product of 0x8020 is 3 clocks late", MULTIPLIER, "reg [63:0] product = 0;\nalways @(posedge clk) product <= a * b;",
     "reg [63:0] product = 0;\nreg [191:0] late = 0;\nalways @(posedge clk) { product, late } <= { late, { 32'd0, a } * b };"),
    ("the product of 0x8020 is 4 clocks late", MULTIPLIER, "reg [63:0] product = 0;\nalways @(posedge clk) product <= a * b;",
     "reg [63:0] product = 0;\nreg [255:0] late = 0;\nalways @(posedge clk) { product, late } <= { late, { 32'd0, a } * b };"),
    ("the product of 0x8020 is 5 clocks late", MULTIPLIER, "reg [63:0] product = 0;\nalways @(posedge clk) product <= a * b;",
     "reg [63:0] product = 0;\nreg [319:0] late = 0;\nalways @(posedge clk) { product, late } <= { late, { 32'd0, a } * b };"),
    ("the product of 0x8020 is 6 clocks late", MULTIPLIER, "reg [63:0] product = 0;\nalways @(posedge clk) product <= a * b;",
     "reg [63:0] product = 0;\nreg [383:0] late = 0;\nalways @(posedge clk) { product, late } <= { late, { 32'd0, a } * b };"),
    ("the product of 0x8020 is 7 clocks late", MULTIPLIER, "reg [63:0] product = 0;\nalways @(posedge clk) product <= a * b;",
     "reg [63:0] product = 0;\nreg [447:0] late = 0;\nalways @(posedge clk) { product, late } <= { late, { 32'd0, a } * b };"),
    ("the product of 0x8020 is 8 clocks late", MULTIPLIER, "reg [63:0] product = 0;\nalways @(posedge clk) product <= a * b;",
     "reg [63:0] product = 0;\nreg [511:0] late = 0;\nalways @(posedge clk) { product, late } <= { late, { 32'd0, a } * b };"),
]
EXTRA = {"halt has a register, but not its inside: RP has moved": ("wire math_halt;", "wire math_halt;\nreg math_late = 0;\nalways @(posedge raw_clk) math_late <= math_halt;")}


def prepare(number, defect):
    work = os.path.join(WORK, str(number))
    os.makedirs(work)
    changes = [defect[1:]] if defect else []
    if defect and defect[0] in EXTRA:
        changes.append((defect[1], *EXTRA[defect[0]]))
    for name in SOURCES:
        text = run_cpu_tests.read(os.path.join(HERE, "rtl", name) if name in RTL else os.path.join(run_cpu_tests.SRC, name))
        for file, old, new in changes:
            if file == name:
                assert text.count(old) == 1, (name, old)
                text = text.replace(old, new)
        run_cpu_tests.write(os.path.join(work, name), text)
    for name in os.listdir(run_cpu_tests.SRC):
        if name.endswith(".vinc"):
            shutil.copy(os.path.join(run_cpu_tests.SRC, name), work)
    shutil.copy(os.path.join(TB, "tb_system.v"), work)
    shutil.copy(os.path.join(WORK, "rom.txt"), work)
    math_asm.main(["--init", work])
    return work


def run(number, defect):
    work = prepare(number, defect)
    out = fast_build.compile_bench(work, "tb_system", ["tb_system.v", *SOURCES], [*DEFINES, "-I."], WORK)
    link, lines = SimLink(out), []

    def check(name, ok):
        lines.append(("" if ok else "wrong: ") + name)
        return ok

    try:
        if not selftest_board.wait_for(link, rb"ALL 5 TESTS PASSED\r\n", PATIENCE):
            return ["wrong: the self test does not pass"]
        selftest_board.math_test(link, 0, check, 7, number, PATIENCE)
        if not lines[-1].startswith("wrong"):
            # A new job, and S1 while it runs. The program starts again, and the unit must not hold it.
            numbers = selftest_board.words_of([1000] + selftest_board.math_numbers(selftest_board.random.Random(1)))
            link.write(b"\x02")
            selftest_board.wait_for(link, rb"ready\n", PATIENCE)
            link.write(numbers)
            selftest_board.wait_for(link, rb"bytes \w+ sum \w+\r\n", PATIENCE)
            link.write(b"\x01")
            for clocks in (30011, 200):
                link._send(3, clocks)
                link.buttons(1, 0)
                link._send(3, 300)
                link.buttons(0, 0)
            check("the program starts again after S1", bool(selftest_board.wait_for(link, rb"ALL 5 TESTS PASSED\r\n", PATIENCE)))
            selftest_board.math_test(link, 0, check, 2, number + 100, PATIENCE)
    finally:
        link.end()
    return lines


def main():
    jobs = [("the design", None)] + [("defect: " + defect[0], defect) for defect in DEFECTS]
    jobs = [(n, *job) for n, job in enumerate(jobs) if " ".join(sys.argv[1:]) in job[0]]
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_cpu_tests.SRC = os.path.join(WORK, "cpu")
    run_cpu_tests.prepare_sources()
    text = run_cpu_tests.read(os.path.join(HERE, "asm", "selftest.asm"))
    for old, new in PAUSES:
        assert text.count(old) == 1, old
        text = text.replace(old, new)
    run_cpu_tests.write(os.path.join(WORK, "rom.asm"), text)
    build.assemble(os.path.join(WORK, "rom.asm"), os.path.join(WORK, "rom"))
    failures = 0
    with Pool(2) as pool:
        for (_, name, defect), lines in zip(jobs, pool.map(lambda job: run(job[0], job[2]), jobs)):
            found = [line for line in lines if line.startswith("wrong")]
            good = bool(found) if defect else not found
            failures += not good
            print("%s %s: %s" % ("PASS" if good else "FAIL", name, (found or ["; ".join(lines)])[0][:260]), flush=True)
    print("%d of %d jobs passed" % (len(jobs) - failures, len(jobs)))
    if not failures:
        shutil.rmtree(WORK)
    return 1 if failures or not jobs else 0


if __name__ == "__main__":
    sys.exit(main())
