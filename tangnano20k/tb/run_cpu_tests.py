#!/usr/bin/env python3
"""Run the testbenches against this repo's src/: the CPU core and the modules around it.

    python tangnano20k/tb/run_cpu_tests.py             everything
    python tangnano20k/tb/run_cpu_tests.py --only qa   benches whose name contains "qa"
    python tangnano20k/tb/run_cpu_tests.py --mutants   break scratch copies of the source
                                                       and show that the benches catch it

Not tested: src/sd_card_sdhc.v, src/eeprom.v, src/flash_rom.v (no design uses them).

Exit code = number of failing benches. All output goes to tb/build/cpu/ (or cpu_mutants/).
Outside tools (override with environment variables):
    OSS_CAD      C:\\oss-cad-suite            iverilog, vvp, verilator
    NAKEN_ASM    ...\\TangNano9K\\w65c832\\tools\\bin\\naken_asm.exe
    KLAUS_IMAGES ...\\TangNano9K\\review\\compliance\\build   (Klaus suites, as65)
    KLAUS_SRC    ...\\Klaus_Dormann\\6502_65C02_functional_tests   (interrupt test, as65)
    VCVARS64     MSVC 2022 BuildTools vcvars64.bat (builds the Verilator model)
"""
import argparse
import contextlib
import os
import random
import re
import shutil
import subprocess
import sys
import threading
import time
import zipfile
from concurrent.futures import ThreadPoolExecutor

import fast_build
from slots import Pool

TB = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(TB))
PROJECTS = os.path.dirname(REPO)
# Its own folder: another runner can work in tb/build at the same time.
BUILD = os.path.join(TB, "build", "cpu_mutants" if "--mutants" in sys.argv else "cpu")
SRC = os.path.join(BUILD, "src")

OSS = os.environ.get("OSS_CAD", r"C:\oss-cad-suite")
NAKEN = os.environ.get("NAKEN_ASM", os.path.join(
    PROJECTS, "TangNano9K", "w65c832", "tools", "bin", "naken_asm.exe"))
KLAUS_IMAGES = os.environ.get("KLAUS_IMAGES", os.path.join(
    PROJECTS, "TangNano9K", "review", "compliance", "build"))
KLAUS_SRC = os.environ.get("KLAUS_SRC", os.path.join(
    PROJECTS, "Klaus_Dormann", "6502_65C02_functional_tests"))

# Set on os.environ (not env=) so Windows also finds the programs themselves.
os.environ["PATH"] = os.pathsep.join(
    [os.path.join(OSS, "bin"), os.path.join(OSS, "lib"), os.environ["PATH"]])

CPU = ["w65c832.v", "addressing_mode.v", "reg_mode.v"]
BOARD = CPU + ["memory_bus.v", "peripherals.v", "ram.v", "rom.v", "sd_card.v", "spi.v", "uart.v",
               "uart_buffer.v", "multiplier.v"]

# name: (image, start, success, done, errvar, test_case)
KLAUS = {
    "klaus_6502_functional": ("func_default", 0x0400, 0x3469, None, None, 0x0200),
    "klaus_65C02_extended": ("c02_65816", 0x0400, 0x11E0, None, None, 0x0202),
    "klaus_decimal_65816": ("dec_65816", 0x0200, None, 0x024B, 0x000B, None),
    "klaus_decimal_6502": ("dec_6502", 0x0200, None, 0x024B, 0x000B, None),
}


os.environ["VERILATOR_ROOT"] = os.path.join(OSS, "share", "verilator")


def sh(cmd, cwd=BUILD, log=None):
    r = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, errors="replace")
    out = r.stdout + r.stderr
    if log:
        with open(os.path.join(BUILD, "logs", log + ".log"), "w", encoding="utf-8") as f:
            f.write(out)
    return r.returncode, out


def must(cmd, cwd=BUILD, log=None):
    code, out = sh(cmd, cwd, log)
    if code != 0:
        raise RuntimeError("command failed: %s\n%s" % (" ".join(cmd), out[-3000:]))
    return out


def read(path):
    with open(path, encoding="latin-1", newline="") as f:
        return f.read().replace("\r\n", "\n")


def write(path, text):
    with open(path, "w", encoding="latin-1", newline="\n") as f:
        f.write(text)


def prepare_sources():
    """Copy src/ to build/src and make the two edits iverilog needs. src/ is not changed.

    1. move the `include lines inside each module (else "already declared")
    2. w65c832.v: declare flags / flag_* before their first use
    """
    shutil.rmtree(SRC, ignore_errors=True)
    os.makedirs(SRC)
    for name in os.listdir(os.path.join(REPO, "src")):
        if name.endswith((".v", ".vinc")):
            write(os.path.join(SRC, name), read(os.path.join(REPO, "src", name)))

    for name in CPU:
        p = os.path.join(SRC, name)
        text = read(p)
        includes = re.findall(r"^`include .*\n", text, re.M)
        if includes:
            text = re.sub(r"^`include .*\n", "", text, flags=re.M)
            end = re.search(r"^\);\n", text, re.M).end()
            text = text[:end] + "\n" + "".join(includes) + text[end:]
        if name == "w65c832.v":
            a, last = text.find("// Flags.\n"), "wire flag_c;\n"
            clock = text.find("// Clock.\n")
            if a > clock >= 0:
                b = text.index(last, a) + len(last)
                block, text = text[a:b], text[:a] + text[b:]
                text = text[:clock] + block + "\n" + text[clock:]
        write(p, text)


