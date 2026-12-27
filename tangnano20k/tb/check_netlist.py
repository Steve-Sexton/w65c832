#!/usr/bin/env python3
"""Checks of the netlist that yosys made for a design with HDMI or with the math unit. build.py
runs them on hdmitest, monitor, system, cardtest and iotest, before the placement.

Block RAM: these forms have faults on this chip or with these tools (README, apicula
issues 647, 649 and 650), so no block may have them:
  - data narrower than 8 bits, or 32 bits and more
  - byte enables that are not constant
  - the output register of the block (READ_MODE 1)
  - an enable that is not constant 1: then nothing depends on an output that keeps its
    value
  - a dual port block with a port that writes, in another write mode than 2 (read before
    write). With mode 0 a write also changed a bit at another address on the board
    (../../docs/fpga-memory.md, yosys issue 6365). build.py sets the mode
Not checked: the width and the write mode of the blocks in OLD_BLOCKS.

Multiplier blocks: nextpnr does not check the time of a path through them, so no other logic may be in it. The low
32 bits of each operand come directly from flip-flops, and the product goes directly to flip-flops. The registers
inside the block are off. (The bits above bit 31 of an operand are its sign. In the math unit they come from logic.)

PLL, only with HDMI: the phase detector runs at 27 MHz (IDIV_SEL = 0). With 13.5 MHz a busy CPU disturbed the
picture on the board (../../docs/hdmi-monitor.md).

Clocks: each flip-flop that takes data from a flip-flop of another clock must be in
CROSSINGS. nextpnr does not check the time of these paths.

Serializers: the RESET of each OSER10 comes direct from one flip-flop on the falling edge of
its pixel clock (see ../rtl/video/hdmi_phy.v). nextpnr does not check this pin.
"""
import json
import re
import sys

CROSSINGS = {
    r"^color_lcd\.vblank_sync$": "the vertical blank, first of two flip-flops",
    r"^color_lcd\.view_meta$": "which picture of the color LCD is shown, first of two flip-flops. It "
                                "changes at the start of the vertical blank, or when a program changes the mode",
    r"^monitor\.control\.vblank_sync$": "the vertical blank, first of two flip-flops",
    r"^text_core_0\.page_meta$": "the page, first of two flip-flops. The second one takes it only at the "
                                  "start of the vertical blank, and it changes only after the painter",
}
# The page buffer of ../src/sd_card.v has an enable. It is the same in the system design, and
# two-port blocks keep their output (apicula issue 649).
ENABLE_ALLOWED = "sd_card_0.memory"
# The RAM and the ROM of the CPU in the system design (../src/ram.v, rom.v): 2 blocks of 4 bits each,
# single port, write mode 0. They ran like this on the board from the start, and the self test
# looks at each address. No fault is known (../../docs/fpga-memory.md).
OLD_BLOCKS = r"(^|\.)memory_bus_0\.(ram|rom)_0\.memory\.\d+\.\d+$"
RAM = ("SP", "SPX9", "SDPB", "SDPX9B", "DPB", "DPX9B", "pROM", "pROMX9")
IGNORE = ("$scopeinfo",)


