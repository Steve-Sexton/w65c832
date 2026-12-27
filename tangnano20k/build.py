#!/usr/bin/env python3
"""Build the Tang Nano 20K bitstreams with the open source tools.

  python build.py [system] [cputest] [sst] [iotest]   (default: these 4, in parallel)
  python build.py hdmitest monitor      the HDMI designs, only by name
  python build.py cardtest              the test with a real SD card, only by name
  python build.py prime                 a demo in the system design, only by name
  python build.py dsptest               the test of multiplier blocks and block RAM, only by name
  python build.py cputest:2     another placement (seed 2), build/cputest_2.fs
  python build.py clean         delete everything that builds and tests made

  system   the whole design with asm/selftest.asm in ROM, and with the math unit
  cputest  the CPU with 64 KB of RAM, for whole test programs
  sst      the CPU for single instruction test vectors
  iotest   the whole design with an SD card model, SPI loops and a speaker
           counter inside the FPGA
  cardtest the system design with asm/cardtest.asm in ROM: it reads a real SD card
           (tools/card_board.py). Only by name
  prime    the system design with ../demos/prime/prime.asm in ROM, but without the math unit. Only by name
  dsptest  multiplier blocks and one port block RAM at 27, 40.5, 54 and 67.5 MHz. No CPU. 4 files,
           build/dsptest_<clock>MHz.fs, with the same placement (tools/dsptest_board.py). Only by name
  hdmitest the first screen of the CPU monitor (tools/layout.py) on HDMI, with
           a white frame and 3 test fields, or color bars while S2 is down. No CPU
  monitor  the CPU runs asm/monitor_demo.asm slowly. The HDMI screen shows its registers,
           flags, counters, stack and memory

Needs yosys, nextpnr-himbaechel and gowin_pack (OSS CAD Suite) and naken_asm
(system, iotest, cardtest, prime and monitor; or set NAKEN_ASM). Output: build/<name>.fs and the report of
nextpnr, build/<name>.nlog. The large files in between are deleted.
"""
import concurrent.futures
import json
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SUITE = os.environ.get("OSS_CAD_SUITE", r"C:\oss-cad-suite")
if os.path.isdir(SUITE):
    os.environ["PATH"] = os.pathsep.join(
        [os.path.join(SUITE, "bin"), os.path.join(SUITE, "lib"), os.environ["PATH"]])
DEVICE = "GW2AR-LV18QN88C8/I7"
CPU = ["../src/" + f for f in ("w65c832.v", "addressing_mode.v", "reg_mode.v")]
SYSTEM = ["../src/" + f for f in ("memory_bus.v", "peripherals.v", "ram.v", "rom.v",
                                  "sd_card.v", "sd_cache.v", "spi.v", "uart.v", "uart_buffer.v",
                                  "multiplier.v")]
MATH = ["../src/math_unit.v"]
VIDEO = ["rtl/video/" + f for f in ("hdmi_phy.v", "tmds_encoder.v", "vid_dpram.v", "video_clocks.v",
                                    "text_core.v", "video_timing.v")]