def iverilog(top, out, extra, rtl, flags=()):
    must(["iverilog", "-g2012", "-DTANG_NANO", "-I.", "-s", top, "-o", out, *flags]
         + [os.path.join(TB, f) for f in extra] + rtl, cwd=SRC, log="compile_" + os.path.basename(out))


def tail(out, n=4):
    return " | ".join(l.strip() for l in out.strip().splitlines()[-n:])


def run_65832():
    vvp = os.path.join(BUILD, "tb_65832.vvp")
    iverilog("tb_65832", vvp, ["tb_65832.v"], CPU)
    _, out = sh(["vvp", "-n", vvp], log="tb_65832")
    directed = re.search(r"directed: (\d+) passed, (\d+) failed", out)
    random_tests = sum(int(t) for line in out.splitlines() if line.startswith("COV:")
                       for t in re.findall(r"\d+/(\d+)", line))
    ok = "tb_65832: ALL TESTS PASSED" in out
    count = "%d random + %s directed" % (random_tests, directed.group(1) if directed else "?")
    return ok, count, "" if ok else tail(out, 12)


def run_opcodes():
    vvp = os.path.join(BUILD, "tb_opcodes.vvp")
    iverilog("tb_opcodes", vvp, ["tb_opcodes.v", "flat_memory_bus.v"], CPU)
    # The second time each second byte of the memory is slow, as an I/O register.
    fails, passes, ok = [], 0, True
    for log, args in (("tb_opcodes", []), ("tb_opcodes_slow", ["+slow=1"])):
        _, out = sh(["vvp", "-n", vvp, *args], log=log)
        fails += [l for l in out.splitlines() if l.startswith("FAIL")]
        passes += sum(l.startswith("PASS:") for l in out.splitlines())
        ok = ok and "tb_opcodes: ALL TESTS PASSED" in out and not fails
    return ok, "%d tests" % (passes + len(fails)), "" if ok else " | ".join(fails[:5])


def labels(lst, label):
    seen = False
    for line in read(lst).splitlines():
        if re.match(label + r"\s*:", line):
            seen = True
        m = re.match(r"0x([0-9a-f]+):", line)
        if seen and m:
            return int(m.group(1), 16)
    raise RuntimeError("label %s not found in %s" % (label, lst))


def run_qa(test):
    name = "qa_" + test
    work = os.path.join(BUILD, name)
    os.makedirs(work, exist_ok=True)
    rom = os.path.join(work, "rom.bin")
    must([NAKEN, "-l", "-type", "bin", "-o", rom, "-I", "test", "-I", "qa", "qa/%s.asm" % test],
         cwd=REPO, log="asm_" + name)
    size = os.path.getsize(rom)
    if size > 1024 and "address[9:0]" in read(os.path.join(SRC, "rom.v")):
        return False, "-", "image is %d bytes but src/rom.v only indexes 1 KB" % size
    with open(rom, "rb") as f:
        write(os.path.join(work, "rom.txt"), "".join("%02x\n" % b for b in f.read()))
    # SD card image from the repo's own tools/make_sd.py, padded to 512 blocks.
    must([sys.executable, "-I", os.path.join(REPO, "tools", "make_sd.py")], cwd=work)
    with open(os.path.join(work, "sd_card.bin"), "rb") as f:
        sd = f.read()
    write(os.path.join(work, "sd_image.txt"),
          "".join("%02x\n" % b for b in sd + b"\xff" * (512 * 512 - len(sd))))

    vvp = os.path.join(work, "tb_qa.vvp")
    iverilog("tb_qa", vvp, ["tb_qa.v", "sd_card_model.v"], BOARD)
    lst = os.path.join(work, "rom.lst")
    _, out = sh(["vvp", "-n", vvp, "+pass=%x" % labels(lst, "loop"), "+fail=%x" % labels(lst, "error")],
                cwd=work, log=name)
    ok = "tb_qa: PASS" in out
    checks = len(re.findall(r"^\s+CHECK_\w+", read(os.path.join(REPO, "qa", test + ".asm")), re.M))
    note = "" if ok else " | ".join(l for l in out.splitlines() if l.startswith(("tb_qa", "INFO")))
    return ok, "%d asm checks" % checks, note


def prepare_klaus():
    """Images as .hex (simulation) and 64 KB .bin (board), then the Verilator model."""
    out = os.path.join(BUILD, "klaus")
    os.makedirs(out, exist_ok=True)
    for image, *_ in KLAUS.values():
        data = bytes(int(l, 16) for l in read(os.path.join(KLAUS_IMAGES, image + ".hex")).split())
        if len(data) != 65536:
            raise RuntimeError(image + ".hex is not 64 KB")
        with open(os.path.join(out, image + ".bin"), "wb") as f:
            f.write(data)
        write(os.path.join(out, image + ".hex"), "".join("%02x\n" % b for b in data))
        lst = os.path.join(KLAUS_IMAGES, image + ".lst")
        if os.path.exists(lst):
            shutil.copy(lst, out)

    vl = os.path.join(BUILD, "vl")
    shutil.rmtree(vl, ignore_errors=True)
    os.makedirs(vl)
    for name in ("tb_klaus.v", "flat_memory_bus.v", "fast_klaus.cpp"):
        shutil.copy(os.path.join(TB, name), vl)
    fast_build.compile_bench(vl, "tb_klaus", ["tb_klaus.v", "flat_memory_bus.v", *CPU], ["-DTANG_NANO", "-I" + SRC], BUILD,
                             "fast_klaus.cpp")


