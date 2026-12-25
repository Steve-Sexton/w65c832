#!/usr/bin/env python3
"""Test the disassembler and the history of the monitor.

  python run_disasm_tb.py             everything
  python run_disasm_tb.py <text>      only jobs with this text in their line

  naken_asm       tb/opcodes.txt has a source line for each opcode, with random operands and
                  addresses. naken_asm gives the bytes. The model in this script must give
                  the same name, operand and length for these bytes
  tb_disasm       the disassembler against the model: these bytes, all 256 opcodes in all 13
                  modes with random operands, each opcode at the ends of a bank and of the
                  I/O area, and a list written by hand
  tb_disasm_core  the length and the jump targets against the CPU, 256 opcodes, 13 modes
  tb_history      the last 8 entries with single steps, stops, IRQ, NMI and freeze, and the
                  9 printed lines against the model
  defect          a planted defect must fail its own bench

What is made equal before names and operands are compared with naken_asm:
  - capital letters, no 0x, no space after a comma, no .b .w .l
  - naken_asm writes BRK and WDM without their second byte (and as 1 byte). Here they
    have 2 bytes and show it as #xx
  - only for its listing: it writes JSR, JMP for JSL, JML, only the low 16 bits of a 32 bit
    immediate, and the offset of BRL, PER and branches after the target
  - it has no XFE and no 1 byte MVN and MVP: these cases are in the list written by hand

Needs Icarus Verilog (OSS CAD Suite) and naken_asm (or NAKEN_ASM). Works in
tb/build/disasm and deletes it after a pass.
"""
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
WORK = os.path.join(TB, "build", "disasm")
sys.path[:0] = [HERE, TB, os.path.join(HERE, "tools")]
import build  # noqa: E402  (puts the OSS CAD Suite on the PATH)
import disasm_table  # noqa: E402
import run_cpu_tests  # noqa: E402

NAKEN = os.environ.get("NAKEN_ASM") or shutil.which("naken_asm")
OPTABLE = os.path.join(HERE, "formal", "optable.txt")
RTL = ["rtl/monitor_disasm.v", "rtl/monitor_history.v", "rtl/monitor_lines.v", "tools/disasm_table.py"]
CORE = ["w65c832.v", "addressing_mode.v", "reg_mode.v"]
# E16 E8 M X
MODES = [(0, e, m, x) for e in (0, 1) for m in (0, 1) for x in (0, 1)] + \
        [(1, 0, m, x) for m in (0, 1) for x in (0, 1)] + [(1, 1, 1, 1)]


class Failed(Exception):
    pass


def make_flags(mode, rnd):
    e16, e8, m, x = mode
    return e16 << 9 | e8 << 8 | rnd.getrandbits(2) << 6 | m << 5 | x << 4 | rnd.getrandbits(4)


# ---- The model: opcodes.txt (names and forms), R1, R5 and R20 of w65c832-rules.md (sizes).

LINES = {}
with open(os.path.join(TB, "opcodes.txt")) as opcodes:
    for one in opcodes:
        if not one.startswith("#"):
            LINES[int(one[:2], 16)] = one[3:].strip()


def sizes(flags):
    """Bytes in A and in X, Y (rule R1)."""
    e16, e8, m, x = [flags >> n & 1 for n in (9, 8, 5, 4)]
    if e16 and e8:
        return 1, 1
    return 1 if m else 4 if e8 and not e16 else 2, 1 if x else 2 if e16 else 4