BOARD = ["rtl/tang20k_system.v", "rtl/cpu_clock.v", "rtl/ws2812.v"]
BUILDS = {
    "system": ("tang20k_top", "tang20k.cst", ["rtl/tang20k_top.v"] + BOARD + SYSTEM + MATH),
    "cardtest": ("tang20k_top", "tang20k.cst", ["build/cardtest_top.v"] + BOARD + SYSTEM + MATH),
    "prime": ("tang20k_top", "tang20k.cst", ["build/prime_top.v"] + BOARD + SYSTEM),
    "cputest": ("cputest_top", "cputest.cst",
                ["rtl/cputest_top.v", "rtl/cputest_memory_bus.v", "rtl/serial.v", "rtl/ws2812.v"]),
    "sst": ("cputest_top", "cputest.cst",
            ["rtl/cputest_top.v", "rtl/sst_memory_bus.v", "rtl/serial.v", "rtl/ws2812.v"]),
    "iotest": ("iotest_top", "tang20k.cst",
               ["rtl/iotest_top.v"] + BOARD + SYSTEM + MATH),
    "hdmitest": ("hdmi_test_top", "hdmi_test.cst", ["rtl/hdmi_test_top.v", "rtl/screen_place.v"] + VIDEO),
    "monitor": ("monitor_top", "monitor.cst",
                ["rtl/monitor_%s.v" % f for f in (
                    "top", "system", "control", "values", "paint", "lines", "disasm", "history", "link", "text", "copy",
                    "window", "memory_bus")]
                + ["rtl/screen_place.v", "rtl/lcd_text.v", "rtl/lcd_ssd1331.v", "rtl/buttons.v", "rtl/serial.v", "rtl/ws2812.v"]
                + ["../src/" + f for f in ("peripherals.v", "sd_card.v", "spi.v", "uart.v")]
                + MATH + VIDEO),
    "dsptest": ("dsptest_top", "dsptest.cst",
                ["rtl/dsptest_top.v", "rtl/dsptest_multiply.v", "rtl/dsptest_ram.v", "rtl/cpu_clock.v", "rtl/ws2812.v"]),
}
# The system design with another program in ROM. build() writes its top module with the name of the ROM file.
OTHER_ROM = {"cardtest": "asm/cardtest.asm", "prime": "../demos/prime/prime.asm"}
DEFAULT = ["system", "cputest", "sst", "iotest"]
NO_CPU = ["hdmitest", "dsptest"]
SCREEN = ["hdmitest", "monitor"]
# The write mode of the dual port block RAMs in these designs, and in those with the math unit: 2,
# read before write. With mode 0, which yosys uses for a port that reads and writes, the RAM of monitor lost a bit on the board
# (../docs/fpga-memory.md). yosys does not use mode 2, because the Gowin guide UG285 says that
# dual port blocks of this chip do not support it. While a port writes, its output is then the
# old byte. No part of these designs uses that output.
WRITE_MODE = "setparam -set WRITE_MODE0 2'b10 -set WRITE_MODE1 2'b10 t:DPB t:DPX9B; "
DEFINES = "-DTANG_NANO -DRGB_LED"
# The clock of the CPU and of the parts around it, from a PLL (rtl/cpu_clock.v). Steps of
# 13.5 MHz. tang20k.sdc has the same clock for nextpnr. The other designs run at 27 MHz.
CPU_CLOCK = 67500000
# SD_SECTORS: src/sd_cache.v keeps 4 sectors of the SD card. They fit in one block RAM.
# UART_BUFFER: the bytes that can wait for the serial port, also one block RAM.
# MULTIPLIER: 32 x 32 bits, made of LUTs. With MULTIPLIER_BLOCK it is a multiplier block of the FPGA.
# MATH_UNIT: the math unit. main() makes its library, build/math_init.vh.
# prime does not use the unit. It stays as it was when it ran on the board: without the unit, and with the
# multiplier made of LUTs.
FAST = " -DRAW_CLK_HZ=%d -DSD_SECTORS=4 -DUART_BUFFER=2048 -DMULTIPLIER" % CPU_CLOCK
WITH_MATH = " -DMATH_UNIT -Ibuild"
FAST_MATH = FAST + " -DMULTIPLIER_BLOCK" + WITH_MATH
MORE_DEFINES = {"monitor": " -DDEBUG_PORT" + WITH_MATH, "system": FAST_MATH, "cardtest": FAST_MATH, "prime": FAST, "iotest": FAST_MATH}
# The clocks in MHz that nextpnr must check. All other designs have only the 27 MHz crystal.
# Without its .sdc file a clock of a PLL is checked at 27 MHz, or not at all.
CHECKED = {"system": [CPU_CLOCK / 1e6], "cardtest": [CPU_CLOCK / 1e6], "prime": [CPU_CLOCK / 1e6], "iotest": [CPU_CLOCK / 1e6],
           "hdmitest": [27, 64.8], "monitor": [27, 64.8], "dsptest": [27, 67.5]}
# The clocks of dsptest and the ODIV_SEL of its PLL: clock * ODIV_SEL must be 500 to 1250 MHz.
TEST_CLOCKS = {27: 32, 40.5: 16, 54: 16, 67.5: 16}


def tool(*command):
    result = subprocess.run(command, cwd=HERE, capture_output=True, text=True)
    if result.returncode:
        lines = (result.stdout + result.stderr).splitlines()
        errors = [x for x in lines if "ERROR" in x or "error" in x] or lines[-15:]
        raise RuntimeError("%s failed:\n%s" % (command[0], "\n".join(errors[:15])))
    return result.stdout + result.stderr


