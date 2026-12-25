#!/usr/bin/env python3
"""Simulate the two HDMI designs of the board, hdmitest and monitor.

  python run_monitor_tb.py             everything
  python run_monitor_tb.py <text>      only jobs with this text in their line

  pins             each port in the .cst file is on its pin, and there is no other
  tb_video_timing  sync and picture times of 640 x 480 at 60 Hz
  tb_tmds_encoder  all byte values against the DVI rules
  tb_hdmi_phy      the serializer sends each symbol, bit 0 first
  tb_hdmi_test     hdmitest. The bench reads the HDMI pins as a monitor does. Each of the
                   2400 characters must be the one of tools/layout.py. With S2 down: each
                   pixel of the 8 color bars
  tb_hold          the debug port of the CPU: a program with stops does the same as
                   without them, with an interrupt at each instruction
  tb_monitor       the monitor without the video: after each instruction, the text and
                   color of all 2400 characters must show the values of the CPU. A model
                   in this script makes the expected screen, with yellow and counters
  tb_monitor_pins  the whole monitor, read from the HDMI pins, one time in each mode
  defect           a planted defect must fail its own checks

Needs Icarus Verilog (OSS CAD Suite) and naken_asm (or NAKEN_ASM). Works in
tb/build/monitor and deletes it after a pass.
"""
import os
import re
import shutil
import subprocess
import sys
import types
from concurrent.futures import ThreadPoolExecutor

TB = os.path.dirname(os.path.abspath(__file__))
HERE = os.path.dirname(TB)
WORK = os.path.join(TB, "build", "monitor")
sys.path[:0] = [HERE, os.path.join(HERE, "tools")]
import build  # noqa: E402  (puts the OSS CAD Suite on the PATH)
import layout  # noqa: E402
import run_cpu_tests  # noqa: E402

SOURCES = build.BUILDS["hdmitest"][2]
FONT = ["rtl/video/font_0.hex", "rtl/video/font_1.hex"]
# The ports of the design. No header pin.
PINS = {"clk": 4, "s2": 87, **{"led_n[%d]" % n: 15 + n for n in range(6)},
        "tmds_clk_p": 33, "tmds_clk_n": 34, "tmds_d_p[0]": 35, "tmds_d_n[0]": 36,
        "tmds_d_p[1]": 37, "tmds_d_n[1]": 38, "tmds_d_p[2]": 39, "tmds_d_n[2]": 40}
MONITOR_PINS = {**PINS, "uart_tx": 69, "uart_rx": 70, "sd_clk": 83, "sd_cmd": 82, "sd_dat0": 84, "sd_dat3": 81,
                "rgb_led": 79}
del MONITOR_PINS["s2"]
PALETTE = [0x000000, 0x0000AA, 0x00AA00, 0x00AAAA, 0xAA0000, 0xAA00AA, 0xAA5500, 0xAAAAAA,
           0x555555, 0x5555FF, 0x55FF55, 0x55FFFF, 0xFF5555, 0xFF55FF, 0xFFFF55, 0xFFFFFF]
BARS = [0x000000, 0x0000FF, 0x00FF00, 0x00FFFF, 0xFF0000, 0xFF00FF, 0xFFFF00, 0xFFFFFF]

UNITS = {"tb_video_timing": "video_timing.v", "tb_tmds_encoder": "tmds_encoder.v",
         "tb_hdmi_phy": "hdmi_phy.v"}
PHY, TMDS, TIMING = ("rtl/video/" + n for n in ("hdmi_phy.v", "tmds_encoder.v", "video_timing.v"))
TEXT_FILE = "build/page1_text_1.hex"          # rows 16 to 29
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


def pins(text, ports):
    """Pins that differ from the list of the design, and ports without a pin."""
    found = {port: int(pin) for port, pin in re.findall(r'^IO_LOC\s+"(.*?)"\s+(\d+);', text, re.M)}
    return sorted("%s on %s" % (port, found.get(port)) for port in set(found) | set(ports)
                  if found.get(port) != ports.get(port))


def characters(frame, page):
    """(row, column) of each character of the frame that is not the one of the page."""
    font = []
    for name in FONT:
        with open(os.path.join(HERE, name)) as fp:
            font += [int(line, 16) for line in fp]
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


def read_frame(work):
    with open(os.path.join(work, "frame.hex")) as fp:
        return [int(line, 16) if "x" not in line else None for line in fp if line[0] != "/"]


