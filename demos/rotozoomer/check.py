#!/usr/bin/env python3
"""Test rotozoomer.asm in the simulation. No board.

  python -B check.py             everything
  python -B check.py <text>      only jobs with this text in their line

  frames     the first frames of the program, one after the other. Also the clocks
  angles     special angles, zoom steps and places, also at the ends of their ranges
  buttons    S1 and S2 on the pins: other colors, other direction
  speed      many frames without a stop, then a comparison. Clocks and text of the serial port
  defect     a planted defect in a copy of the program must be found

The real PC tool (tools/monitor.py) loads the program into the complete monitor design in Verilator.
Each comparison takes the picture for the HDMI encoder, all 6144 pixels, against the class Model
below: Python numbers of 32 bits, 16.16. Exit code 0 only if all is right.

The RAM of the simulation starts with 0, the RAM of a used board does not. So each job fills the 8 KB
with other bytes before the reset. The program must set each variable itself.

Needs OSS CAD Suite, g++ (or SST_GXX) and naken_asm (or NAKEN_ASM), as tb/run_lcd_tb.py does. Works in
tangnano20k/tb/build/rotozoomer and deletes it after a pass.
"""
import os
import random
import shutil
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
TB = os.path.join(os.path.dirname(os.path.dirname(HERE)), "tangnano20k", "tb")
WORK = os.path.join(TB, "build", "rotozoomer")
sys.path[:0] = [TB, HERE]
import make_tables  # noqa: E402
import run_lcd_tb  # noqa: E402  (also sets the paths of the modules below)
import monitor  # noqa: E402
import run_cpu_tests  # noqa: E402
import run_monitor_tb  # noqa: E402
from lcd_models import wide  # noqa: E402
from sim_link import FastLink, verilate  # noqa: E402
from slots import Pool  # noqa: E402

MASK = 0xFFFFFFFF
FRAMES, ANGLE = 0x20, 0x24              # addresses of variables in rotozoomer.asm, up to TURN
PIXEL_CODE, PIXEL_STORE = 0x0400, 28    # the code of the line, and the STA to the SPI port in it
CLOCK = 27000000
OLD_RAM = random.Random(65832).randbytes(0x2000)  # the same bytes in each run
SINES, ZOOMS, TEXTURE = make_tables.sines(), make_tables.zooms(), make_tables.texture()


class Model:
    """What the program must do. All numbers have 32 bits."""
    FILTERS = 0x00, 0x03, 0xE0, 0x1C

    def __init__(self):
        self.angle = self.colors = self.turn = 0
        self.zooming = 0x800000
        self.mid_u = self.mid_v = 0x80000000

    def picture(self):
        """6144 colors, RGB 5 6 5."""
        zoom = ZOOMS[self.zooming >> 16 & 511]
        turn = self.angle >> 16 & 1023
        cos, sin = SINES[turn + 256] * zoom, SINES[turn] * zoom
        # Across: a texture pixel is 2^24, down it is 2^26.
        pixel_u, pixel_v, line_u, line_v = 4 * cos, 16 * sin, -4 * sin, 16 * cos
        out = []
        for y in range(64):
            for x in range(96):
                u = self.mid_u + (x - 48) * pixel_u + (y - 32) * line_u & MASK
                v = self.mid_v + (x - 48) * pixel_v + (y - 32) * line_v & MASK
                out.append(wide(TEXTURE[(v >> 26) * 256 + (u >> 24)] | self.FILTERS[self.colors & 3]))
        return out

    def next(self):
        self.angle = self.angle + (-0x52000 if self.turn & 1 else 0x52000) & MASK
        self.zooming = self.zooming + 0x19999 & MASK
        self.mid_u = self.mid_u + 0xA00000 & MASK
        self.mid_v = self.mid_v + 0xC00000 & MASK

    def variables(self):
        return [self.angle, self.zooming, self.mid_u, self.mid_v, self.colors, self.turn]


class Wrong(Exception):
    """The program does not do what the model does."""