def assemble(source, out, limit=4096):
    naken = os.environ.get("NAKEN_ASM") or shutil.which("naken_asm")
    if not naken:
        raise RuntimeError("naken_asm not found: put it on PATH or set NAKEN_ASM")
    text = tool(naken, "-I..", "-l", "-type", "bin", "-o", out + ".bin", source)
    with open(os.path.join(HERE, out + ".bin"), "rb") as fp:
        code = fp.read()
    if "rror" in text or not 0 < len(code) <= limit:
        raise RuntimeError("%s: %d bytes\n%s" % (source, len(code), text))
    with open(os.path.join(HERE, out + ".txt"), "w") as fp:
        fp.write("".join("%02x\n" % b for b in code))
    return len(code)


def memory_blocks(base):
    """The program of the monitor design, one file for each 2 KB block of its memory."""
    with open(os.path.join(HERE, base + ".bin"), "rb") as fp:
        memory = bytes(0x4000) + fp.read()
    if any(memory[0x8000:0xC000]):
        raise RuntimeError(base + ": code or data in 0x8000 to 0xBFFF")
    memory += bytes(65536 - len(memory))
    for block in [*range(8, 16), *range(24, 32)]:
        with open(os.path.join(HERE, "%s_%02d.txt" % (base, block)), "w") as fp:
            fp.write("".join("%02x\n" % b for b in memory[block * 2048:block * 2048 + 2048]))


def iotest_source(first_note=60, note_wait=120000, sectors=17, fill=2300, rounds=20000, jobs=20000):
    with open(os.path.join(HERE, "asm", "iotest.asm")) as fp:
        text = fp.read()
    for name, value in (("FIRST_NOTE", first_note), ("NOTE_WAIT", note_wait), ("SECTORS", sectors), ("FILL", fill), ("ROUNDS", rounds), ("JOBS", jobs)):
        text = text.replace("#" + name, "#%d" % value)
    return text


def netlist(name, out):
    """The design as plain Verilog for simulation."""
    top, _, sources = BUILDS[name]
    tool("yosys", "-q", "-p", "read_verilog -defer %s -I../src %s; hierarchy -top %s; "
         "proc; write_verilog -noattr %s" % (DEFINES + MORE_DEFINES.get(name, ""), " ".join(sources + CPU), top, out))


def clock_report(name, log):
    """The clocks in the report of nextpnr after the routing: [(maximum, needs)] in MHz."""
    # The report after the routing is the last one. It has a line for each clock.
    clocks = dict(re.findall(r"Max frequency for clock\s+'(.*?)': ([\d.]+ MHz \(\w+ at [\d.]+)", log))
    speeds = [tuple(float(x) for x in re.findall(r"[\d.]+", text)) for text in clocks.values()]
    needs, want = sorted(n for _, n in speeds), sorted(CHECKED.get(name, [27]))
    lost = [line for line in log.splitlines() if "matched no objects" in line]
    if lost:
        raise RuntimeError("a limit in the .sdc file has no clock:\n" + "\n".join(lost))
    if len(needs) != len(want) or any(abs(a - b) > 0.02 for a, b in zip(needs, want)):
        raise RuntimeError("nextpnr checked the clocks %s MHz, not %s MHz: look at the .sdc file" % (needs, want))
    return speeds


def pack(base, out=None):
    tool("gowin_pack", "-d", "GW2A-18C", "-o", (out or base) + ".fs", base + "_pnr.json")


def pack_clocks(base):
    """One bitstream for each clock of dsptest. Only the numbers of the PLL are different: the placement
    and the wires stay the same, so a different result comes from the clock."""
    path = os.path.join(HERE, base + "_pnr.json")
    with open(path) as fp:
        design = json.load(fp)
    plls = [c for m in design["modules"].values() for c in m["cells"].values() if c["type"].startswith("rPLL")]
    if len(plls) != 1 or int(plls[0]["parameters"]["IDIV_SEL"], 2) != 1:
        raise RuntimeError("dsptest: not one PLL with IDIV_SEL = 1")
    for clock, odiv in TEST_CLOCKS.items():
        plls[0]["parameters"].update(FBDIV_SEL="{:032b}".format(int(clock / 13.5) - 1), ODIV_SEL="{:032b}".format(odiv))
        with open(path, "w") as fp:
            json.dump(design, fp)
        pack(base, "%s_%gMHz" % (base, clock))