def run_klaus(name):
    image, start, success, done, errvar, tc = KLAUS[name]
    args = [os.path.join(BUILD, "vl", "tb_klaus.exe"), "+image=klaus/%s.hex" % image,
            "+name=" + name, "+start=%04x" % start]
    if success is not None:
        args += ["+success=%04x" % success]
    if done is not None:
        args += ["+done=%04x" % done, "+errvar=%04x" % errvar]
    if tc is not None:
        args += ["+tc=%04x" % tc]
    _, out = sh(args, log=name)
    m = re.search(r"^RESULT \S+: (PASS|FAIL) (.*)$", out, re.M)
    ok = bool(m) and m.group(1) == "PASS"
    n = re.search(r"(\d+) instructions, (\d+) clocks", out)
    count = "%s instructions, %s clocks" % n.groups() if n else "-"
    return ok, count, "" if ok else tail(out, 30)


def run_irq():
    vvp = os.path.join(BUILD, "tb_irq.vvp")
    iverilog("tb_irq", vvp, ["tb_irq.v"], CPU)
    _, out = sh(["vvp", "-n", vvp], log="tb_irq")
    fails = [l for l in out.splitlines() if l.startswith("FAIL")]
    m = re.search(r"tb_irq: ALL TESTS PASSED \((\d+) checks\)", out)
    n = m or re.search(r"\((\d+) checks\)", out)
    ok = bool(m) and not fails
    scenarios = sum(l.startswith("PASS:") for l in out.splitlines())
    count = "%s checks, %d scenarios" % (n.group(1) if n else "?", scenarios)
    return ok, count, "" if ok else " | ".join(fails[:5]) or tail(out)


def run_klaus_int():
    """6502_interrupt_test.a65: assembled with as65, plus its three manual WAI/STP parts.

    Settings changed from the source defaults: D_clear = 1 (65C816 clears D).
    Defaults kept: I_port $BFFC, I_drive 1, I_ddr 0, IRQ_bit 0, NMI_bit 1,
    I_filter $7F, load_data_direct 1, report 0.
    """
    work = os.path.join(BUILD, "klaus_int")
    tools = os.path.join(work, "as65")
    os.makedirs(tools, exist_ok=True)
    with zipfile.ZipFile(os.path.join(KLAUS_SRC, "as65_142.zip")) as z:
        z.extract("as65.exe", tools)
    text = read(os.path.join(KLAUS_SRC, "6502_interrupt_test.a65"))
    text, n = re.subn(r"^(D_clear\s*=\s*)0", r"\g<1>1", text, count=1, flags=re.M)
    if n != 1:
        raise RuntimeError("D_clear setting not found")
    write(os.path.join(work, "int.a65"), text)
    must([os.path.join(tools, "as65.exe"), "-lint.lst", "-m", "-w", "-h0", "-z", "-oint.bin",
          "int.a65"], cwd=work, log="asm_klaus_interrupt")
    lst = read(os.path.join(work, "int.lst"))
    base = int(re.search(r"Wrote binary from address \$([0-9a-f]+) through \$ffff", lst).group(1), 16)
    with open(os.path.join(work, "int.bin"), "rb") as f:
        image = bytes(base) + f.read()
    if len(image) != 65536:
        raise RuntimeError("unexpected image size %d" % len(image))
    with open(os.path.join(work, "int_64k.bin"), "wb") as f:
        f.write(image)
    write(os.path.join(work, "int.hex"), "".join("%02x\n" % b for b in image))

    def label(name):
        m = re.search(r"^([0-9a-f]{4}) :\s+%s\b" % name, lst, re.M)
        return int(m.group(1), 16)

    def addrs(pattern):
        return [int(a, 16) for a in re.findall(r"^([0-9a-f]{4}) : %s" % pattern, lst, re.M)]

    done = addrs(r"4c[0-9a-f]{4}\s+>\s+jmp \*\s+;test passed")
    wai = addrs(r"cb\s+>\s+db\s+\$cb")
    stp = addrs(r"db\s+>\s+db\s+\$db")
    irqh, nmih = label("irq_trap"), label("nmi_trap")
    # Start of each manual part: the LDX #$FF after the previous success trap,
    # and for STP the two NOPs before the opcode.
    runs = [
        ("main", ["+start=0400", "+success=%04x" % done[0]]),
        ("wai_I1", ["+start=%04x" % (done[0] + 6), "+success=%04x" % done[1], "+wai=1",
                    "+ackpc=%04x" % (wai[0] + 1)]),
        ("wai_I0", ["+start=%04x" % (done[1] + 3), "+success=%04x" % done[2], "+wai=1",
                    "+ackpc=%04x" % irqh]),
        ("stp", ["+start=%04x" % (stp[0] - 2), "+halt=%04x" % stp[0]]),
    ]
    vvp = os.path.join(BUILD, "tb_klaus_int.vvp")
    iverilog("tb_klaus", vvp, ["tb_klaus.v", "flat_memory_bus.v"], CPU, ["-DKLAUS_INT"])
    bad, notes, counts = [], [], ""
    for name, args in runs:
        _, out = sh(["vvp", "-n", vvp, "+image=klaus_int/int.hex", "+name=int_" + name, "+tc=0203",
                     "+irqh=%04x" % irqh, "+nmih=%04x" % nmih] + args, log="klaus_int_" + name)
        if not re.search(r"^RESULT \S+: PASS", out, re.M):
            bad.append(name)
            notes.append(tail(out, 30))
        m = re.search(r"handler entries: (\d+), NMI handler entries: (\d+)", out)
        if name == "main" and m:
            counts = "%s IRQ/BRK + %s NMI entries, " % m.groups()
    count = counts + "%d of %d parts" % (len(runs) - len(bad), len(runs))
    return not bad, count, " | ".join(bad + notes)


