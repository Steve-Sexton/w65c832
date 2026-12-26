#!/usr/bin/env python3
"""Run the same random programs on the old and the new CPU and compare what programs see (Verilator).

  python tb/compare/run.py                    the CPU of commit 1239998 against src/
  python tb/compare/run.py --repo <folder>    against src/ of another checkout
  python tb/compare/run.py --commit <commit>  against src/ of a commit
  python tb/compare/run.py --cases 9000000 --seed 5   more cases, other programs
  python tb/compare/run.py --seed 1 --case 77 one case, with all registers and accesses
  python tb/compare/run.py --selftest         break COPIES of the new CPU; each must be caught

For each instruction: A, X, Y, S, D, DBR, PBR, PC and all flags. For each case: all writes and
all reads of the I/O area, with address, value and order. The clocks are not compared.
See the header of cmp_main.cpp and README.md. Nothing in src/ is changed.
Exit code 0 only if there is no difference, and each opcode ran in each mode.
"""
import argparse
import collections
import os
import re
import shutil
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import fast_build  # noqa: E402
from slots import Pool  # noqa: E402

REPO = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
BUILD = os.path.join(HERE, "build")
OLD = "1239998"                             # the CPU before the rewrite. Do not change it
OSS = os.environ.get("OSS_CAD_SUITE", r"C:\oss-cad-suite")
GXX = os.environ.get("SST_GXX", r"C:\altera_lite\25.1std\questa_fse\gcc-7.4.0-mingw64vc16\bin\g++.exe")
CPU = "w65c832.v"
CORE = [CPU, "addressing_mode.v", "reg_mode.v", "addressing_mode.vinc", "reg_mode.vinc"]
VFLAGS = ["--cc", "-O3", "--threads", "1", "--flatten", "--x-assign", "fast", "--x-initial", "unique", "-DTANG_NANO",
          "-Wno-fatal", "-Wno-lint", "-Wno-style", "-Wno-MULTIDRIVEN", "--top-module", "cmp_top", "--Mdir", "obj"]
CXXFLAGS = ["-O2", "-std=gnu++17", "-DVERILATOR=1", "-DVM_COVERAGE=0", "-DVM_SC=0", "-DVM_TRACE=0", "-w",
            "-I" + fast_build.INCLUDE, "-I" + os.path.join(fast_build.INCLUDE, "vltstd")]
CASES = 1000000
_lock = threading.Lock()
MODES = ["65832 E8=0 M=%d X=%d" % (m, x) for m in (0, 1) for x in (0, 1)] + \
        ["65832 E8=1 M=%d X=%d" % (m, x) for m in (0, 1) for x in (0, 1)] + \
        ["65816 M=%d X=%d" % (m, x) for m in (0, 1) for x in (0, 1)] + ["6502"]
# A normal run must have these. Each one is a count of the old CPU.
WANTED = ["%s %s" % (line, mode) for line in ("IRQ", "NMI") for mode in ("6502", "65816", "65832")] + [
    "I/O reads", "I/O writes", "block moves cut by an interrupt", "CPU slept (WAI or STP)", "CPU stopped (STP)", "resets",
    "accesses with SD waits, old CPU", "accesses with SD waits, new CPU"]

# Self test: (name, file, old text, new text). Each old text must occur exactly one time.
END_OF_WRITE = """          if (wb_count == size_imm)
            state_next = STATE_FETCH_OP_0;
          else
            state_next = STATE_WRITEBACK_MEM_0;"""
END_OF_READ = """          if (immediate_count == size_imm)
            state_next = next_state;
          else
            state_next = STATE_FETCH_IMMEDIATE_0;"""
