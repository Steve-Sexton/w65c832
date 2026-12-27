#!/usr/bin/env python3
"""Simulate the design dsptest from the 27 MHz pin to the serial pin, and judge its lines with
tools/dsptest_board.py, as on the board.

  python tb/run_dsptest_tb.py [--only text] [--netlist]

It runs with fewer products than on the board. The models of the multiplier block and of the block
RAM are in dsptest_prims_sim.v. Each planted defect must fail exactly the rules in its row.

  time      the multiplier model gets a delay just below or just above 1, 2 or 3 clocks. This
            shows that the design really gives the block that time
  fault     the model of a multiplier block or of a RAM block is wrong
  design    the test design itself is wrong
  line      a line of the serial port is damaged, missing or of another clock
  check     check_dsptest.py, which build.py runs, must find a wrong netlist

--netlist also simulates the netlist that yosys makes, with the LUTs of the chip: about 12 minutes.

What this cannot show: the real delay of a multiplier block, a real fault of a RAM block, and
faults of placement, bitstream and PLL. Only the board shows them.
"""
import argparse
import concurrent.futures
import os
import re
import shutil
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
TB = os.path.dirname(os.path.abspath(__file__))
HERE = os.path.dirname(TB)
sys.path[:0] = [HERE, os.path.join(HERE, "tools"), TB]
import build  # noqa: E402  (puts OSS CAD Suite on the PATH)
import dsptest_board  # noqa: E402
import slots  # noqa: E402

PAIRS, PLANT, ALONE, TICK = 10, 2, 14, 2700
MODELS = ["tb/tb_dsptest.v", "tb/dsptest_prims_sim.v", "tb/gowin_prims_sim.v"]
THREE, TWO, ONE = "products with 3", "products with 2", "products with 1"
KEEPS, STARTS, PYTHON = "the RAM keeps", "the RAM starts", "the right products are the ones of Python"
FOUND, RATE, LINES = "all planted differences", "the RAM worked", "all lines came"
SPEED, KINDS = "the test clock", "the counts for each kind"

# name, clock, plusargs, (file, old, new) or None, rules that must fail, wrong products that must be there
# with 1, 2 and 3 clocks (True or False), more settings
CASES = [
    ("time 27 MHz, 36.9 ns", 27, "+delay=36900", None, [], (0, 0, 0)),
    ("time 40.5 MHz, 24.6 ns", 40.5, "+delay=24600", None, [], (0, 0, 0)),
    ("time 40.5 MHz, 24.8 ns", 40.5, "+delay=24800", None, [ONE], (1, 0, 0)),
    ("time 54 MHz, 18.6 ns", 54, "+delay=18600", None, [], (1, 0, 0)),
    ("time 54 MHz, 37.1 ns", 54, "+delay=37100", None, [TWO], (1, 1, 0)),
    ("time 67.5 MHz, 14.7 ns", 67.5, "+delay=14700", None, [], (0, 0, 0)),
    ("time 67.5 MHz, 29.5 ns", 67.5, "+delay=29500", None, [], (1, 0, 0)),
    ("time 67.5 MHz, 29.7 ns", 67.5, "+delay=29700", None, [TWO], (1, 1, 0)),
    ("time 67.5 MHz, 44.3 ns", 67.5, "+delay=44300", None, [TWO], (1, 1, 0)),
    ("time 67.5 MHz, 44.6 ns", 67.5, "+delay=44600", None, [FOUND, THREE, TWO], (1, 1, 1)),
    ("time 67.5 MHz, only block 7", 67.5, "+delay=29700 +slow=7", None, [TWO], (1, 1, 0)),
    ("fault product bit 63 of block 5", 67.5, "+fault=top_bit", None, [FOUND, THREE, TWO], (1, 1, 1)),
    ("fault one product of block 11", 67.5, "+fault=one_value", None, [FOUND, THREE, TWO], (1, 1, 1)),
    ("fault one bit of the file", 67.5, "+fault=init_bit", None, [FOUND, STARTS, KEEPS], (0, 0, 0)),
    ("fault a write is lost", 67.5, "+fault=lost_write", None, [KEEPS], (0, 0, 0)),
    ("fault a write changes another address", 67.5, "+fault=other_address", None, [KEEPS], (0, 0, 0)),
    ("fault a write changes the word before", 67.5, "+fault=word_before", None, [FOUND, KEEPS], (0, 0, 0)),
    ("fault a write changes the library, one time", 67.5, "+fault=library_before", None, [FOUND, KEEPS], (0, 0, 0)),
    # With an address that stands still before each write, as in the first version, nobody finds this fault.
    ("fault a write changes the word before, old order", 67.5, "+fault=word_before",
     ("ram", "if (write) address_load", "if (1) address_load"), [], (0, 0, 0)),
    ("design a step has 1 clock more", 67.5, "", ("multiply", "? clocks - 1'd1", "? clocks"), [RATE], (0, 0, 0)),
    ("design block 11 is not compared", 67.5, "", ("multiply", "step_last && v_in;", "step_last && v_in && i != 11;"),
     [FOUND], (0, 0, 0)),
    ("design product bit 63 is not compared", 67.5, "", ("multiply", "check && differs != 0", "check && differs[62:0] != 0"),
     [FOUND], (0, 0, 0)),
    ("design no worst change", 67.5, "", ("multiply", "{32{n[0] || n[3:2] == 3}}", "32'd0"), [PYTHON], (0, 0, 0)),
    ("design the reference forgets the sign", 67.5, "", ("multiply", "g_in ? z_in - part", "g_in ? z_in + part"),
     [FOUND, PYTHON, THREE, TWO], (1, 1, 1)),
    ("design no high RAM byte is compared", 67.5, "", ("ram", "bad[0] + bad[1]", "bad[0]"), [FOUND], (0, 0, 0)),
    ("design the RAM is not written", 67.5, "", ("ram", ".WRE (write)", ".WRE (1'b0)"), [FOUND, KEEPS], (0, 0, 0)),
    ("design VERIFY reads only address 0", 67.5, "", ("ram", "address = count", "address = 10'd0"),
     [FOUND, STARTS, KEEPS], (0, 0, 0)),
]