class Demo:
    """The program in the simulated design. It stops each time it has a complete frame."""

    def __init__(self, folder, change=None):
        text = run_cpu_tests.read(os.path.join(HERE, "rotozoomer.asm"))
        for old, new in change or ():
            assert text.count(old) == 1, old
            text = text.replace(old, new)
        source = os.path.join(folder, "rotozoomer.asm")
        run_cpu_tests.write(source, text)
        self.text = bytearray()
        self.port = FastLink(os.path.join(folder, "fast.exe"))
        self.link = monitor.Link(self.port, self.text.extend, sleep=self.port.sleep)
        self.link.speed(5)
        self.link.stop()
        self.link.write(0x0000, OLD_RAM)
        monitor.load(self.link, monitor.assemble(source, [HERE]))   # with a reset at its end
        self.link.page(1)
        for _ in range(20):             # until page 2 is there, with a black LCD
            if not run_lcd_tb.window_errors(self.port.frame(), [run_lcd_tb.BLACK] * 6144):
                break
        else:
            raise RuntimeError("the screen does not show page 2")
        self.model = Model()
        self.frames = 0
        self.stop_at_frames(True)
        self.go()                       # the first write clears the counter
        self.start = self.link.state().clocks

    def stop_at_frames(self, on):
        self.link.breakpoint(0, monitor.WRITE if on else monitor.OFF, FRAMES)

    def go(self):
        """Run until the next write of the frame counter."""
        self.link.run()
        for _ in range(80):
            self.port.sleep(0.05)
            state = self.link.state()
            if state.status == monitor.BREAK:
                return state
        raise Wrong("the program does not end its frame")

    def variables(self):
        data = self.link.read(FRAMES, 28)
        return [int.from_bytes(data[n:n + 4], "little") for n in range(0, 28, 4)]

    def compare(self, name):
        """The variables and all pixels."""
        frames, *values = self.variables()
        if frames != int(str(self.frames), 16) or values != self.model.variables():
            raise Wrong("%s: the variables are %x %s, not %x %s" % (
                name, frames, ["%08x" % v for v in values], int(str(self.frames), 16),
                ["%08x" % v for v in self.model.variables()]))
        picture = self.model.picture()
        wrong = run_lcd_tb.window_errors(self.port.frame(), picture)
        if wrong:
            raise Wrong("%s: %d of %d dots wrong, first at %d, %d" % (
                name, len(wrong), run_lcd_tb.WINDOW_W * run_lcd_tb.WINDOW_H, *wrong[0]))
        return len(set(picture))

    def next(self, name):
        """The next frame, and its comparison."""
        if self.frames:
            self.model.next()
        self.frames += 1
        state = self.go()
        self.compare(name)
        return state

    def set(self, angle, zooming, mid_u, mid_v):
        """Other values. The program moves them one step before it draws."""
        self.link.write(ANGLE, b"".join(v.to_bytes(4, "little") for v in (angle, zooming, mid_u, mid_v)))
        self.model.angle, self.model.zooming, self.model.mid_u, self.model.mid_v = angle, zooming, mid_u, mid_v


def frames(demo, count):
    clocks = [demo.start]
    for n in range(count):
        clocks.append(demo.next("frame %d" % (n + 1)).clocks)
    times = [b - a for a, b in zip(clocks[1:], clocks[2:])]
    note = "%d frames" % count
    if times:
        note += ", %d to %d clocks from one to the next: %.2f frames each second at 27 MHz" % (
            min(times), max(times), CLOCK * len(times) / sum(times))
    return note