DEFECTS = [
    ("flag: carry of CPX", CPU, "OP_CPX: begin result_next = temp - source; wb_next = 0; affects_c_next = 1; is_sub_next = 1; end",
     "OP_CPX: begin result_next = temp - source; wb_next = 0; affects_c_next = 1; is_sub_next = 0; end"),
    ("flag: V of a decimal SBC", CPU, "if (dec_sub) dec_v_next = (dec_a_msb != dec_b_msb)", "if (dec_sub) dec_v_next = (dec_a_msb == dec_b_msb)"),
    ("XBA does not move A to B", CPU, "reg_a_next[15:8] = reg_a[7:0];", ""),
    ("read-modify-write starts with the low byte", CPU, "is_store ? wb_count : size_imm - wb_count - 3'd1", "wb_count"),
    ("a store writes its last byte two times", CPU, END_OF_WRITE,          # bank is a register without a use
     """          if (wb_count == size_imm && is_store && !bank[0]) begin
            bank_next = 1; wb_count_next = wb_count - 1; state_next = STATE_WRITEBACK_MEM_0;
          end else if (wb_count == size_imm) begin
            bank_next = 0; state_next = STATE_FETCH_OP_0;
          end else
            state_next = STATE_WRITEBACK_MEM_0;"""),
    ("a read of 0x800c is lost", CPU, "mem_address_next = ea_byte(ea, immediate_count, ea_wrap); // was ea + immediate_count\n            mem_bus_enable_next = 1;",
     "mem_address_next = ea_byte(ea, immediate_count, ea_wrap);\n            mem_bus_enable_next = mem_address_next != 24'h00800c;"),
    ("LDA reads its last byte two times", CPU, END_OF_READ,
     """          if (immediate_count == size_imm && cc == 1 && aaa == OP_LDA && !bank[0]) begin
            bank_next = 1; immediate_count_next = immediate_count - 1; state_next = STATE_FETCH_IMMEDIATE_0;
          end else if (immediate_count == size_imm) begin
            bank_next = 0; state_next = next_state;
          end else
            state_next = STATE_FETCH_IMMEDIATE_0;"""),
    ("a store reads its target first", CPU, "if (is_store) begin", "if (0) begin"),
    ("IRQ one instruction late", CPU, "wire interrupt_request = nmi_pending || (irq && !irq_masked);",
     "reg late = 0;\nalways @(posedge raw_clk) if (state == STATE_FETCH_OP_1) late <= irq;\n"
     "wire interrupt_request = nmi_pending || (irq && late && !irq_masked);"),
    ("CLI counts at once", CPU, "(irq && !irq_masked);", "(irq && !flag_i);"),
    ("NMI is lost during an interrupt entry", CPU, "!mem_bus_halted && state == STATE_FETCH_OP_0)", "!mem_bus_halted && (state == STATE_FETCH_OP_0 || state == STATE_JUMP_LONG))"),
    ("IRQ before NMI", CPU, "if (nmi_pending)\n              begin_interrupt", "if (nmi_pending && !(irq && !irq_masked))\n              begin_interrupt"),
    ("wrong return address of an interrupt", CPU, "{ pbr, hw ? pc : pc + 16'd1, flags[7:0] }", "{ pbr, pc + 16'd1, flags[7:0] }"),
    ("WAI sleeps on with IRQ and I = 1", CPU, "if (irq || nmi_pending) state_next", "if (interrupt_request) state_next"),
    ("STP does nothing", CPU, "state_next = STATE_HALTED; // was", "state_next = STATE_FETCH_OP_0; // was"),
    ("direct page operand goes on in bank 1", CPU, "lo[16] & ~wrap", "lo[16]"),
    ("data does not go on in the next bank", CPU, "lo[16] & ~wrap", "1'b0"),
    ("(dp,X) pointer in the next page", CPU, "(addressing_mode == MODE_INDIRECT_X || dr[7:0] == 0)", "(dr[7:0] == 0)"),
    ("32 bit ROR loses bit 31", CPU, "SIZE_32: result_next[32:0] = { source[0], flag_c, source[31:1] };", "SIZE_32: result_next[32:0] = { source[0], 1'b0, source[31:1] };"),
    ("X keeps its high bytes when X = 1", CPU, "reg_x_next[31:8] = 0;", ""),
    ("cut block move with 32 bit X: wrong PC", CPU, "pc_next = pc - (size_x == SIZE_32 ? 1 : 3);", "pc_next = pc - 3;"),
    ("block move: A counts 16 bits in 65832 mode", CPU, "if (size_x == SIZE_32 && size_m == SIZE_32) begin", "if (0) begin"),
    ("42 with any byte is XFE", CPU, "if (mem_read == 8'hfb) exchange(1);", "exchange(1);"),
    ("32 bit A reads 2 bytes", "reg_mode.v", "size_m <= m == 0 ? SIZE_32 : SIZE_8;", "size_m <= m == 0 ? SIZE_16 : SIZE_8;"),
    ("reset does not clear D", CPU, "dr_next = 0;", ""),
    ("the CPU does not wait for the data", CPU, "else waited <= !cpu_enable;", "else waited <= 1;"),
    ("the CPU does not look at bus_halt", CPU, "end else if (mem_bus_halted == 0)", "end else if (1)"),
]