def prepare(number, change):
    """A copy of the design in its own folder, with one change."""
    work = os.path.join(WORK, str(number))
    os.makedirs(os.path.join(work, "rtl", "video"))
    os.makedirs(os.path.join(work, "build"))
    layout.write(os.path.join(work, "build"))
    for name in SOURCES + FONT:
        shutil.copy(os.path.join(HERE, name), os.path.join(work, name))
    if change:
        path = os.path.join(work, change[0])
        with open(path) as fp:
            text = fp.read()
        if change[0] == TEXT_FILE:
            lines = text.split("\n")
            cell = WRONG_CELL[0] * 128 + WRONG_CELL[1] - 2048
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
               *(os.path.join(TB, name) for name in (bench + ".v", "hdmi_screen.v", "gowin_prims_sim.v")),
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
    frame = read_frame(work)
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


# ---- The monitor design ----

PARTS = ["w65c832.v", "addressing_mode.v", "reg_mode.v", "peripherals.v", "sd_card.v", "spi.v", "uart.v"]
SYSTEM = ["rtl/monitor_%s.v" % n for n in ("system", "run", "values", "paint", "memory_bus")]
DEMO, MODES, HOLD = "asm/monitor_demo.asm", "tb/tb_monitor.asm", "tb/tb_hold.asm"
ALL_MODES = {(1, 1, 1, 1)} | {(e16, e8, m, x) for e16, e8 in ((1, 0), (0, 0), (0, 1)) for m in (0, 1) for x in (0, 1)}
# (program, arguments, what the screens must show at least one time). There is no SD card.
# With +demo the CPU must never wait for it or stop. The run at full speed must do 8 passes
# of the demo: then it had each color and each digit.
RUNS = [
    (DEMO, ["+demo", "+screens=270", "+irq=20", "+nmi=60"], {"SLOW", "RESET", "irq", "nmi", "brk"}),
    (MODES, ["+screens=97", "+pulse=78"], ALL_MODES | {"SLOW", "WAIT", "BUS WAIT", "irq"}),
    (HOLD, ["+screens=85", "+irq=12", "+nmi=40"], {"STOPPED", "irq", "nmi", "brk"}),
    (DEMO, ["+demo", "+screens=8", "+speed=5"], {"RUN", "8 passes"}),
    (DEMO, ["+demo", "+screens=100", "+free"], {"SLOW"}),
]
RATES = len(RUNS)               # one more run: only the 5 slow speeds
CLOCK = 20000                   # clocks in a second for the last two
# The demo at the HDMI pins, stopped in each group of modes: (instruction, E16, E8)
STOPS = [(16, 1, 1), (32, 1, 0), (56, 0, 1), (79, 0, 0)]
CPU_FILE = "src/w65c832.v"
RUN, VALUES, PAINT = ("rtl/monitor_%s.v" % n for n in ("run", "values", "paint"))
# (what is wrong, (file, text, new text), number in RUNS, or kind and stops of tb_hold, or
# an item of STOPS for tb_monitor_pins)
MONITOR_DEFECTS = [
    ("the hold drops a waiting NMI", (CPU_FILE, "else if (cpu_enable && button_halt && !mem_bus_halted && state",
                                      "else if (clock_div[0] == 0 && button_halt && !mem_bus_halted && state"),
     (2, 1)),
    ("a cut block move goes back 2 bytes", (CPU_FILE, "              pc <= pc - (size_x == SIZE_32 ? 1 : 3);",
                                            "              pc <= pc - (size_x == SIZE_32 ? 1 : 2);"), (0, 0)),
    ("two flags exchanged", (VALUES, "{ 3'd0, n_flags[1] }, { 3'd0, n_flags[0] }",
                             "{ 3'd0, n_flags[0] }, { 3'd0, n_flags[1] }"), 0),
    ("the copy comes inside an instruction", (RUN, "if (held && !fresh && !full", "if (stop && !fresh && !full"), 0),
    ("the CPU goes on while the painter works", (RUN, "fresh && due && !busy && !frame", "fresh && due"), 4),
    ("each byte of a block move counts", (VALUES, "!request && !again", "!request"), 0),
    ("X keeps its upper digits with X = 1", (VALUES, "x_8 ? { 24'd0, reg_x[7:0] } : reg_x", "reg_x"), 1),
    ("yellow only until the next frame", (VALUES, "else if (!partial) old <= now;", "else old <= now;"), 1),
    ("a write to 0x2205 does not mark 0x0205", (PAINT, "a[13] && a[15:14] != 0", "a[13]"), 1),
    ("I/O shows as a byte", (PAINT, "entry[21:15] >= 91 && !is_memory", "0"), 1),
    ("zeros before a number", (PAINT, "leading <= blank;", "leading <= 0;"), 0),
    ("the painter reads while the CPU writes", (PAINT, "if (kind[2] && cpu_write) phase <= 3;", ""), 3),
    ("the demo reads the SD card", ("build/program.asm", "  sep #0x30              ; 8 bit A, X and Y",
                                    "  sep #0x20              ; 8 bit A"), 3),
    ("the painter starts at line 0", (RUN, "vblank_sync[1] && !vblank_sync[2]", "!vblank_sync[1] && vblank_sync[2]"),
     STOPS[0]),
    ("yellow at full speed", (VALUES, "changed = full ? 25'd0 :", "changed ="), 3),
]


