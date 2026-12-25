#!/usr/bin/env python3
"""Test page 2 of the monitor: the text of the program, the text LCD and the color LCD.

  python run_lcd_tb.py             everything
  python run_lcd_tb.py <text>      only jobs with this text in their line

  lcd        the two LCDs on the pins of the real peripherals.v and spi.v, against the Python
             models in lcd_models.py. All 8 clock dividers. Both color sizes
  text       the text of the program (monitor_text.v) against its Python model
  page       tb_monitor.v with tb_page2.asm, page 2 and page 1 in turn. Each character of
             each screen must be the one of the model in run_monitor_tb.py
  pins       the whole monitor, read from the HDMI pins: all characters of page 2, and each
             pixel of the color LCD, with a random color in each place. The key P comes in
             the middle of the frame
  program    the programs of ../test on the whole design (without the HDMI signal) in
             Verilator. The real PC tool loads them. The bench reads the picture for the
             HDMI encoder: the lines of the text LCD, and all 6144 pixels of the color LCD
             against a Python model of the Mandelbrot program
  defect     a planted defect must fail

Needs Icarus Verilog and Verilator (OSS CAD Suite), g++ (or SST_GXX) and naken_asm (or
NAKEN_ASM). Works in tb/build/lcd and deletes it after a pass.
"""
import glob
import os
import random
import re
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

sys.dont_write_bytecode = True
TB = os.path.dirname(os.path.abspath(__file__))
HERE = os.path.dirname(TB)
REPO = os.path.dirname(HERE)
RTL = os.path.join(HERE, "rtl")
WORK = os.path.join(TB, "build", "lcd")
sys.path[:0] = [HERE, os.path.join(HERE, "tools"), TB]
import build  # noqa: E402  (puts the OSS CAD Suite on the PATH)
import layout  # noqa: E402
import monitor  # noqa: E402
import run_cpu_tests  # noqa: E402
import run_link_tb  # noqa: E402
import run_monitor_tb  # noqa: E402
from lcd_models import Ssd1331, TextArea, TextLcd, mandelbrot, rgb  # noqa: E402

GXX = os.environ.get("SST_GXX", r"C:\altera_lite\25.1std\questa_fse\gcc-7.4.0-mingw64vc16\bin\g++.exe")


# ---------------------------------------------------------------- stimulus

class Stimulus:
    """The operations of tb_lcd.v, and what the bench must write."""

    def __init__(self):
        self.ops, self.want, self.marks = [], [], []
        self.ssd, self.text = Ssd1331(), TextLcd()

    def op(self, code, value=0):
        self.ops.append(code << 8 | value)

    def command(self, *values, held=False):
        for v in values:
            self.op(12 if held else 0, v)
            self.ssd.send(False, v)

    def data(self, *values, held=False):
        for v in values:
            self.op(6 if held else 1, v)
            self.ssd.send(True, v)

    def pixels(self, *colors):
        for c in colors:
            self.data(c >> 8, c & 255)

    def reset_pin(self):
        self.op(3)
        self.ssd.reset()

    def reset(self):
        self.op(11)
        self.ssd.reset()
        self.text.reset()

    def lcd(self, *values):
        for v in values:
            self.op(8, v if isinstance(v, int) else ord(v))
            self.text.send(v if isinstance(v, int) else ord(v))

    def string(self, s):
        self.lcd(*s)

    def check(self, name):
        self.op(5)
        self.marks.append((name, len(self.want)))
        self.want += self.ssd.screen() + self.text.screen()


def commands_of_lcd_asm():
    """The commands of test/lcd.asm by name. Their values come from test/winbond_lcd.asm, which
    has the same list. (lcd.asm takes them from a file of naken_asm.)"""
    def sent(name):
        body = run_cpu_tests.read(os.path.join(REPO, "test", name)).split("lcd_init:", 1)[1].split("lcd_clear:", 1)[0]
        return re.findall(r"send_command\((\w+)\)", body)
    values = dict(re.findall(r"^(COMMAND_\w+)\s+equ\s+(\w+)", run_cpu_tests.read(
        os.path.join(REPO, "test", "winbond_lcd.asm")), re.M))
    first, second = sent("lcd.asm"), sent("winbond_lcd.asm")
    assert len(first) == len(second) > 30
    return first, {a: int(values[b], 0) for a, b in zip(first, second) if b in values}


