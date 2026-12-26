#!/usr/bin/env python3
"""Write single instruction test vectors that SingleStepTests does not have.

  python make_vectors.py <output file> [tests per opcode and mode] [seed]

1. All opcodes in the 8 width modes of the 65832. Runs a copy of ../tb/tb_65832.v
   that also writes each random test: the start state, and the end state of its
   reference model (not of the CPU). Its ADC and SBC tests are binary.
2. Decimal ADC and SBC with 8, 16 and 32 bit A, valid BCD only (decimal_math below).
3. MVN and MVP of 1 to 14 bytes in 65816 and 6502 mode (move below).

The expected values of 2 and 3 come from this file. tb/run_board_tb.py checks
decimal_math and move against SingleStepTests. The modes in the output file:
0 to 7 as in tb_65832.v, 8 to 11 65816 with M and X = 00, 01, 10, 11, 12 6502.
Needs Icarus Verilog.
"""
import os
import random
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(HERE, "tb"))
import run_cpu_tests  # noqa: E402  (also puts the tools on PATH)

LOG = """
integer vf, vn, vi;
integer va [0:4095];
reg [7:0] vd [0:4095];
reg von = 0;
reg vrandom = 0;   // not in the directed tests: some move 64 KB
// Every address the CPU uses, with its value before the first use.
task vlog(input [23:0] a);
  reg found;
  if (von) begin
    found = 0;
    for (vi = 0; vi < vn; vi = vi + 1) if (va[vi] == a) found = 1;
    if (!found && vn < 4096) begin va[vn] = a; vd[vn] = rd(a); vn = vn + 1; end
  end
endtask
task vdump(input integer op, input integer c);
  begin
    $fwrite(vf, "%02x %0d %x %x %x %x %x %x %x %x %x %x %x", op, c, ia, ix, iy, is_, id, idbr,
            ipbr, ipc, ip, ie8, ie16);
    $fwrite(vf, " %x %x %x %x %x %x %x %x %x %x %x %0d %0d", ma, mx, my, ms, md, mdbr, mpbr,
            mpc, mp, me8, me16, mo != O_NORMAL, vn);
    for (vi = 0; vi < vn; vi = vi + 1) $fwrite(vf, " %06x:%02x", va[vi], vd[vi]);
    for (vi = 0; vi < mw_n; vi = vi + 1) $fwrite(vf, " %06x:%02x", mw_a[vi], mw_exp[vi]);
    $fwrite(vf, "\\n");
  end
endtask

task run_case;"""


DIGITS = (0, 1, 4, 5, 8, 9)     # the ones next to a carry come more often
WIDTHS = [(1, 0, 0), (1, 0, 1), (1, 1, 0), (0, 0, 0), (1, 1, 1), (0, 0, 1), (0, 1, 0), (0, 1, 1)]   # E8 M X


def decimal_math(subtract, a, b, carry, size):
    """ADC or SBC with D = 1. a and b: valid BCD of size bytes. -> result, N, V, Z, C.
    The result and C are the ones of decimal numbers. V of the 65816: SBC as in
    binary, ADC from the sum of the top digits before the decimal adjust."""
    digits = 2 * size
    top = 4 * digits - 1
    x, y = int("%x" % a), int("%x" % b)
    total = x - y - (1 - carry) if subtract else x + y + carry
    c = total >= 0 if subtract else total >= 10 ** digits
    result = int("%d" % (total % 10 ** digits), 16)
    if subtract:
        binary = a - b - (1 - carry)
        v = (a ^ b) & (a ^ binary) & 1 << top
    else:
        low = 10 ** (digits - 1)
        high = x // low + y // low + (x % low + y % low + carry >= low)
        v = ~(a ^ b) & (a ^ high << top - 3) & 1 << top
    return result, result >> top & 1, int(v != 0), int(result == 0), int(c)


