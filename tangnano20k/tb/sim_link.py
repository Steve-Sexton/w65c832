"""The simulated monitor design as the serial port of the PC tools, for run_link_tb.py and
run_lcd_tb.py. SimLink: Icarus Verilog, without the video, 250,000 clocks in a second.
FastLink: Verilator, the whole design but the HDMI signal."""
import glob
import os
import random
import shutil
import subprocess

import build
import run_cpu_tests
import run_monitor_tb

TB = os.path.dirname(os.path.abspath(__file__))
GXX = os.environ.get("SST_GXX", r"C:\altera_lite\25.1std\questa_fse\gcc-7.4.0-mingw64vc16\bin\g++.exe")


class SimLink:
    """tb_monitor_pc as the serial port of the PC tools."""
    CLOCKS = 250000             # for each second that a tool sleeps

    def __init__(self, vvp):
        self.start(["vvp", "-n", os.path.basename(vvp)], os.path.dirname(vvp))

    def start(self, command, folder):
        self.process = subprocess.Popen(command, cwd=folder, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.closed = False
        self.latency = None     # a function: clocks from the PC to the first byte of a command

    def _send(self, *numbers):
        self.process.stdin.write(" ".join(map(str, numbers)) + "\n")

    def _answer(self):
        self.process.stdin.flush()
        return self.process.stdout.readline().split()

    def write(self, data):
        if self.latency:
            self._send(3, self.latency())
        self._send(1, len(data), *data)

    def read(self, count):
        self._send(2, count)
        return bytes(int(x, 16) for x in self._answer()[1:])

    @property
    def in_waiting(self):
        self._send(4)
        return int(self._answer()[0])

    def sleep(self, seconds):
        self._send(3, int(seconds * self.CLOCKS))

    def buttons(self, s1, s2):
        self._send(5, s1 + 2 * s2)

    def close(self):
        self.closed = True

    def end(self):
        self.process.kill()
        self.process.communicate()


class FastLink(SimLink):
    """The whole design in Verilator as the serial port of the PC tools.
    real: the times of the board. 27,000,000 clocks in a second, 1,000,000 baud, and each
    command of the PC comes after a random time of the USB (0.1 to 2 ms)."""

    def __init__(self, exe, real=False):
        self.folder = os.path.dirname(exe)
        self.CLOCKS = 27000000 if real else 1000000     # for each second that a tool sleeps
        self.start([exe, str(27 if real else 4)], self.folder)
        if real:
            rnd = random.Random(5)
            self.latency = lambda: rnd.randrange(2700, 54000)

    def frame(self):
        """The next complete frame: 1440 x 900 colors."""
        self._send(6)
        assert self._answer() == ["1296000"]
        with open(os.path.join(self.folder, "frame.bin"), "rb") as fp:
            data = fp.read()
        return [data[n] | data[n + 1] << 8 | data[n + 2] << 16 for n in range(0, len(data), 3)]

    def clocks(self):
        self._send(7)
        return int(self._answer()[0])


def verilate(work, real=False):
    """Compile the whole monitor design in the folder of monitor_folder. Returns the program."""
    for block in [*range(8, 16), *range(24, 32)]:
        shutil.copy(os.path.join(work, "build", "program_%02d.txt" % block),
                    os.path.join(work, "build", "monitor_demo_%02d.txt" % block))
    top = os.path.join(work, "rtl", "monitor_top.v")
    text = run_cpu_tests.read(top)
    old = "monitor_system #(.ROM_FILE (ROM_FILE))"
    assert text.count(old) == 1
    if not real:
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
