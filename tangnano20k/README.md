# W65C832 on the Tang Nano 20K

This folder builds the core in `../src` for the Sipeed Tang Nano 20K
(GW2AR-LV18QN88C8/I7) with open source tools, and tests it: in simulation, by
formal proof, and on the board.

All test details are in [../docs/testing.md](../docs/testing.md).

## What you need

- OSS CAD Suite (yosys, nextpnr-himbaechel, gowin_pack, iverilog, verilator).
  The scripts look in `C:\oss-cad-suite`, or in `OSS_CAD_SUITE` (some test
  runners use `OSS_CAD`).
- openFPGALoader. The script looks in the OSS CAD Suite, on the PATH, then in
  `C:\msys64\ucrt64\bin`. On Windows, interface 0 of the board needs the
  WinUSB driver.
- naken_asm on the PATH, or its path in `NAKEN_ASM`. `tb/run_cpu_tests.py` does
  not look on the PATH: set `NAKEN_ASM` for it, unless naken_asm is in its
  default folder (see the script).
- Python 3. The board tools also need pyserial.

## Build and load

Run these from this folder.

    python build.py                 # all four designs
    python tools/board.py load build/system.fs

| Design | What it is |
|---|---|
| `system` | The full design with the self test in ROM |
| `cputest` | The CPU with 64 KB of RAM, for whole test programs |
| `sst` | The CPU for single instruction test vectors |
| `iotest` | The full design with test devices inside the FPGA |

Designs are loaded into SRAM only. A power cycle brings back what was in flash.

## The full design on the board

| Part | Use |
|---|---|
| S1 | Reset |
| S2 | Bit 0 of 0x8000 |
| LED 0 | PORT0 bit 0 (0x8008) |
| LEDs 1 to 4 | PORT1 bits 0 to 3 (0x800a) |
| LED 5 | SD card selected |
| Color LED (WS2812, pin 79) | Registers 0x8014 to 0x8016. See below |
| USB serial port | 115200 baud, 8N1 |
| Pins 27, 28 | IRQ and NMI, low = request. See below |
| Pin 53 | Program select. Low at reset = start from the SD card (0xC000), not from ROM (0x4000) |

The pins for the SPI ports, the speaker and the I/O ports are in `tang20k.cst`.

**The clock of SPI port 1 (`spi_clk_1`) is on pin 72.** It is not on pin 79, as
in `../tangnano20k.cst`, because the color LED has pin 79.

### Interrupts

| Pin | Signal | Request |
|---|---|---|
| 27 | IRQ | While the pin is low and the I flag is 0 |
| 28 | NMI | When the pin goes from high to low |

- Both pins have a pull-up, so an open pin makes no request.
- The design synchronizes both pins to the clock.
- The interrupt vectors are at the top of bank 0, and this design reads them from
  the SD card. **Without a card, BRK, COP, IRQ and NMI wait for ever.**
- The vector table and the rules are in [../README.md](../README.md#vectors).

### Color LED

All four designs drive the color LED (WS2812, pin 79). `rtl/ws2812.v` sends the
color all the time, so a change shows at once.

| Design | Who sets the color |
|---|---|
| `system`, `iotest` | Programs, with the registers 0x8014 (red), 0x8015 (green), 0x8016 (blue) |
| `cputest`, `sst` | The PC, with the serial command `L` red green blue |

| Color | Self test (`asm/selftest.asm`) | `board.py`, `singlestep_board.py` | `iotest_board.py` |
|---|---|---|---|
| Off | After reset | After load | After reset |
| Blue | The tests run | The tests run | |
| Green | All 5 tests passed | Passed | The program saw no error |
| Red | Blinks: a test failed | Failed, or an error | The program saw an error |

- In `iotest`, the colors change fast while the program checks the LED. The last
  color is the result.
- The `iotest` program checks only its own results (SPI data and the LED). The PC
  checks the rest. So the LED can be green while `iotest_board.py` reports a failure.
- **For `selftest_board.py` and `iotest_board.py`, the result of the PC tool
  decides.** The LED shows only the part that the program on the CPU checks. The
  self test turns the LED green after its 5 tests. `selftest_board.py` then still
  checks the tick lines, the received bytes and the echoed bytes. The LED stays
  green if these checks fail.

The LED can show a wrong color in these cases. Read the output of the tool.

| Case | LED |
|---|---|
| A tool cannot open the serial port (wrong `--port`, port in use, bad arguments) | Keeps the last color, also an old green |
| A tool is killed, or its window is closed | Stays blue |
| The serial link breaks while the board has power | Stays blue |
| A tool stops while it sends data to the board | Can stay blue |

If you pull the USB cable and it is the only supply, the board has no power and
the LED goes off.
- The LED is very bright. The programs and tools use 0x10 of 0xFF.

### Other limits

The speaker table is made for a 12 MHz clock. This board has 27 MHz, so the notes
are too high here.

Limits of `../src/sd_card.v`, not changed here:

- SDHC and SDXC cards do not work: it sends byte addresses.
- It reads the answer to CMD0 and CMD1 only from the second byte after the
  command. With a card that answers later, the CPU waits for ever.

## Tests

| Kind | Command |
|---|---|
| Self test on the board | `python tools/selftest_board.py` |
| All parts around the CPU, on the board | `python tools/iotest_board.py` |
| CPU simulation | `python tb/run_cpu_tests.py` |
| Formal proof | `python formal/run.py` and `python formal/bus/run.py` |

There are more tests. See [../docs/testing.md](../docs/testing.md) for what each
one checks, what it needs and how long it takes.

`iotest_board.py` needs no extra parts. **Take the SD card out and connect
nothing to the header pins first: this test drives them.** It does not test a
real SD card, or the wires and parts after the pins.

## Clean up

The test runners delete their files after a pass. This deletes the rest:

    python build.py clean

## Block RAM: do not use 1 bit wide blocks

A plain 64K x 8 memory becomes 32 block RAMs of 16K x 1. On our board, some
writes to such blocks also changed the byte at the address of the access before,
when the two addresses differed only in bit 0 or 1. 8 bit wide blocks do not do
this. `tools/board.py ram` checks every address.