# name: (file in build/src, text to find, broken text)
MUTANTS = {
    "slow_access_does_not_wait": ("w65c832.v", "assign cpu_enable = !mem_bus_enable || waited || mem_bus_fast;", "assign cpu_enable = 1;"),
    "ram_address_late": ("w65c832.v", "cpu_enable ? mem_address_next : mem_address;", "mem_address;"),
    "ram_data_late": ("w65c832.v", "cpu_enable ? mem_write_next : mem_write;", "mem_write;"),
    "wrong_vector": ("w65c832.v", "begin_interrupt(1, 16'hfffe, 16'hffee, 16'hffde)",
                     "begin_interrupt(1, 16'hfffe, 16'hffe6, 16'hffde)"),
    "irq_ignores_I": ("w65c832.v", "(irq && !irq_masked);", "irq;"),
    "irq_no_delay_after_CLI": ("w65c832.v", "(irq && !irq_masked);", "(irq && !flag_i);"),
    "irq_delayed_after_RTI": ("w65c832.v", "irq_masked_next = mem_read[FLAG_I];", ""),
    "nmi_edge_lost": ("w65c832.v", "else if (nmi && !nmi_last)",
                      "else if (nmi && !nmi_last && cpu_enable)"),
    "b_flag_wrong": ("w65c832.v", "(flags[7:0] & 8'hef) | 8'h20", "flags[7:0] | 8'h30"),
    "xfe_split_by_irq": ("w65c832.v", "if (mem_read == 8'hfb) exchange(1);",
                         "if (interrupt_request) pc_next = pc - 1; else if (mem_read == 8'hfb) exchange(1);"),
    "reset_I_clear": ("w65c832.v", "flags_next[FLAG_I]   = 1; // reset masks IRQ",
                      "flags_next[FLAG_I]   = 0; // reset masks IRQ"),
}


def run_until_found(vvp, cwd, known=()):
    """Run a bench on a broken source, up to its third FAIL line that is not in known. Returns
    these lines and all of the output. Without this stop a broken core can take hours: it runs
    into the timeout of each check."""
    # -i: unbuffered
    proc = subprocess.Popen(["vvp", "-i", "-n", vvp], cwd=cwd, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True, errors="replace")
    watchdog = threading.Timer(1800, proc.kill)
    watchdog.start()
    fails, out = [], []
    for line in proc.stdout:
        out.append(line)
        if line.startswith("FAIL") and line.strip() not in known:
            fails.append(line.strip())
            if len(fails) >= 3:
                break
    proc.kill()
    proc.wait()
    watchdog.cancel()
    return fails, "".join(out)


def run_mutant(name):
    """PASS means tb_irq reported a failure for the broken core."""
    file, old, new = MUTANTS[name]
    work = os.path.join(BUILD, "mutants", name)
    shutil.rmtree(work, ignore_errors=True)
    shutil.copytree(SRC, work)
    p = os.path.join(work, file)
    text = read(p)
    if text.count(old) != 1:
        return False, "-", "text to break not found once: " + old
    write(p, text.replace(old, new))
    vvp = os.path.join(work, "tb_irq.vvp")
    must(["iverilog", "-g2012", "-DTANG_NANO", "-I.", "-s", "tb_irq", "-o", vvp,
          os.path.join(TB, "tb_irq.v")] + CPU, cwd=work, log="compile_mutant_" + name)
    fails, _ = run_until_found(vvp, work)
    return bool(fails), "caught" if fails else "NOT caught", " | ".join(fails[:2])


# ---- the modules around the CPU ---------------------------------------------

def pattern(path, n, fn):
    write(path, "".join("%02x\n" % (fn(i) & 0xFF) for i in range(n)))


def multiplier_vectors(path, count):
    """Lines of two operands and their product: edge values with each other, then random ones."""
    edges = [0, 1, 2, 0xFF, 0x100, 0xFFFF, 0x10000, 0x7FFFFFFF, 0x80000000, 0x80000001, 0xAAAAAAAA, 0x55555555,
             0xFFFFFFFE, 0xFFFFFFFF]
    pairs, rnd = [(a, b) for a in edges for b in edges], random.Random(1)
    while len(pairs) < count:       # random lengths: also small numbers
        pairs.append(tuple(rnd.getrandbits(32) >> rnd.choice((0, 0, 0, 8, 16, 24)) for _ in range(2)))
    write(path, "".join("%08x%08x%016x\n" % (a, b, a * b) for a, b in pairs))


