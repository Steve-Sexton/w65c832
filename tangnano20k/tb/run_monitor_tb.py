#!/usr/bin/env python3
"""Simulate the HDMI output of the board.

  python run_monitor_tb.py

  pins             each port in hdmi_test.cst is on its pin, and there is no other
  tb_video_timing  sync and picture times of 640 x 480 at 60 Hz
  tb_tmds_encoder  all byte values against the DVI rules
  tb_hdmi_phy      the serializer sends each symbol, bit 0 first
  tb_hdmi_test     the whole test design. The bench reads the HDMI pins as a monitor
                   does. Each of the 2400 characters must be the one of
                   tools/layout.py. With S2 down: each pixel of the 8 color bars
  defect           a planted defect must fail its own checks and no other

Needs Icarus Verilog (OSS CAD Suite). Works in tb/build/monitor and deletes it after
a pass.
"""
import os
import re
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

TB = os.path.dirname(os.path.abspath(__file__))
HERE = os.path.dirname(TB)
WORK = os.path.join(TB, "build", "monitor")
sys.path[:0] = [HERE, os.path.join(HERE, "tools")]
import build  # noqa: E402  (puts the OSS CAD Suite on the PATH)
import layout  # noqa: E402

SOURCES = build.BUILDS["hdmitest"][2]
# The ports of the design. No header pin.
PINS = {"clk": 4, "s2": 87, **{"led_n[%d]" % n: 15 + n for n in range(6)},
        "tmds_clk_p": 33, "tmds_clk_n": 34, "tmds_d_p[0]": 35, "tmds_d_n[0]": 36,
        "tmds_d_p[1]": 37, "tmds_d_n[1]": 38, "tmds_d_p[2]": 39, "tmds_d_n[2]": 40}
PALETTE = [0x000000, 0x0000AA, 0x00AA00, 0x00AAAA, 0xAA0000, 0xAA00AA, 0xAA5500, 0xAAAAAA,
           0x555555, 0x5555FF, 0x55FF55, 0x55FFFF, 0xFF5555, 0xFF55FF, 0xFFFF55, 0xFFFFFF]
BARS = [0x000000, 0x0000FF, 0x00FF00, 0x00FFFF, 0xFF0000, 0xFF00FF, 0xFFFF00, 0xFFFFFF]

UNITS = {"tb_video_timing": "video_timing.v", "tb_tmds_encoder": "tmds_encoder.v",
         "tb_hdmi_phy": "hdmi_phy.v"}
PHY, TMDS, TIMING = ("rtl/video/" + n for n in ("hdmi_phy.v", "tmds_encoder.v", "video_timing.v"))
TEXT_FILE = "build/page1_text.hex"
COLORS = """  out_red   <= s2_sync[1] ? { 8 { bar[2] } } : red;
  out_green <= s2_sync[1] ? { 8 { bar[1] } } : green;
  out_blue  <= s2_sync[1] ? { 8 { bar[0] } } : blue;
"""
SWAPPED = COLORS.replace("out_red ", "out_x ").replace("out_blue", "out_red ").replace("out_x ", "out_blue")
WRONG_CELL = 22, 10     # row and column of the "R" of "REP #30"
EXTRA_LINE = TIMING, "V_BP     = 33", "V_BP     = 34"
H_POLARITY = TIMING, "H_POL    = 0", "H_POL    = 1"
V_POLARITY = TIMING, "V_POL    = 0", "V_POL    = 1"
# (what is wrong, (file, text, new text), bench or view, checks that must fail)
DEFECTS = [
    ("serializer bits 7 and 8 swapped", (PHY, ".D7(sym[i*10+7]), .D8(sym[i*10+8])",
                                         ".D7(sym[i*10+8]), .D8(sym[i*10+7])"), "tb_hdmi_phy", None),
    ("no DC balance", (TMDS, "cnt == 0 || diff == 0", "1"), "tb_tmds_encoder", None),
    ("one line too many", EXTRA_LINE, "tb_video_timing", None),
    ("hsync polarity", H_POLARITY, "tb_video_timing", None),
    ("vsync polarity", V_POLARITY, "tb_video_timing", None),
    ("one line too many", EXTRA_LINE, "page", {"vsync", "frame"}),
    ("hsync polarity", H_POLARITY, "page", {"hsync"}),
    # The bench finds the start of the frame with this sync, so it sees all of these.
    ("vsync polarity", V_POLARITY, "page", {"vsync", "frame", "picture", "leds"}),
    ("red and blue swapped", ("rtl/hdmi_test_top.v", COLORS, SWAPPED), "page", {"picture"}),
    ("red and blue swapped", ("rtl/hdmi_test_top.v", COLORS, SWAPPED), "bars", {"picture"}),
    ("one wrong character", (TEXT_FILE, None, None), "page", {"row %d column %d" % WRONG_CELL}),
]


def pins(text):
    """Pins that differ from the list of the design, and ports without a pin."""
    found = {port: int(pin) for port, pin in re.findall(r'^IO_LOC\s+"(.*?)"\s+(\d+);', text, re.M)}
    return sorted("%s on %s" % (port, found.get(port)) for port in set(found) | set(PINS)
                  if found.get(port) != PINS.get(port))


def characters(frame, page):
    """(row, column) of each character of the frame that is not the one of the page."""
    with open(os.path.join(HERE, "rtl", "video", "font.hex")) as fp:
        font = [int(line, 16) for line in fp]
    wrong = []
    for row in range(layout.ROWS):
        for column in range(layout.COLUMNS):
            color = page.attr[row][column]
            code = ord(page.text[row][column])
            for y in range(16):
                dots = font[code * 16 + y]
                want = [PALETTE[color & 15 if dots >> 7 - x & 1 else color >> 4] for x in range(8)]
                start = (row * 16 + y) * 640 + column * 8
                if frame[start:start + 8] != want:
                    wrong.append((row, column))
                    break
    return wrong