def monitor_folder(number, program, change):
    """The sources of the monitor with one change, and a program, in their own folder."""
    work = os.path.join(WORK, str(number))
    shutil.copytree(run_cpu_tests.SRC, os.path.join(work, "src"))
    os.makedirs(os.path.join(work, "rtl", "video"))
    os.makedirs(os.path.join(work, "build"))
    layout.write(os.path.join(work, "build"))
    for name in build.BUILDS["monitor"][2] + FONT:
        if name.startswith("rtl/"):
            shutil.copy(os.path.join(HERE, name), os.path.join(work, name))
    shutil.copy(os.path.join(HERE, program), os.path.join(work, "build", "program.asm"))
    if change:
        path = os.path.join(work, change[0])
        text = run_cpu_tests.read(path)
        assert text.count(change[1]) == 1, change
        run_cpu_tests.write(path, text.replace(change[1], change[2]))
    base = os.path.join(work, "build", "program")
    build.assemble(base + ".asm", base, 0xC000)
    build.memory_blocks(base)
    return work


def compile_monitor(work, bench, files, *flags):
    build.tool("iverilog", "-g2012", "-DTANG_NANO", "-DRGB_LED", "-DDEBUG_PORT", "-I", os.path.join(work, "src"),
               "-s", bench, *flags, "-o", os.path.join(work, "bench.vvp"), os.path.join(TB, bench + ".v"),
               *(os.path.join(work, name) for name in files), *(os.path.join(work, "src", name) for name in PARTS))


def run_bench(work, bench, *args):
    text = subprocess.run(["vvp", "-n", "bench.vvp", *args], cwd=work, capture_output=True, text=True).stdout
    failed = re.findall(r"FAIL: (.*)", text)
    if bench + ": ALL TESTS PASSED" not in text and not failed:
        failed = ["no result"]
    return failed, text


def hold(number, kind, stops, change):
    work = monitor_folder(number, HOLD, change)
    compile_monitor(work, "tb_hold", ["rtl/monitor_memory_bus.v"])
    failed, _ = run_bench(work, "tb_hold", "+kind=%d" % kind, "+stops=%d" % stops)
    note = "%s, %s" % (("IRQ", "NMI", "NMI while held", "IRQ while held")[kind],
                       ("single steps", "long stops", "random stops")[stops])
    return failed, note + "".join(". " + f for f in failed[:1])