def lcd_asm_init():
    """The command bytes of lcd_init in test/lcd.asm."""
    sent, names = commands_of_lcd_asm()
    out = [names[v] if v in names else int(v, 0) for v in sent]
    assert out[:3] == [0xAE, 0xA0, 0x72] and out[-1] == 0xAF
    return out


def lcd_stimulus():
    rnd = random.Random(1)
    s = Stimulus()

    def mark(n=0):
        return [rnd.randrange(65536) for _ in range(n)]

    s.check("power up: black, blank")
    # The data as lcd.asm sends it, before any command: the reset remap.
    s.pixels(0xF800, 0x07E0, 0x001F)
    s.command(*lcd_asm_init())
    # B0 came without argument, so B1 was its argument and 31 a command.
    for _ in range(96 * 64):
        s.data(0x0F, 0xF0)
    s.check("lcd.asm init and clear")
    s.pixels(0x1234, 0x5678)
    s.check("the pointer wraps at the end of the screen")

    s.command(0x15, 10, 14)
    s.command(0x75, 60, 62)
    s.pixels(*mark(5 * 3 + 7))
    s.check("window, data across its end")

    # Commands with 0, 1, 2 and more argument bytes. The argument bytes are 15 and 75, so a
    # wrong number of them moves the window.
    s.command(0x15, 20, 40, 0x75, 5, 9)
    s.command(0xAF, 0xA4, 0xE3)
    for n, c in enumerate((0x81, 0x82, 0x83, 0x87, 0x8A, 0x8B, 0x8C, 0xA1, 0xA2, 0xA8, 0xAD, 0xB0,
                           0xB1, 0xB3, 0xBB, 0xBE, 0xFD, 0x26)):
        s.command(c, 0x75 if n & 1 else 0x15)
    s.command(0x25, 0x15, 0x75, 0x15, 0x75)
    s.command(0x21, 0x15, 1, 2, 0x75, 3, 4, 0x15)
    s.command(0x22, *[0x15, 0x75] * 5)
    s.command(0x23, *[0x75] * 6)
    s.command(0xAB, *[0x15] * 5)
    s.command(0x27, *[0x75] * 5)
    s.command(0xB8, *[0x15] * 32)
    s.pixels(*mark(30))
    s.check("argument counts")

    # A command in the middle of the data, and in the middle of a pixel.
    s.command(0x15, 50, 60, 0x75, 20, 30)
    s.pixels(*mark(6))
    s.data(0xAA)
    s.command(0xAF)
    s.pixels(*mark(3))
    s.command(0x15, 52, 55)
    s.pixels(*mark(9))
    s.check("command in the data")

    # Arguments while CS stays low, and data bytes while it stays low.
    s.command(0x15, 1, 8, 0x75, 2, 3, held=True)
    for c in mark(12):
        s.data(c >> 8, c & 255, held=True)
    s.check("CS stays low")

    # CS high: nothing is taken. CS high in a byte: the byte is lost, the next is whole.
    s.data(0x11)
    for v in (0x15, 0x00, 0xFF, 0x12):
        s.op(2, v)
    s.data(0x22)
    s.op(7, 0xFF)
    s.data(0x33, 0x44)
    s.op(13, 0x99)
    s.data(0x55, 0x66)
    s.check("chip select")

    for remap, name in ((0x73, "vertical"), (0x70, "mirrored columns"), (0x62, "mirrored rows"),
                        (0x76, "red and blue"), (0x32, "one byte per pixel"), (0x61, "all")):
        s.command(0xA0, remap, 0x15, 3, 9, 0x75, 7, 11)
        for c in mark(5 * 7 + 3):
            if remap >> 6:
                s.pixels(c)
            else:
                s.data(c & 255)
        s.check("remap " + name)

    s.command(0x15, 93, 100, 0x75, 0, 1)
    s.command(0xA0, 0x72)
    s.pixels(*mark(20))
    s.check("columns past 95 are not written")

    s.command(0x15, 30, 33, 0x75, 30, 33, 0xA0, 0x76)
    s.data(0x12)
    s.command(0x22, 1, 2)                       # not complete
    s.reset_pin()
    s.pixels(*mark(100))
    s.check("reset pin")
    s.command(0x15, 40, 41, 0x26)
    s.reset()
    s.pixels(*mark(3))
    s.check("reset input")

    # Text LCD: test/serlcd.asm.
    s.string("|-A: 1234ABCD")
    s.check("serlcd.asm")
    s.string("|-")
    s.string("Tang Nano running   w65c832 (32bit 6502)code")
    s.check("serlcd_tang_nano.asm: lines 1 to 3")
    s.lcd("|", "+", "x", 0xFE, "|", "y", 0xFE, 0xFE, "z", "|", "|", "w")
    s.check("skipped pairs")
    s.string("|-" + "".join(chr(33 + i % 90) for i in range(93)))
    s.check("4 lines and wrap")
    s.op(9, ord("-"))
    s.op(9, ord("|"))
    s.lcd("a")
    s.op(10, 0x55)
    s.lcd("b", 0x00, 0xDF)
    s.op(14, ord("Q"))
    s.lcd("c")
    s.check("text chip select")
    s.lcd("|")
    s.reset()
    s.lcd("-")
    s.check("text reset")

    # All clock dividers.
    for divisor in (0, 1, 2, 3, 4, 5, 6, 7):
        s.op(4, divisor)
        s.command(0x15, 8 * divisor, 8 * divisor + 3, 0x75, 40, 41)
        s.pixels(*mark(5))
        s.op(2, 0x15)
        s.op(7, 0xA5)
        s.pixels(*mark(2))
        s.string("d%d" % divisor)
        s.op(10, 0x5A)
        s.lcd("|", "+", "!")
        s.check("divider %d" % divisor)
    s.op(15)
    return s