# name: (module sources, extra bench files, variants of -P parameters). "-DNAME" is a define.
MODULES = {
    "uart": (["uart.v"], [], [{"CPB": 1250}, {"CPB": 586}, {"CPB": 234}, {"CPB": 235}, {"CPB": 2812}, {"CPB": 256}]),
    "spi": (["spi.v"], [], [{}]),
    "peripherals": (["peripherals.v", "spi.v", "uart.v"], [], [{}]),
    "uart_buffer": (["peripherals.v", "spi.v", "uart.v", "uart_buffer.v"], [],
                    [{"-DUART_BUFFER": size, "CPB": cpb, "ACCESS": access}
                     for size, cpb in ((4, 16), (16, 32), (2048, 16)) for access in (1, 2)]),
    "multiplier": (["peripherals.v", "spi.v", "uart.v", "multiplier.v"], [],
                   [{"-DMULTIPLIER": 1, "ACCESS": access, "COUNT": 4000} for access in (1, 2)]
                   + [{"-DMULTIPLIER": 1, "-DMULTIPLIER_BLOCK": 1, "ACCESS": access, "COUNT": 4000} for access in (1, 2)]),
    "rom_ram": (["rom.v", "ram.v"], [], [{}]),
    "memory_bus": (["memory_bus.v", "peripherals.v", "ram.v", "rom.v", "sd_card.v", "spi.v", "uart.v"],
                   ["sd_card_model.v"], [{}]),
    # -D: a define for all files
    "sd_cache": (["memory_bus.v", "peripherals.v", "ram.v", "rom.v", "sd_cache.v", "spi.v", "uart.v"], ["sd_card_model.v"],
                 [{"-DSD_SECTORS": 4, "-DRAW_CLK_HZ": 67500000}, {"-DSD_SECTORS": 4, "WAIT": 30},
                  {"-DSD_SECTORS": 2}, {"-DSD_SECTORS": 8, "-DRAW_CLK_HZ": 27000000}]),
    "reset_bus": (BOARD, [], [{}, {"NO_POWER_UP": 1}, {"-DUART_BUFFER": 16}]),
    "sd_miss": (BOARD, ["sd_card_model.v"], [{}]),
    "decoders": (["addressing_mode.v", "reg_mode.v"], [], [{}]),
}


def module_bench(name, srcdir, work, variants, log, known=None):
    """Compile and run tb_<name>. Returns (FAIL lines, INFO lines, checks, finished).
    known: the FAIL lines of the real source, for a run on a broken one. See run_until_found."""
    rtl, extra, _ = MODULES[name]
    os.makedirs(work, exist_ok=True)
    if name == "rom_ram":
        pattern(os.path.join(work, "pat.txt"), 4096, lambda i: i * 37 + (i >> 8))
        pattern(os.path.join(work, "rom.txt"), 4096, lambda i: i * 11 + (i >> 8) + 3)
    if name == "multiplier":
        multiplier_vectors(os.path.join(work, "multiplier.txt"), variants[0]["COUNT"])
    if name in ("reset_bus", "sd_miss"):    # the bench writes its own program into the ROM
        pattern(os.path.join(work, "rom.txt"), 4096, lambda i: 0xEA)
    if name in ("memory_bus", "sd_cache"):
        pattern(os.path.join(work, "bus_rom.txt"), 4096, lambda i: i * 37 + (i >> 8))
    if name in ("memory_bus", "sd_cache", "sd_miss"):
        pattern(os.path.join(work, "sd_image.txt"), 512 * 512, lambda i: i * 7 + (i >> 9) * 13 + 1)
    fails, info, checks, finished = [], [], 0, True
    for params in variants:
        tag = "".join("_%s%s" % kv for kv in params.items()).replace("-D", "")
        vvp = os.path.join(work, "tb%s.vvp" % tag)
        flags = [("%s=%s" % (k, v)) if k.startswith("-D") else "-Ptb_%s.%s=%s" % (name, k, v) for k, v in params.items()]
        must(["iverilog", "-g2012", "-DTANG_NANO", "-I.", "-s", "tb_" + name, "-o", vvp, *flags,
              os.path.join(TB, "tb_%s.v" % name)] + [os.path.join(TB, f) for f in extra] + rtl,
             cwd=srcdir, log="compile_" + log + tag)
        where = " [%s]" % tag[1:] if tag else ""
        if known is None:
            _, out = sh(["vvp", "-n", vvp], cwd=work, log=log + tag)
        else:
            _, out = run_until_found(vvp, work, [line.removesuffix(where) for line in known if line.endswith(where)])
            write(os.path.join(BUILD, "logs", log + tag + ".log"), out)
        fails += [l + where for l in out.splitlines() if l.startswith("FAIL")]
        info += [l[6:] + where for l in out.splitlines() if l.startswith("INFO: ")]
        m = re.search(r"\((\d+) checks\)", out)
        checks += int(m.group(1)) if m else 0
        finished = finished and bool(m)
    return fails, info, checks, finished


def run_variant(name, number):
    """One variant of a module, in its own folder. Returns the result of module_bench and the seconds."""
    start = time.time()
    work = os.path.join(BUILD, "mod_%s_%d" % (name, number))
    return module_bench(name, SRC, work, [MODULES[name][2][number]], "tb_" + name), time.time() - start