def screens(work, speed=2):
    """The screens of a run, one after the other: the values that the screen must show (for
    layout.page1), and the text and the colors that the design made. The values come from
    the events in screens.txt and the program. The last item has no text: it gives a set of
    all that the run showed."""
    with open(os.path.join(work, "build", "program.bin"), "rb") as fp:
        memory = bytearray(0x4000) + fp.read()
    memory += bytes(65536 - len(memory))
    count = dict(instructions=0, irq=0, nmi=0, brk=0)
    written, seen = set(), set()
    last = move = v = None      # the values after the last instruction, an open block move
    last_steps = passes = 0
    with open(os.path.join(work, "screens.txt")) as fp:
        lines = fp.read().split("\n")
    for n, line in enumerate(lines):
        word = line.split(" ")
        if word[0] == "S":
            written = set()
            kind, address = int(word[1]), word[2]
            if kind:
                count[("irq", "nmi")[kind - 1]] += 1
                seen.add(("irq", "nmi")[kind - 1])
            elif move != address:
                count["instructions"] += 1
            move = None
        elif word[0] == "O":
            if word[1] in ("44", "54"):
                move = address
            if word[1] in ("00", "02"):
                count["brk"] += 1
                seen.add("brk")
        elif word[0] == "W":
            target = int(word[1], 16)
            if target < 0x4000:
                memory[layout.place(target)] = int(word[2], 16)
            passes += target == 0x0230
            if passes == 8:
                seen.add("8 passes")
            if target < 0x10000:
                written.add(layout.place(target))
        elif word[0] == "P":
            step, state, opcode, steps = int(word[1]), int(word[11]), word[12], int(word[13])
            a, x, y, s, d, pc, pbr, dbr, flags = (int(t.replace("x", "0"), 16) for t in word[2:11])
            e16, e8, p = flags >> 9, flags >> 8 & 1, flags & 255
            if p & 0x10 or e16 and e8:
                x, y = x & 255, y & 255
            registers = dict(a=a, x=x, y=y, s=s, d=d, pc=pc, pbr=pbr, dbr=dbr, p=p, e16=e16, e8=e8)
            now = dict(registers, **{name: p >> i & 1 for i, name in enumerate(layout.FLAGS)})
            full = speed == 5
            state = ("RESET" if state < 2 else "ERROR" if state == 62 else "STOPPED" if state == 63 else
                     "WAIT" if state == 4 and opcode == "cb" else
                     "BUS WAIT" if state != 2 and steps - last_steps > 8300 else "RUN" if full else "SLOW")
            seen |= {state, (e16, e8, p >> 5 & 1, p >> 4 & 1)}
            v = types.SimpleNamespace(
                **registers, **count, clocks=2 * steps, state=state, speed=speed, window=d,
                changed={name for name in now if last and not full and now[name] != last[name]},
                written=set() if full else set(written),
                memory=lambda t, image=bytes(memory): image[layout.place(t)])
            if step:
                last, last_steps = now, steps
        elif word[0] == "T":
            yield v, bytes.fromhex(word[1]), bytes.fromhex(lines[n + 1].split(" ")[1])
    yield v, None, seen


def monitor(number, run, change):
    if run == RATES:
        work = monitor_folder(number, DEMO, change)
        compile_monitor(work, "tb_monitor", SYSTEM, "-Ptb_monitor.CLOCK=%d" % CLOCK)
        failed, _ = run_bench(work, "tb_monitor", "+rates")
        return failed, "1, 2, 5, 10 and 50 instructions each second" + "".join(". " + f for f in failed[:1])
    program, args, wanted = RUNS[run]
    work = monitor_folder(number, program, change)
    compile_monitor(work, "tb_monitor", SYSTEM, *(["-Ptb_monitor.CLOCK=%d" % CLOCK] if "+free" in args else []))
    failed, text = run_bench(work, "tb_monitor", *args)
    speed = 5 if "+speed=5" in args else 2
    # At full speed the bytes of memory can change while the painter works.
    skip = {(16 + row, col + i) for row in range(8) for col in (39, *range(56, 80, 3)) for i in (0, 1)
            if speed == 5}
    shown = wrong = 0
    first = ""
    for v, text_bytes, colors in screens(work, speed):
        if text_bytes is None:
            missing = wanted - colors
            break
        page = layout.page1(v)
        shown += 1
        for row in range(layout.ROWS):
            for col in range(layout.COLUMNS):
                want = ord(page.text[row][col]), page.attr[row][col]
                if want != (text_bytes[row * 80 + col], colors[row * 80 + col]) and (row, col) not in skip:
                    wrong += 1
                    first = first or "screen %d row %d column %d" % (shown, row, col)
    if wrong:
        failed.append("first in " + first)
    if missing:
        failed.append("not seen: %s" % sorted(map(str, missing)))
    clocks = re.search(r"painter (\d+) clocks", text)
    note = "%s, %s: %d screens, %d characters wrong, painter %s clocks" % (
        os.path.basename(program), "full speed" if speed == 5 else "free" if "+free" in args else "in steps", shown, wrong, clocks and clocks[1])
    return failed, note + "".join(". " + f for f in failed[:3])