def text_stimulus():
    rnd = random.Random(2)
    ops, want, marks, model = [], [], [], TextArea()

    def send(data, fast=False, gap=0):
        for c in data:
            c = c if isinstance(c, int) else ord(c)
            ops.append((1 if fast else 0) << 8 | c)
            model.send(c)

    def check(name):
        ops.append(5 << 8)
        marks.append((name, len(want)))
        want.extend(model.screen())

    check("empty")
    send("hello")
    check("one line")
    send("\r\nCR LF\nLF alone\rcr\r\n")
    check("CR, LF")
    send("a\n\nb\n\r\n")
    check("empty lines")
    send("\n12345\b\bxy\b\b\b\b\b\b\b\bZ")
    check("backspace")
    send("\nabcdef\rXY\b")
    check("overwrite")
    send("\n" + "0123456789" * 20)
    check("long line")
    send("\n" + "f" * 78 + "\r\nnext")
    check("exactly 78")
    send("\n" + "g" * 78 + "\b!")
    check("backspace at the end of a full line")
    send("".join("\r\nline %d %s" % (i, "#" * (i % 30)) for i in range(40)))
    check("more than 9 lines, the ring turns")
    send([12])
    check("form feed")
    send("after\x00\x07\t\x1b\x7f\x80\xff clear")
    check("ignored codes")
    send("".join("\r\nfast %d %s" % (i, "=" * (i * 7 % 90)) for i in range(25)), fast=True)
    check("full rate")
    send("\n" * 20 + "x", fast=True)
    check("many LF at full rate")
    ops.append(2 << 8)
    model.reset()
    check("reset")
    alphabet = "ab \r\r\n\n\b\f"
    for n in range(12):
        send([rnd.choice(alphabet if rnd.random() < 0.15 else "qrstuvwxyz0123") for _ in range(400)],
             fast=n % 2 == 0)
        check("random %d" % n)
    ops.append(15 << 8)
    return ops, want, marks