def model(memory, address, flags):
    """length, no_data, bytes and text of the instruction. memory: 5 bytes from address."""
    def missing(n):
        place = address + n & 0xFFFF
        return address > 0xFFFF or 0x8000 <= place < 0xC000

    if missing(0):
        return 1, 1, 0, "???"
    opcode = memory[0]
    if opcode == 0x42 and memory[1] == 0xFB and not missing(1):
        return 2, 0, 0xFB42, "XFE"
    name, _, form = LINES[opcode].upper().partition(" ")
    if opcode in (0x00, 0x42):
        form = "#B"                                     # naken_asm has no second byte here
    size_a, size_x = sizes(flags)
    if name in ("MVN", "MVP") and size_x == 4:
        form = ""
    short = name not in ("BRL", "PER")
    name = name.replace(".?", "")
    immediate = size_x if name in ("LDX", "LDY", "CPX", "CPY") else size_a
    count = {"B": 1, "W": 2, "L": 3, "I": immediate, "T": 1 if short else 2}
    parts = re.split(r"([BWLIT])", form.replace(" ", ""))
    length = 1 + sum(count[p] for p in parts[1::2])
    operand = memory[1:length]
    no_data = sum(missing(n) << n for n in range(length))
    if form == "B, B":
        operand = operand[::-1]                         # source, destination: the last byte first
    for n in range(1, len(parts), 2):
        size = count[parts[n]]
        value, operand = operand[:size], operand[size:]
        if parts[n] == "T":
            offset = int.from_bytes(bytes(value), "little", signed=True)
            parts[n] = "----" if no_data else "%04X" % (address + length + offset & 0xFFFF)
        elif form == "B, B":
            parts[n] = "--" if no_data >> (3 - n // 2 - 1) & 1 else "%02X" % value[0]
        else:
            parts[n] = "".join("--" if missing(1 + k) else "%02X" % value[k] for k in reversed(range(size)))
    shown = sum(memory[n] << 8 * n for n in range(length) if not missing(n))
    return length, no_data, shown, (name + " " + "".join(parts)).strip()


# ---- naken_asm

def run(*command, cwd=WORK):
    result = subprocess.run(command, cwd=cwd, capture_output=True, text=True)
    return result.returncode, result.stdout + result.stderr


def equal_form(text):
    text = re.sub(r"\.[BWL]\b", "", text.upper().replace("0X", ""))
    return re.sub(r",\s+", ",", text).strip()


def naken_cases(rounds=6):
    """Random source lines -> bytes. Checks the model. Gives cases for tb_disasm."""
    rnd = random.Random(1)
    source, lines = [".65832"], []
    # Each line has its own place, so that a listing line belongs to one source line.
    places = [a for a in range(0x100, 0xFF00, 16) if not 0x7FF0 <= a < 0xC000]
    rnd.shuffle(places)
    for opcode, line in LINES.items():
        for size in (1, 2, 4) if "#I" in line else (1,):
            for _ in range(rounds):
                address = places.pop() + rnd.randrange(8)
                text = line
                if "#I" in line:
                    text = line.replace(".? #I", ".%s #0x%0*x" % (" bw l"[size], 2 * size, rnd.getrandbits(8 * size)))
                elif " T" in line:
                    far = line[:3] in ("brl", "per")
                    low, high = address + 2 - 128, address + 2 + 127
                    if far:
                        low, high = max(0, address - 32000), min(0xFFFF, address + 32000)
                    text = line[:4] + "0x%04x" % (rnd.randint(low, high) & 0xFFFF)
                else:
                    name, _, form = line.partition(" ")
                    # The top byte is not 0: naken_asm takes a shorter form for small numbers.
                    text = name + " " + re.sub("[BWL]", lambda m: "0x%0*x" % (
                        2 * " BWL".index(m[0]), rnd.randrange(
                        256 ** " BWL".index(m[0]) // 256, 256 ** " BWL".index(m[0]))), form)
                # A one byte move is not in naken_asm: not with 32 bit X and Y.
                modes = [m for m in MODES if sizes(make_flags(m, rnd))[line[:3] in ("ldx", "ldy", "cpx", "cpy")] == size
                         or "#I" not in line]
                if line[:2] == "mv":
                    modes = [m for m in modes if m[0] or m[3]]
                source.append(".org 0x%04x\n  %s" % (address, text.strip()))
                lines.append((opcode, address, text.strip(), make_flags(rnd.choice(modes), rnd)))
    with open(os.path.join(WORK, "naken.asm"), "w") as fp:
        fp.write("\n".join(source) + "\n")
    _, out = run(NAKEN, "-l", "-type", "bin", "-o", "naken.bin", "naken.asm")
    if "rror" in out:
        raise Failed("naken_asm: " + out[-500:])
    with open(os.path.join(WORK, "naken.lst")) as fp:
        listing = {int(m[1], 16): (bytes.fromhex(m[2]), m[3]) for m in
                   re.finditer(r"^0x([0-9a-f]+): ((?:[0-9a-f]{2} )+) *(.*?) +cycles", fp.read(), re.M)}
    cases, seen = [], set()
    for opcode, address, text, flags in lines:
        code, listed = listing[address]
        if code[0] != opcode:
            raise Failed("opcodes.txt: %s is %02x, not %02x" % (text, code[0], opcode))
        memory = list(code) + [rnd.getrandbits(8) for _ in range(5 - len(code))]
        if opcode == 0x42 and memory[1] == 0xFB:
            memory[1] = 0
        length, _, _, mine = model(memory, address, flags)
        extra = opcode in (0x00, 0x42)
        want = equal_form(text) + (" #%02X" % memory[1] if extra else "")
        want_listed = equal_form(re.sub(r" \(offset.*", "", listed)) + want[3:] * extra
        mine_listed = re.sub("^JSL", "JSR", re.sub("^JML", "JMP", mine))
        mine_listed = re.sub(r"#....(....)$", r"#\1", mine_listed)
        if length == 2 and "#" in mine_listed:
            want_listed = re.sub(r"#00(..)$", r"#\1", want_listed)
        if (mine, length) != (want, len(code) + extra) or mine_listed != want_listed:
            raise Failed("%s = %s, listed %r: the model says %r, %d bytes" % (text, code.hex(), listed, mine, length))
        cases.append((1, flags, address, memory))
        seen.add(opcode)
    return cases, "%d lines, %d opcodes" % (len(cases), len(seen))


# ---- The cases of tb_disasm

F16, F32, F8 = 0x204, 0x104, 0x334                      # 65816 M = X = 0; 65832 all 32 bits; 6502
HAND = [
    # From the drawing of page 1 in the design.
    (F32, 0x4012, "9d0000", 3, 0, "STA 0000,X"), (F32, 0x4011, "e8", 1, 0, "INX"),
    (F32, 0x400F, "d00f", 2, 0, "BNE 4020"), (F16, 0x4008, "a97856", 3, 0, "LDA #5678"),
    (F32, 0x4005, "a200020000", 5, 0, "LDX #00000200"), (F16, 0x4003, "c230", 2, 0, "REP #30"),
    (F8, 0x4002, "42fb", 2, 0, "XFE"), (F8, 0x4002, "fb42", 1, 0, "XCE"), (F8, 0x4002, "42fa", 2, 0, "WDM #FA"),
    # The sizes: M and X do not count in 6502 mode.
    (0x304, 0x4000, "a91234", 2, 0, "LDA #12"), (0x304, 0x4000, "a01234", 2, 0, "LDY #12"),
    (0x114, 0x4000, "a978563412", 5, 0, "LDA #12345678"), (0x114, 0x4000, "a278563412", 2, 0, "LDX #78"),
    (0x024, 0x4000, "a978563412", 2, 0, "LDA #78"), (0x024, 0x4000, "e078563412", 5, 0, "CPX #12345678"),
    (0x004, 0x4000, "8978563412", 3, 0, "BIT #5678"),
    # MVN and MVP: 54, destination bank, source bank. 1 byte only with 32 bit X and Y.
    (F16, 0x4000, "540201", 3, 0, "MVN 01,02"), (F8, 0x4000, "440201", 3, 0, "MVP 01,02"),
    (0x114, 0x4000, "540201", 3, 0, "MVN 01,02"), (0x010, 0x4000, "440201", 3, 0, "MVP 01,02"),
    (F32, 0x4000, "540201", 1, 0, "MVN"), (0x020, 0x4000, "440201", 1, 0, "MVP"), (0x000, 0x4000, "54", 1, 0, "MVN"),
    # Branches: the last and first target, and over the ends of the bank.
    (F8, 0x4000, "807f", 2, 0, "BRA 4081"), (F8, 0x4000, "8080", 2, 0, "BRA 3F82"), (F8, 0x4000, "80fe", 2, 0, "BRA 4000"),
    (F8, 0x0000, "10fd", 2, 0, "BPL FFFF"), (F8, 0xFFFD, "f001", 2, 0, "BEQ 0000"), (F8, 0xFFFF, "9010", 2, 0, "BCC 0011"),
    (F8, 0xC000, "820080", 3, 0, "BRL 4003"), (F8, 0x4000, "82fdff", 3, 0, "BRL 4000"),
    (F8, 0xFFFE, "621000", 3, 0, "PER 0011"), (F8, 0x0000, "62fcff", 3, 0, "PER FFFF"),
    # The operand goes over the end of the bank.
    (F8, 0xFFFF, "ad3412", 3, 0, "LDA 1234"), (F32, 0xFFFD, "a978563412", 5, 0, "LDA #12345678"),
    (F8, 0xFFFE, "5c563412", 4, 0, "JML 123456"), (F8, 0xFFFF, "42fb", 2, 0, "XFE"),
    # No data: I/O at 0x8000 to 0xBFFF, and all other banks.
    (F8, 0x8000, "ea", 1, 1, "???"), (F8, 0xBFFF, "ea", 1, 1, "???"), (F8, 0xC000, "ea", 1, 0, "NOP"),
    (F8, 0x7FFF, "ea", 1, 0, "NOP"), (F8, 0x010000, "ea", 1, 1, "???"), (F8, 0xFF4000, "ea", 1, 1, "???"),
    (F8, 0x7FFE, "ad3412", 3, 4, "LDA --34"), (F8, 0x7FFF, "bf563412", 4, 14, "LDA ------,X"),
    (F8, 0x7FFF, "42fb", 2, 2, "WDM #--"), (F8, 0x7FFF, "d010", 2, 2, "BNE ----"), (F8, 0x7FFE, "821000", 3, 4, "BRL ----"),
    (F16, 0x7FFE, "540201", 3, 4, "MVN --,02"), (F32, 0x7FFF, "54", 1, 0, "MVN"),
    (F32, 0x7FFD, "a978563412", 5, 24, "LDA #----5678"),
    # An address outside of block RAM is only an address: the data access is not made.
    (F8, 0x4000, "8d0080", 3, 0, "STA 8000"), (F8, 0x4000, "9f563412", 4, 0, "STA 123456,X"),
    (F8, 0x4000, "b312", 2, 0, "LDA (12,S),Y"), (F8, 0x4000, "fcabcd", 3, 0, "JSR (CDAB,X)"),
    (F8, 0x4000, "dcabcd", 3, 0, "JML [CDAB]"), (F8, 0x4000, "d412", 2, 0, "PEI (12)"), (F8, 0x4000, "0001", 2, 0, "BRK #01"),
]


def make_cases(naken, rounds=3):
    rnd = random.Random(2)
    lines = []

    def add(kind, flags, address, memory, answer):
        length, no_data, code, text = answer
        lines.append("%02x%04x%06x%s%02x%02x%010x%s\n" % (
            kind, flags, address, bytes(memory).hex(), length, no_data, code, text.ljust(20).encode().hex()))

    for flags, address, code, length, no_data, text in HAND:
        memory = bytes.fromhex(code).ljust(5, b"\xa5")
        shown = sum(memory[n] << 8 * n for n in range(length) if not no_data >> n & 1)
        if model(list(memory), address, flags) != (length, no_data, shown, text):
            raise Failed("the model: %s at %04x: %s" % (code, address, model(list(memory), address, flags)))
        add(1, flags, address, memory, (length, no_data, shown, text))
    for kind, flags, address, memory in naken:
        add(kind, flags, address, memory, model(memory, address, flags))
    for opcode in range(256):
        for mode in MODES:
            for turn in range(rounds + 1):
                memory = [opcode] + [rnd.getrandbits(8) for _ in range(4)]
                if opcode == 0x42 and turn & 1:
                    memory[1] = 0xFB
                address = rnd.choice((0, 0x4000, 0xC000)) + rnd.randrange(0x3FF0)
                if turn == rounds:                      # around the ends of a bank and of I/O
                    address = rnd.choice((0, 0x8000, 0xC000)) - 4 + rnd.randrange(6) & 0xFFFF
                    if rnd.randrange(8) == 0:
                        address |= rnd.randrange(1, 256) << 16
                flags = make_flags(mode, rnd)
                add(1, flags, address, memory, model(memory, address, flags))
    for kind, text in ((0, ""), (2, "-- IRQ --"), (3, "-- NMI --"), (1, "NOP")):
        add(kind, F8, 0x4000, [0xEA] * 5, (int(kind == 1), 0, 0xEA if kind == 1 else 0, text))
    return lines


# ---- The benches

def compile_bench(name, files, folder, core=False):
    sources = [os.path.join(TB, f) for f in files] + [
        os.path.join(folder, f) for f in ("monitor_disasm.v", "monitor_history.v", "monitor_lines.v")]
    flags = []
    if core:
        flags = ["-DTANG_NANO", "-DRGB_LED", "-DDEBUG_PORT", "-I", run_cpu_tests.SRC]
        sources += [os.path.join(run_cpu_tests.SRC, f) for f in CORE]
    out = os.path.join(folder, name + ".vvp")
    code, text = run("iverilog", "-g2012", *flags, "-s", name, "-o", out, *sources)
    if code:
        raise Failed(text[-1500:])


def simulate(name, folder, *args):
    _, out = run("vvp", "-n", name + ".vvp", *args, cwd=folder)
    last = [line for line in out.splitlines() if line.startswith((name, "FAIL"))]
    if name + ": ALL TESTS PASSED" not in out:
        raise Failed("\n".join(last[:6]) or out[-500:])
    return last[-1].split(": ")[-1], out


def prepare(folder, defect=None):
    os.makedirs(folder, exist_ok=True)
    for name in RTL:
        with open(os.path.join(HERE, name)) as fp:
            text = fp.read()
        if defect and defect[1] == os.path.basename(name):
            if text.count(defect[2]) != 1:
                raise RuntimeError("defect %s: the text is not there one time" % defect[0])
            text = text.replace(defect[2], defect[3])
        with open(os.path.join(folder, os.path.basename(name)), "w") as fp:
            fp.write(text)
    os.makedirs(os.path.join(folder, "build"), exist_ok=True)
    code, text = run(sys.executable, os.path.join(folder, "disasm_table.py"), OPTABLE,
                     os.path.join(folder, "build", "disasm_table.hex"))
    if code:
        raise Failed(text)
    for name in ("cases.hex", "history.txt"):
        shutil.copy(os.path.join(WORK, name), folder)


def check_lines(out, image):
    """The printed lines of tb_history against the model."""
    count = kinds = 0
    for number, want, shown in re.findall(r"^LINE (\d) ([0-9a-f]{10}) \|(.*)\|$", out, re.M):
        want = int(want, 16)
        kind, flags, address = want >> 34, want >> 24 & 0x3FF, want & 0xFFFFFF
        length, _, code, text = model([image[address + n & 0xFFFF] for n in range(5)], address, flags)
        text = {0: "", 1: text, 2: "-- IRQ --", 3: "-- NMI --"}[kind]
        place = "%02X:%04X" % (address >> 16, address & 0xFFFF) if kind == 1 else ""
        if number == "0":
            data = " ".join("%02X" % (code >> 8 * n & 0xFF) for n in range(length))
            line = place.ljust(10) + data.ljust(17) + text
        else:
            line = " " + place.ljust(9) + text
        if shown.rstrip() != line.rstrip():
            raise Failed("line %s: %r, must be %r" % (number, shown, line))
        count += 1
        kinds |= 1 << kind
    return count, kinds


def disasm(folder, total):
    compile_bench("tb_disasm", ["tb_disasm.v"], folder)
    fast = simulate("tb_disasm", folder, "+total=%d" % total)[0]
    simulate("tb_disasm", folder, "+total=%d" % total, "+slow=1")
    return fast + " (and with a slow memory port)"


def core(folder, _):
    compile_bench("tb_disasm_core", ["tb_disasm_core.v", "cpu_memory.v"], folder, core=True)
    return simulate("tb_disasm_core", folder)[0]


def history(folder, _):
    compile_bench("tb_history", ["tb_history.v", "cpu_memory.v"], folder, core=True)
    with open(os.path.join(WORK, "history.txt")) as fp:
        image = [int(x, 16) for x in fp.read().split()]
    lists = [re.findall("^LOG .*", simulate("tb_history", folder, "+stops=%d" % n)[1], re.M) for n in range(4)]
    if not lists[0] or any(x != lists[0] for x in lists):
        raise Failed("the stops change the list of entries: %s" % [len(x) for x in lists])
    lines, kinds, most = 0, 0, 0
    for stops in range(4):
        for seed in range(8):
            text, out = simulate("tb_history", folder, "+stops=%d" % stops, "+ints=1", "+paints=1", "+seed=%d" % (seed + 1))
            count, seen = check_lines(out, image)
            lines += count
            kinds |= seen
            most = max(most, int(re.search(r"at most (\d+) clocks", text)[1]))
    if lines < 1000 or kinds != 15:
        raise Failed("only %d lines, kinds %d" % (lines, kinds))
    return "ALL TESTS PASSED, %d entries, %d printed lines, 9 lines in at most %d clocks" % (len(lists[0]), lines, most)


# name, file, text, defect, bench
D, H, T = "monitor_disasm.v", "monitor_history.v", "disasm_table.py"
DEFECTS = [
    ("8 bit A in 65832 mode with E8 = 1 has 4 bytes", D, "size_a <= is_6502 || flags[5] ? 0 :", "size_a <= is_6502 || flags[5] && !flags[8] ? 0 :", core),
    ("16 bit A in place of 32 bit A", D, "!flags[9] && flags[8] ? 2 : 1;", "!flags[9] && flags[8] ? 1 : 1;", core),
    ("X of 16 bits in 65832 mode", D, ": !flags[9] ? 2 : 1;", ": !flags[9] && flags[8] ? 2 : 1;", core),
    ("6502 mode looks at M", D, "size_a <= is_6502 || flags[5]", "size_a <= flags[5]", disasm),
    ("LDY # has the size of A", T, 'table[opcode] = word(name, *OTHER.get(form, (form, 0)))', 'table[opcode] = word(name, *OTHER.get("im" if cell == "LDY:ix" else form, (form, 0)))', core),
    ("MVN is always 3 bytes", D, "entry[13:12] == MOVE && size_x == 2", "entry[13:12] == MOVE && size_x == 3", core),
    ("MVN shows destination, source", T, '"dc,ba"', '"ba,dc"', disasm),
    ("the target of a branch is 1 too low", D, "target = pc + (short", "target = pc - 1 + (short", core),
    ("a branch goes only forwards", D, "{ 8 { bytes[15] } }", "8'd0", disasm),
    ("BRL is a short branch", D, "short_branch <= entry[3];", "short_branch <= 1;", core),
    ("42 FB is WDM", D, "bytes[15:0] == 16'hfb42 ? XFE : ", "", disasm),
    ("the operand of 42 is not read first", D, "if (count == 0 && mem_data == 8'h42) length <= 2;", "", disasm),
    ("I/O is read", D, "bank_0 && pc[15:14] != 2;", "bank_0;", disasm),
    ("other banks are read as bank 0", D, "bank_0 <= address[23:16] == 0;", "bank_0 <= 1;", disasm),
    ("a byte without data shows as 00", D, "no_digit ? 8'h2d : ", "", disasm),
    ("the byte is taken without a grant", D, "else if (mem_grant)", "else", disasm),
    ("a cut block move counts two times", H, "last_move && last_address == address &&", "0 &&", history),
    ("an IRQ in a block move is lost", H, "== address && !is_irq && !is_nmi;", "== address;", history),
    ("each repeated address is one entry", H, "last_move && last_address == address", "last_address == address", history),
    ("the list changes while it is frozen", H, "!reset && !freeze &&", "!reset &&", history),
    ("a gap in the list after the freeze", H, "count <= missed ? 1 : count[3]", "count <= count[3]", history),
    ("a block move that started in the freeze is lost", H, "(!again || missed)", "!again", history),
    ("IRQ and NMI exchanged", H, "is_nmi ? 2'd3 : is_irq ? 2'd2", "is_nmi ? 2'd2 : is_irq ? 2'd3", history),
    ("flags of the wrong bits", H, "2'd1, flags, address", "2'd1, flags[0], flags[9:1], address", history),
]


def main():
    text = " ".join(sys.argv[1:])
    if not NAKEN:
        sys.exit("naken_asm not found: put it on PATH or set NAKEN_ASM")
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_cpu_tests.SRC = os.path.join(WORK, "src")
    run_cpu_tests.prepare_sources()
    try:
        naken, note = naken_cases()
    except Failed as error:
        print("FAILED naken_asm: %s" % error)
        return 1
    print("ok     naken_asm: %s: same names, operands and lengths" % note, flush=True)
    cases = make_cases(naken)
    with open(os.path.join(WORK, "cases.hex"), "w") as fp:
        fp.writelines(cases)
    shutil.copy(os.path.join(TB, "tb_history.asm"), WORK)
    _, out = run(NAKEN, "-l", "-type", "bin", "-o", "history.bin", "tb_history.asm")
    if "rror" in out:
        print("FAILED naken_asm: " + out)
        return 1
    with open(os.path.join(WORK, "history.bin"), "rb") as fp:
        image = (bytes(0x4000) + fp.read()).ljust(65536, b"\0")
    with open(os.path.join(WORK, "history.txt"), "w") as fp:
        fp.write("".join("%02x\n" % b for b in image))

    jobs = [(name, bench, None) for name, bench in
            (("tb_disasm", disasm), ("tb_disasm_core", core), ("tb_history", history))]
    jobs += [("defect: " + d[0], d[4], d) for d in DEFECTS]

    def one(number, job):
        name, bench, defect = job
        folder = os.path.join(WORK, "job%d" % number)
        try:
            prepare(folder, defect)
            result = bench(folder, len(cases))
        except Failed as error:
            first = str(error).splitlines()[0][:150]
            return bool(defect), "%s (%s: %s)" % (name, bench.__name__, first) if defect else name + "\n" + str(error)
        return not defect, name + (": " + result if not defect else " NOT FOUND")

    failed = 0
    with ThreadPoolExecutor(10) as pool:
        for good, line in pool.map(lambda a: one(*a), [(n, j) for n, j in enumerate(jobs) if text in j[0]]):
            failed += not good
            print("%-6s %s" % ("ok" if good else "FAILED", line), flush=True)
    if failed:
        print("FAILED: %d" % failed)
    else:
        print("ALL PASSED")
        shutil.rmtree(WORK)
        if not os.listdir(os.path.dirname(WORK)):
            os.rmdir(os.path.dirname(WORK))
    return failed


if __name__ == "__main__":
    sys.exit(main())
