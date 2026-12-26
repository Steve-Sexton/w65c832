#!/usr/bin/env python3
"""The debug port of ../src/w65c832.v must not change the CPU while it is not used.

  python check_debug_port.py                 the proof, and planted defects that it must find

The proof compares the core with DEBUG_PORT and the core without it. dbg_stop is 0. All other
inputs of the port can have any value. yosys cuts each register: its output becomes a free input,
and its input (the next value) is compared. The memory bus is cut in the same way. Then a solver
(yosys "sat") looks for any state and any input where one compared bit is different. There is
none. So from equal registers both cores go to equal registers, at each clock and for all time.
The lists of the registers, their start values and the parameters of the memory bus must also be equal.

Compared: the next value and the clock of each register, all signals to the memory bus, all pins.
A value that is not set (x) counts as 0 in one core and as 1 in the other: no result depends on it.
Not checked here: what the port does when it is used. formal/run.py proves that (fv_hold.v, fv_move.v).
"""
import json
import os
import re
import shutil
import subprocess
import sys

from slots import Pool

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPO = os.path.dirname(HERE)
SRC = os.path.join(REPO, "src")
WORK = os.path.join(HERE, "tb", "build", "debug_port")
OSS = os.environ.get("OSS_CAD_SUITE", r"C:\oss-cad-suite")
sys.path.insert(0, HERE)
import build  # noqa: E402

PARTS = ("addressing_mode.v", "reg_mode.v", "addressing_mode.vinc", "reg_mode.vinc")
# The pins of the port: name -> bits. dbg_stop is not in the list: it is 0.
INPUTS = {"dbg_mem_address": 24, "dbg_mem_data_in": 8, "dbg_mem_write": 1, "memory_bus_0.dbg_data_out": 8}
OUTPUTS = ["dbg", "dbg_mem_data_out", "dbg_mem_busy", "memory_bus_0.dbg_address", "memory_bus_0.dbg_data_in", "memory_bus_0.dbg_write"]
MOVE = """            if (reg_a == 0)
              state_next = STATE_FETCH_OP_0;
`ifdef DEBUG_PORT
            else if (%s) begin
"""
# (what is wrong, text, damaged text, a word that the result must have). Only the core with the port changes.
DEFECTS = [
    ("the hold does not look at dbg_stop", "assign dbg_hold = dbg_stop && state ==", "assign dbg_hold = state ==", "waited.d"),
    ("no wait clock in a slow bus access", "assign cpu_enable = (!mem_bus_enable || waited || mem_bus_fast) && !dbg_hold;",
     "assign cpu_enable = !dbg_hold;", "waited.d"),
    ("an interrupt does not cut a block move with a 32 bit count", MOVE % "interrupt_request || dbg_stop", MOVE % "dbg_stop", "pc.d"),
    ("the serial port of the memory bus gets another speed", ".UART_CLKS_PER_BIT (UART_CLKS_PER_BIT)",
     ".UART_CLKS_PER_BIT (UART_CLKS_PER_BIT * 2)", "parameters"),
]


def read(path):
    with open(path, encoding="utf-8", newline="") as fp:
        return fp.read().replace("\r\n", "\n")


def write(path, text):
    with open(path, "w", encoding="utf-8", newline="\n") as fp:
        fp.write(text)


def bus_stub():
    """The pins of the memory bus of the monitor. The part of the port is there only with DEBUG_PORT."""
    text = read(os.path.join(HERE, "rtl", "monitor_memory_bus.v"))
    head = re.search(r"^module memory_bus.*?^\);\n", text, re.M | re.S)[0]
    head, count = re.subn(r"((?:^ +(?:input|output) +(?:\[\d+:0\])? *dbg_\w+,\n)+)", r"`ifdef DEBUG_PORT\n\1`endif\n", head, flags=re.M)
    assert count == 1 and head.count("dbg_") == 4, head
    return "(* blackbox *)\n" + head + "endmodule\n"


def registers(folder, side):
    """name -> bits, name -> start value, and the parameters of the memory bus."""
    with open(os.path.join(folder, side + ".json")) as fp:
        module = json.load(fp)["modules"]["w65c832"]
    outputs = {bit for cell in module["cells"].values() if cell["type"] == "$dff" for bit in cell["connections"]["Q"]}
    nets = {n: v for n, v in module["netnames"].items() if not v.get("hide_name") and n not in OUTPUTS}
    return ({n: len(v["bits"]) for n, v in nets.items() if v["bits"][0] in outputs},
            {n: v["attributes"]["init"] for n, v in nets.items() if "init" in v["attributes"]},
            module["cells"]["memory_bus_0"]["parameters"])