def module_result(name, variants):
    """variants: the futures of run_variant."""
    results, seconds = zip(*(v.result() for v in variants))
    fails, info = (sum((r[n] for r in results), []) for n in (0, 1))
    checks, finished = sum(r[2] for r in results), all(r[3] for r in results)
    ok = finished and not fails
    note = "\n      ".join(fails + (["INFO " + i for i in info] if fails else []))
    if not finished:
        note = "the bench did not finish; " + note
    return ok, "%d checks, %d failed" % (checks, len(fails)), note, sum(seconds)


def run_sd_sectors():
    """The build must stop for a number of sectors that sd_cache.v cannot have."""
    good, bad, wrong = (2, 4, 8, 16), (0, 1, 3, 5, 6, 12), []
    for n in good + bad:
        code, out = sh(["iverilog", "-g2012", "-DTANG_NANO", "-DSD_SECTORS=%d" % n, "-s", "memory_bus", "-t", "null",
                        *MODULES["sd_cache"][0]], cwd=SRC)
        if n in good and code or n in bad and not (code and "SD_SECTORS_must_be_2_or_4_or_8" in out):
            wrong.append("SD_SECTORS = %d: %s" % (n, "stops" if code else "builds"))
    return not wrong, "%d numbers" % len(good + bad), " | ".join(wrong)