def build(name):
    name, _, seed = name.partition(":")
    top, pins, sources = BUILDS[name]
    base = "build/" + name + (seed and "_" + seed)
    # Nobody must load the file of an earlier build when this one stops.
    for old in [base + ".fs"] + ["%s_%gMHz.fs" % (base, clock) for clock in TEST_CLOCKS if name == "dsptest"]:
        if os.path.exists(os.path.join(HERE, old)):
            os.remove(os.path.join(HERE, old))
    note = ""
    if name == "system":
        note = ", ROM %d bytes" % assemble("asm/selftest.asm", "build/rom")
    if name in OTHER_ROM:
        note = ", ROM %d bytes" % assemble(OTHER_ROM[name], "build/" + name)
        with open(os.path.join(HERE, "rtl", "tang20k_top.v")) as fp:
            text = fp.read().replace("build/rom.txt", "build/%s.txt" % name)
        with open(os.path.join(HERE, sources[0]), "w") as fp:
            fp.write(text)
    if name == "iotest":
        with open(os.path.join(HERE, "build", "iotest.asm"), "w") as fp:
            fp.write(iotest_source())
        note = ", ROM %d bytes" % assemble("build/iotest.asm", "build/iotest")
    if name == "monitor":
        tool(sys.executable, "tools/disasm_table.py")
        assemble("asm/monitor_demo.asm", "build/monitor_demo", 0xC000)
        memory_blocks("build/monitor_demo")
    if name not in NO_CPU:
        sources = sources + CPU
    clocks = pins.replace(".cst", ".sdc")
    checked = name in SCREEN or MATH[0] in sources
    tool("yosys", "-q", "-l", base + ".ylog", "-p",
         "read_verilog -defer %s -I../src %s; synth_gowin -top %s -family gw2a; %swrite_json %s.json"
         % (DEFINES + MORE_DEFINES.get(name, ""), " ".join(sources), top, WRITE_MODE if checked else "", base))
    if checked:
        note += ", " + tool(sys.executable, "tb/check_netlist.py", base + ".json").strip()
    if name == "dsptest":
        note += ", " + tool(sys.executable, "tb/check_dsptest.py", base + ".json").strip()
    log = tool("nextpnr-himbaechel", "--json", base + ".json", "--write", base + "_pnr.json",
               "--freq", "27", "--vopt", "family=GW2A-18C", "--vopt", "cst=" + pins,
               "--device", DEVICE, *(["--seed", seed] if seed else []),
               *(["--sdc", clocks] if os.path.exists(os.path.join(HERE, clocks)) else []))
    with open(os.path.join(HERE, base + ".nlog"), "w") as fp:
        fp.write(log)
    speeds = clock_report(name, log)
    (pack_clocks if name == "dsptest" else pack)(base)
    for end in (".json", "_pnr.json", ".ylog"):
        os.remove(os.path.join(HERE, base + end))
    used = dict(re.findall(r"(LUT4|DFF|BSRAM):\s+(\d+)/", log))
    speed = ", ".join("max %.2f MHz (needs %g)" % pair for pair in speeds)
    return "%-8s %s.fs, %s, LUT4 %s, DFF %s, BSRAM %s%s" % (
        name, base + ("_<clock>MHz" if name == "dsptest" else ""), speed, used.get("LUT4"), used.get("DFF"), used.get("BSRAM", 0), note)


def clean():
    for folder, names, _ in os.walk(HERE, topdown=True):
        for name in [n for n in names if n in ("build", "__pycache__")]:
            shutil.rmtree(os.path.join(folder, name), ignore_errors=True)
            names.remove(name)
            print("deleted", os.path.relpath(os.path.join(folder, name), HERE))
    return 0


def main():
    names = sys.argv[1:] or DEFAULT
    if names == ["clean"]:
        return clean()
    if set(n.partition(":")[0] for n in names) - set(BUILDS):
        sys.exit(__doc__)
    os.makedirs(os.path.join(HERE, "build"), exist_ok=True)
    if set(n.partition(":")[0] for n in names) & set(SCREEN):
        tool(sys.executable, "tools/layout.py")
    if any(MATH[0] in BUILDS[n.partition(":")[0]][2] for n in names):
        tool(sys.executable, "tools/math_asm.py", "--init", "build")     # one time, before the threads
    failed = 0
    with concurrent.futures.ThreadPoolExecutor(3) as pool:
        for name, job in [(n, pool.submit(build, n)) for n in names]:
            try:
                print(job.result(), flush=True)
            except RuntimeError as error:
                failed += 1
                print("%-8s FAILED\n%s" % (name, error), flush=True)
    return failed


if __name__ == "__main__":
    sys.exit(main())
