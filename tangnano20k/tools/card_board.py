#!/usr/bin/env python3
"""Compare what the CPU reads from a real SD card with a copy of the card on the PC.

  python build.py cardtest
  python tools/card_board.py card.bin [--fs build/cardtest.fs] [--port COM9] [--passes 3]

card.bin has the first 16 MB of the card (or more), read as raw sectors. ../../docs/testing.md
shows how to make it. Nothing is written to the card, not by this tool and not by the design.
The card must be a standard SD card of 2 GB or less, not SDHC or SDXC.
"""
import argparse
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

SIZE = 16 * 1024 * 1024
# As in asm/cardtest.asm.
SECTORS = [0x00C000] + [0x010000 + 0x03FC00 * n for n in range(63)]


def checksum(data, s=0):
    for byte in data:
        s = ((s << 1 | s >> 31) & 0xFFFFFFFF) + byte & 0xFFFFFFFF
    return s


def expected(image, number):
    """The lines of one pass."""
    lines = ["cardtest", "jumps %08X" % checksum(image[a] for a in SECTORS)]
    lines += ["sector %08X %08X" % (a, checksum(image[a:a + 512])) for a in SECTORS]
    return lines + ["loads %02X" % (2 * len(SECTORS) & 255), "end %02X!" % number]


def judge(text, image, show=print):
    """Compares all complete passes in the text. -> number of wrong passes, number of passes"""
    wrong = passes = 0
    for found in re.finditer(r"cardtest\r\n(?:(?!cardtest).)*?end ([0-9A-F]{2})!\r\n", text, re.S):
        got, want = found[0].split("\r\n")[:-1], expected(image, int(found[1], 16))
        bad = [(g, w) for g, w in zip(got, want) if g != w] or ([("%d lines" % len(got), len(want))] if len(got) != len(want) else [])
        passes += 1
        wrong += bool(bad)
        show("%s: pass %s, %d sectors, jumps and loads%s" % (
            "FAIL" if bad else "PASS", found[1], len(SECTORS),
            "".join("\n  got %s, the PC has %s" % b for b in bad[:5]) + ("\n  %d lines are wrong" % len(bad) if bad else "")))
    return wrong, passes


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("image")
    ap.add_argument("--fs", default="build/cardtest.fs")
    ap.add_argument("--port")
    ap.add_argument("--passes", type=int, default=3)
    a = ap.parse_args()
    with open(a.image, "rb") as fp:
        image = fp.read(SIZE)
    if len(image) < SIZE:
        sys.exit("%s has %d bytes, 16 MB are needed" % (a.image, len(image)))
    useful = len({image[n:n + 512] for n in SECTORS})
    print("%d of %d sectors have different content" % (useful, len(SECTORS)))
    if useful < 16:
        sys.exit("The test shows nothing with so many equal sectors. Use a card with 16 MB of files or more.")
    import serial
    import board
    link = serial.Serial(a.port or board.find_port(), 115200, timeout=0.1)
    link.reset_input_buffer()
    board.load(a.fs)
    text, last = b"", time.time()
    while text.count(b"!\r\n") < a.passes and time.time() < last + 10:
        more = link.read(4096)
        if more:
            text, last = text + more, time.time()
    text = text.decode("latin-1")
    wrong, passes = judge(text, image)
    if passes < a.passes:
        print("FAIL: %d of %d passes, then the design was silent. Last output: %r" % (passes, a.passes, text[-60:]))
        if "jumps" not in text:
            print("The card does not answer. Is it SDHC, SDXC or not in the slot?")
        return 1
    print("SD card: %s" % ("FAIL" if wrong else "all passes are right"))
    return int(wrong != 0)


if __name__ == "__main__":
    sys.exit(main())
