#!/usr/bin/env python3
"""Simulate the two HDMI designs of the board, hdmitest and monitor.

  python run_monitor_tb.py             everything
  python run_monitor_tb.py <text>      only jobs with this text in their line

  pins             each port in the .cst file is on its pin, and there is no other
  tb_video_timing  sync and picture times of 1280 x 720 at 60 Hz
  tb_tmds_encoder  all byte values against the DVI rules
  tb_hdmi_phy      the serializers send each symbol, bit 0 first, and start right (reset delay to 3 ns)
  tb_hdmi_test     hdmitest. The bench reads the HDMI pins as a monitor does. Each dot of
                   the 2400 characters of tools/layout.py, of the white frame and of the 3
                   test fields must be right. With S2 down: each dot of the 8 color bars
  tb_hold          the debug port of the CPU: a program with stops does the same as
                   without them, with an interrupt at each instruction
  tb_monitor       the monitor without the video: after each instruction, the text and
                   color of all 2400 characters must show the values of the CPU. A model
                   in this script makes the expected screen, with yellow and counters
  tb_monitor_pins  the whole monitor, read from the HDMI pins, one time in each mode. Then
                   the PC reads the same screen on the serial port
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

TB = os.path.dirname(os.path.abspath(__file__))
HERE = os.path.dirname(TB)
WORK = os.path.join(TB, "build", "monitor")
sys.path[:0] = [HERE, os.path.join(HERE, "tools")]
import build  # noqa: E402  (puts the OSS CAD Suite on the PATH)
import fast_build  # noqa: E402
import layout  # noqa: E402
import run_cpu_tests  # noqa: E402
import lcd_models  # noqa: E402
import run_disasm_tb  # noqa: E402  (its model of the disassembler)
from slots import Pool  # noqa: E402

SOURCES = build.BUILDS["hdmitest"][2]
FONT = ["rtl/video/font_%d.hex" % n for n in range(8)]
WIDTH, HEIGHT = 1280, 720               # dots
CELL_W, CELL_H = 16, 24                 # of a character
# The ports of the design. No header pin.
PINS = {"clk": 4, "s2": 87, **{"led_n[%d]" % n: 15 + n for n in range(6)},
        "tmds_clk_p": 33, "tmds_clk_n": 34, "tmds_d_p[0]": 35, "tmds_d_n[0]": 36,
        "tmds_d_p[1]": 37, "tmds_d_n[1]": 38, "tmds_d_p[2]": 39, "tmds_d_n[2]": 40}
MONITOR_PINS = {**PINS, "s1": 88, "uart_tx": 69, "uart_rx": 70, "sd_clk": 83, "sd_cmd": 82, "sd_dat0": 84,
                "sd_dat3": 81, "rgb_led": 79}
PALETTE = [0x000000, 0x0000AA, 0x00AA00, 0x00AAAA, 0xAA0000, 0xAA00AA, 0xAA5500, 0xAAAAAA,
           0x555555, 0x5555FF, 0x55FF55, 0x55FFFF, 0xFF5555, 0xFF55FF, 0xFFFF55, 0xFFFFFF]
BARS = [0x000000, 0x0000FF, 0x00FF00, 0x00FFFF, 0xFF0000, 0xFF00FF, 0xFFFF00, 0xFFFFFF]

UNITS = {"tb_video_timing": "video_timing.v", "tb_tmds_encoder": "tmds_encoder.v",
         "tb_hdmi_phy": "hdmi_phy.v"}
PHY, TMDS, TIMING = ("rtl/video/" + n for n in ("hdmi_phy.v", "tmds_encoder.v", "video_timing.v"))
TEXT_FILE = "build/page1_text_0.hex"          # rows 0 to 24
TOP, TEXT = "rtl/hdmi_test_top.v", "rtl/video/text_core.v"
SWAPPED = TOP, "{ out_red, out_green, out_blue } <=", "{ out_blue, out_green, out_red } <="
WRONG_CELL = 22, 10     # row and column of the "R" of "REP #30"
EXTRA_LINE = TIMING, "V_BP = 13", "V_BP = 14"
H_POLARITY = TIMING, "H_POL = 1", "H_POL = 0"
V_POLARITY = TIMING, "V_POL = 0", "V_POL = 1"
# (what is wrong, (file, text, new text), bench or view, checks that must fail)
DEFECTS = [
    ("serializer bits 7 and 8 swapped", (PHY, ".D7 (symbols[i * 10 + 7]), .D8 (symbols[i * 10 + 8])",
                                         ".D7 (symbols[i * 10 + 8]), .D8 (symbols[i * 10 + 7])"), "tb_hdmi_phy", None),
    ("the TMDS clock has 4 bits 1", (PHY, "10'b0000011111", "10'b0000001111"), "tb_hdmi_phy", None),
    ("the serializers start at the rising edge of the pixel clock", (PHY, "negedge clk_pix", "posedge clk_pix"), "tb_hdmi_phy", None),
    ("no DC balance", (TMDS, "cnt == 0 || even3", "1"), "tb_tmds_encoder", None),
    ("one line too many", EXTRA_LINE, "tb_video_timing", None),
    ("hsync polarity", H_POLARITY, "tb_video_timing", None),
    ("vsync polarity", V_POLARITY, "tb_video_timing", None),
    ("one line too many", EXTRA_LINE, "page", {"vsync", "frame"}),
    ("hsync polarity", H_POLARITY, "page", {"hsync"}),
    # The bench finds the start of the frame with this sync, so it sees all of these.
    ("vsync polarity", V_POLARITY, "page", {"vsync", "frame", "picture", "leds"}),
    ("red and blue swapped", SWAPPED, "page", {"picture"}),
    ("red and blue swapped", SWAPPED, "bars", {"picture"}),
    ("the glyphs are one line too low", (TEXT, "glyph_row <= cy;", "glyph_row <= cy - 1;"), "page", {"picture"}),
    ("the glyphs are mirrored", (TEXT, "dots5[~dot5]", "dots5[dot5]"), "page", {"picture"}),
    ("the frame has no right side", (TOP, " || x == WIDTH - 1", ""), "page", {"picture"}),
    ("a test field starts one dot too late", (TOP, "x >= 64 * CELL_W", "x > 64 * CELL_W"), "page", {"row 28 column 64"}),
    ("one wrong character", (TEXT_FILE, None, None), "page", {"row %d column %d" % WRONG_CELL}),
]


def pins(text, ports):
    """Pins that differ from the list of the design, and ports without a pin."""
    found = {port: int(pin) for port, pin in re.findall(r'^IO_LOC\s+"(.*?)"\s+(\d+);', text, re.M)}
    return sorted("%s on %s" % (port, found.get(port)) for port in set(found) | set(ports)
                  if found.get(port) != ports.get(port))


FONT_WORDS = []


def glyph(code):
    """The dots of a character: 24 lines of 16 dots. The line drawing codes go on to the edges."""
    if not FONT_WORDS:
        words = []
        for name in FONT:
            with open(os.path.join(HERE, name)) as fp:
                words.extend(int(line, 16) for line in fp)
        FONT_WORDS[:] = words           # in one step: another job can read the font at this time
    lines = []
    for word in FONT_WORDS[code * 32:code * 32 + 24]:
        dots = [word >> 15 - x & 1 for x in range(12)]
        left, right = (dots[0], dots[11]) if 0xB0 <= code < 0xE0 else (0, 0)
        lines.append((left, left, *dots, right, right))
    return lines


def drawn(page):
    """The dots that the screen must show: a list of colors for each line."""
    cells = {}
    picture = []
    for row in range(layout.ROWS):
        lines = [[] for _ in range(CELL_H)]
        for column in range(layout.COLUMNS):
            key = page.text[row][column], page.attr[row][column]
            if key not in cells:
                colors = PALETTE[key[1] >> 4], PALETTE[key[1] & 15]
                cells[key] = [[colors[dot] for dot in line] for line in glyph(ord(key[0]))]
            for line, dots in zip(lines, cells[key]):
                line += dots
        picture += lines
    return picture


def test_picture():
    """The same for hdmitest: page 1, the 3 test fields and the white frame. The lower half of the
    left side of the frame is missing."""
    picture = drawn(layout.page1())
    for y in range(28 * CELL_H, 29 * CELL_H):
        for x in range(56 * CELL_W, WIDTH):
            column = x // CELL_W
            dot = x & 1 if column < 63 else y & 1 if 64 <= column < 71 else (x ^ y) & 1 if column >= 72 else 0
            picture[y][x] = 0xFFFFFF * dot
    for y, line in enumerate(picture):
        line[-1] = 0xFFFFFF
        if y < HEIGHT // 2:
            line[0] = 0xFFFFFF
        if y in (0, HEIGHT - 1):
            line[:] = [0xFFFFFF] * WIDTH
    return picture


def characters(frame, picture):
    """(row, column) of each character of the frame with a dot that is not the one of the picture."""
    return [(row, column) for row in range(layout.ROWS) for column in range(layout.COLUMNS)
            if any(frame[y * WIDTH + column * CELL_W:y * WIDTH + (column + 1) * CELL_W]
                   != picture[y][column * CELL_W:(column + 1) * CELL_W]
                   for y in range(row * CELL_H, (row + 1) * CELL_H))]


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
            cell = WRONG_CELL[0] * layout.COLUMNS + WRONG_CELL[1]
            lines[cell] = "%02x" % (int(lines[cell], 16) + 1)
            new = "\n".join(lines)
        else:
            assert text.count(change[1]) == 1, change
            new = text.replace(change[1], change[2])
        with open(path, "w") as fp:
            fp.write(new)
    return work


def compile_bench(work, bench, files, flags=(), parameters=(), change=None):
    """Compile a bench. Returns the command that runs it in the folder work. A design with a
    defect runs in Verilator: it is 5 to 10 times faster than vvp. But a signal that nobody set
    is 0 there, not x. So the design as it is runs in vvp."""
    if change and change not in IN_VVP and fast_build.has_msvc():
        return [fast_build.compile_bench(work, bench, files, [*flags, *("-G" + p for p in parameters)], WORK)]
    build.tool("iverilog", "-g2012", *flags, "-s", bench, *("-P%s.%s" % (bench, p) for p in parameters),
               "-o", os.path.join(work, "bench.vvp"), *files)
    return ["vvp", "-n", "bench.vvp"]


def simulate(number, change, bench, sources, *args):
    """Returns the folder, the text of the bench and its result."""
    work = prepare(number, change)
    # The benches of one part are short, and the serializer needs x and the order of the edges.
    fast = change if bench not in UNITS else None
    command = compile_bench(work, bench, [
        *(os.path.join(TB, name) for name in (bench + ".v", "hdmi_screen.v", "gowin_prims_sim.v")),
        *(os.path.join(work, name) for name in sources)], change=fast)
    text = subprocess.run([*command, *args], cwd=work, capture_output=True, text=True).stdout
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
        wrong = characters(frame, test_picture())
        note = "%d of 2400 characters with a wrong dot" % len(wrong)
        failed |= {"row %d column %d" % cell for cell in wrong} if len(wrong) < 10 else {"picture"}
    else:
        wrong = sum(pixel != BARS[n % WIDTH // (WIDTH // 8)] for n, pixel in enumerate(frame))
        wrong += abs(len(frame) - WIDTH * HEIGHT)
        note = "%d of %d dots of the bars wrong" % (wrong, WIDTH * HEIGHT)
        failed |= {"picture"} if wrong else set()
    return failed, note + (", sync and symbols right" if passed else "")


# ---- The monitor design ----

PARTS = ["w65c832.v", "addressing_mode.v", "reg_mode.v", "peripherals.v", "sd_card.v", "spi.v", "uart.v", "math_unit.v"]
RTL = [n for n in build.BUILDS["monitor"][2] if n.startswith("rtl/")]
LOG = [os.path.join(TB, "monitor_log.v"), os.path.join(TB, "sd_card_model.v")]
SYSTEM = [n for n in RTL if not n.startswith("rtl/video") and n not in ("rtl/monitor_top.v", "rtl/ws2812.v")]
DEMO, MODES, HOLD, STALL = "asm/monitor_demo.asm", "tb/tb_monitor.asm", "tb/tb_hold.asm", "tb/tb_stall.asm"
BUSY = "asm/monitor_busy.asm"
ALL_MODES = {(1, 1, 1, 1)} | {(e16, e8, m, x) for e16, e8 in ((1, 0), (0, 0), (0, 1)) for m in (0, 1) for x in (0, 1)}
# (program, arguments, what the screens must show at least one time). There is no SD card.
# With +demo the CPU must never wait for it or stop. The run at full speed must do 8 passes
# of the demo: then it had each color and each digit.
RUNS = [
    (DEMO, ["+demo", "+screens=330", "+irq=20", "+nmi=100"], {"SLOW", "RESET", "irq", "nmi", "brk"}),
    (MODES, ["+screens=97", "+pulse=78"], ALL_MODES | {"SLOW", "WAIT", "BUS WAIT", "irq"}),
    (HOLD, ["+screens=85", "+irq=12", "+nmi=40"], {"STOPPED", "irq", "nmi", "brk"}),
    (DEMO, ["+demo", "+screens=8", "+speed=5"], {"RUN", "8 passes"}),
    (DEMO, ["+demo", "+screens=130", "+free"], {"SLOW"}),
    (DEMO, ["+demo", "+screens=130", "+commands"], {"SLOW", "STEP", "BREAK", "irq", "nmi", "reset"}),
    (STALL + ":sta.l", ["+screens=30", "+both=20"], {"SLOW", "BUS WAIT", "reset"}),
    (STALL + ":lda.l", ["+screens=30", "+both=20"], {"SLOW", "BUS WAIT", "reset"}),
    (STALL + ":sta.l", ["+screens=330", "+card"], {"SLOW", "BUS WAIT"}),
    (DEMO, ["+demo", "+screens=400", "+stops=1"], {"STEP", "BREAK", "irq", "nmi"}),
    (HOLD, ["+screens=20", "+stops=2"], {"STOPPED"}),
    (BUSY, ["+demo", "+screens=8", "+speed=5"], {"RUN"}),
]
RATES = len(RUNS)               # one more run: only the 5 slow speeds
CLOCK = 20000                   # clocks in a second for the runs +free and +rates
# The demo at the HDMI pins, stopped in each group of modes: (instruction, E16, E8)
STOPS = [(16, 1, 1), (32, 1, 0), (56, 0, 1), (79, 0, 0)]
CPU_FILE = "src/w65c832.v"
CONTROL, VALUES, PAINT, LINES, JOIN = (
    "rtl/monitor_%s.v" % n for n in ("control", "values", "paint", "lines", "system"))
READ_AND_WRITE = TEXT, "vb0 ? 12'd4095 : place0", "place0"
# These defects run in vvp. The first: two clocks at the same place of a memory, so the order
# inside one step of the time decides. The second: a part of the frame has no value, x.
IN_VVP = READ_AND_WRITE, V_POLARITY
# (what is wrong, (file, text, new text), number in RUNS, or kind and stops of tb_hold, or
# an item of STOPS for tb_monitor_pins)
MONITOR_DEFECTS = [
    ("the hold drops a waiting NMI", (CPU_FILE, "else if (cpu_enable && button_halt && !mem_bus_halted && state",
                                      "else if ((!mem_bus_enable || waited) && button_halt && !mem_bus_halted && state"),
     (2, 1)),
    ("a cut block move goes back 2 bytes", (CPU_FILE, "              pc_next = pc - (size_x == SIZE_32 ? 1 : 3);",
                                            "              pc_next = pc - (size_x == SIZE_32 ? 1 : 2);"), (0, 0)),
    ("two flags exchanged", (VALUES, "{ 3'd0, n_flags[1] }, { 3'd0, n_flags[0] }",
                             "{ 3'd0, n_flags[0] }, { 3'd0, n_flags[1] }"), 0),
    ("the copy comes inside an instruction", (CONTROL, "if (held && !fresh && !full && !look",
                                              "if (stop && !fresh && !full && !look"), 0),
    ("a copy at full speed comes inside an instruction", (CONTROL, " || (arrive && full && want_copy);", ";"), 3),
    ("the CPU goes on while the painter works", (CONTROL, "fresh && go && !busy && !frame", "fresh && go"), 4),
    ("each byte of a block move counts", (VALUES, "!request && !again", "!request"), 0),
    ("the wait clocks do not count", (VALUES, "(cpu_enable || bus_enable) && !reset", "cpu_enable && !reset"), 0),
    ("the clocks of a stop count", (VALUES, "(cpu_enable || bus_enable) && !reset", "!reset"), 0),
    ("X keeps its upper digits with X = 1", (VALUES, "x_8 ? { 24'd0, reg_x[7:0] } : reg_x", "reg_x"), 1),
    ("yellow shows all changes since the last stop", (VALUES, "old <= started ? at_start : live;", "old <= now;"), 9),
    ("no yellow bytes after full speed", (VALUES, "if (start || reset)\n    write_count", "if (start || full || reset)\n    write_count"), 9),
    ("no memory port for the painter while a write waits for the SD card",
     (JOIN, "port_free     = !mem_busy;", "port_free     = !mem_busy && !dbg[228];"), 6),
    ("a write to 0x2205 does not mark 0x0205", (PAINT, "a[13] && a[15:14] != 0", "a[13]"), 1),
    ("I/O shows as a byte", (PAINT, "entry[22:15] >= 139 && !is_memory", "0"), 1),
    ("the window in bank 1 shows bank 0", (PAINT, "is_memory <= bank_0 && ", "is_memory <= "), 5),
    ("zeros before a number", (PAINT, "leading <= blank;", "leading <= 0;"), 0),
    ("the painter reads while the CPU writes", (JOIN, "port_free     = !mem_busy", "port_free     = 1"), 3),
    ("the painter sees a write one clock late", (JOIN, "port_free     = !mem_busy", "port_free     = !dbg[228]"), 3),
    ("the RAM of the CPU gets the address one clock late",
     ("rtl/monitor_memory_bus.v", "        .address_a (early_address[10:0]),\n        .data_a    (early_data_in),",
      "        .address_a (address[10:0]),\n        .data_a    (early_data_in),"), 3),
    ("the demo reads the SD card", ("build/program.asm", "  sep #0x30              ; 8 bit A, X and Y",
                                    "  sep #0x20              ; 8 bit A"), 3),
    ("the painter starts at line 0", (CONTROL, "vblank_sync[1] && !vblank_sync[2]", "!vblank_sync[1] && vblank_sync[2]"),
     STOPS[0]),
    ("the picture reads the text while the painter writes it", READ_AND_WRITE, STOPS[0]),
    ("the PC gets a byte from a clock with a write", ("rtl/monitor_top.v", "screen_read <= !text_write;", "screen_read <= 1;"),
     STOPS[0]),
    ("yellow at full speed", (VALUES, "changed = p_full ? 28'd0 :", "changed ="), 3),
    ("DATA shows a jump address", (VALUES, "!in_instruction && opcode", "opcode"), 0),
    ("DATA shows a vector", (VALUES, " && opcode != 8'h00 && opcode != 8'h02));", "));"), 0),
    ("DATA of a push has its bytes in the wrong order", (VALUES, "data <= { data[23:0], data_byte };",
                                                         "data <= { data_byte, data[23:0] };"), 0),
    ("the history changes while the painter works", (JOIN, ".freeze  (paint || painting)", ".freeze  (1'b0)"), 3),
    ("NEXT shows the instruction before", (JOIN, ".address      (next_address)", ".address      (line_entry[23:0])"), 0),
    ("the lines write to the wrong row", (LINES, "HISTORY_ROW - 1 + line", "HISTORY_ROW + line"), 0),
    ("the color of the reason stays", (PAINT, "fact != (kind == CHAR_NOT)", "fact || kind == CHAR_NOT"), 5),
    ("the breakpoint list is one slot off", (VALUES, "bp_types[2 * i +: 2] == 2;", "bp_types[2 * (3 - i) +: 2] == 2;"), 5),
    ("the buttons are exchanged", (VALUES, "irq, s2_down, s1_down }", "irq, s1_down, s2_down }"), 5),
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
    program, _, first = program.partition(":")
    text = run_cpu_tests.read(os.path.join(HERE, program))
    run_cpu_tests.write(os.path.join(work, "build", "program.asm"), text.replace("FIRST ", first + " "))
    run_cpu_tests.write(os.path.join(work, "card.txt"), "".join("%02x\n" % (n * 7 + (n >> 8) & 255) for n in range(132 * 512)))
    # change: (file, text, new text), and more texts with their new text, or more files
    for name, *texts in [change] if change and isinstance(change[0], str) else change or []:
        path = os.path.join(work, name)
        text = run_cpu_tests.read(path)
        for old, new in zip(texts[::2], texts[1::2]):
            assert text.count(old) == 1, old
            text = text.replace(old, new)
        run_cpu_tests.write(path, text)
    base = os.path.join(work, "build", "program")
    disasm_table = os.path.join(HERE, "tools", "disasm_table.py")
    build.tool(sys.executable, disasm_table, run_disasm_tb.OPTABLE, os.path.join(work, "build", "disasm_table.hex"))
    build.tool(sys.executable, os.path.join(HERE, "tools", "math_asm.py"), "--init", work)     # math_program.txt
    build.assemble(base + ".asm", base, 0xC000)
    build.memory_blocks(base)
    return work


def compile_monitor(work, bench, files, change, *parameters):
    files = [os.path.join(TB, bench + ".v"), *(os.path.join(work, name) for name in files),
             *(os.path.join(work, "src", name) for name in PARTS)]
    return compile_bench(work, bench, files, ["-DTANG_NANO", "-DRGB_LED", "-DDEBUG_PORT", "-DMATH_UNIT", "-I" + os.path.join(work, "src")],
                         parameters, change)


def run_bench(work, command, bench, *args):
    text = subprocess.run([*command, *args], cwd=work, capture_output=True, text=True).stdout
    failed = re.findall(r"FAIL: (.*)", text)
    if bench + ": ALL TESTS PASSED" not in text and not failed:
        failed = ["no result"]
    return failed, text


def hold(number, kind, stops, change):
    work = monitor_folder(number, HOLD, change)
    command = compile_monitor(work, "tb_hold", ["rtl/monitor_memory_bus.v"], change)
    failed, _ = run_bench(work, command, "tb_hold", "+kind=%d" % kind, "+stops=%d" % stops)
    note = "%s, %s" % (("IRQ", "NMI", "NMI while held", "IRQ while held")[kind],
                       ("single steps", "long stops", "random stops")[stops])
    return failed, note + "".join(". " + f for f in failed[:1])


POINTERS = {"di": 2, "dix": 2, "diy": 2, "siy": 2, "dl": 3, "dly": 3, "ai": 2, "aix": 2, "ail": 3}


def forms():
    """How many bytes of a pointer each opcode reads."""
    with open(run_disasm_tb.OPTABLE) as fp:
        cells = [cell for line in fp if not line.startswith("#") for cell in line.split()]
    return [POINTERS.get(cell.split(":")[1], 0) for cell in cells]


def last_access(accesses):
    """The last data access of an instruction: address, value, bytes, read or write."""
    found = None
    for kind, address, byte in accesses:
        if found and found[3] == kind and found[2] < 4 and address == found[0] + found[2]:
            found = found[0], found[1] | byte << 8 * found[2], found[2] + 1, kind
        elif found and found[3] == kind and found[2] < 4 and address == found[0] - 1:
            found = address, found[1] << 8 & 0xFFFFFFFF | byte, found[2] + 1, kind
        else:
            found = address, byte, 1, kind
    return found


def screens(work):
    """The screens of a run, one after the other: the values that the screen must show (for
    layout.page1 or page2), and the text and the colors that the design made. The values come from
    the events in screens.txt and the program. The last item has no text: it gives a set of
    all that the run showed."""
    with open(os.path.join(work, "build", "program.bin"), "rb") as fp:
        memory = bytearray(0x4000) + fp.read()
    memory += bytes(65536 - len(memory))
    pointers = forms()
    count = dict(instructions=0, irq=0, nmi=0, brk=0)
    written, seen = set(), set()
    before = None               # the registers at the start of the last instruction
    move = v = shown = None     # move: an open block move
    last_clocks = passes = 0
    history = []                # (kind, address, flags), the newest one first
    frozen = missed = False     # the painter works, and the CPU started something
    reads = skip = 0            # reads of this instruction, and how many are no data
    accesses, data = [], (0, 0, 0, None)
    program_text, text_lcd = lcd_models.TextArea(), lcd_models.TextLcd()

    def lines(address, flags):
        code = [memory[layout.place(address + n & 0xFFFF)] for n in range(5)]
        length, no_data, shown, text = run_disasm_tb.model(code, address, flags)
        return ("%02X:%04X" % (address >> 16, address & 0xFFFF), " ".join(
            "--" if no_data >> n & 1 else "%02X" % (shown >> 8 * n & 255) for n in range(length)), text)

    def registers(words):
        a, x, y, s, d, pc, pbr, dbr, flags = (int(t.replace("x", "0"), 16) for t in words)
        e16, e8, p = flags >> 9, flags >> 8 & 1, flags & 255
        if p & 0x10 or e16 and e8:
            x, y = x & 255, y & 255
        return dict(a=a, x=x, y=y, s=s, d=d, pc=pc, pbr=pbr, dbr=dbr, p=p, e16=e16, e8=e8)

    def with_flags(values):
        return dict(values, **{name: values["p"] >> i & 1 for i, name in enumerate(layout.FLAGS)})

    with open(os.path.join(work, "screens.txt")) as fp:
        log = fp.read().split("\n")
    for n, line in enumerate(log):
        word = line.split(" ")
        if word[0] == "S":
            kind, address, flags = int(word[1]), word[2], int(word[3], 16)
            before = with_flags(registers(word[4:13]))
            if frozen:
                missed = missed or kind != 0 or move != address
            elif kind or move != address or missed:
                history = [(kind, int(address, 16), flags)] + ([] if missed else history[:7])
                missed = False
            if kind:
                count[("irq", "nmi")[kind - 1]] += 1
                seen.add(("irq", "nmi")[kind - 1])
            elif move != address:
                count["instructions"] += 1
            move = None
            written, accesses, reads = set(), [], 0
            code = [memory[layout.place(int(address, 16) + i & 0xFFFF)] for i in range(5)]
            length = run_disasm_tb.model(code, int(address, 16), flags)[0]
            skip = 99 if kind or code[0] in (0, 2) else length + pointers[code[0]]
        elif word[0] == "O":
            if word[1] in ("44", "54"):
                move = address
            if word[1] in ("00", "02"):
                count["brk"] += 1
                seen.add("brk")
        elif word[0] == "R":
            reads += 1
            if reads > skip:
                accesses.append(("read", int(word[1], 16), int(word[2].replace("x", "0"), 16)))
                data = last_access(accesses)
        elif word[0] == "W":
            target = int(word[1], 16)
            accesses.append(("write", target, int(word[2], 16)))
            data = last_access(accesses)
            if target < 0x4000:
                memory[layout.place(target)] = int(word[2], 16)
            passes += target == 0x0230
            if passes == 8:
                seen.add("8 passes")
            if target < 0x10000:
                written.add(layout.place(target))
        elif word[0] == "U":
            program_text.send(int(word[1], 16))
        elif word[0] == "L":
            text_lcd.send(int(word[1], 16))
        elif word[0] == "K":
            shown.output, shown.lcd = program_text.lines(), text_lcd.lines()
        elif word[0] == "Z":
            program_text.reset()
            text_lcd.reset()
            count = dict(instructions=0, irq=0, nmi=0, brk=0)
            before = move = None
            last_clocks = 0
            history, missed, written, accesses = [], False, set(), []
            data = data[0], 0, 0, None
            if v:
                seen.add("reset")
        elif word[0] == "P":
            step, state, opcode, clocks = int(word[1]), int(word[11]), word[12], int(word[13])
            values = registers(word[2:11])
            now, p = with_flags(values), values["p"]
            activity = ("RESET" if state < 2 else "ERROR" if state == 62 else "STOPPED" if state == 63 else
                        "WAIT" if state == 4 and opcode == "cb" else
                        "BUS WAIT" if state != 2 and clocks - last_clocks > 16600 else "")
            seen |= {activity, (now["e16"], now["e8"], p >> 5 & 1, p >> 4 & 1)}
            changed = {name for name in now if before and now[name] != before[name]} | ({"data"} if accesses else set())
            v = types.SimpleNamespace(**values, **count, clocks=clocks, changed=changed, data=data)
            if step:
                last_clocks = clocks
        elif word[0] == "B":
            v = types.SimpleNamespace(**vars(v))
            speed, status, v.reason = (int(t) for t in word[1:4])
            v.speed, v.full = speed, word[17] == "1"
            v.page = int(word[16]) + 1
            v.hits = int(word[4])
            types_, addresses, op = int(word[5], 16), int(word[6], 16), int(word[7], 16)
            v.points = [(types_ >> 2 * i & 3, addresses >> 24 * i & 0xFFFFFF) for i in range(4)]
            v.op, v.sw = (op >> 8, op & 255), int(word[8], 16)
            v.s1, v.s2, v.irq_waits, v.masked, v.nmi_waits = (int(t) for t in word[9:14])
            v.window = int(word[15], 16) if word[14] == "1" else v.d
            v.state = activity or ("RUN", "SLOW", "STEP", "BREAK")[status]
            seen.add(v.state)
            if v.full:                                  # no yellow
                v.changed, v.written = set(), set()
            else:
                v.written = set(written)
            v.memory = lambda t, image=bytes(memory): image[layout.place(t)]
            v.next = lines(v.pbr << 16 | v.pc, v.e16 << 9 | v.e8 << 8 | v.p)
            v.history = [lines(at, flags)[::2] if not kind else ("", ("-- IRQ --", "-- NMI --")[kind - 1])
                         for kind, at, flags in history]
            shown, frozen = v, True
        elif word[0] == "E":
            frozen = False
        elif word[0] == "T":
            memories = bytes.fromhex(word[2]), bytes.fromhex(log[n + 1].split(" ")[1])
            assert int(word[1]) + 1 == shown.page, "the design shows the other page"
            seen |= {"page %d" % shown.page} | ({"text LCD"} if shown.lcd[0].strip() else set())
            yield (shown, *(bytes(memory[layout.memory_place(shown.page, row, col)] for row in range(layout.ROWS)
                                  for col in range(layout.COLUMNS)) for memory in memories))
    yield shown, None, seen


def monitor(number, run, change):
    if run == RATES:
        work = monitor_folder(number, DEMO, change)
        command = compile_monitor(work, "tb_monitor", LOG + SYSTEM, change, "CLOCK=%d" % CLOCK)
        failed, _ = run_bench(work, command, "tb_monitor", "+rates")
        return failed, "1, 2, 5, 10 and 50 instructions each second" + "".join(". " + f for f in failed[:1])
    return monitor_run(number, *RUNS[run], change)


def drawing(v):
    return (layout.page1, layout.page2)[v.page - 1](v)


def monitor_run(number, program, args, wanted, change=None, parameters=()):
    """A run of tb_monitor.v. Each screen must be the one of the model."""
    work = monitor_folder(number, program, change)
    parameters = [*parameters, *(["CLOCK=%d" % CLOCK] if "+free" in args else [])]
    command = compile_monitor(work, "tb_monitor", LOG + SYSTEM, change, *parameters)
    failed, text = run_bench(work, command, "tb_monitor", *args)
    # At full speed the bytes of memory can change while the painter works.
    memory = {(16 + row, col + i) for row in range(8) for col in (39, *range(56, 80, 3)) for i in (0, 1)}
    shown = wrong = 0
    first = ""
    missing = set()
    for v, text_bytes, colors in screens(work):
        if text_bytes is None:
            missing = wanted - colors
            break
        page = drawing(v)
        shown += 1
        skip = memory if v.full and v.page == 1 else ()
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
    kind = [text for arg, text in (("+speed=5", "full speed"), ("+free", "free"), ("+commands", "commands"),
                                   ("+card", "SD card"), ("+both", "no SD card"), ("+stops", "stops from full speed"))
            if arg in " ".join(args)] or ["in steps"]
    note = "%s, %s: %d screens, %d characters wrong, painter %s clocks" % (
        os.path.basename(program), kind[0], shown, wrong, clocks and clocks[1])
    return failed, note + "".join(". " + f for f in failed[:3])


def pins_run(number, program, args, change=None, prepare=None):
    """A run of tb_monitor_pins.v: the whole monitor. All characters on the HDMI pins must be
    those of the model, and the PC must read the same ones. Returns the faults, the values and
    the folder. prepare(folder) can add files."""
    work = monitor_folder(number, program, change)
    for block in [*range(8, 16), *range(24, 32)]:
        shutil.copy(os.path.join(work, "build", "program_%02d.txt" % block),
                    os.path.join(work, "build", "monitor_demo_%02d.txt" % block))
    if prepare:
        prepare(work)
    command = compile_monitor(work, "tb_monitor_pins", LOG + RTL + [os.path.join(TB, "hdmi_screen.v"),
                                                                    os.path.join(TB, "gowin_prims_sim.v")], change)
    failed, text = run_bench(work, command, "tb_monitor_pins", *args)
    v = list(screens(work))[-1][0]
    if failed or v is None:
        return failed or ["no values"], None, work
    page = drawing(v)
    # rtl/monitor_window.v puts the color LCD over these characters.
    wrong = [(row, col) for row, col in characters(read_frame(work), drawn(page))
             if v.page == 1 or not (0 <= row - layout.LCD_ROW < 16 and 0 <= col - layout.LCD_COLUMN < 48)]
    if wrong:
        failed.append("%d of 2400 characters with a wrong dot, first at row %d column %d" % (len(wrong), *wrong[0]))
    with open(os.path.join(work, "link.hex")) as fp:
        got = [int(line, 16) for line in fp]
    want = [ord(c) for row in page.text for c in row] + [color for row in page.attr for color in row]
    v.painter = "painter ready %s clocks after the start of the blank, picture after %s" % re.search(
        r"painter: last write (\d+) .* after (\d+)", text).groups()
    if got != [ord("D")] + want:
        failed.append("the PC reads another screen: %d bytes wrong" % (sum(a != b for a, b in zip(got[1:], want))))
    return failed, v, work


def monitor_pins(number, stop, e16, e8, change=None):
    failed, v, _ = pins_run(number, DEMO, ["+stop=%d" % stop], change)
    if v is None:
        return failed, ", ".join(failed)
    if (v.e16, v.e8) != (e16, e8):
        failed.append("not the wanted mode")
    return failed, "E16 = %d, E8 = %d, PC = %04X: %s" % (
        v.e16, v.e8, v.pc, ". ".join(failed) or "each dot of 2400 characters right, " + v.painter)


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
    with Pool(10) as pool:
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