# A trial CPU with the early ports, made from the old CPU by text. It shows that the test can use such
# a CPU, also before the real one is there. The self test must find no difference with it.
EARLY = [
    ("assign cpu_enable = !mem_bus_enable || waited;", "wire bus_fast;\nassign cpu_enable = !mem_bus_enable || waited || bus_fast;"),
    ("  .bus_halt       (mem_bus_halted),\n", """  .bus_halt       (mem_bus_halted),
  .early_address  (cpu_enable ? mem_address_next : mem_address),
  .early_data_in  (mem_write_next),
  .early_write    (cpu_enable && mem_write_enable_next && !mem_write_enable),
  .bus_fast       (bus_fast),
"""),
]
EARLY_DEFECTS = [
    ("early CPU: takes slow data in the first clock", CPU, "waited || bus_fast;", "1;"),
    ("early CPU: early_address of a push is S after it", CPU, "(cpu_enable ? mem_address_next : mem_address)",
     "(cpu_enable ? (state == STATE_PUSH_1 ? { 8'h00, sp_next } : mem_address_next) : mem_address)"),
    ("early CPU: early_data_in one clock late", CPU, ".early_data_in  (mem_write_next)", ".early_data_in  (mem_write)"),
    ("early CPU: no early_write for a push", CPU, "mem_write_enable_next && !mem_write_enable)", "mem_write_enable_next && !mem_write_enable && state != STATE_PUSH_1)"),
    ("early CPU: early_write also in a wait clock", CPU, "(cpu_enable && mem_write_enable_next && !mem_write_enable)", "(mem_write_enable_next)"),
]


def lines(data):
    return data.decode("utf-8").replace("\r\n", "\n")


def from_commit(commit):
    text = {}
    for name in CORE:
        result = subprocess.run(["git", "-C", REPO, "show", "%s:src/%s" % (commit, name)], capture_output=True)
        if result.returncode:
            sys.exit("git has no src/%s of commit %s: %s" % (name, commit, result.stderr.decode(errors="replace")))
        text[name] = lines(result.stdout)
    return text


def from_folder(folder):
    text = {}
    for name in CORE:
        with open(os.path.join(folder, "src", name), "rb") as fp:
            text[name] = lines(fp.read())
    return text


def changed(text, name, old, new):
    if text[name].count(old) != 1:
        raise ValueError("text found %d times in %s (need 1): %r" % (text[name].count(old), name, old))
    return dict(text, **{name: text[name].replace(old, new)})