# Angle (1024 = one turn), zoom step (512 = in and out), place in the texture
ANGLES = [(0, 0, 0, 0), (0, 256, 0x80000000, 0x80000000), (256, 40, 0x12345678, 0x9ABCDEF0), (512, 100, 0xFFFFFFFF, 0xFFFFFFFF),
          (768, 170, 0x7FFFFFFF, 0x7FFFFFFF), (1023, 511, 0xFF000000, 0xFC000000), (128, 256, 0, 0xFFFFFFFF), (384, 0, 0xFFFFFFFF, 0),
          (640, 256, 0xDEADBEEF, 0x01234567), (896, 220, 0x40000001, 0xC0000001), (77, 300, 0x5A5A5A5A, 0xA5A5A5A5), (333, 400, 1, 2)]


def angles(demo, first):
    demo.next("frame 1")
    for turn, zoom, mid_u, mid_v in ANGLES[first::2]:
        # One step before, so that the frame has these numbers. The fractions are not 0.
        demo.set((turn << 16 | 0xFFFF) - 0x52000 & MASK, (zoom << 16 | 0x8000) - 0x19999 & MASK,
                 mid_u - 0xA00000 & MASK, mid_v - 0xC00000 & MASK)
        demo.next("angle %d, zoom step %d" % (turn, zoom))
    return "angles %s, zoom %s" % (", ".join("%.0f" % (a[0] * 360 / 1024) for a in ANGLES[first::2]),
                                   ", ".join("%.2f" % (ZOOMS[a[1]] / 256) for a in ANGLES[first::2]))


def buttons(demo):
    """Press the buttons in the middle of a frame. The colors count from the next frame on, the
    direction from the end of this frame on."""
    demo.next("frame 1")
    for n, (s1, s2) in enumerate(((1, 0), (0, 1), (1, 0), (1, 0), (0, 1), (1, 1))):
        demo.link.run()
        demo.port.sleep(0.3)
        demo.port.buttons(s1, s2)
        demo.port.sleep(0.3)
        demo.port.buttons(0, 0)
        demo.port.sleep(0.6)
        demo.model.next()
        demo.frames += 1
        state = demo.link.state()
        if state.status != monitor.BREAK:
            raise Wrong("press %d: no complete frame" % (n + 1))
        # This frame has the old colors, but the counters have the new numbers.
        old = demo.model.colors
        picture = demo.model.picture()
        if run_lcd_tb.window_errors(demo.port.frame(), picture):
            raise Wrong("press %d changes the picture in the middle" % (n + 1))
        demo.model.colors = old + s1
        demo.model.turn += s2
        if demo.variables()[1:] != demo.model.variables():
            raise Wrong("press %d: wrong variables" % (n + 1))
        demo.next("the frame after press %d" % (n + 1))
    return "4 x S1, 3 x S2, 13 frames"


def speed(demo, count):
    first = demo.next("frame 1").clocks
    demo.stop_at_frames(False)
    demo.link.run()
    start = demo.port.clocks()
    demo.port.sleep(count)
    demo.stop_at_frames(True)
    last = demo.go().clocks
    frames = int("%x" % demo.variables()[0])
    while demo.frames < frames:
        demo.model.next()
        demo.frames += 1
    demo.compare("frame %d" % frames)
    demo.link.poll()
    text = demo.text.decode("latin-1")
    # The counter on the serial port shows the complete frames before the present one.
    if not text.endswith("\rframe %08d" % (frames - 1)) or "2 additions of 32 bits" not in text:
        raise Wrong("the serial port sent %r" % text[-60:])
    clocks = (last - first) / (frames - 1)
    lines = run_lcd_tb.lcd_lines(demo.port.frame())
    if lines[0] != "W65C832 ROTOZOOMER" or lines[3] != "S1 color    S2 turn":
        raise Wrong("the text LCD shows %s" % lines)
    # The time from one start of the SPI port to the next one.
    demo.link.breakpoint(1, monitor.CODE, PIXEL_CODE + PIXEL_STORE)
    demo.link.breakpoint(2, monitor.CODE, PIXEL_CODE + PIXEL_STORE + 31)
    pair = demo.go().clocks, demo.go().clocks
    return "%d frames, %.0f clocks for each: %.2f frames each second. %d clocks from pixel to pixel" % (
        frames, clocks, CLOCK / clocks, pair[1] - pair[0])


