#!/usr/bin/env python3
"""Write single instruction test vectors for the 32 bit modes.

  python make_vectors.py <output file> [tests per opcode and mode] [seed]

Runs a copy of ../tb/tb_65832.v that also writes each random test: the start
state, and the end state of its reference model (not of the CPU).
Needs Icarus Verilog.
"""
import os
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


def main():
    out = os.path.abspath(sys.argv[1])
    count = sys.argv[2] if len(sys.argv) > 2 else "32"
    seed = ["+seed=" + sys.argv[3]] if len(sys.argv) > 3 else []
    work = os.path.join(HERE, "build")
    os.makedirs(work, exist_ok=True)
    with open(os.path.join(HERE, "tb", "tb_65832.v")) as fp:
        text = fp.read()
    for old, new in [
            ("\ntask run_case;", LOG),
            ("    dut_run;\n    compare_all;", "    vn = 0; von = vrandom;\n    dut_run;\n    von = 0;\n    compare_all;"),
            ("          run_case;\n          bi =", "          vrandom = 1;\n          run_case;\n          vdump(opi, c);\n          bi ="),
            ("  if ($value$plusargs(\"nit=%d\", nit)) ;",
             "  vf = $fopen(\"" + out.replace("\\", "/") + "\", \"w\");\n  if ($value$plusargs(\"nit=%d\", nit)) ;"),
            ("  if (write_enable) tb_65832.bus_write(address, data_in);",
             "  if (bus_enable) tb_65832.vlog(address);\n  if (write_enable) tb_65832.bus_write(address, data_in);")]:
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
    log = subprocess.run(["vvp", "-n", bench + "vp", "+nit=" + count] + seed, check=True,
                         capture_output=True, text=True).stdout
    print("\n".join(x for x in log.splitlines() if x.startswith(("PASS: random", "FAIL", "tb_65832"))))
    if "ALL TESTS PASSED" not in log:
        sys.exit("the simulation does not agree with the model")
    shutil.rmtree(run_cpu_tests.SRC, ignore_errors=True)
    for name in (bench, bench + "vp"):
        os.remove(name)


if __name__ == "__main__":
    main()