def monitor_pins(number, stop, e16, e8, change=None):
    work = monitor_folder(number, DEMO, change)
    for block in [*range(8, 16), *range(24, 32)]:
        shutil.copy(os.path.join(work, "build", "program_%02d.txt" % block),
                    os.path.join(work, "build", "monitor_demo_%02d.txt" % block))
    for name in "hdmi_screen.v", "gowin_prims_sim.v":
        shutil.copy(os.path.join(TB, name), os.path.join(work, name))
    files = [name for name in build.BUILDS["monitor"][2] if name.startswith("rtl/")]
    compile_monitor(work, "tb_monitor_pins", files + ["hdmi_screen.v", "gowin_prims_sim.v"])
    failed, _ = run_bench(work, "tb_monitor_pins", "+stop=%d" % stop)
    v = list(screens(work))[-1][0]
    if failed or v is None:
        return failed or ["no values"], ", ".join(failed)
    wrong = characters(read_frame(work), layout.page1(v))
    if wrong:
        failed.append("first at row %d column %d" % wrong[0])
    if (v.e16, v.e8) != (e16, e8):
        failed.append("not the wanted mode")
    return failed, "E16 = %d, E8 = %d, PC = %04X: %d of 2400 characters wrong%s" % (
        v.e16, v.e8, v.pc, len(wrong), "".join(". " + f for f in failed))


def main():
    if len(sys.argv) > 2 or sys.argv[1:2] in (["-h"], ["--help"]):
        sys.exit(__doc__)
    only = sys.argv[1] if len(sys.argv) == 2 else ""
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_cpu_tests.SRC = os.path.join(WORK, "cpu")
    run_cpu_tests.prepare_sources()

    # (bench, defect, function with the number of its folder, checks that must fail: None
    # for a good design, True for any)
    jobs = [("tb_hdmi_test", "", lambda n, v=view: screen(n, v, None), None) for view in ("page", "bars")]
    jobs += [("tb_monitor_pins", "", lambda n, s=stop: monitor_pins(n, *s), None) for stop in STOPS]
    jobs += [("tb_monitor", "", lambda n, r=run: monitor(n, r, None), None) for run in range(RATES + 1)]
    for name, change, bench, expected in DEFECTS:
        if bench in UNITS:
            jobs.append((bench, name, lambda n, b=bench, c=change: unit(n, b, c), True))
        else:
            jobs.append(("tb_hdmi_test", name, lambda n, b=bench, c=change: screen(n, b, c), expected))
    for name, change, run in MONITOR_DEFECTS:
        if run in STOPS:
            jobs.append(("tb_monitor_pins", name, lambda n, r=run, c=change: monitor_pins(n, *r, c), True))
        elif isinstance(run, tuple):
            jobs.append(("tb_hold", name, lambda n, r=run, c=change: hold(n, *r, c), True))
        else:
            jobs.append(("tb_monitor", name, lambda n, r=run, c=change: monitor(n, r, c), True))
    jobs += [("tb_hold", "", lambda n, k=kind, s=stops: hold(n, k, s, None), None)
             for kind in range(4) for stops in range(3)]
    jobs += [(bench, "", lambda n, b=bench: unit(n, b, None), None) for bench in UNITS]
    jobs = [job for job in jobs if only in "%s %s" % (job[0], "defect " + job[1] if job[1] else "")]
    failures = 0

    def report(ok, name, note):
        nonlocal failures
        failures += not ok
        print("%s  %-15s %s" % ("PASS" if ok else "FAIL", name, note), flush=True)

    for name, ports in ("hdmi_test.cst", PINS), ("monitor.cst", MONITOR_PINS):
        with open(os.path.join(HERE, name)) as fp:
            cst = fp.read()
        good, bad = pins(cst, ports), pins(cst.replace('"tmds_d_p[0]" 35', '"tmds_d_p[0]" 39'), ports)
        report(not good, "pins", "%s: %s" % (name, ", ".join(good) or "%d ports" % len(ports)))
        report(len(bad) == 1, "pins", "%s, defect one HDMI pin wrong: %s" % (name, ", ".join(bad)))
    with ThreadPoolExecutor(10) as pool:
        results = pool.map(lambda item: item[1][2](item[0]), enumerate(jobs))
        for (bench, defect, _, expected), (failed, note) in zip(jobs, results):
            ok = not failed if expected is None else bool(failed) if expected is True else failed == expected
            if defect:
                note = "defect %s: %s" % (defect, note)
            if bench == "tb_hdmi_test" and failed:
                note += ". Fails: " + ", ".join(sorted(failed))
            report(ok, bench, note)
    if failures:
        print("%d failed. See %s" % (failures, WORK))
        return 1
    shutil.rmtree(WORK)
    if not os.listdir(os.path.dirname(WORK)):
        os.rmdir(os.path.dirname(WORK))
    print("passed (only a part was run)" if only else "all benches passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