DEFECTS = [
    ("the SPI clock is too slow: starts are lost", [("  stz SPI_DIV_0  ", "  lda.b #2\n  sta SPI_DIV_0  ")]),
    ("one step has no fraction, only its high 16 bits", [("  sta PIXEL_V            ; 16 SIN", "  and.l #0xffff0000\n  sta PIXEL_V")]),
    ("the store of V comes after the store of U", [
        ("STEP_V  equ 0x0403", "STEP_V  equ 0x040c"), ("STEP_U  equ 0x040f", "STEP_U  equ 0x0403"),
        ("pixel:\n", "pixel:\n  txa\n  clc\n  adc.l #0\n  sta P-3\n"),
        ("  txa\n  clc\n  adc.l #0               ; U of this pixel\n  sta P-3\n", "")]),
    ("one pixel of each line has no start", [
        ("  sta CODE+SIZE*96\n", "  sta CODE+SIZE*96\n  lda.b #0xea            ; nop\n" +
         "".join("  sta CODE+SIZE*96-%d\n" % n for n in (1, 2, 3)))]),
    ("a variable is not set after a reset", [("  stz ANGLE\n", "")]),
]


def tables():
    for name, text in make_tables.files().items():
        if run_cpu_tests.read(os.path.join(HERE, name)) != text:
            raise Wrong(name + " is not the output of make_tables.py")
    return "texture.inc and tables.inc"


def main():
    if sys.argv[1:2] in (["-h"], ["--help"]):
        sys.exit(__doc__)
    wanted = " ".join(sys.argv[1:])
    # (text of the line, function, its arguments after the demo, change of the program)
    jobs = [("tables   made by make_tables.py", tables, (), None),
            ("frames   the first 8 frames", frames, (8,), None),
            ("angles   0, 90, 270 degrees and others", angles, (0,), None),
            ("angles   more", angles, (1,), None),
            ("buttons  S1 and S2", buttons, (), None),
            ("speed    without a stop", speed, (100,), None)]
    jobs += [("defect   " + name, frames, (3,), change) for name, change in DEFECTS]
    jobs = [job for job in jobs if wanted in job[0]]
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_monitor_tb.WORK = WORK
    run_cpu_tests.SRC = os.path.join(WORK, "cpu")
    run_cpu_tests.prepare_sources()
    # One design for all jobs. Each job gets a copy, because the picture is a file.
    design = run_monitor_tb.monitor_folder("design", run_monitor_tb.DEMO, None)
    verilate(design)

    def run(number, function, arguments, change):
        try:
            if function is tables:
                return [], tables()
            folder = os.path.join(WORK, str(number))
            shutil.copytree(design, folder, ignore=shutil.ignore_patterns("obj", "*.cpp", "*.o"))
            demo = None
            try:
                demo = Demo(folder, change)
                return [], function(demo, *arguments)
            finally:
                if demo:
                    demo.port.end()
        except Wrong as error:
            return [str(error)], ""
        except Exception as error:      # a job that breaks must not stop the others
            return None, "%s: %s" % (type(error).__name__, error)

    failures = 0
    with Pool(3) as pool:
        results = [pool.submit(run, n, *job[1:]) for n, job in enumerate(jobs)]
        for (name, _, _, change), result in zip(jobs, results):
            failed, note = result.result()
            # A defect counts only if a comparison found it, not if the run broke.
            good = failed is not None and bool(failed) == bool(change)
            failures += not good
            print("%s %s: %s" % ("PASS" if good else "FAIL", name, ("found: " if change and failed else "") + (
                failed[0] if failed else note)), flush=True)
    print("%d of %d jobs passed" % (len(jobs) - failures, len(jobs)))
    if not failures:
        shutil.rmtree(WORK)
        if not os.listdir(os.path.dirname(WORK)):
            os.rmdir(os.path.dirname(WORK))
    return failures or not jobs


if __name__ == "__main__":
    sys.exit(main())