# name, change, text that must be in each error. No text: there must be no error
CHECKS = [
    ("check the design", ("top", "BLOCKS = 12", "BLOCKS = 12"), None),
    ("check a register in the multiplier block", ("multiply", ".AREG (1'b0)", ".AREG (1'b1)"), "register of the block"),
    ("check logic after the multiplier block", ("multiply", "product <= out[63:0]", "product <= out[63:0] ^ a[0]"), "not to one flip-flop"),
    ("check logic before the multiplier block", ("multiply", ".B ({ {3{b[32]}}, b })", ".B ({ {3{b[32]}}, b ^ a })"), "not come from a flip-flop"),
    ("check write mode 0", ("ram", ".WRITE_MODE (2'b10)", ".WRITE_MODE (2'b00)"), "write mode 2"),
    ("check byte enables from the write signal", ("ram", "4'b0011", "2'b00, write, write"), "nables"),
    ("check one flip-flop between two clocks", ("top", "if (finished_sync[1] != sent)", "if (finished != sent)"), "takes data from the clock"),
]


def simulate(folder, sources, clock, plus, settings=(), limit_us=30000):
    values = dict(PAIRS=PAIRS, PLANT=PLANT, ALONE=ALONE, TICK=TICK, START=3 * TICK, LIMIT_US=limit_us)
    values.update(settings)
    out = os.path.join(folder, "test.vvp")
    build.tool("iverilog", "-g2012", "-s", "tb_dsptest", "-o", out, *["-D%s=%s" % x for x in values.items()], *sources)
    text = subprocess.run(["vvp", "-n", out, *plus.split()], cwd=HERE, capture_output=True, encoding="latin-1").stdout
    return text.replace("\r\n", "\n")


def judge(text, clock, pairs=PAIRS):
    lines = []
    failed = dsptest_board.judge(text, clock, 1 << pairs, PLANT, 1 << ALONE, TICK, 20000, lines.append)
    return failed, "\n".join(lines)


def compare(name, text, clock, rules, wrong, pairs=PAIRS):
    """Returns the error, or nothing."""
    failed, report = judge(text, clock, pairs)
    cases = {c.number: c for c in dsptest_board.read_cases(text)}
    good = len(failed) == len(rules) and all(any(f.startswith(r) for f in failed) for r in rules)
    if good and wrong is not None:
        good = tuple(int(any(cases[n].wrong)) for n in (5, 4, 3)) == wrong
        # LEDs 5 to 1: other fault, 1 clock, 2 clocks, 3 clocks, end
        leds = re.search(r"LEDs ([01]{5})", text)
        good = good and leds and leds.group(1)[1:] == "%d%d%d1" % wrong
        ram = any(any(c.ram) for n, c in cases.items() if n != 1) or not any(cases[1].wrong) or not all(cases[1].ram)
        good = good and (leds.group(1)[0] == "1") == (ram or cases[1].bits != dsptest_board.MASK64)
    if not good:
        return "%s: failed rules %s, expected %s, LEDs and wrong products %s\n%s\n%s" % (name, failed, rules, wrong, report, text[-200:])


def copy_sources(folder, clock, change):
    sources = []
    for path in build.BUILDS["dsptest"][2]:
        with open(os.path.join(HERE, path)) as fp:
            text = fp.read()
        if path.endswith("dsptest_top.v"):
            text = text.replace(".CLOCK (67500000)", ".CLOCK (%d)" % (clock * 1e6))
        if change and path.endswith("dsptest_%s.v" % change[0]):
            if text.count(change[1]) != 1:
                raise ValueError("%d places for the defect %s" % (text.count(change[1]), change[1]))
            text = text.replace(change[1], change[2])
        sources.append(os.path.join(folder, os.path.basename(path)).replace("\\", "/"))
        with open(sources[-1], "w") as fp:
            fp.write(text)
    return sources


