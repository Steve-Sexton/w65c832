#!/usr/bin/env python3
"""The debug port in ../src/w65c832.v must not change the other designs.

  python check_debug_port.py                 the core without its DEBUG_PORT blocks is the
                                             text from before the debug port with the changes
                                             of the list LATER, byte for byte
  python check_debug_port.py --fs <folder>   also build the 4 other designs from that text.
                                             Their .fs files must be those in the folder

Equal text is equal logic. The .fs files of the core as it is can differ: yosys makes
names from line numbers, and the order of the names changes the placement.
"""
import argparse
import filecmp
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPO = os.path.dirname(HERE)
WORK = os.path.join(HERE, "tb", "build", "debug_port")
BEFORE = "2b33aaac0da3efbc5d577c9228ef584b13120d30"     # the last commit without the port
# What changed in all designs after that commit, on purpose: (old text, new text).
LATER = [
    # One CPU step on each clock, and one wait clock only in a bus access.
    (b"""reg [2:0] clock_div = 0;
reg [14:0] delay_loop;
wire clk;

// Lower this (down to one) to increase speed.
assign clk = clock_div[0];

// The CPU runs on raw_clk with this enable, on the raw_clk edge where clk
// rises. With clk itself as the clock, mem_read and mem_bus_halted (which
// change on raw_clk) raced with it: hold time errors on the Tang Nano 20K.
wire cpu_enable;
assign cpu_enable = clock_div[0] == 0;
""", b"""reg waited = 0;
reg [14:0] delay_loop;

// The CPU makes one step on each raw_clk where this enable is 1. After a step
// that starts a bus access it waits for one raw_clk (waited = 0): the memory
// and the I/O registers put their data out on that edge. They need this wait.
wire cpu_enable;
assign cpu_enable = !mem_bus_enable || waited;
"""),
    (b"""// This block is simply a clock divider for the raw_clk. Reset gives the divider
// its value, so the CPU does not need a power-up value. While button_reset is
// low cpu_enable stays 1: the CPU is held in STATE_RESET with the bus idle. After
// the release the first raw_clk is a CPU step, then every second one. The bus
// runs on raw_clk, so it gets all its clock edges during mem_bus_reset.
""", b"""// This block is simply the wait clock of a bus access. Reset gives waited its
// value, so the CPU does not need a power-up value. While button_reset is low
// cpu_enable stays 1: the CPU is held in STATE_RESET with the bus idle. After the
// release each raw_clk is a CPU step until the first bus access.
"""),
    (b"""  if (!button_reset) clock_div <= 0;
  else clock_div <= clock_div + 1;
""", b"""  if (!button_reset) waited <= 1;
  else waited <= !cpu_enable;
"""),
    (b"  .clk            (clk),\n", b"  .clk            (raw_clk),\n"),
]
sys.path.insert(0, HERE)
import build  # noqa: E402


def strip(text):
    """The text that yosys reads when DEBUG_PORT is not defined."""
    kept, part = [], None
    for line in text.split(b"\n"):
        word = line.strip()
        if part is None and word == b"`ifdef DEBUG_PORT":
            part = "on"
        elif part and word.startswith((b"`ifdef", b"`ifndef", b"`elsif")):
            raise ValueError("no other `ifdef in a DEBUG_PORT block")
        elif part and word == b"`else":
            part = "off"
        elif part and word == b"`endif":
            part = None
        elif part != "on":
            kept.append(line)
    return b"\n".join(kept)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--fs")
    folder = parser.parse_args().fs
    old = subprocess.run(["git", "show", BEFORE + ":src/w65c832.v"], cwd=REPO, capture_output=True, check=True).stdout
    for before, after in LATER:
        assert old.count(before) == 1, before
        old = old.replace(before, after)
    with open(os.path.join(REPO, "src", "w65c832.v"), "rb") as fp:
        new = fp.read()
    ok = strip(new) == old and new != old
    print("%s  text: %d lines with the debug port, %d without it" % (
        "PASS" if ok else "FAIL", new.count(b"\n"), old.count(b"\n")))
    if not (ok and folder):
        return not ok
    shutil.rmtree(WORK, ignore_errors=True)
    shutil.copytree(os.path.join(REPO, "src"), os.path.join(WORK, "src"))
    with open(os.path.join(WORK, "src", "w65c832.v"), "wb") as fp:
        fp.write(strip(new))
    shutil.copytree(HERE, os.path.join(WORK, "tangnano20k"),
                    ignore=shutil.ignore_patterns("build", "tb", "formal", "__pycache__"))
    command = [sys.executable, "build.py"]
    if subprocess.run(command, cwd=os.path.join(WORK, "tangnano20k")).returncode:
        return 1
    for name in build.DEFAULT:
        same = filecmp.cmp(os.path.join(WORK, "tangnano20k", "build", name + ".fs"),
                           os.path.join(folder, name + ".fs"), shallow=False)
        ok &= same
        print("%s  %s.fs" % ("PASS" if same else "FAIL", name))
    if ok:
        shutil.rmtree(WORK)
        if not os.listdir(os.path.dirname(WORK)):
            os.rmdir(os.path.dirname(WORK))
    return not ok


if __name__ == "__main__":
    sys.exit(main())
