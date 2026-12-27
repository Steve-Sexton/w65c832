#!/usr/bin/env python3
"""Test of the block RAM checks in check_netlist.py, with the block RAMs of the designs that build.py checks.

  python test_netlist.py

yosys makes the netlist of one memory. With the step WRITE_MODE of build.py the check must find
nothing. Without the step, or with the step for only one port, it must find each port that writes. The RAM of the
CPU in the system design (4 bits wide, write mode 0) passes only in its place in that design. Logic in the
path through a multiplier block must be found.
Needs OSS CAD Suite. Exit code 1 = a case failed.
"""
import os
import sys
import tempfile

sys.dont_write_bytecode = True
TB = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [TB, os.path.dirname(TB)]
import build  # noqa: E402
import check_netlist  # noqa: E402

ONE_PORT = "setparam -set WRITE_MODE0 2'b10 t:DPX9B; "
# file, module, errors without the step, errors with the step only for the first port
MEMORIES = [("rtl/monitor_memory_bus.v", "monitor_ram", 2, 1),
            ("rtl/video/vid_dpram.v", "vid_dpram_part", 1, 0),
            ("rtl/lcd_ssd1331.v", "lcd_ram -chparam WIDTH 8 -chparam BITS 11", 1, 0),
            ("rtl/monitor_link.v", "link_text", 1, 0),
            ("../src/uart_buffer.v", "uart_buffer -chparam SIZE 2048", 1, 0),
            ("../src/sd_cache.v", "sd_cache", 1, 0)]
# The RAM of the CPU, in a module with this name. -> errors
CPU_RAM = """module inside(input [11:0] a, input [7:0] d, output [7:0] q, input w, c); ram ram_0(a, d, q, w, c); endmodule
module top(input [11:0] a, input [7:0] d, output [7:0] q, input w, c); inside %s(a, d, q, w, c); endmodule
"""
# Multiplier blocks: src/multiplier.v, and with logic in the path through the block. -> errors
MULTIPLIER = "reg [63:0] product = 0;\nalways @(posedge clk) product <= a * b;"
PATHS = [(MULTIPLIER, 0, "as it is"),
         (MULTIPLIER.replace("a * b", "a * b ^ { a, b }"), 1, "defect: logic behind the block"),
         (MULTIPLIER.replace("a * b", "(a ^ data_in) * b"), 1, "defect: logic in front of the block")]
PLACES = [("memory_bus_0", 0, "as in the system design"), ("memory_bus_1", 4, "defect: in another place")]


def main():
    failed = 0
    with tempfile.TemporaryDirectory() as folder:
        out = os.path.join(folder, "memory.json").replace("\\", "/")
        for source, module, without, one in MEMORIES:
            name = module.split()[0]
            for step, want, text in ((build.WRITE_MODE, 0, "as in build.py"), ("", without, "defect: no step"),
                                     (ONE_PORT, one, "defect: only the first port")):
                build.tool("yosys", "-q", "-p", "read_verilog -defer %s; hierarchy -top %s; synth_gowin -family gw2a; %swrite_json %s"
                           % (source, module, step, out))
                errors, _ = check_netlist.check(out)
                good = len(errors) == want and all("WRITE_MODE" in e for e in errors)
                failed += not good
                print("%s  %-15s %s: %d errors %s" % ("PASS" if good else "FAIL", name, text, len(errors), "" if good else errors))
        for place, want, text in PLACES:
            wrapper = os.path.join(folder, "wrapper.v").replace("\\", "/")
            with open(wrapper, "w") as fp:
                fp.write(CPU_RAM % place)
            build.tool("yosys", "-q", "-p", "read_verilog ../src/ram.v %s; synth_gowin -top top -family gw2a; write_json %s" % (wrapper, out))
            errors, _ = check_netlist.check(out)
            failed += len(errors) != want
            print("%s  %-15s %s: %d errors" % ("PASS" if len(errors) == want else "FAIL", "ram", text, len(errors)))
        with open(os.path.join(build.HERE, "..", "src", "multiplier.v")) as fp:
            source = fp.read()
        for change, want, text in PATHS:
            assert source.count(MULTIPLIER) == 1
            changed = os.path.join(folder, "multiplier.v").replace("\\", "/")
            with open(changed, "w") as fp:
                fp.write(source.replace(MULTIPLIER, change))
            build.tool("yosys", "-q", "-p", "read_verilog -DMULTIPLIER_BLOCK %s; synth_gowin -top multiplier -family gw2a; write_json %s" % (changed, out))
            errors, _ = check_netlist.check(out)
            good = len(errors) == want and all("directly" in e for e in errors)
            failed += not good
            print("%s  %-15s %s: %d errors %s" % ("PASS" if good else "FAIL", "multiplier", text, len(errors), "" if good else errors))
    print("%d failed" % failed if failed else "all passed")
    return failed


if __name__ == "__main__":
    sys.exit(main())