def prepare(number, change):
    """A copy of the design in its own folder, with one change."""
    work = os.path.join(WORK, str(number))
    os.makedirs(os.path.join(work, "rtl", "video"))
    os.makedirs(os.path.join(work, "build"))
    layout.write(os.path.join(work, "build"))
    for name in SOURCES + ["rtl/video/font.hex"]:
        shutil.copy(os.path.join(HERE, name), os.path.join(work, name))
    if change:
        path = os.path.join(work, change[0])
        with open(path) as fp:
            text = fp.read()
        if change[0] == TEXT_FILE:
            lines = text.split("\n")
            cell = WRONG_CELL[0] * 128 + WRONG_CELL[1]
            lines[cell] = "%02x" % (int(lines[cell], 16) + 1)
            new = "\n".join(lines)
        else:
            assert text.count(change[1]) == 1, change
            new = text.replace(change[1], change[2])
        with open(path, "w") as fp:
            fp.write(new)
    return work


def simulate(number, change, bench, sources, *args):
    """Returns the folder, the text of the bench and its result."""
    work = prepare(number, change)
    build.tool("iverilog", "-g2012", "-s", bench, "-o", os.path.join(work, "bench.vvp"),
               os.path.join(TB, bench + ".v"), os.path.join(TB, "gowin_prims_sim.v"),
               *(os.path.join(work, name) for name in sources))
    text = subprocess.run(["vvp", "-n", "bench.vvp", *args], cwd=work, capture_output=True, text=True).stdout
    return work, text, bench + ": ALL TESTS PASSED" in text


def unit(number, bench, change):
    """Returns the set of checks that fail, and a note."""
    _, text, passed = simulate(number, change, bench, ["rtl/video/" + UNITS[bench]])
    failed = re.findall(r"FAIL: (.*)", text)
    if passed:
        return set(), "all checks right"
    return set(failed or ["no result"]), "%d checks fail" % len(failed)


def screen(number, view, change):
    """The same for the picture on the HDMI pins, for view = page or bars."""
    args = ["+bars"] if view == "bars" else []
    if view == "bars" or change:
        args.append("+short")
    work, text, passed = simulate(number, change, "tb_hdmi_test", SOURCES, *args)
    failed = set(re.findall(r"FAIL: (\w+)", text))
    if not passed and not failed or not os.path.exists(os.path.join(work, "frame.hex")):
        return failed | {"no result"}, "no result"
    with open(os.path.join(work, "frame.hex")) as fp:
        frame = [int(line, 16) if "x" not in line else None for line in fp if line[0] != "/"]
    if view == "page":
        wrong = characters(frame, layout.page1())
        note = "%d of 2400 characters wrong" % len(wrong)
        failed |= {"row %d column %d" % cell for cell in wrong} if len(wrong) < 10 else {"picture"}
    else:
        wrong = sum(pixel != BARS[n % 640 // 80] for n, pixel in enumerate(frame))
        wrong += abs(len(frame) - 640 * 480)
        note = "%d of 307200 pixels of the bars wrong" % wrong
        failed |= {"picture"} if wrong else set()
    return failed, note + (", sync and symbols right" if passed else "")


def main():
    if len(sys.argv) != 1:
        sys.exit(__doc__)
    shutil.rmtree(WORK, ignore_errors=True)
    with open(os.path.join(HERE, "hdmi_test.cst")) as fp:
        cst = fp.read()
    bad_cst = cst.replace('"tmds_d_p[0]" 35', '"tmds_d_p[0]" 39')
    jobs = [("page", None, None, None), ("bars", None, None, None)]
    jobs += [(bench, None, None, None) for bench in UNITS]
    jobs += [(bench, name, change, expected) for name, change, bench, expected in DEFECTS]

    def run(item):
        number, (bench, _, change, _) = item
        return (unit if bench in UNITS else screen)(number, bench, change)

    failures = 0

    def report(ok, name, note):
        nonlocal failures
        failures += not ok
        print("%s  %-15s %s" % ("PASS" if ok else "FAIL", name, note), flush=True)

    report(not pins(cst), "pins", ", ".join(pins(cst)) or "%d ports, only LEDs, S2, clock and HDMI" % len(PINS))
    report(len(pins(bad_cst)) == 1, "pins", "defect one HDMI pin wrong: " + ", ".join(pins(bad_cst)))
    # The long simulations start first.
    order = sorted(enumerate(jobs), key=lambda item: item[1][0] in UNITS)
    with ThreadPoolExecutor(8) as pool:
        for (_, (bench, defect, _, expected)), (failed, note) in zip(order, pool.map(run, order)):
            name = "tb_hdmi_test" if bench not in UNITS else bench
            if defect:
                ok = bool(failed) if expected is None else failed == expected
                note = "defect %s: %s" % (defect, note)
                if bench not in UNITS:
                    note += ". Fails: " + ", ".join(sorted(failed))
            else:
                ok = not failed
                note += "" if ok else ". Fails: " + ", ".join(sorted(failed))
            report(ok, name, note)
    if failures:
        print("%d failed. See %s" % (failures, WORK))
        return 1
    shutil.rmtree(WORK)
    if not os.listdir(os.path.dirname(WORK)):
        os.rmdir(os.path.dirname(WORK))
    print("all benches passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