def tool(folder, command, what):
    environment = dict(os.environ, VERILATOR_ROOT=fast_build.VERILATOR.replace("\\", "/"), PATH=os.pathsep.join(
        [os.path.dirname(GXX), os.path.join(OSS, "bin"), os.path.join(OSS, "lib"), os.environ["PATH"]]))
    result = subprocess.run(command, cwd=folder, env=environment, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    if result.returncode:
        raise RuntimeError("BUILD FAILED (%s in %s)\n%s" % (what, folder, result.stdout[-5000:]))


def model(folder, which, text):
    """One CPU as an object file. which: old or new, the prefix of its C++ names."""
    os.makedirs(folder)
    with open(os.path.join(HERE, "cmp_top.v"), "rb") as fp:
        text = {**text, "cmp_top.v": lines(fp.read())}
    for file, content in text.items():
        if file in ("addressing_mode.v", "reg_mode.v"):     # w65c832.v has the includes. Verilator reads all as one file
            content = re.sub(r'`include "\w+\.vinc"\n', "", content)
        with open(os.path.join(folder, file), "w", encoding="utf-8", newline="\n") as fp:
            fp.write(content)
    early = ["-DEARLY_PORTS"] if has_early_ports(text) else []
    tool(folder, [os.path.join(OSS, "bin", "verilator_bin.exe"), *VFLAGS, *early, "--prefix", "V" + which,
                  "cmp_top.v", CPU, "addressing_mode.v", "reg_mode.v"], "verilator")
    names = sorted(name for name in os.listdir(os.path.join(folder, "obj")) if name.endswith(".cpp"))
    with open(os.path.join(folder, "model.cpp"), "w") as fp:
        fp.write("".join('#include "obj/%s"\n' % name for name in names))
    tool(folder, [GXX, *CXXFLAGS, "-Iobj", "-c", "model.cpp", "-o", "model.o"], "g++")


def has_early_ports(text):
    return ".early_address" in text[CPU].replace(" ", "")


def build(name, old, new):
    """The program that runs both CPUs. Returns its path."""
    out, old_folder = os.path.join(BUILD, name), os.path.join(BUILD, "old")
    os.makedirs(BUILD, exist_ok=True)
    with _lock:                             # the old CPU and the runtime of Verilator are the same for all programs
        if not os.path.exists(os.path.join(old_folder, "model.o")):
            model(old_folder, "old", old)
        runtime = os.path.join(BUILD, "runtime")
        os.makedirs(runtime, exist_ok=True)
        objects = [os.path.join(runtime, name + ".o") for name in ("verilated", "verilated_threads")]
        for path in objects:
            if not os.path.exists(path):
                source = os.path.join(fast_build.INCLUDE, os.path.basename(path)[:-2] + ".cpp")
                tool(runtime, [GXX, *CXXFLAGS, "-c", source, "-o", path], "g++")
    model(out, "new", new)
    tool(out, [GXX, *CXXFLAGS, "-Iobj", "-I" + os.path.join(old_folder, "obj"), "-c", os.path.join(HERE, "cmp_main.cpp"), "-o", "main.o"], "g++")
    tool(out, [GXX, "-static", "-o", "compare.exe", "main.o", "model.o", os.path.join(old_folder, "model.o"), *objects,
               "-lpthread", "-lpsapi", "-lbcrypt"], "link")
    return os.path.join(out, "compare.exe")


class Result:
    def __init__(self):
        self.ran, self.counts, self.differences, self.errors = collections.Counter(), collections.Counter(), [], []

    def add(self, process):
        for line in process.stdout.splitlines():
            if line.startswith("O "):
                op, mode, count = map(int, line.split()[1:])
                self.ran[op, mode] += count
            elif line.startswith("S "):
                name, count = line[2:].split("\t")
                self.counts[name] += int(count)
            elif line.startswith("D "):
                self.differences.append(line[2:])
            elif line.startswith(" ") and self.differences:
                self.differences[-1] += "\n" + line
        if process.returncode not in (0, 1) or not self.counts:
            self.errors.append("exit code %d %s" % (process.returncode, process.stderr.strip()))


def run(exe, seed, first, cases, pool, most=5, chunk=50000):
    """Run the cases in several processes."""
    result = Result()
    starts = range(first, first + cases, chunk)

    def one(start):
        return subprocess.run([exe, str(seed), str(start), str(min(chunk, first + cases - start)), str(most)], capture_output=True, text=True)
    for process in pool.map(one, starts):
        result.add(process)
    return result


def report(result, seed):
    """Print what ran. Returns False if a part of the test did not run."""
    counts, ran = result.counts, result.ran
    print("cases %d, instructions %d, opcode and mode pairs %d of %d" % (
        counts["cases"], sum(count for (op, _), count in ran.items() if op < 256), sum(ran[op, mode] > 0 for op in range(256) for mode in range(13)), 256 * 13))
    for name in sorted(counts, key=lambda name: (name.startswith(("IRQ", "NMI")) is False, name)):
        if name not in ("cases", "differences"):
            print("  %-42s %d" % (name, counts[name]))
    least = min((ran[op, mode], op, mode) for op in range(256) for mode in range(13))
    print("  %-42s %d (%02X in %s)" % ("fewest runs of an opcode in a mode", least[0], least[1], MODES[least[2]]))
    print("  %-42s %s" % ("42 FB (XFE) in the 13 modes", " ".join(str(ran[256, mode]) for mode in range(13))))
    missed = ["%s in %s" % ("42 FB" if op == 256 else "%02X" % op, MODES[mode]) for op in range(257) for mode in range(13) if not ran[op, mode]]
    missed += [name for name in WANTED if not counts[name]]
    if missed and result.differences:
        print("The run stopped early. Not all opcodes ran in all modes")
    elif missed:
        print("NOT REACHED (%d): %s%s" % (len(missed), ", ".join(missed[:20]), " ..." if len(missed) > 20 else ""))
    return not missed


def selftest(old, new, seed, jobs):
    """Each broken copy must give a difference. The trial CPU with the early ports must give none."""
    early = old
    for before, after in EARLY:
        early = changed(early, CPU, before, after)
    pairs = [("the new CPU as it is", new, None), ("trial CPU with the early ports", early, None)]
    pairs += [(name, new, change) for name, *change in DEFECTS] + [(name, early, change) for name, *change in EARLY_DEFECTS]

    def one(item):
        number, (name, text, change) = item
        try:
            if change:
                text = changed(text, *change)
            exe = build("copy%02d" % number, old, text)
        except (ValueError, RuntimeError) as error:
            return "ERROR", str(error)
        # One process for each copy. The copies without a defect run more cases.
        result = Result()
        cases = 60000 if change else 200000
        result.add(subprocess.run([exe, str(seed), "0", str(cases), "1"], capture_output=True, text=True))
        if result.errors:
            return "ERROR", result.errors[0]
        if not change:
            return "FAILED" if result.differences else "same", (result.differences or ["%d cases" % result.counts["cases"]])[0]
        return ("caught", "after %d cases: %s" % (result.counts["cases"], re.sub(r"^case \d+ seed \d+: ", "", result.differences[0].splitlines()[0]))) \
            if result.differences else ("MISSED", "%d cases without a difference" % cases)
    bad = 0
    with Pool(jobs) as pool:
        for (name, _, _), (word, text) in zip(pairs, pool.map(one, enumerate(pairs))):
            bad += word not in ("caught", "same")
            print("%-7s %-50s %s" % (word, name, text), flush=True)
    print("SELF TEST: " + ("FAIL, %d of %d lines are wrong" % (bad, len(pairs)) if bad else
                           "PASS, %d defects caught, no difference in the 2 CPUs without a defect" % (len(pairs) - 2)))
    return 1 if bad else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--repo", default=REPO, help="folder with the src/ of the new CPU (default: this checkout)")
    parser.add_argument("--commit", help="take the new CPU from this commit, not from a folder")
    parser.add_argument("--cases", type=int, default=CASES, help="number of cases (default %d)" % CASES)
    parser.add_argument("--seed", type=int, default=1, help="another seed gives other programs (default 1)")
    parser.add_argument("--case", type=int, help="only this case, with all details")
    parser.add_argument("-j", type=int, default=4, help="processes at the same time (default 4)")
    parser.add_argument("--selftest", action="store_true")
    parser.add_argument("--keep", action="store_true", help="keep build/ (always kept after a failure)")
    options = parser.parse_args()
    old = from_commit(OLD)
    new = from_commit(options.commit) if options.commit else from_folder(options.repo)
    begin = time.time()
    shutil.rmtree(BUILD, ignore_errors=True)
    if options.selftest:
        code = selftest(old, new, options.seed, options.j)
    else:
        with Pool(options.j) as pool:
            exe = pool.submit(build, "present", old, new).result()
            built = time.time()
            if options.case is not None:
                process = pool.submit(subprocess.run, [exe, str(options.seed), str(options.case), "1", "1", "-v"], capture_output=True, text=True).result()
                print("\n".join(line for line in process.stdout.splitlines() if line[:2] not in ("O ", "S ")))
                return process.returncode
            print("old CPU: commit %s, new CPU: %s%s%s" % (OLD, "commit " + options.commit if options.commit else os.path.join(options.repo, "src"),
                                                          ", same text" if new == old else "", ", with early ports" if has_early_ports(new) else ""))
            result = run(exe, options.seed, 0, options.cases, pool)
        complete = report(result, options.seed)
        for text in result.differences[:5]:
            print("DIFFERENT: " + text)
            print("  again: python tb/compare/run.py --seed %d --case %s%s" % (
                options.seed, text.split()[1], " --commit " + options.commit if options.commit else " --repo " + options.repo if options.repo != REPO else ""))
        for text in result.errors:
            print("ERROR " + text)
        code = 1 if result.differences or result.errors or not complete else 0
        print("seed %d, %d differences%s. RESULT: %s" % (options.seed, result.counts["differences"],
                                                       " (each process stops after 5)" if result.differences else "", "FAIL" if code else "PASS"))
        print("build %.0f s, run %.0f s" % (built - begin, time.time() - built))
    if options.selftest:
        print("%.0f s" % (time.time() - begin))
    if not code and not options.keep:
        shutil.rmtree(BUILD, ignore_errors=True)
    return code


if __name__ == "__main__":
    sys.exit(main())
