#!/usr/bin/env python3
"""Keep the output of naken_asm next to each .asm file of the project.

  python assemble.py                      all .asm files of the project
  python assemble.py ../demos/race ...    only these folders or files
  python assemble.py --check              write nothing. Exit code 1 if a file is missing or old

For each <name>.asm it writes:
  <name>.hex    the machine code, Intel HEX
  <name>.lst    the listing: each source line with its address and its bytes

Run it after each change of an .asm or .inc file, and commit the result with the change. No
tool reads these files: the tools assemble the .asm again when they need it.

Three programs are templates (TEMPLATES below). A tool puts values in them before it assembles
them. Their files here have the first values that this tool uses.

Needs naken_asm on the PATH, or set NAKEN_ASM. test/lcd.asm needs lcd/ssd1331.inc from the
folder "include" of naken_asm: set NAKEN_INCLUDE to that folder. Without it, this program is
skipped.
"""
import argparse
import concurrent.futures
import os
import shutil
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
PROJECT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.dirname(HERE))
import build  # noqa: E402

TYPES = ".hex", ".lst"
SKIP = {".git", "graft", "build", "__pycache__", "node_modules", ".venv"}
TEMPLATES = {
    "tangnano20k/asm/iotest.asm": lambda text: build.iotest_source(),
    "tangnano20k/asm/ramtest.asm": lambda text: text.replace("ORIGIN", "0x0400"),    # board.py, first place
    "tangnano20k/tb/tb_stall.asm": lambda text: text.replace("FIRST ", "sta.l "),    # run_monitor_tb.py, first run
}


def name_of(path):
    return os.path.relpath(path, PROJECT).replace(os.sep, "/")


def find(places):
    """All .asm files below these folders, or these files."""
    found = set()
    for place in places:
        if os.path.isfile(place) and place.endswith(".asm"):
            found.add(os.path.abspath(place))
            continue
        count = len(found)
        for folder, folders, files in os.walk(os.path.abspath(place)):
            folders[:] = [name for name in folders if name not in SKIP]
            found.update(os.path.join(folder, name) for name in files if name.endswith(".asm"))
        if len(found) == count:
            sys.exit("no .asm file in " + place)
    return sorted(found)


def assemble(naken, source):
    """-> ({".hex": bytes, ".lst": bytes}, "") or (None, the error)."""
    folder = os.path.dirname(source)
    includes = [folder, PROJECT, os.path.join(PROJECT, "test"), *filter(None, [os.environ.get("NAKEN_INCLUDE")])]
    with tempfile.TemporaryDirectory() as work:
        out = os.path.join(work, "program")
        fill = TEMPLATES.get(name_of(source))
        if fill:
            with open(source) as fp:
                text = fill(fp.read())
            folder = work
            with open(os.path.join(work, os.path.basename(source)), "w") as fp:
                fp.write(text)
        result = subprocess.run([naken, *("-I" + name for name in includes), "-q", "-l", "-type", "hex",
                                 "-o", out + ".hex", os.path.basename(source)],
                                cwd=folder, capture_output=True, text=True, errors="replace")
        lines = (result.stdout + result.stderr).splitlines()
        errors = [line.strip() for line in lines if "error" in line.lower() or "cannot" in line.lower()]
        if result.returncode or errors or not all(os.path.exists(out + end) for end in TYPES):
            return None, errors[0] if errors else "naken_asm failed"
        files = {}
        for end in TYPES:
            with open(out + end, "rb") as fp:
                files[end] = fp.read().replace(b"\r\n", b"\n")
        return files, ""


def is_same(path, data):
    if not os.path.exists(path):
        return False
    with open(path, "rb") as fp:
        return fp.read().replace(b"\r\n", b"\n") == data


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("places", nargs="*", help="folders or .asm files. Without one: the project")
    parser.add_argument("--check", action="store_true", help="write nothing, compare only")
    options = parser.parse_args()
    naken = os.environ.get("NAKEN_ASM") or shutil.which("naken_asm")
    if not naken:
        sys.exit("naken_asm not found. Put it on the PATH or set NAKEN_ASM.")
    sources = find(options.places or [PROJECT])
    failed = old = skipped = 0
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        for source, (files, error) in zip(sources, pool.map(lambda source: assemble(naken, source), sources)):
            if "'lcd/" in error and not os.environ.get("NAKEN_INCLUDE"):
                skipped += 1
                print("SKIP %s: set NAKEN_INCLUDE to the folder include of naken_asm" % name_of(source))
                continue
            if error:
                failed += 1
                print("FAIL %s: %s" % (name_of(source), error))
                continue
            for end, data in files.items():
                path = source[:-4] + end
                if is_same(path, data):
                    continue
                old += 1
                print("%s %s" % ("FAIL missing or old:" if options.check else "wrote", name_of(path)))
                if not options.check:
                    with open(path, "wb") as fp:
                        fp.write(data)
    print("%d programs%s, %d errors, %d files %s" % (len(sources) - skipped, ", %d skipped" % skipped if skipped else "", failed, old,
                                                   "missing or old" if options.check else "written"))
    if old and options.check:
        print("Run python tools/assemble.py in the folder tangnano20k.")
    return 1 if failed or old and options.check else 0


if __name__ == "__main__":
    sys.exit(main())