def check(path):
    """Returns the list of errors, and a note."""
    with open(path) as fp:
        design = json.load(fp)
    module = next(m for m in design["modules"].values() if int(m["attributes"].get("top", "0"), 2))
    cells = module["cells"]
    names = {}
    for name, net in module["netnames"].items():
        for bit in net["bits"]:
            if bit not in names or len(name) < len(names[bit]):
                names[bit] = name
    ones = {"1"} | {c["connections"]["V"][0] for c in cells.values() if c["type"] == "VCC"}
    zeros = {"0"} | {c["connections"]["G"][0] for c in cells.values() if c["type"] == "GND"}
    errors = []

    blocks = 0
    for name, cell in cells.items():
        if cell["type"] not in RAM:
            continue
        blocks += 1
        parameters, pins = cell["parameters"], cell["connections"]
        number = lambda key: int(str(parameters[key]), 2)
        old = cell["type"] in ("SP", "pROM") and re.search(OLD_BLOCKS, name)
        for key in [k for k in parameters if k.startswith("BIT_WIDTH") and not old]:
            if number(key) not in (8, 9, 16, 18):
                errors.append("%s: %s = %d" % (name, key, number(key)))
            if number(key) > 9:
                port = {"BIT_WIDTH": "AD", "BIT_WIDTH_0": "ADA", "BIT_WIDTH_1": "ADB"}[key]
                write = {"AD": "WRE", "ADA": "WREA", "ADB": "WREB"}[port]
                if pins.get(write, ["0"])[0] not in zeros and not {*pins[port][:2]} <= ones:
                    errors.append("%s: byte enables" % name)
        for key in [k for k in parameters if k.startswith("READ_MODE")]:
            if number(key):
                errors.append("%s: output register" % name)
        for key, write in (("WRITE_MODE0", "WREA"), ("WRITE_MODE1", "WREB")):
            if key in parameters and pins.get(write, ["0"])[0] not in zeros and number(key) != 2:
                errors.append("%s: %s = %d" % (name, key, number(key)))
        if "WRITE_MODE" in parameters and pins.get("WRE", ["0"])[0] not in zeros and cell["type"] == "SP" and number("WRITE_MODE") != 2 and not old:
            errors.append("%s: WRITE_MODE = %d" % (name, number("WRITE_MODE")))
        for pin in ("CE", "CEA", "CEB", "OCE", "OCEA", "OCEB"):
            if pin in pins and pins[pin][0] not in ones and ENABLE_ALLOWED not in name:
                errors.append("%s: %s is not constant 1" % (name, pin))

    hdmi = any(cell["type"] == "OSER10" for cell in cells.values())
    for name, cell in cells.items():
        if hdmi and cell["type"] == "rPLL" and int(cell["parameters"]["IDIV_SEL"], 2) != 0:
            errors.append("%s: the phase detector does not run at 27 MHz: IDIV_SEL is not 0" % name)

    resets = set()
    drivers = {c["connections"]["Q"][0]: c for c in cells.values() if c["type"].startswith("DFF")}
    for name, cell in cells.items():
        if cell["type"] == "OSER10":
            pins = cell["connections"]
            source = drivers.get(pins["RESET"][0], {"type": "no flip-flop"})
            resets.add(pins["RESET"][0])
            if not source["type"].startswith("DFFN") or source["connections"]["CLK"] != pins["PCLK"]:
                errors.append("%s: RESET comes from %s, not from the falling edge of its pixel clock" % (name, source["type"]))
    if len(resets) > 1:
        errors.append("the serializers have more than one RESET")

    # Which clocks can change each net: back through the logic to the flip-flops.
    driver, clocks_of = {}, {}
    sequential = {}
    for name, cell in cells.items():
        if cell["type"] in IGNORE:
            continue
        pins = cell["connections"]
        clocked = {p: pins[p][0] for p in ("CLK", "CLKA", "CLKB") if p in pins}
        if cell["type"].startswith("MULT"):     # without its registers it is logic
            if any(int(str(v), 2) for k, v in cell["parameters"].items() if k.endswith("REG")):
                errors.append("%s: a register of the multiplier block is on" % name)
            clocked = {}
        for pin, bits in pins.items():
            if cell["port_directions"][pin] == "output":
                for bit in bits:
                    driver[bit] = name
                    if clocked:
                        clocks_of[bit] = {clocked.get({"DOA": "CLKA", "DOB": "CLKB"}.get(pin, "CLK"))}
        if clocked:
            sequential[name] = clocked
    loads = {}
    for cell in cells.values():
        for pin, bits in cell["connections"].items():
            for bit in bits if cell["port_directions"][pin] == "input" else ():
                loads.setdefault(bit, set()).add((cell["type"][:3], pin))
    for name, cell in cells.items():
        if cell["type"].startswith("MULT") and cell["type"] != "MULT9X9":       # those are in the test devices of iotest
            pins = cell["connections"]
            for pin in "A", "B":
                if any(bit not in zeros | ones and bit not in drivers for bit in pins[pin][:32]):
                    errors.append("%s: %s does not come directly from flip-flops" % (name, pin))
            if any(loads.get(bit, set()) - {("DFF", "D")} for bit in pins["DOUT"]):
                errors.append("%s: the product does not go directly to flip-flops" % name)
    sys.setrecursionlimit(100000)

    def clocks(bit):
        if bit not in clocks_of:
            clocks_of[bit] = set()          # also ends a loop
            if bit in driver:
                cell = cells[driver[bit]]
                clocks_of[bit] = set().union(*(clocks(b) for pin, bits in cell["connections"].items()
                                               if cell["port_directions"][pin] == "input"
                                               for b in bits if not isinstance(b, str)), set())
        return clocks_of[bit]

    crossings = {}
    for name, clocked in sequential.items():
        cell = cells[name]
        for pin, bits in cell["connections"].items():
            if cell["port_directions"][pin] != "input" or pin in clocked:
                continue
            own = clocked.get({"A": "CLKA", "B": "CLKB"}.get(pin[-1], "CLK")) if "CLKA" in clocked else clocked["CLK"]
            if cell["type"].startswith("DFF") and pin in ("PRESET", "CLEAR"):
                continue                    # the reset of the pixel clock: from the PLL
            for bit in bits:
                other = clocks(bit) - {own, None} if not isinstance(bit, str) else set()
                if other:
                    output = cell["connections"].get("Q", [None])[0]
                    crossings.setdefault(re.sub(r"\[\d+\]$", "", names.get(output, name)), set()).update(
                        names.get(b, "?") for b in other)
    for name in sorted(crossings):
        if not any(re.search(pattern, name) for pattern in CROSSINGS):
            errors.append("%s takes data from the clock %s" % (name, ", ".join(sorted(crossings[name]))))
    return errors, "%d block RAMs and %d clock crossings checked" % (blocks, len(crossings))


if __name__ == "__main__":
    found, text = check(sys.argv[1])
    print("\n".join("error: " + line for line in found) or text)
    sys.exit(bool(found))
