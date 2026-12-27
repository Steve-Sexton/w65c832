#!/usr/bin/env python3
"""Checks of the netlist that yosys made for the design dsptest. build.py runs them before the placement.

  python tb/check_dsptest.py build/dsptest.json

nextpnr does not check the time through a MULT36X36, so the test is only right if nothing else is
in that path. The checks:
  - 12 blocks MULT36X36, all registers inside off, no clock on them
  - each operand bit comes direct from the output of a flip-flop, on one clock with the products. No two
    blocks share one of these flip-flops
  - each product bit goes only to the data input of a flip-flop
  - 4 blocks SP with 16 bits, write mode 2, no output register, enables and byte enables constant 1.
    There is no other block RAM
  - the checks of check_netlist.py for block RAM and for flip-flops between two clocks. The list of
    allowed crossings is here. The rule for the PLL is only for the HDMI designs
"""
import json
import os
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check_netlist  # noqa: E402

BLOCKS, RAMS = 12, 4
REGISTERS = ("AREG", "BREG", "OUT0_REG", "OUT1_REG", "PIPE_REG", "ASIGN_REG", "BSIGN_REG")
CROSSINGS = {
    r"^(awake|sent|finished|tick)_sync$": "first of two flip-flops",
    r"^(check|shift)$": "the numbers of the line. They stand still while the line goes out",
    r"^ws2812_0\.shift$": "the color. It changes only at the end",
}


def check(path):
    """Returns the list of errors, and a note."""
    with open(path) as fp:
        design = json.load(fp)
    module = next(m for m in design["modules"].values() if int(m["attributes"].get("top", "0"), 2))
    cells = module["cells"]
    ones = {"1"} | {c["connections"]["V"][0] for c in cells.values() if c["type"] == "VCC"}
    zeros = {"0"} | {c["connections"]["G"][0] for c in cells.values() if c["type"] == "GND"}
    driver, loads = {}, {}
    for name, cell in cells.items():
        for pin, bits in cell["connections"].items():
            for bit in bits:
                if cell["port_directions"][pin] == "output":
                    driver[bit] = (name, pin)
                else:
                    loads.setdefault(bit, []).append((name, pin))
    errors, owner, clocks = [], {}, set()

    def flip_flop(place, pin):
        return place is not None and cells[place[0]]["type"].startswith("DFF") and place[1] == pin

    multipliers = [n for n, c in cells.items() if c["type"].startswith("MULT")]
    if len(multipliers) != BLOCKS or any(cells[n]["type"] != "MULT36X36" for n in multipliers):
        errors.append("%d multiplier blocks, not %d MULT36X36" % (len(multipliers), BLOCKS))
    for name in multipliers:
        cell = cells[name]
        pins = cell["connections"]
        if any(int(str(cell["parameters"].get(r, "0")), 2) for r in REGISTERS):
            errors.append("%s: a register of the block is on" % name)
        if pins["CLK"][0] not in zeros:
            errors.append("%s: it has a clock" % name)
        for pin in ("A", "B"):
            for number, bit in enumerate(pins[pin]):
                if bit in zeros | ones or not flip_flop(driver.get(bit), "Q"):
                    errors.append("%s: %s[%d] does not come from a flip-flop" % (name, pin, number))
                    continue
                source = driver[bit][0]
                clocks.add(cells[source]["connections"]["CLK"][0])
                if owner.setdefault(source, name) != name:
                    errors.append("%s and %s share the flip-flop %s" % (name, owner[source], source))
        for number, bit in enumerate(pins["DOUT"][:64]):
            targets = loads.get(bit, [])
            if len(targets) != 1 or not flip_flop(targets[0], "D"):
                errors.append("%s: DOUT[%d] goes to %s, not to one flip-flop" % (name, number, targets))
            else:
                clocks.add(cells[targets[0][0]]["connections"]["CLK"][0])
    if len(clocks) != 1:
        errors.append("the registers of the multiplier blocks have %d clocks" % len(clocks))

    rams = [n for n, c in cells.items() if c["type"] in check_netlist.RAM]
    if len(rams) != RAMS:
        errors.append("%d block RAMs, not %d" % (len(rams), RAMS))
    for name in rams:
        cell = cells[name]
        pins, value = cell["connections"], lambda key: int(str(cell["parameters"][key]), 2)
        if cell["type"] != "SP" or value("BIT_WIDTH") != 16 or value("WRITE_MODE") != 2 or value("READ_MODE"):
            errors.append("%s: not an SP with 16 bits and write mode 2" % name)
        elif not {pins["CE"][0], pins["OCE"][0], *pins["AD"][:2]} <= ones:
            errors.append("%s: enables" % name)

    # check_netlist.py takes a multiplier block for a part with a clock. Without its registers it is logic.
    for name in multipliers:
        for pin in ("CLK", "CE", "RESET"):
            del cells[name]["connections"][pin]
    with tempfile.TemporaryDirectory() as folder:
        copy = os.path.join(folder, "netlist.json")
        with open(copy, "w") as fp:
            json.dump(design, fp)
        check_netlist.CROSSINGS.clear()
        check_netlist.CROSSINGS.update(CROSSINGS)
        more, note = check_netlist.check(copy)
    errors += [e for e in more if "phase detector" not in e]
    return errors, "%d multiplier blocks checked, %s" % (len(multipliers), note)


if __name__ == "__main__":
    found, text = check(sys.argv[1])
    print("\n".join("error: " + line for line in found[:20]) or text)
    sys.exit(bool(found))