def move(op, a, x, y, bits):
    """MVN (54) or MVP (44) with X and Y of 8 or 16 bits. -> the pairs of source and
    destination address in their banks, and A, X and Y at the end."""
    step, mask = 1 if op == 0x54 else -1, (1 << bits) - 1
    pairs = [(x + i * step & mask, y + i * step & mask) for i in range((a & 0xffff) + 1)]
    return pairs, a | 0xffff, x + len(pairs) * step & mask, y + len(pairs) * step & mask


def line(op, mode, before, after, memory, writes):
    """One test in the format that singlestep_board.py vector_tests reads."""
    names = "a x y s d dbr pbr pc p e8 e16".split()
    return " ".join(["%02x %d" % (op, mode)] + ["%x" % r[n] for r in (before, after) for n in names]
                    + ["0 %d" % len(memory)] + ["%06x:%02x" % q for m in (memory, writes) for q in m.items()])


def random_state(rng, e16, e8, m, x):
    r = dict(a=rng.getrandbits(32), x=rng.getrandbits(32), y=rng.getrandbits(32), s=rng.getrandbits(16),
             d=rng.getrandbits(16), pc=rng.randrange(0xfff0), p=rng.getrandbits(8) & 0xcf | m << 5 | x << 4,
             e8=e8, e16=e16)
    index = 0xff if x else 0xffff if e16 else 0xffffffff
    r["x"] &= index
    r["y"] &= index
    if e16 and e8:
        r["s"] = 0x100 | r["s"] & 0xff
    # Different banks, so that no address is used for two things.
    r["pbr"], r["dbr"], r["source"], r["target"] = rng.sample(range(1, 256), 4)
    return r


def decimal_vectors(rng, count):
    for mode, (e8, m, x) in enumerate(WIDTHS):
        size = 1 if m else 4 if e8 else 2
        mask = (1 << 8 * size) - 1

        def number():
            some = DIGITS if rng.randrange(2) else range(10)
            return int("".join(str(rng.choice(some)) for _ in range(2 * size)), 16)

        for op in (0x69, 0xe9, 0x6d, 0xed):         # ADC and SBC, immediate and absolute
            for i in range(count):
                r = random_state(rng, 0, e8, m, x)
                r["p"] |= 8
                a, b = number(), number()
                if i % 4 == 0:                      # a carry or borrow through all digits
                    b = a if op & 0x80 else int("9" * 2 * size, 16) - a
                r["a"] = r["a"] & ~mask | a
                result, n, v, z, c = decimal_math(op >= 0x80, a, b, r["p"] & 1, size)
                data = list(b.to_bytes(size, "little"))
                at = rng.randrange(0xfff0)
                code = [op] + (data if op & 0x0f == 9 else [at & 255, at >> 8])
                memory = {r["pbr"] << 16 | r["pc"] + k: q for k, q in enumerate(code)}
                if op & 0x0f != 9:
                    memory.update({(r["dbr"] << 16 | at) + k: q for k, q in enumerate(data)})
                after = dict(r, a=r["a"] & ~mask | result, pc=r["pc"] + len(code),
                             p=r["p"] & 0x3c | n << 7 | v << 6 | z << 1 | c)
                yield line(op, mode, r, after, memory, {})