# ---------------------------------------------------------------- jobs

def simulate(work, top, sources, change):
    """Compile and run a bench of one part. change: (file, old text, new text, ...)."""
    files = []
    for path in sources:
        if change and os.path.basename(path) == change[0]:
            text = run_cpu_tests.read(path)
            for old, new in zip(change[1::2], change[2::2]):
                assert text.count(old) == 1, "defect text: " + old
                text = text.replace(old, new)
            path = os.path.join(work, change[0])
            run_cpu_tests.write(path, text)
        files.append(path)
    build.tool("iverilog", "-g2005", "-s", top, "-o", os.path.join(work, "sim.vvp"), *files)
    log = subprocess.run(["vvp", "-n", "sim.vvp"], cwd=work, capture_output=True, text=True).stdout
    if "done:" not in log or "FAIL" in log:
        return None
    with open(os.path.join(work, "out.txt")) as fp:
        return fp.read().splitlines()


def unit(work, top, sources, ops, want, marks, change):
    os.makedirs(work)
    with open(os.path.join(work, "ops.hex"), "w") as fp:
        fp.write("".join("%04x\n" % o for o in ops))
    got = simulate(work, top, sources, change)
    if got is None or len(got) != len(want):
        return ["the simulation did not end"], ""
    for k, (name, start) in enumerate(marks):
        end = marks[k + 1][1] if k + 1 < len(marks) else len(want)
        bad = [n for n in range(start, end) if got[n] != want[n]]
        if bad:
            return ["check '%s': %d differences, first at place %d: %s, not %s" % (
                name, len(bad), bad[0] - start, got[bad[0]], want[bad[0]])], ""
    return [], "%d checks, %d values" % (len(marks), len(want))


def lcd(number, change=None):
    s = lcd_stimulus()
    sources = [os.path.join(TB, "tb_lcd.v"), os.path.join(RTL, "lcd_text.v"), os.path.join(RTL, "lcd_ssd1331.v")]
    sources += [os.path.join(REPO, "src", name) for name in ("peripherals.v", "spi.v", "uart.v")]
    return unit(folder(number), "tb_lcd", sources, s.ops, s.want, s.marks, change)


def text(number, change=None):
    sources = [os.path.join(TB, "tb_monitor_text.v"), os.path.join(RTL, "monitor_text.v")]
    return unit(folder(number), "tb_monitor_text", sources, *text_stimulus(), change)


def folder(number):
    return os.path.join(WORK, str(number))


PAGE2 = "tb/tb_page2.asm"
# (arguments, what the screens must show, flags). At full speed the program needs more time for
# each byte on the serial port than the painter for the copy, as on the board.
PAGES = [
    (["+demo", "+pages", "+screens=300"], {"page 1", "page 2", "SLOW"}, ["-Ptb_monitor.UART=8"]),
    (["+demo", "+pages", "+screens=80", "+speed=5"], {"page 1", "page 2", "text LCD", "RUN"}, []),
]


def page(number, run, change=None):
    args, wanted, flags = PAGES[run]
    return run_monitor_tb.monitor_run(number, PAGE2, args, wanted, change, flags)


def pins(number, change=None):
    """Page 2 on the HDMI pins. The LCD has a random color in each place."""
    rnd = random.Random(number)
    picture = [rnd.randrange(65536) for _ in range(96 * 64)]

    def prepare(work):
        for part in range(3):
            for byte in range(2):
                with open(os.path.join(work, "lcd_%d_%d.hex" % (part, byte)), "w") as fp:
                    fp.write("".join("%02x\n" % (c >> 8 * byte & 255) for c in picture[part * 2048:part * 2048 + 2048]))

    failed, v, work = run_monitor_tb.pins_run(number, PAGE2, ["+stop=5000", "+page2"], change, prepare)
    if v is None:
        return failed, ""
    if v.output[-1] != "last" or not v.lcd[0].startswith("Line 1") or not v.e8:
        failed.append("the program is not at its end: %s %s" % (v.output, v.lcd))
    wrong = window_errors(run_monitor_tb.read_frame(work), picture)
    if wrong:
        failed.append("%d of 98304 LCD pixels wrong, first at %d, %d" % (len(wrong), *wrong[0]))
    return failed, "2400 characters and 384 x 256 LCD pixels" + (" right" if not failed else "")


