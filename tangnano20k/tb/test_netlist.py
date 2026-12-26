#!/usr/bin/env python3
"""Test of the write mode check in check_netlist.py, with the block RAMs of the HDMI designs.

  python test_netlist.py

yosys makes the netlist of one memory. With the step WRITE_MODE of build.py the check must find
nothing. Without the step, or with the step for only one port, it must find each port that writes.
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
            ("rtl/monitor_link.v", "link_text", 1, 0)]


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
    print("%d failed" % failed if failed else "all passed")
    return failed


if __name__ == "__main__":
    sys.exit(main())
