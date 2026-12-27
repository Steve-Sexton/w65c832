#!/usr/bin/env python3
"""tools/math_board.py on the simulated monitor design: the real CPU, the bus, the math unit and its interrupt.

  python run_math_board_tb.py            the design, and planted defects that must be found
  python run_math_board_tb.py <text>     only jobs with this text in their line

Needs Verilator (OSS CAD Suite), g++ (or SST_GXX) and naken_asm (or NAKEN_ASM), as run_lcd_tb.py. Works in
tb/build/mathboard and deletes it after a pass.
"""
import os
import shutil
import subprocess
import sys

sys.dont_write_bytecode = True
TB = os.path.dirname(os.path.abspath(__file__))
HERE = os.path.dirname(TB)
WORK = os.path.join(TB, "build", "mathboard")
sys.path[:0] = [HERE, os.path.join(HERE, "tools"), TB]
import run_cpu_tests  # noqa: E402
import run_monitor_tb  # noqa: E402
from sim_link import verilate  # noqa: E402
from slots import Pool  # noqa: E402

BUS, SYSTEM = "rtl/monitor_memory_bus.v", "rtl/monitor_system.v"
JOBS = [
    ("the design", None),
    ("defect: the CPU does not wait for the unit", (BUS, "  || math_halt ", "  || 1'b0 ")),
    ("defect: the interrupt does not come to the CPU", (SYSTEM, "wire cpu_irq = irq || math_irq;", "wire cpu_irq = irq;")),
    ("defect: the program does not see that it was S1", (SYSTEM, "button_0 && !(button_served && !mode_system)", "button_0")),
    ("defect: each interrupt looks like S1", (SYSTEM, "button_served <= irq;", "button_served <= 1;")),
]


def run(number, change):
    exe = verilate(run_monitor_tb.monitor_folder(number, run_monitor_tb.DEMO, change))
    result = subprocess.run([sys.executable, "-B", os.path.join(HERE, "tools", "math_board.py"), "--sim", os.path.dirname(exe)],
                            capture_output=True, text=True)
    return result.returncode, result.stdout.strip().split("\n"), result.stderr[-300:]


def main():
    jobs = [job for job in JOBS if " ".join(sys.argv[1:]) in job[0]]
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_monitor_tb.WORK = WORK
    run_cpu_tests.SRC = os.path.join(WORK, "cpu")
    run_cpu_tests.prepare_sources()
    failures = 0
    with Pool(2) as pool:
        for (name, change), (code, lines, error) in zip(jobs, pool.map(lambda job: run(*job), [(n, job[1]) for n, job in enumerate(jobs)])):
            found = [line for line in lines if " FAIL: " in line]
            good = lines[-1] == "5 of 5 tests passed" if change is None else bool(found)
            failures += not good
            print("%s %s: %s" % ("PASS" if good else "FAIL", name, (found or lines[-1:])[0][:150] if lines != [""] else error), flush=True)
    print("%d of %d jobs passed" % (len(jobs) - failures, len(jobs)))
    if not failures:
        shutil.rmtree(WORK)
    return 1 if failures or not jobs else 0


if __name__ == "__main__":
    sys.exit(main())