def move_vectors(rng, count):
    modes = [(1, 0, 0, 0), (1, 0, 0, 1), (1, 0, 1, 0), (1, 0, 1, 1), (1, 1, 1, 1)]      # E16 E8 M X
    for mode, (e16, e8, m, x) in enumerate(modes, 8):
        bits = 8 if x else 16
        for op in (0x54, 0x44):
            for length in range(1, 15):
                for i in range(count):
                    r = random_state(rng, e16, e8, m, x)
                    r["a"] = r["a"] & 0xffff0000 | length - 1
                    if i % 2:                       # X or Y passes the end of its range
                        edge = rng.randrange(length) if op == 0x44 else -rng.randrange(length) - 1
                        r[rng.choice("xy")] = edge & (1 << bits) - 1
                    pairs, a, end_x, end_y = move(op, r["a"], r["x"], r["y"], bits)
                    memory = {r["pbr"] << 16 | r["pc"] + k: q for k, q in enumerate((op, r["target"], r["source"]))}
                    writes = {}
                    for source, target in pairs:
                        q = memory[r["source"] << 16 | source] = rng.getrandbits(8)
                        memory[r["target"] << 16 | target] = q ^ 0xff       # a byte that is not moved shows
                        writes[r["target"] << 16 | target] = q
                    after = dict(r, a=a, x=end_x, y=end_y, dbr=r["target"], pc=r["pc"] + 3)
                    yield line(op, mode, r, after, memory, writes)


def make(out, count, seed, work):
    """Write the file out, with work as the folder for the simulation."""
    os.makedirs(work, exist_ok=True)
    with open(os.path.join(HERE, "tb", "tb_65832.v")) as fp:
        text = fp.read()
    for old, new in [
            ("\ntask run_case;", LOG),
            ("    dut_run;\n    compare_all;", "    vn = 0; von = vrandom;\n    dut_run;\n    von = 0;\n    compare_all;"),
            ("          run_case;\n          bi =", "          vrandom = 1;\n          run_case;\n          vdump(opi, c);\n          bi ="),
            ("  if ($value$plusargs(\"nit=%d\", nit)) ;",
             "  vf = $fopen(\"" + out.replace("\\", "/") + "\", \"w\");\n  if ($value$plusargs(\"nit=%d\", nit)) ;"),
            # A fast write is done on the edge before bus_enable. The log needs the byte before it.
            ("  second <= bus_enable;\n",
             "  second <= bus_enable;\n  if (early_write) tb_65832.vlog(early_address);\n"
             "  if (bus_enable) tb_65832.vlog(address);\n")]:
        if text.count(old) != 1:
            sys.exit("tb_65832.v has changed: %r found %d times" % (old, text.count(old)))
        text = text.replace(old, new)
    bench = os.path.join(work, "vectors_tb.v")
    with open(bench, "w") as fp:
        fp.write(text)
    # The sources as the bench runner prepares them for Icarus.
    run_cpu_tests.SRC = os.path.join(work, "vectors_src")
    run_cpu_tests.prepare_sources()
    subprocess.run(["iverilog", "-g2012", "-DTANG_NANO", "-I.", "-s", "tb_65832",
                    "-o", bench + "vp", bench] + run_cpu_tests.CPU,
                   cwd=run_cpu_tests.SRC, check=True)
    log = subprocess.run(["vvp", "-n", bench + "vp", "+nit=%d" % count]
                         + (["+seed=%d" % seed] if seed is not None else []), check=True,
                         capture_output=True, text=True).stdout
    print("\n".join(x for x in log.splitlines() if x.startswith(("PASS: random", "FAIL", "tb_65832"))))
    if "ALL TESTS PASSED" not in log:
        sys.exit("the simulation does not agree with the model")
    shutil.rmtree(run_cpu_tests.SRC, ignore_errors=True)
    for name in (bench, bench + "vp"):
        os.remove(name)
    rng = random.Random(1 if seed is None else seed)
    with open(out, "a") as fp:
        for name, lines in (("decimal", decimal_vectors(rng, max(4, count))),
                            ("block move", move_vectors(rng, max(1, count // 8)))):
            lines = list(lines)
            fp.write("".join(x + "\n" for x in lines))
            print("%s: %d tests" % (name, len(lines)))


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    numbers = [int(x) for x in sys.argv[2:4]]
    make(os.path.abspath(sys.argv[1]), numbers[0] if numbers else 32,
         numbers[1] if len(numbers) > 1 else None, os.path.join(HERE, "build"))


if __name__ == "__main__":
    main()