# name: (bench, file in build/src, text to find, broken text)
MODULE_MUTANTS = {
    "uart_tx_bit_order": ("uart", "uart.v", "tx_buffer[8:1] <= tx_data;",
                          "tx_buffer[8:1] <= { tx_data[6:0], tx_data[7] };"),
    "spi_wrong_bit": ("spi", "spi.v", "mosi <= tx_buffer[7];", "mosi <= tx_buffer[6];"),
    "periph_status_swapped": ("peripherals", "peripherals.v", "data_out <= { rx_ready, tx_busy };",
                              "data_out <= { tx_busy, rx_ready };"),
    # one byte for each clock of a write
    "buffer_doubles": ("uart_buffer", "peripherals.v", "(tx_write && !tx_write_last)", "(tx_write)"),
    "buffer_takes_when_full": ("uart_buffer", "uart_buffer.v", "if (write && !full) count_in", "if (write) count_in"),
    "buffer_overwrites_when_full": ("uart_buffer", "uart_buffer.v", "if (write && !full) memory", "if (write) memory"),
    "buffer_ready_too_early": ("uart_buffer", "uart_buffer.v", "count_ready <= count_in;",
                               "count_ready <= count_in + (write && !full);"),
    "buffer_full_one_late": ("uart_buffer", "uart_buffer.v", "assign full   = count_in == {",
                             "assign full   = count_in - 1'b1 == {"),
    "buffer_full_one_early": ("uart_buffer", "uart_buffer.v", "assign full   = count_in == {",
                              "assign full   = count_in + 1'b1 == {"),
    "buffer_all_sent_too_early": ("uart_buffer", "peripherals.v", "tx_busy || !tx_empty", "!tx_empty"),
    "buffer_all_sent_not_waiting": ("uart_buffer", "peripherals.v", "tx_busy || !tx_empty", "tx_busy"),
    "buffer_full_is_busy": ("uart_buffer", "peripherals.v", "rx_ready, tx_full }", "rx_ready, tx_busy }"),
    "multiplier_late": ("multiplier", "multiplier.v", "always @(posedge clk) begin\n  part_0 <= times_8(a, b[7:0]);",
                        "reg [39:0] late = 0;\nalways @(posedge clk) begin\n  late <= times_8(a, b[7:0]); part_0 <= late;"),
    "multiplier_lost_carry": ("multiplier", "multiplier.v", "times_2 = { 2'd0, b[0] ? a : 32'd0 }",
                              "times_2 = 33'h1ffffffff & { 2'd0, b[0] ? a : 32'd0 }"),
    "multiplier_part_place": ("multiplier", "multiplier.v", "{ 8'd0, part_2, 16'd0 }", "{ 7'd0, part_2, 17'd0 }"),
    "multiplier_top_bit": ("multiplier", "multiplier.v", "{ part_3, 24'd0 }", "{ 1'd0, part_3[38:0], 24'd0 }"),
    "multiplier_operand_order": ("multiplier", "multiplier.v", "2: a[23:16] <= data_in;", "2: a[31:24] <= data_in;"),
    "multiplier_low_byte_clears": ("multiplier", "multiplier.v", "0: a[7:0]   <= data_in;", "0: a <= data_in;"),
    "multiplier_product_order": ("multiplier", "multiplier.v", "(address[2] ? product[63:32]", "(!address[2] ? product[63:32]"),
    "multiplier_block_late": ("multiplier", "multiplier.v", "reg [63:0] product = 0;\nalways @(posedge clk) product <= a * b;",
                              "reg [63:0] product = 0, late = 0, later = 0;\n"
                              "always @(posedge clk) { product, late, later } <= { late, later, { 32'd0, a } * b };"),
    # All products are right in the simulation, but the path through the block has only one clock
    "multiplier_block_one_clock": ("multiplier", "multiplier.v",
                                   "reg [31:0] b = 0;\n\nalways @(posedge clk)\n  if (reset) begin\n    a <= 0;\n    b <= 0;\n  end else if (write)",
                                   "reg [31:0] b = 0;\nreg late = 0;\nalways @(posedge clk) late <= write;\n`ifdef MULTIPLIER_BLOCK\nwire write_now = late;\n`else\nwire write_now = write;\n`endif\nalways @(posedge clk)\n  if (reset) begin\n    a <= 0;\n    b <= 0;\n  end else if (write_now)"),
    "multiplier_block_top_bit": ("multiplier", "multiplier.v", "product <= a * b;", "product <= a * b & ~(64'd1 << 63);"),
    "multiplier_block_sign": ("multiplier", "multiplier.v", "product <= a * b;", "product <= $signed(a) * $signed(b);"),
    "multiplier_block_32_bits": ("multiplier", "multiplier.v", "product <= a * b;", "product <= { a * b };"),
    "multiplier_all_addresses": ("multiplier", "peripherals.v", "multiplier_select = address[5:4] == 2'd2;",
                                 "multiplier_select = address[5];"),
    "multiplier_no_reset": ("multiplier", "peripherals.v", "(\n  .clk      (raw_clk),\n  .reset    (reset),",
                            "(\n  .clk      (raw_clk),\n  .reset    (1'b0),"),
    "rom_1kb_only": ("rom_ram", "rom.v", "data_out <= memory[address];", "data_out <= memory[address[9:0]];"),
    "ram_wrong_address": ("rom_ram", "ram.v", "memory[address] <= data_in;",
                          "memory[address ^ 12'h800] <= data_in;"),
    "bus_io_in_all_banks": ("memory_bus", "memory_bus.v", "(bank == 2 && upper_page == 0) && write_enable",
                            "(bank == 2) && write_enable"),
    "bus_io_is_fast": ("memory_bus", "memory_bus.v", "bus_fast = upper_page == 0 && bank[1] == 0", "bus_fast = upper_page == 0 && bank != 3"),
    "bus_ram_in_all_banks": ("memory_bus", "memory_bus.v", "early_address[23:14] == 0 && early_write", "early_address[15:14] == 0 && early_write"),
    "bus_early_choice": ("memory_bus", "memory_bus.v", "assign bank = address[15:14];", "assign bank = early_address[15:14];"),
    "sd_page_one_short": ("memory_bus", "sd_card.v", "if (mem_count == 511)", "if (mem_count == 510)"),
    "sd_page_bit_23": ("memory_bus", "sd_card.v", "current_page == { 1'b0, page }",
                       "{ current_page[15], current_page[13:0] } == page[13:0]"),
    "sd_cmd0_checksum": ("memory_bus", "sd_card.v", "8'h95", "8'h00"),
    "sdc_waits_for_sector": ("sd_cache", "sd_cache.v",
                             "(state == STATE_DATA && oldest == i && address[8:0] < filled)", "1'b0"),
    "sdc_byte_too_early": ("sd_cache", "sd_cache.v", "address[8:0] < filled", "address[8:0] <= filled"),
    "sdc_newest_goes": ("sd_cache", "sd_cache.v", "oldest <= oldest + 1;", ""),
    "sdc_page_bit_23": ("sd_cache", "sd_cache.v", "pages[i*15 +: 15] == page", "pages[i*15 +: 14] == page[13:0]"),
    "sdc_places_mixed": ("sd_cache", "sd_cache.v", "place = place | n;", "place = n >> 1;"),
    "sdc_no_crc": ("sd_cache", "sd_cache.v", "if (bytes == 1) begin", "if (bytes == 0) begin"),
    "sdc_no_rest": ("sd_cache", "sd_cache.v", "state <= STATE_REST;\n            next_state <= STATE_IDLE;", "state <= STATE_IDLE;"),
    "sdc_write_loads": ("sd_cache", "memory_bus.v", "(flash_rom_enable && !write_enable)", "(flash_rom_enable)"),
    "wait_not_reset": ("reset_bus", "w65c832.v", "if (!button_reset) waited <= 1;", "if (0) waited <= 1;"),
    "sd_miss_no_wait": ("sd_miss", "w65c832.v", "assign cpu_enable = !mem_bus_enable || waited || mem_bus_fast;",
                        "assign cpu_enable = 1;"),
    "sd_miss_card_is_fast": ("sd_miss", "memory_bus.v", "bus_fast = upper_page == 0 && bank[1] == 0", "bus_fast = upper_page == 0 && bank != 2"),
    "sd_miss_ram_waits": ("sd_miss", "w65c832.v", "assign cpu_enable = !mem_bus_enable || waited || mem_bus_fast;", "assign cpu_enable = !mem_bus_enable || waited;"),
    "sd_miss_ram_late": ("sd_miss", "memory_bus.v", ".address      (early_address[11:0])", ".address      (address[11:0])"),
    "sd_miss_no_gap": ("sd_miss", "w65c832.v", "STATE_FETCH_OP_1:\n        begin\n          mem_bus_enable_next = 0;",
                       "STATE_FETCH_OP_1:\n        begin"),
    "no_wait_in_access": ("reset_bus", "w65c832.v", "assign cpu_enable = !mem_bus_enable || waited || mem_bus_fast;",
                          "assign cpu_enable = 1;"),
    "wait_after_each_step": ("reset_bus", "w65c832.v", "assign cpu_enable = !mem_bus_enable || waited || mem_bus_fast;",
                             "assign cpu_enable = waited || mem_bus_fast;"),
    "ram_waits": ("reset_bus", "w65c832.v", "assign cpu_enable = !mem_bus_enable || waited || mem_bus_fast;", "assign cpu_enable = !mem_bus_enable || waited;"),
    "reg_mode_a32": ("decoders", "reg_mode.v", "size_m <= m == 0 ? SIZE_32 : SIZE_8;",
                     "size_m <= m == 0 ? SIZE_16 : SIZE_8;"),
    "addressing_mode_sr": ("decoders", "addressing_mode.v", "mode <= MODE_INDIRECT_S_Y;",
                           "mode <= MODE_INDIRECT_X;"),
}