def window_errors(frame, picture):
    """(x, y) of each pixel of the LCD window that is not the one of the picture (RGB 5 6 5)."""
    colors = [rgb(c) for c in picture]
    return [(x, y) for y in range(256) for x in range(384)
            if frame[(layout.LCD_ROW * 16 + y) * 640 + layout.LCD_COLUMN * 8 + x] != colors[y // 4 * 96 + x // 4]]


# ---- The programs of test/ ----

class FastLink(run_link_tb.SimLink):
    """The whole design in Verilator as the serial port of the PC tools."""
    CLOCKS = 1000000            # for each second that a tool sleeps

    def __init__(self, exe):
        self.folder = os.path.dirname(exe)
        self.start([exe], self.folder)

    def frame(self):
        """The next complete frame: 307,200 colors."""
        self._send(6)
        assert self._answer() == ["307200"]
        with open(os.path.join(self.folder, "frame.bin"), "rb") as fp:
            data = fp.read()
        return [data[n] | data[n + 1] << 8 | data[n + 2] << 16 for n in range(0, len(data), 3)]

    def clocks(self):
        self._send(7)
        return int(self._answer()[0])


def verilate(work):
    """Compile the whole monitor design. Returns the program."""
    top = os.path.join(work, "rtl", "monitor_top.v")
    text = run_cpu_tests.read(top)
    old = "monitor_system #(.ROM_FILE (ROM_FILE))"
    assert text.count(old) == 1
    run_cpu_tests.write(top, text.replace(old, "monitor_system #(.ROM_FILE (ROM_FILE), .LINK_CLKS_PER_BIT (4), .LINK_TIMEOUT (100000))"))
    skip = ("hdmi_phy.v", "tmds_encoder.v", "video_clocks.v")
    sources = [name for name in run_monitor_tb.RTL if os.path.basename(name) not in skip]
    sources += ["src/" + name for name in run_monitor_tb.PARTS]
    root = os.path.join(build.SUITE, "share", "verilator")
    env = dict(os.environ, VERILATOR_ROOT=root.replace("\\", "/"),
               PATH=os.pathsep.join([os.path.dirname(GXX), os.environ["PATH"]]))

    def tool(*command):
        result = subprocess.run(command, cwd=work, env=env, capture_output=True, text=True, errors="replace")
        if result.returncode:
            raise RuntimeError("%s\n%s" % (command[0], (result.stdout + result.stderr)[-3000:]))

    tool("verilator_bin", "--cc", "-O3", "--threads", "1", "--x-assign", "fast", "-Wno-fatal", "-Wno-lint", "-Wno-style",
         "-Wno-MULTIDRIVEN", "-DTANG_NANO", "-DRGB_LED", "-DDEBUG_PORT", "-Isrc", "--top-module", "monitor_top",
         "--Mdir", "obj", os.path.join(TB, "fast_stubs.v"), *sources)
    include = os.path.join(root, "include")
    files = [os.path.join(TB, "fast_main.cpp"), *glob.glob(os.path.join(work, "obj", "*.cpp")),
             *(os.path.join(include, name) for name in ("verilated.cpp", "verilated_dpi.cpp", "verilated_threads.cpp"))]
    objects = ["%d.o" % n for n in range(len(files))]
    flags = ["-O2", "-std=gnu++17", "-w", "-DVERILATOR=1", "-DVM_COVERAGE=0", "-DVM_SC=0", "-DVM_TRACE=0", "-Iobj",
             "-I" + include, "-I" + os.path.join(include, "vltstd")]
    for source, name in zip(files, objects):
        tool(GXX, *flags, "-c", source, "-o", name)
    tool(GXX, "-static", "-o", "fast.exe", *objects, "-lpthread", "-lpsapi", "-lbcrypt")
    return os.path.join(work, "fast.exe")


BLACK, CLEARED = 0, 0x0F0F       # CLEARED: the color of lcd_clear
# What the programs must show: lines of the text LCD, or the start of the picture
PROGRAMS = {
    "serlcd.asm": ["A: 1234ABCD"],
    "serlcd_tang_nano.asm": ["Tang Nano running", "w65c832 (32bit 6502)", "code"],
    "lcd.asm": None,
    "winbond_lcd.asm": None,
}


def program(number, name, change=None):
    """Load a program of test/ with the PC tool, use keys and buttons, and look at the screen."""
    work = run_monitor_tb.monitor_folder(number, run_monitor_tb.DEMO, None)
    for block in [*range(8, 16), *range(24, 32)]:
        shutil.copy(os.path.join(work, "build", "program_%02d.txt" % block),
                    os.path.join(work, "build", "monitor_demo_%02d.txt" % block))
    source = os.path.join(REPO, "test", name)
    if change:
        text = run_cpu_tests.read(source)
        assert text.count(change[0]) == 1
        source = os.path.join(work, name)
        run_cpu_tests.write(source, text.replace(*change))
    _, names = commands_of_lcd_asm()
    os.makedirs(os.path.join(work, "include", "lcd"))
    run_cpu_tests.write(os.path.join(work, "include", "lcd", "ssd1331.inc"),
                        "".join("%s equ 0x%02x\n" % item for item in names.items()))
    port = FastLink(verilate(work))
    try:
        link = monitor.Link(port, sleep=port.sleep)
        link.speed(5)
        monitor.load(link, monitor.assemble(source, [os.path.join(work, "include")]))
        link.page(1)
        link.run()
        if PROGRAMS[name]:
            return text_lcd_program(port, PROGRAMS[name])
        return color_lcd_program(port, link)
    finally:
        port.end()


def lcd_lines(frame):
    """The 4 lines of the text LCD, read from the picture with the font."""
    font = {}
    glyphs = [int(line, 16) for part in run_monitor_tb.FONT for line in run_cpu_tests.read(os.path.join(HERE, part)).split()]
    for code in reversed(range(256)):
        font[tuple(glyphs[code * 16:code * 16 + 16])] = chr(code)
    font[(0,) * 16] = " "
    color = run_monitor_tb.PALETTE[layout.LCD_TEXT & 15]
    lines = []
    for row in range(14, 18):
        line = ""
        for column in range(2, 22):
            dots = tuple(sum((frame[(row * 16 + y) * 640 + column * 8 + x] == color) << 7 - x for x in range(8)) for y in range(16))
            line += font.get(dots, "?")
        lines.append(line.rstrip())
    return lines


def text_lcd_program(port, want):
    port.sleep(16)                              # each byte takes 0.3 ms, and the screen 0.25 s
    frame = port.frame()
    lines, other = lcd_lines(frame), window_errors(frame, [BLACK] * 6144)
    failed = [] if lines == want + [""] * (4 - len(want)) else ["the text LCD shows %s" % lines]
    if other:
        failed.append("the color LCD is not black")
    return failed, "text LCD: %s" % " / ".join(lines)


def color_lcd_program(port, link):
    failed = []
    for _ in range(12):
        port.sleep(1)
        frame = port.frame()
        if not window_errors(frame, [CLEARED] * 6144):
            break
    else:
        return ["the first screen is not all in one color"], ""
    # Key U, then hold S2: the program draws.
    link.buttons(True)
    port.buttons(0, 1)
    start = port.clocks()
    picture = mandelbrot(96 * 64, REPO)
    for n in range(60):
        port.sleep(10)
        port.buttons(0, 0)
        frame = port.frame()
        wrong = window_errors(frame, picture)
        if not wrong:
            break
        if not window_errors(frame, [CLEARED] * 6144):
            return ["S2 does not start the picture"], ""
    else:
        failed.append("%d of 98304 LCD pixels wrong" % len(wrong))
    return failed, "all 6144 pixels%s after less than %.0f s at 27 MHz, %d colors" % (
        "" if failed else " right", (port.clocks() - start) / 27e6, len(set(picture)))


SSD, LCD, TEXT = "lcd_ssd1331.v", "lcd_text.v", "monitor_text.v"
SYSTEM, WINDOW = "rtl/monitor_system.v", "rtl/monitor_window.v"
# (what is wrong, job, change). page: (run in PAGES, change). program: (program, change)
DEFECTS = [
    ("SSD1331 bit order swapped", lcd, (SSD, "shift <= data[6:0];", "shift <= { spi_mosi, shift[6:1] };")),
    ("row and column swapped", lcd, (SSD, "{ place_y, 6'd0 } + { place_y, 5'd0 } + place_x;",
                                         "{ place_x[5:0], 6'd0 } + { place_x[5:0], 5'd0 } + place_y;")),
    ("no wrap at the window end", lcd, (SSD, "col_last ? col_start : col + 7'd1;", "col + 7'd1;")),
    ("D/C ignored", lcd, (SSD, "wire pixel_done = byte_done && dc &&", "wire pixel_done = byte_done &&",
                              "end else if (byte_done && !dc) begin", "end else if (byte_done && 1'b0) begin")),
    ("red and blue swapped", lcd, (SSD, "remap[2] ? {", "!remap[2] ? {")),
    ("B0 has no argument", lcd, (SSD, "8'hb0, 8'hb1", "8'hb1")),
    ("CS high not used", lcd, (SSD, "rise && !cs && !restart", "rise && !restart",
                                   "if (restart || cs) count <= 0;", "if (restart) count <= 0;")),
    ("CS high keeps the bits", lcd, (SSD, "if (restart || cs) count <= 0;", "if (restart) count <= 0;")),
    ("text LCD: CS not used", lcd, (LCD, "rise && !spi_cs && count", "rise && count",
                                        "if (reset || spi_cs) count <= 0;", "if (reset) count <= 0;")),
    ("text LCD: CS high keeps the bits", lcd, (LCD, "if (reset || spi_cs) count <= 0;", "if (reset) count <= 0;")),
    ("read latency 1", lcd, (SSD, "visible <= x < 96;\n  color <= visible ? shown : 16'd0;",
                                 "color <= x < 96 ? shown : 16'd0;")),
    ("text LCD: '| -' does not clear", lcd, (LCD, "data == 8'h2d", "data == 8'h2c")),
    ("text LCD: 0xFE byte not skipped", lcd, (LCD, "state <= SKIP;", "state <= TEXT;")),
    ("text LCD: line of 16", lcd, (LCD, "{ row, 4'd0 } + { row, 2'd0 } + col;", "{ row, 4'd0 } + col;")),
    ("text area: CR LF is 2 lines", text, (TEXT, "if (!new_line) column <= 0;", "column <= 0;\n      new_line <= 1;")),
    ("text area: no line wrap", text, (TEXT, "(new_line || column == COLUMNS)", "new_line")),
    ("text area: 8 lines", text, (TEXT, "line + row - (LINES - 1);", "line + row - (LINES - 2);")),
    ("text area: no backspace", text, (TEXT, "column <= column - 7'd1;", "column <= column;")),
    ("text area: old text stays", text, (TEXT, "col >= lengths[read_line];", "col >= COLUMNS;")),
    ("the lines of the program in the wrong order", page, 0, ("rtl/monitor_copy.v", "page ? 3 + line", "page ? 11 - line")),
    ("the text LCD one column too far right", page, 0, ("rtl/monitor_copy.v", "lcd ? 2 : page", "lcd ? 3 : page")),
    ("the last line of page 2 comes from the place of another line", pins,
     ("rtl/screen_place.v", "12'd3440 + column", "12'd3360 + column")),
    ("page 2 has only a part of its title", page, 0, ("rtl/monitor_paint.v", "page_now ? entry[24:15] : item + 1",
                                      "page_now ? entry[24:15] + 8 : item + 1")),
    ("the page shows before it is painted", page, 0, (SYSTEM, "if (copy_last && !copy_painting) page_shown <= text_page;",
                                                      "page_shown <= page;")),
    ("a byte that comes during the copy is lost", page, 1, (SYSTEM, "waits <= 1;", "waits <= 0;")),
    ("LCD window too far right", pins, (WINDOW, "LEFT = 31 * 8", "LEFT = 32 * 8")),
    ("LCD window too low", pins, (WINDOW, "TOP = 13 * 16", "TOP = 13 * 16 + 1")),
    ("LCD window 2 times larger, not 4", pins, (WINDOW, "dx[8:2]", "dx[7:1]")),
    ("LCD picture one clock late", pins, (WINDOW, "color = 0;", "color = 0, late = 0;", "color  <= lcd_color;",
                                          "late <= lcd_color; color <= late;")),
    ("the page changes in the middle of a frame", pins, (
        (SYSTEM, "if (copy_last && !copy_painting) page_shown <= text_page;", "page_shown <= page;"),
        ("rtl/video/video_core.v", "if (vb0 && !vb0_d) page_shown <= page_meta;", "page_shown <= page_meta;"))),
    ("serlcd_tang_nano.asm without its repair", program, "serlcd_tang_nano.asm",
     ("  sep #0x20\n  sta SPI_TX_1", "  sep #0x30\n  sta SPI_TX_1")),
    ("lcd.asm without its repair", program, "lcd.asm", ("  sep #0x20\n  lda.b #LCD_DC", "  sep #0x30\n  lda.b #LCD_DC")),
]


def main():
    if sys.argv[1:2] in (["-h"], ["--help"]):
        sys.exit(__doc__)
    wanted = " ".join(sys.argv[1:])
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_monitor_tb.WORK = WORK
    run_cpu_tests.SRC = os.path.join(WORK, "cpu")
    run_cpu_tests.prepare_sources()
    # (text of the line, function, its arguments after the number, a defect)
    jobs = [("lcd      the two LCDs on the SPI pins", lcd, (), False), ("text     the text of the program", text, (), False),
            ("page     pages 1 and 2, in steps", page, (0,), False), ("page     pages 1 and 2, full speed", page, (1,), False),
            ("pins     page 2 on the HDMI pins", pins, (), False)]
    jobs += [("program  " + name, program, (name,), False) for name in PROGRAMS]
    jobs += [("defect   " + name, function, arguments, True) for name, function, *arguments in DEFECTS]
    jobs = [job for job in jobs if wanted in job[0]]
    failures = 0

    def run(number, function, arguments):
        try:
            return function(number, *arguments)
        except (RuntimeError, OSError, monitor.LinkError, monitor.UserError) as error:
            return None, "%s: %s" % (type(error).__name__, error)

    with ThreadPoolExecutor(10) as pool:
        results = [pool.submit(run, n, job[1], job[2]) for n, job in enumerate(jobs)]
        for (name, _, _, defect), result in zip(jobs, results):
            failed, note = result.result()
            # A defect counts only if a check found it, not if the run broke.
            good = failed is not None and bool(failed) == defect
            failures += not good
            note = "found: " + failed[0] if defect and failed else ". ".join(filter(None, [note, *(failed or [])[:3]]))
            print("%s %s: %s" % ("PASS" if good else "FAIL", name, note[:300]), flush=True)
    print("%d of %d jobs passed" % (len(jobs) - failures, len(jobs)))
    if not failures:
        shutil.rmtree(WORK)
        if not os.listdir(os.path.dirname(WORK)):
            os.rmdir(os.path.dirname(WORK))
    return failures


if __name__ == "__main__":
    sys.exit(main())
