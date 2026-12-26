#!/usr/bin/env python3
"""Check ../src/w65c832_buttons.v, the top module of the iceFUN build (Makefile in the root folder).

  python check_buttons_top.py               both checks, and planted defects that they must find

wires       yosys reads the design with the defines of both targets of the Makefile. The reset button and
            the halt button must each go to one register and from there only to a second one. Each other
            pin must go directly to the pin of the core with the same name.
simulation  tb_buttons_top.v: buttons at random times with the real core, RAM and ROM (Icarus Verilog).

Not checked here: the iceFUN board and the timing of its build.
"""
import json
import os
import re
import shutil
import subprocess
import sys

import run_cpu_tests
from slots import Pool

TB = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(TB))
WORK = os.path.join(TB, "build", "buttons_top")
OSS = os.environ.get("OSS_CAD_SUITE", r"C:\oss-cad-suite")
TOP = "w65c832_buttons.v"
SYNC = {"button_reset", "button_halt"}
TARGETS = {"iceFUN": "", "tang_nano": "-DTANG_NANO -DNO_INTERRUPT_PINS"}
PROGRAM = bytes([0xe6, 0x10, 0x4c, 0x00, 0x40])         # 0x4000: inc 0x10, jmp 0x4000
# (what is wrong, text, damaged text, the check that must find it)
DEFECTS = [
    ("the reset button has no register", "(reset_sync[1])", "(button_reset)", "wires"),
    ("the halt button has one register", "(halt_sync[1])", "(halt_sync[0])", "wires"),
    ("two pins are exchanged", ".ioport_1              (ioport_1)", ".ioport_1              (ioport_2)", "wires"),
    ("the halt button has no register", "(halt_sync[1])", "(button_halt)", "simulation"),
    ("halt does a reset", "(reset_sync[1])", "(reset_sync[1] && halt_sync[1])", "simulation"),
]


def tool(folder, *command):
    env = dict(os.environ, TEMP=folder, TMP=folder,
               PATH=os.pathsep.join([os.path.join(OSS, "bin"), os.path.join(OSS, "lib"), os.environ["PATH"]]))
    run = subprocess.run([os.path.join(OSS, "bin", command[0] + ".exe"), *command[1:]], cwd=folder, env=env,
                         capture_output=True, text=True, timeout=300)
    if run.returncode:
        raise RuntimeError("%s failed in %s\n%s" % (command[0], folder, (run.stdout + run.stderr)[-2000:]))
    return run.stdout


def sources():
    """The list of the Makefile, so the check sees the files of the real build."""
    with open(os.path.join(REPO, "Makefile"), encoding="utf-8") as fp:
        text = fp.read()
    names = re.search(r"^SOURCE= \\\n((?:.*\\\n)*.*)\n", text, re.M)[1].replace("\\", " ").split()
    assert text.count("-top $(TOP)") == 2 and re.search(r"^TOP=w65c832_buttons$", text, re.M), "Makefile: another top module"
    return [os.path.basename(name.replace("$(PROGRAM)", "w65c832").replace("$(TOP)", "w65c832_buttons")) for name in names]


def wires(folder, files):
    """The core is a black box here: only its pins count."""
    wrong = []
    for target, defines in TARGETS.items():
        tool(folder, "yosys", "-q", "-p", "read_verilog %s %s; read_verilog -lib %s w65c832.v; hierarchy -check -top w65c832_buttons; proc; "
             "opt_clean; write_json %s.json" % (defines, TOP, defines, target))
        with open(os.path.join(folder, target + ".json")) as fp:
            module = json.load(fp)["modules"]["w65c832_buttons"]
        core = next(c for c in module["cells"].values() if c["type"] == "w65c832")
        ports = {name: port["bits"] for name, port in module["ports"].items()}
        if set(ports) != set(core["connections"]):
            wrong.append("%s: not the pins of the core" % target)

        def readers(bit):
            """(cell, pin, number of the bit) for each input that reads this bit."""
            return [(cell, pin, n) for cell in module["cells"].values() for pin, bits in cell["connections"].items()
                    if cell["port_directions"][pin] == "input" for n, b in enumerate(bits) if b == bit]

        for name, bits in ports.items():
            if name not in SYNC:
                if core["connections"].get(name) != bits:
                    wrong.append("%s: %s does not go to the core" % (target, name))
                continue
            bit = bits[0]
            for step in ("first", "second"):
                found = readers(bit)
                if len(found) != 1 or found[0][0]["type"] != "$dff" or found[0][1] != "D":
                    wrong.append("%s: %s has no %s register" % (target, name, step))
                    break
                bit = found[0][0]["connections"]["Q"][found[0][2]]
            else:
                if core["connections"][name] != [bit]:
                    wrong.append("%s: the registers of %s do not go to the core" % (target, name))
    return wrong


def simulation(folder, files):
    shutil.copy(os.path.join(TB, "tb_buttons_top.v"), folder)
    tool(folder, "iverilog", "-g2012", "-s", "tb_buttons_top", "-o", "bench.vvp", "tb_buttons_top.v", *files)
    lines = tool(folder, "vvp", "-n", "bench.vvp").splitlines()
    return [] if "PASS: 40 presses, 0 errors" in lines else lines[-2:] or ["no result"]


CHECKS = {"wires": wires, "simulation": simulation}


def job(item):
    name, check, change = item
    folder = os.path.join(WORK, name)
    os.makedirs(folder)
    with open(os.path.join(folder, "rom.txt"), "w") as fp:
        fp.write("".join("%02x\n" % b for b in PROGRAM.ljust(4096, b"\xea")))
    files = sources()
    for file in [*files, "addressing_mode.vinc", "reg_mode.vinc"]:
        text = run_cpu_tests.read(os.path.join(run_cpu_tests.SRC, file))
        if change and file == TOP:
            assert text.count(change[0]) == 1, change
            text = text.replace(*change)
        run_cpu_tests.write(os.path.join(folder, file), text)
    return CHECKS[check](folder, files)


def main():
    if len(sys.argv) > 1:
        print(__doc__)
        return sys.argv[1] not in ("-h", "--help")
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_cpu_tests.SRC = os.path.join(WORK, "src")
    run_cpu_tests.prepare_sources()             # Icarus needs another order of a few lines
    jobs = [(name, name, None) for name in CHECKS] + [("defect_%d" % n, d[3], d[1:3]) for n, d in enumerate(DEFECTS)]
    with Pool(4) as pool:
        results = list(pool.map(job, jobs))
    ok = True
    for (name, _, change), found, what in zip(jobs, results, [*CHECKS, *("planted defect: " + d[0] for d in DEFECTS)]):
        good = bool(found) == bool(change)
        ok &= good
        print("%s  %s%s" % ("PASS" if good else "FAIL", what, ": " + "; ".join(found) if found else ""))
    if ok:
        shutil.rmtree(WORK)
        if not os.listdir(os.path.dirname(WORK)):
            os.rmdir(os.path.dirname(WORK))
    return not ok


if __name__ == "__main__":
    sys.exit(main())