def mutant_variants(bench):
    if bench == "uart_buffer":              # the small sizes. 2048 needs a long time
        return [v for v in MODULES[bench][2] if v["-DUART_BUFFER"] < 100]
    return [{"CPB": 234}] if bench == "uart" else MODULES[bench][2]


def run_real_module(bench):
    """The FAIL lines of the real source, one time for all mutants of a bench."""
    return module_bench(bench, SRC, os.path.join(BUILD, "mutants", "base_" + bench), mutant_variants(bench), "base_" + bench)[0]


def run_module_mutant(name, base):
    """PASS means the broken source gives a FAIL line that the real source does not."""
    bench, file, old, new = MODULE_MUTANTS[name]
    work = os.path.join(BUILD, "mutants", name)
    shutil.rmtree(work, ignore_errors=True)
    shutil.copytree(SRC, os.path.join(work, "src"))
    p = os.path.join(work, "src", file)
    text = read(p)
    if text.count(old) != 1:
        return False, "-", "text to break not found once: " + old
    write(p, text.replace(old, new))
    fails, _, _, finished = module_bench(bench, os.path.join(work, "src"), os.path.join(work, "run"),
                                         mutant_variants(bench), "mutant_" + name, base)
    new_fails = [f for f in fails if f not in base]
    caught = bool(new_fails) or not finished
    return caught, "caught" if caught else "NOT caught", " | ".join(new_fails[:2])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", default="", help="run benches whose name contains this")
    ap.add_argument("--mutants", action="store_true", help="show that the benches catch broken sources")
    ap.add_argument("--keep", action="store_true",
                    help="keep the folder in tb/build (it is always kept after a failure, for the logs)")
    opt = ap.parse_args()
    os.makedirs(os.path.join(BUILD, "logs"), exist_ok=True)
    prepare_sources()

    jobs = {"tb_65832": run_65832, "tb_opcodes": run_opcodes}
    jobs.update({n: (lambda n=n: run_klaus(n)) for n in KLAUS})
    jobs["qa_test_1"] = lambda: run_qa("test_1")
    jobs["qa_test_move"] = lambda: run_qa("test_move")
    jobs["tb_irq"] = run_irq
    jobs["klaus_6502_interrupt"] = run_klaus_int
    jobs.update({"tb_" + n: None for n in MODULES})
    jobs["sd_sectors"] = run_sd_sectors
    if opt.mutants:
        jobs = {"mutant_" + n: (lambda n=n: run_mutant(n)) for n in MUTANTS}
        jobs.update({"mutant_" + n: None for n in MODULE_MUTANTS})
    jobs = {n: f for n, f in jobs.items() if opt.only in n}

    if any(n in KLAUS for n in jobs):
        print("building the Verilator model for the Klaus suites ...", flush=True)
        prepare_klaus()

    def timed(item):
        name, fn = item
        t0 = time.time()
        try:
            ok, count, note, *secs = fn()
        except Exception as e:  # a bench that cannot run is a failure
            ok, count, note, secs = False, "-", str(e), []
        secs = secs[0] if secs else time.time() - t0
        label = "PASS" if ok else "FAIL"
        print("%-5s %-24s %-42s %7.1f s" % (label, name, count, secs), flush=True)
        if note:
            # for a mutant the FAIL lines are the evidence
            print("      " + note, flush=True)
        return ok

    # The variants of the modules come first: the 5 baud rates of tb_uart are the longest
    # simulations. The threads of waiting only wait for other jobs.
    with Pool(3) as pool, ThreadPoolExecutor(len(MODULES) + len(MODULE_MUTANTS)) as waiting:
        done, real = [], {}

        def after(base, name):
            base.exception()                    # only wait. The job shows it
            return pool.submit(timed, ("mutant_" + name, lambda: run_module_mutant(name, base.result()))).result()

        for name in MODULES:
            if "tb_" + name in jobs:
                variants = [pool.submit(run_variant, name, k) for k in range(len(MODULES[name][2]))]
                done.append(waiting.submit(timed, ("tb_" + name, lambda n=name, v=variants: module_result(n, v))))
        for name, (bench, *_) in MODULE_MUTANTS.items():
            if "mutant_" + name in jobs:
                if bench not in real:
                    real[bench] = pool.submit(run_real_module, bench)
                done.append(waiting.submit(after, real[bench], name))
        done += [pool.submit(timed, job) for job in jobs.items() if job[1]]
        results = [d.result() for d in done]
    failed = results.count(False)
    print("%d bench(es) failed" % failed if failed else "all benches passed")
    if not failed and not opt.keep:
        shutil.rmtree(BUILD, ignore_errors=True)
        with contextlib.suppress(OSError):      # another runner still works there
            os.rmdir(os.path.dirname(BUILD))
    return failed


if __name__ == "__main__":
    sys.exit(main())
