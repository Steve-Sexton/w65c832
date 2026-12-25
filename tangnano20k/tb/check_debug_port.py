#!/usr/bin/env python3
"""The debug port in ../src/w65c832.v must not change the other designs.

  python check_debug_port.py                 the core without its DEBUG_PORT blocks is the
                                             text from before the debug port, byte for byte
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