def compare(name, core, with_port):
    """-> (what is different or "", number of registers)."""
    folder = os.path.join(WORK, name)
    os.makedirs(folder)
    write(os.path.join(folder, "plain.v"), core)
    write(os.path.join(folder, "port.v"), with_port)
    write(os.path.join(folder, "bus.v"), bus_stub())
    for part in PARTS:
        shutil.copy(os.path.join(SRC, part), folder)
    declared = re.findall(r"^reg +(?:\[\d+:0\])? *(\w+)", core, re.M)
    declared = {r for r in declared if r not in ("leds_value", "column_value") and not r.endswith("_next")}
    script = []
    for side, define, x in (("plain", "", "-zero"), ("port", " -DDEBUG_PORT", "-one")):
        script += ["design -reset", "read_verilog -I. %s%s %s.v addressing_mode.v reg_mode.v bus.v" % (build.DEFINES, define, side),
                   "hierarchy -check -top w65c832", "proc -norom", "select -assert-none t:$dlatch* t:$adff* t:$sr",
                   # Also a register that nobody reads stays.
                   "setattr -set keep 1 " + " ".join("w65c832/w:" + r for r in sorted(declared)),
                   "flatten", "opt_clean", "write_json %s.json" % side, "setundef " + x,
                   "expose -evert -evert-dff w65c832/c:*", "opt_clean", "rename w65c832 " + side, "cd " + side]
        if define:
            script += ["delete -port " + " ".join("w:" + p for p in OUTPUTS + ["dbg_stop"]), "connect -set dbg_stop 1'0"]
        else:
            script += ["add -input %s %d" % pin for pin in INPUTS.items()]
        script += ["cd ..", "design -save " + side]
    script += ["design -reset", "design -copy-from plain -as plain plain", "design -copy-from port -as port port",
               "miter -equiv -flatten -make_outputs plain port both", "hierarchy -top both", "opt -full",
               "sat -verify -prove trigger 0 -set-def-inputs -show-ports both"]
    write(os.path.join(folder, "proof.ys"), "\n".join(script) + "\n")
    # Two runs of yosys that start in the same second can use the same file in TEMP.
    env = dict(os.environ, TEMP=folder, TMP=folder, PATH=os.pathsep.join(
        [os.path.join(OSS, "bin"), os.path.join(OSS, "lib"), os.environ["PATH"]]))
    run = subprocess.run([os.path.join(OSS, "bin", "yosys.exe"), "-q", "-l", "proof.log", "-s", "proof.ys"], cwd=folder, env=env,
                         capture_output=True, text=True, timeout=900)
    log = read(os.path.join(folder, "proof.log"))
    if run.returncode and "SAT proof finished - model found: FAIL!" not in log:
        raise RuntimeError("yosys failed, see %s\n%s" % (folder, run.stderr[-2000:]))
    if not run.returncode and "SAT proof finished - no model found: SUCCESS!" not in log:
        raise RuntimeError("no result of the proof, see " + folder)
    plain, port = registers(folder, "plain"), registers(folder, "port")
    missing = declared - set(plain[0])
    if missing:
        raise RuntimeError("registers that the proof does not see: %s" % sorted(missing))
    if plain != port:
        kinds = ("registers", "start values", "parameters")
        return " ".join(kind for kind, a, b in zip(kinds, plain, port) if a != b), len(declared)
    values = dict(re.findall(r"^ +\\((?:gold|gate)_\S+) +(\S.*?) *$", log, re.M))
    found = [n[5:] for n in values if n.startswith("gold_") and values[n] != values.get("gate_" + n[5:])]
    return " ".join(sorted(found)) if run.returncode else "", len(declared)


def main():
    if len(sys.argv) > 1:
        print(__doc__)
        return sys.argv[1] not in ("-h", "--help")
    shutil.rmtree(WORK, ignore_errors=True)
    core = read(os.path.join(SRC, "w65c832.v"))
    jobs = [("proof", core)]
    for i, (what, old, new, _) in enumerate(DEFECTS):
        assert core.count(old) == 1, (what, core.count(old))
        jobs.append(("defect_%d" % i, core.replace(old, new)))
    with Pool(len(jobs)) as pool:
        results = list(pool.map(lambda job: compare(job[0], core, job[1]), jobs))
    found, count = results[0]
    ok = not found
    print("%s  the core with the debug port at rest = the core without it: %d registers%s" % (
        "PASS" if ok else "FAIL", count, found and ", different: " + found))
    for (what, _, _, word), (found, _) in zip(DEFECTS, results[1:]):
        caught = word in found.split()
        ok &= caught
        print("%s  planted defect: %s: %s" % ("PASS" if caught else "FAIL", what,
                                              "different: " + found if found else "the proof does not see it"))
    if ok:
        shutil.rmtree(WORK)
        if not os.listdir(os.path.dirname(WORK)):
            os.rmdir(os.path.dirname(WORK))
    return not ok


if __name__ == "__main__":
    sys.exit(main())