def check(case):
    name, change, want = case
    with slots.slot(), tempfile.TemporaryDirectory(prefix="dsptest_") as folder:
        out = os.path.join(folder, "netlist.json").replace("\\", "/")
        # A folder for each yosys: two that start in the same second can use the same file in TEMP.
        subprocess.run(["yosys", "-q", "-p", "read_verilog -defer %s %s; synth_gowin -top dsptest_top -family gw2a; write_json %s"
                        % (build.DEFINES, " ".join(copy_sources(folder, 67.5, change)), out)],
                       cwd=HERE, check=True, capture_output=True, env=dict(os.environ, TEMP=folder, TMP=folder))
        result = subprocess.run([sys.executable, "-B", "tb/check_dsptest.py", out], cwd=HERE, capture_output=True, text=True)
    errors = [x for x in result.stdout.splitlines() if x.startswith("error: ")]
    good = not errors and not result.returncode if want is None else result.returncode == 1 and errors and all(want in e for e in errors)
    return name, None if good else "%s: %s %s" % (name, result.stdout, result.stderr)


def one(case):
    name, clock, plus, change, rules, wrong = case
    with slots.slot(), tempfile.TemporaryDirectory(prefix="dsptest_") as folder:
        sources = copy_sources(folder, clock, change)
        # A step that is too long shows only with more products.
        pairs = 14 if RATE in rules else PAIRS
        text = simulate(folder, sources + MODELS, clock, plus, dict(PAIRS=pairs))
    return name, compare(name, text, clock, rules, wrong, pairs), text


def lines(text):
    """Defects of the serial line, made from the output of a good run at 67.5 MHz."""
    third = [m.group(0) for m in dsptest_board.LINE.finditer(text)][3]
    return [("line good", text, 67.5, [], (0, 0, 0)),
            ("line one digit changed", text.replace("D 04020", "D 04021"), 67.5, [LINES], None),
            ("line one line lost", text.replace(third, ""), 67.5, [LINES], None),
            ("line the file of another clock", text, 54, [SPEED], None)]


def netlist(folder):
    """The design after yosys, with the models of the LUTs. The parts in MODELS come from there."""
    out = os.path.join(folder, "netlist.v").replace("\\", "/")
    top, _, sources = build.BUILDS["dsptest"]
    build.tool("yosys", "-q", "-p", "read_verilog -defer %s %s; chparam -set PAIRS %d -set PLANT %d -set ALONE %d -set TICK %d "
               "-set START %d -set BIT_CLKS 4 %s; synth_gowin -top %s -family gw2a; write_verilog -noattr %s"
               % (build.DEFINES, " ".join(sources), PAIRS, PLANT, ALONE, TICK, 3 * TICK, top, top, out))
    with open(os.path.join(build.SUITE, "share", "yosys", "gowin", "cells_sim.v")) as fp:
        cells = fp.read()
    for name in ("SP", "rPLL", "CLKDIV", "OSER10", "TLVDS_OBUF"):
        cells = re.sub(r"module %s\s*\(.*?endmodule" % name, "", cells, count=1, flags=re.S)
    cells = re.sub(r"\(\* *blackbox *\*\)", "", cells)
    models = os.path.join(folder, "cells.v")
    with open(models, "w") as fp:
        fp.write("`timescale 1ps / 1ps\n" + cells)
    return simulate(folder, [out, models] + MODELS, 67.5, "", dict(NETLIST=1))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--only", default="", help="only the tests with this text in their name")
    parser.add_argument("--netlist", action="store_true")
    parser.add_argument("--jobs", type=int, default=3)
    options = parser.parse_args()
    if not shutil.which("iverilog"):
        sys.exit("iverilog not found: set OSS_CAD_SUITE")
    errors, done = [], 0

    def result(name, error):
        nonlocal done
        done += 1
        print("%s: %s" % ("FAIL" if error else "PASS", name), flush=True)
        if error:
            errors.append(error)

    chosen = [c for c in CASES if options.only in c[0]]
    with concurrent.futures.ThreadPoolExecutor(options.jobs) as pool:
        for name, error, text in pool.map(one, chosen):
            result(name, error)
            if name == "time 67.5 MHz, 14.7 ns" and not error:
                for more, damaged, clock, rules, wrong in lines(text):
                    result(more, compare(more, damaged, clock, rules, wrong))
        for name, error in pool.map(check, [c for c in CHECKS if options.only in c[0]]):
            result(name, error)
    if options.netlist:
        with slots.slot(), tempfile.TemporaryDirectory(prefix="dsptest_") as folder:
            result("netlist of yosys, 1 ns", compare("netlist", netlist(folder), 67.5, [], (0, 0, 0)))
    print("\n\n".join(errors))
    print("%d of %d passed" % (done - len(errors), done))
    return 1 if errors or not done else 0


if __name__ == "__main__":
    sys.exit(main())
