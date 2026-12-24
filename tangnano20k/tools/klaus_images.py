#!/usr/bin/env python3
"""Assemble Klaus Dormann's test suites for the CPU test build.

  python klaus_images.py <6502_65C02_functional_tests folder> <output folder>

Uses the as65 assembler of that folder (as65_142.zip). The sources there are
not changed: only the settings at the top of a copy are.
"""
import os
import re
import subprocess
import sys
import zipfile

SUITES = {
    # Default settings.
    "functional": ("6502_functional_test.a65", {}, []),
    # A 65816 uses the RMB/SMB/BBR/BBS opcodes for other instructions, and has
    # no undefined opcodes.
    "extended": ("65C02_extended_opcodes_test.a65c",
                 {"rkwl_wdc_op": "2", "skip_nop": "1"}, ["-x"]),
    # Every operand pair with and without carry, invalid BCD too, 65816 rules,
    # and all of A, N, V, Z and C.
    "decimal": ("6502_decimal_test.a65",
                {"cputype": "2", "vld_bcd": "0", "chk_a": "1", "chk_n": "1",
                 "chk_v": "1", "chk_z": "1", "chk_c": "1"}, []),
    # IRQ, NMI and BRK through the feedback register at 0xBFFC. The 65816
    # clears D on an interrupt.
    "interrupt": ("6502_interrupt_test.a65", {"D_clear": "1"}, []),
}


def build(folder, out):
    """Returns {suite: (64 KB image, start, address of the success loop or
    "STP", address of a byte that tells more about a failure, value it must
    have or None)}."""
    os.makedirs(out, exist_ok=True)
    out = os.path.abspath(out)
    tool = os.path.join(out, "as65")
    with zipfile.ZipFile(os.path.join(folder, "as65_142.zip")) as z:
        z.extract("as65.exe", tool)
    suites = {}
    for name, (source, settings, flags) in SUITES.items():
        with open(os.path.join(folder, source), encoding="latin-1") as fp:
            text = fp.read()
        for symbol, value in settings.items():
            text, n = re.subn(r"(?m)^(%s\s*=\s*)\S+" % symbol,
                              lambda m: m.group(1) + value, text, count=1)
            if n != 1:
                sys.exit("%s: setting %s not found" % (source, symbol))
        path = os.path.join(out, name)
        ext = os.path.splitext(source)[1]
        with open(path + ext, "w", encoding="latin-1", newline="\r\n") as fp:
            fp.write(text)
        for old in (path + ".bin", path + ".lst"):
            if os.path.exists(old):
                os.remove(old)
        subprocess.run([os.path.join(tool, "as65.exe"), "-l" + name + ".lst", "-m", "-w",
                        "-h0", "-q", "-z", "-o" + name + ".bin"] + flags + [name + ext],
                       cwd=out, check=True, capture_output=True)
        with open(path + ".lst", encoding="latin-1") as fp:
            listing = fp.read()
        with open(path + ".bin", "rb") as fp:
            code = fp.read()
        if "No errors in pass 2" not in listing:
            sys.exit("%s: assembly failed, see %s.lst" % (source, path))
        if name == "decimal":
            # The program at 0x0200 ends with STP; ERROR (0x0b) is then 0 when
            # every operand pair passed.
            image = bytearray(65536)
            image[0x200:0x200 + len(code)] = code
            suites[name] = (bytes(image), 0x200, "STP", 0x0b, 0)
        else:
            # as65 writes from the zero page data (0x000a) to 0xffff.
            image = bytes(65536 - len(code)) + code
            loop = re.search(r"(?m)^([0-9a-f]{4}) : 4c[0-9a-f]{4}\s+>\s+jmp \*\s+;test passed",
                             listing)
            number = re.search(r"(?m)^([0-9a-f]{4}) : 00\s+(?:test_case|I_src)\s+ds", listing)
            suites[name] = (image, 0x400, int(loop.group(1), 16),
                            int(number.group(1), 16), None)
    return suites


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    for name, (image, start, success, info, value) in build(sys.argv[1], sys.argv[2]).items():
        print("%-10s start %04X success %s info byte %04X" %
              (name, start, success if success == "STP" else "%04X" % success, info))
