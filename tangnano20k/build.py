#!/usr/bin/env python3
"""Build the Tang Nano 20K bitstreams with the open source tools.

  python build.py [system] [cputest] [sst] [iotest]   (default: these 4, in parallel)
  python build.py hdmitest      the HDMI test picture
  python build.py cputest:2     another placement (seed 2), build/cputest_2.fs
  python build.py clean         delete everything that builds and tests made

  system   the whole design with asm/selftest.asm in ROM
  cputest  the CPU with 64 KB of RAM, for whole test programs
  sst      the CPU for single instruction test vectors
  iotest   the whole design with an SD card model, SPI loops and a speaker
           counter inside the FPGA
  hdmitest the first screen of the CPU monitor (tools/layout.py) on HDMI, or color
           bars while S2 is down. No CPU

Needs yosys, nextpnr-himbaechel and gowin_pack (OSS CAD Suite) and naken_asm
(system and iotest only; or set NAKEN_ASM). Output: build/<name>.fs and the report of
nextpnr, build/<name>.nlog. The large files in between are deleted.
"""
import concurrent.futures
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
                                  "sd_card.v", "spi.v", "uart.v")]
VIDEO = ["rtl/video/" + f for f in ("hdmi_phy.v", "tmds_encoder.v", "vid_dpram.v", "video_clocks.v",
                                    "video_core.v", "video_timing.v")]
BUILDS = {
    "system": ("tang20k_top", "tang20k.cst", ["rtl/tang20k_top.v", "rtl/ws2812.v"] + SYSTEM),
    "cputest": ("cputest_top", "cputest.cst",
                ["rtl/cputest_top.v", "rtl/cputest_memory_bus.v", "rtl/serial.v", "rtl/ws2812.v"]),
    "sst": ("cputest_top", "cputest.cst",
            ["rtl/cputest_top.v", "rtl/sst_memory_bus.v", "rtl/serial.v", "rtl/ws2812.v"]),
    "iotest": ("iotest_top", "tang20k.cst",
               ["rtl/iotest_top.v", "rtl/tang20k_top.v", "rtl/ws2812.v"] + SYSTEM),
    "hdmitest": ("hdmi_test_top", "hdmi_test.cst", ["rtl/hdmi_test_top.v"] + VIDEO),
}
DEFAULT = ["system", "cputest", "sst", "iotest"]
NO_CPU = ["hdmitest"]
DEFINES = "-DTANG_NANO -DRGB_LED"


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
    text = tool(naken, "-l", "-type", "bin", "-o", out + ".bin", source)
    with open(os.path.join(HERE, out + ".bin"), "rb") as fp:
        code = fp.read()
    if "rror" in text or not 0 < len(code) <= limit:
        raise RuntimeError("%s: %d bytes\n%s" % (source, len(code), text))
    with open(os.path.join(HERE, out + ".txt"), "w") as fp:
        fp.write("".join("%02x\n" % b for b in code))
    return len(code)


def iotest_source(first_note=60, note_wait=12000, sectors=17):
    with open(os.path.join(HERE, "asm", "iotest.asm")) as fp:
        text = fp.read()
    for name, value in (("FIRST_NOTE", first_note), ("NOTE_WAIT", note_wait), ("SECTORS", sectors)):
        text = text.replace("#" + name, "#%d" % value)
    return text


def netlist(name, out):
    """The design as plain Verilog for simulation."""
    top, _, sources = BUILDS[name]
    tool("yosys", "-q", "-p", "read_verilog -defer %s -I../src %s; hierarchy -top %s; "
         "proc; write_verilog -noattr %s" % (DEFINES, " ".join(sources + CPU), top, out))


def build(name):
    name, _, seed = name.partition(":")
    top, pins, sources = BUILDS[name]
    note = ""
    if name == "system":
        note = ", ROM %d bytes" % assemble("asm/selftest.asm", "build/rom")
    if name == "iotest":
        with open(os.path.join(HERE, "build", "iotest.asm"), "w") as fp:
            fp.write(iotest_source())
        note = ", ROM %d bytes" % assemble("build/iotest.asm", "build/iotest")
    if name == "hdmitest":
        tool(sys.executable, "tools/layout.py")
    if name not in NO_CPU:
        sources = sources + CPU
    clocks = pins.replace(".cst", ".sdc")
    base = "build/" + name + (seed and "_" + seed)
    tool("yosys", "-q", "-l", base + ".ylog", "-p",
         "read_verilog -defer %s -I../src %s; synth_gowin -top %s -family gw2a -json %s.json"
         % (DEFINES, " ".join(sources), top, base))
    log = tool("nextpnr-himbaechel", "--json", base + ".json", "--write", base + "_pnr.json",
               "--freq", "27", "--vopt", "family=GW2A-18C", "--vopt", "cst=" + pins,
               "--device", DEVICE, *(["--seed", seed] if seed else []),
               *(["--sdc", clocks] if os.path.exists(os.path.join(HERE, clocks)) else []))
    with open(os.path.join(HERE, base + ".nlog"), "w") as fp:
        fp.write(log)
    if os.path.exists(os.path.join(HERE, base + ".fs")):
        os.remove(os.path.join(HERE, base + ".fs"))
    tool("gowin_pack", "-d", "GW2A-18C", "-o", base + ".fs", base + "_pnr.json")
    for end in (".json", "_pnr.json", ".ylog"):
        os.remove(os.path.join(HERE, base + end))
    used = dict(re.findall(r"(LUT4|DFF|BSRAM):\s+(\d+)/", log))
    speed, needs = re.findall(r"Max frequency for clock.*?: ([\d.]+) MHz \(\w+ at ([\d.]+)", log)[-1]
    return "%-8s %s.fs, max %s MHz (needs %g), LUT4 %s, DFF %s, BSRAM %s%s" % (
        name, base, speed, float(needs), used.get("LUT4"), used.get("DFF"), used.get("BSRAM", 0), note)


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
