#!/usr/bin/env python3
"""Run all tests and proofs of docs/testing.md that need no board, side by side.

  python tb/run_all.py --zip <snes-tests.zip> [--vectors <SingleStepTests/65816/v1>]
  python tb/run_all.py --list                  the commands, without running them
  python tb/run_all.py --only link,formal ...  only these
  python tb/run_all.py --slots 6 ...           at most 6 jobs at the same time

Each runner checks the same as when it runs alone. All runners share one count of slots, see
slots.py: the threads of the PC if --slots is not there. The output of each runner goes to
tb/build/logs/<name>.txt, which stays after the run.

Exit code 0 only if every command of the list ran and passed.
"""
import argparse
import os
import subprocess
import sys
import tempfile
import threading
import time

import slots

TB = os.path.dirname(os.path.abspath(__file__))
HERE = os.path.dirname(TB)
LOGS = os.path.join(TB, "build", "logs")
VECTORS = os.path.join(HERE, "..", "..", "SingleStepTests", "65816", "v1")


def commands(vectors, archive):
    """Name -> commands, one after the other: they use the same folder. The ones with the
    longest single jobs come first."""
    sst, snes = ["tb/singlestep/run.py", "--vectors", vectors], ["tb/snescpu/run.py", "--zip", archive]
    return {
        "monitor": [["tb/run_monitor_tb.py"]],
        "lcd": [["tb/run_lcd_tb.py"]],
        "link": [["tb/run_link_tb.py"]],
        "cpu": [["tb/run_cpu_tests.py"]],
        "control": [["tb/run_control_tb.py"]],
        "formal": [["formal/run.py", "--vectors", vectors]],
        "bus": [["formal/bus/run.py"]],
        "cpu-mutants": [["tb/run_cpu_tests.py", "--mutants"]],
        "board": [["tb/run_board_tb.py", vectors]],
        "dsptest": [["tb/run_dsptest_tb.py"]],
        "singlestep": [sst, [*sst, "--selftest"]],
        "snescpu": [snes, [*snes, "--selftest"]],
        "compare": [["tb/compare/run.py"], ["tb/compare/run.py", "--selftest"]],
        "disasm": [["tb/run_disasm_tb.py"]],
        "debug-port": [["tb/check_debug_port.py"]],
        "buttons-top": [["tb/check_buttons_top.py"]],
        "netlist": [["tb/test_netlist.py"]],
        "hex-files": [["tools/assemble.py", "--check"]],
        "math": [["tb/test_math.py"], ["tools/math_asm.py", "--check"]],
        "math-unit": [["tb/run_math_tb.py"]],
        "math-board": [["tb/run_math_board_tb.py"]],
        "system": [["tb/run_system_tb.py"]],
    }


def run(name, steps, environment):
    """Returns the exit codes. The next step runs also after a failure."""
    # Two runs of yosys that start in the same second can use the same file in TEMP.
    with tempfile.TemporaryDirectory(prefix=name + "_", ignore_cleanup_errors=True) as folder, \
            open(os.path.join(LOGS, name + ".txt"), "w", encoding="utf-8") as log:
        codes = []
        for step in steps:
            log.write("> python %s\n" % " ".join(step))
            log.flush()
            codes.append(subprocess.run([sys.executable, "-B", *step], cwd=HERE, stdout=log, stderr=subprocess.STDOUT,
                                        env=dict(environment, TEMP=folder, TMP=folder)).returncode)
        return codes


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--zip", help="snes-tests.zip of release v1.4")
    parser.add_argument("--vectors", default=VECTORS)
    parser.add_argument("--only", help="names from --list, with commas between them")
    parser.add_argument("--slots", type=int, default=os.cpu_count())
    parser.add_argument("--list", action="store_true")
    options = parser.parse_args()
    chosen = commands(os.path.abspath(options.vectors), os.path.abspath(options.zip or "snes-tests.zip"))
    everything = len(chosen)
    if options.only:
        wrong = set(options.only.split(",")) - set(chosen)
        if wrong:
            parser.error("not in the list: " + ", ".join(sorted(wrong)))
        chosen = {name: chosen[name] for name in chosen if name in options.only.split(",")}
    if options.list:
        for name, steps in chosen.items():
            print("%-12s %s" % (name, " && ".join("python " + " ".join(step) for step in steps)))
        return 0
    if "snescpu" in chosen and not (options.zip and os.path.exists(options.zip)):
        parser.error("snescpu needs --zip <snes-tests.zip>")
    if not os.path.isdir(options.vectors):
        parser.error("no SingleStepTests in %s: use --vectors" % options.vectors)

    os.makedirs(LOGS, exist_ok=True)
    semaphore = "w65c832_tests_%d" % os.getpid()
    slots.create(semaphore, max(1, options.slots))
    environment = dict(os.environ, TEST_SLOTS=semaphore, PYTHONUNBUFFERED="1", PYTHONIOENCODING="utf-8")
    start, failed, lock = time.time(), [], threading.Lock()

    def one(name, steps):
        begin = time.time()
        try:
            codes = run(name, steps, environment)
        except OSError as error:
            codes = [error]
        with lock:
            if any(codes):
                failed.append(name)
            print("%s  %-12s %6.0f s  %s" % ("FAIL" if any(codes) else "PASS", name, time.time() - begin,
                                             os.path.join(LOGS, name + ".txt")), flush=True)

    threads = [threading.Thread(target=one, args=item) for item in chosen.items()]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()
    print("%d of %d passed%s, %.0f s" % (len(chosen) - len(failed), len(chosen),
                                         " (only a part was run)" if len(chosen) < everything else "", time.time() - start))
    if failed:
        print("FAILED: " + ", ".join(failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
