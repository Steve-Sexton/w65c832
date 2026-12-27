# W65C832 on the Tang Nano 20K

This folder builds the core in `../src` for the Sipeed Tang Nano 20K
(GW2AR-LV18QN88C8/I7) with open source tools, and tests it: in simulation, by
formal proof, and on the board.

## What you need

- [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) in
  `C:\oss-cad-suite`, or its path in `OSS_CAD_SUITE`. Use a version from after
  2026-10-20 (tested: 2026-11-20). An older `gowin_pack` can ignore the write mode
  of the block RAM, and then the RAM of `monitor` loses bits. See
  [fpga-memory.md](../docs/fpga-memory.md#rule-write-mode-2-for-dual-port-block-ram).
- openFPGALoader. It is in the OSS CAD Suite. On Windows, interface 0 of the
  board needs the WinUSB driver ([Zadig](https://zadig.akeo.ie) can install it).
- [naken_asm](https://github.com/mikeakohn/naken_asm), commit `ab593fc`
  (2026-12-18) or newer, on the PATH, or its path in `NAKEN_ASM`. Older versions
  assemble `mvn` and `mvp` with the banks in the wrong order. You do not need
  a patch. See [naken-asm.md](../docs/naken-asm.md).
- Python 3. The board tools also need pyserial
  (`python -m pip install pyserial`).

The tests need more tools and variables. See
[../docs/testing.md](../docs/testing.md#setup).

## Quick start

From a fresh clone to a green LED:

1. Install the tools above.
2. Connect the board to the PC with USB-C.
3. Run these commands from this folder (`tangnano20k`):

       python build.py system
       python tools/selftest_board.py

4. Look at the color LED: blue, then green. The tool must not print `FAIL`.

If the tool does not find the serial port, add `--port COM9` (your port).

## Build and load

    python build.py                 # the first four designs
    python tools/board.py load build/system.fs

| Design | What it is |
|---|---|
| `system` | The full design with the self test in ROM, and with the [math unit](../docs/math-unit.md) |
| `cputest` | The CPU with 64 KB of RAM, for whole test programs |
| `sst` | The CPU for single instruction test vectors |
| `iotest` | The full design with test devices inside the FPGA |
| `monitor` | The CPU with an HDMI screen that shows its registers, memory and more. See [below](#hdmi-monitor) |
| `hdmitest` | A test picture for the HDMI screen, 1280 x 720. No CPU |

`python build.py` builds the first four. Give the other two by name.

Designs are loaded into SRAM only. A power cycle brings back what was in flash.

## HDMI monitor

1. Connect the board and the screen with an HDMI cable. The picture is 1280 x 720 at 60 Hz.
2. Run these commands from this folder:

       python build.py monitor
       python tools/board.py load build/monitor.fs
       python tools/monitor.py

3. The screen shows the demo at 5 instructions each second. Press `?` in the PC
   window to see the keys.

| You want | Do this |
|---|---|
| Your own program | `python tools/monitor.py my_program.asm` |
| An interrupt | S1 = IRQ, S2 = NMI |
| A reset | Hold S1 and S2 for 1 second |
| No PC | It works too. Only the keys are missing |

All keys, colors and fields: [../docs/hdmi-monitor.md](../docs/hdmi-monitor.md).

**Unplug the HDMI cable before you run `iotest_board.py`.** That test drives
pin 53, and a screen drives the same wire of the cable.

## The full design on the board

| Part | Use |
|---|---|
| S1 | Reset |
| S2 | Bit 0 of 0x8000 (in `monitor` only after key U, see [math-unit.md](../docs/math-unit.md)) |
| LED 0 | PORT0 bit 0 (0x8008) |
| LEDs 1 to 4 | PORT1 bits 0 to 3 (0x800a) |
| LED 5 | SD card selected |
| Color LED (WS2812, pin 79) | Registers 0x8014 to 0x8016. See below |
| USB serial port | 115200 baud, 8N1. 2048 bytes can wait to be sent: see [the bits of 0x800D](../README.md#peripheral-registers) |
| Multiplier | 32 x 32 bits at 0x8020, see [the registers](../README.md#peripheral-registers) |
| Pins 27, 28 | IRQ and NMI, low = request. See below |
| Pin 53 | Program select. Low at reset = start from the SD card (0xC000), not from ROM (0x4000) |

All pins, used and free: [../docs/fpga-pins.md](../docs/fpga-pins.md).

**The clock of SPI port 1 (`spi_clk_1`) is on pin 72.** It is not on pin 79, as
in `../tangnano20k.cst`, because the color LED has pin 79.

### Clock

`system` and `iotest` run at **67.5 MHz**. A PLL makes this clock from the 27 MHz crystal
(27 x 5 / 2). The other designs run at 27 MHz.

- The CPU stays in reset until the PLL is ready.
- nextpnr does not check the time through the multiplier blocks. So run `selftest_board.py` for each new placement of `system`:
  its math test compares 60 seconds of numbers.
- `build.py` has the clock in `CPU_CLOCK`. It gives it to the design as `RAW_CLK_HZ`.
- `tang20k.sdc` has the same clock for nextpnr. Change both. `tb/run_board_tb.py` compares them,
  and `build.py` stops when nextpnr checked another clock, or when a limit is lost.
- A new clock must be a multiple of 13.5 MHz, up to 67.5 MHz. The PLL limits need at least 40.5 MHz.

These times follow `CPU_CLOCK`:

| Part | At 67.5 MHz |
|---|---|
| USB serial port | 115,200 baud (586 clocks for a bit) |
| SD card, start | 100 kHz (the limit is 400 kHz) |
| SD card, data | 11.25 MHz (the limit is 25 MHz) |
| Speaker notes | The right pitch |
| Color LED | The WS2812B times |

The SD card reader keeps the last 4 pages of 512 bytes (`SD_SECTORS` in `build.py`). See
[../README.md](../README.md#memory-map).

These times are in clocks, so they are shorter than at 27 MHz:

- **SPI ports.** Select the divisor for your device:

  | Divisor | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
  |---|---|---|---|---|---|---|---|---|
  | SPI clock in MHz | 33.75 | 8.44 | 4.22 | 2.11 | 1.05 | 0.53 | 0.26 | 0.13 |

  The divisor is 0 after power-up. **A program that does not set it gets 33.75 MHz.** At 27 MHz
  it got 13.5 MHz. `../test/lcd.asm` and `../test/winbond_lcd.asm` do not set it. Their color LCD
  (SSD1331) takes at most 6.6 MHz by its data sheet. So set the divisor to 2 or more in such a
  program before you put it into `system`. The `monitor` design runs them as before.
- **Delay loops in programs.** The CPU also needs fewer clocks for each instruction now. A loop of DEX and
  BNE in RAM or ROM needs 9 clocks for a pass. It was 18 at 27 MHz, then 12 at 67.5 MHz. So it needs 5 times
  the count that it had at 27 MHz.
- The wait after a reset: about 0.2 ms.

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
- The LED is very bright. The programs and tools use 0x10 of 0xFF.
- **For `selftest_board.py` and `iotest_board.py`, the result of the PC tool
  decides.** The LED can be green while the tool reports a failure. It shows only
  what the program on the CPU checks:
  - Self test: its 5 tests. The PC checks the tick lines, the received bytes and
    the echoed bytes.
  - `iotest`: the SPI data and the color LED. The PC checks the rest.

The LED can show a wrong color in these cases. Read the output of the tool.

| Case | LED |
|---|---|
| A tool cannot open the serial port (wrong `--port`, port in use, bad arguments) | Keeps the last color, also an old green |
| A tool is killed, or its window is closed | Stays blue |
| The serial link breaks while the board has power | Stays blue |
| A tool stops while it sends data to the board | Can stay blue |

If you pull the USB cable and it is the only supply, the board has no power and
the LED goes off.

### Example: set the color

```
;; Sets the color LED to purple. Then it waits for ever.

.65832

LED_RED   equ 0x8014
LED_GREEN equ 0x8015
LED_BLUE  equ 0x8016

.org 0x4000
start:                 ; after reset: 6502 emulation mode, A is 8 bits
  lda.b #0x10          ; the LED is very bright: 0x10 of 0xff is enough
  sta LED_RED
  sta LED_BLUE
  lda.b #0
  sta LED_GREEN
wait:
  jmp wait
```

To run it:

1. Put this text in `asm/selftest.asm`, in place of the self test. `build.py`
   puts that file into the ROM of `system`.
2. Run `python build.py system`.
3. Run `python tools/board.py load build/system.fs`.
4. To get the self test back, run `git restore asm/selftest.asm` and build again.

### Other limits

Limits of both SD card readers: `../src/sd_cache.v` (`system` and `iotest`) and
`../src/sd_card.v` (`monitor`):

- SDHC and SDXC cards do not work: the readers send byte addresses.
- They read the answer to CMD0 and CMD1 only from the second byte after the
  command. With a card that answers later, the CPU waits for ever.
- If the card reports a read error, or if you take it out, the CPU waits for ever. Press S1.
- They do not check the CRC of the data.

Limit of `../src/sd_card.v` only:

- It ends a read before the CRC and stops the clock at once. The SD specification wants the CRC
  read and 8 more clocks. Many cards accept this, but a strict card can stop to answer.
  `sd_cache.v` does it as the specification says.

No reader was tested with a real card here.

## Tests

| Kind | Command |
|---|---|
| Self test on the board | `python tools/selftest_board.py` |
| All parts around the CPU, on the board | `python tools/iotest_board.py` |
| All simulations and proofs, side by side | `python tb/run_all.py --zip <snes-tests.zip>` |
| CPU simulation | `python tb/run_cpu_tests.py` |
| Formal proof | `python formal/run.py` and `python formal/bus/run.py` |
| HDMI monitor, in simulation | `python tb/run_monitor_tb.py` and 4 more |
| HDMI monitor, on the board | `python tools/monitor_board.py` |

There are more tests. See [../docs/testing.md](../docs/testing.md) for what each
one checks, what it needs and how long it takes.

`iotest_board.py` needs no extra parts. **Take the SD card out, unplug the HDMI
cable, and connect nothing to the header pins first: this test drives them.** It does not test a
real SD card, or the wires and parts after the pins.

## Clean up

The test runners delete their files after a pass. This deletes the rest:

    python build.py clean

## Block RAM: do not use 1 bit wide blocks

A plain 64K x 8 memory becomes 32 block RAMs of 16K x 1. On our board, some
writes to such blocks also changed the byte at the address of the access before,
when the two addresses differed only in bit 0 or 1. 8 bit wide blocks do not do
this. `tools/board.py ram` checks every address.

Dual port blocks need write mode 2 in the HDMI designs. `build.py` sets it. See
[fpga-memory.md](../docs/fpga-memory.md#rule-write-mode-2-for-dual-port-block-ram).

## Files in this folder

[Up](../README.md)

| File | What it is |
|---|---|
| [`README.md`](README.md) | This guide and index |
| [`build.py`](build.py) | Builds the bitstreams. `hdmitest`, `monitor`, `cardtest`, `prime` (`../demos/prime`) and `dsptest` only by name. `clean` deletes all build output |
| [`tang20k.cst`](tang20k.cst) | Pins of `system`, `iotest`, `cardtest` and `prime` |
| [`tang20k.sdc`](tang20k.sdc) | Clock limits of these designs: 67.5 MHz |
| [`cputest.cst`](cputest.cst) | Pins of `cputest` and `sst` |
| [`dsptest.cst`](dsptest.cst) | Pins of `dsptest`: serial port, LEDs and color LED |
| [`dsptest.sdc`](dsptest.sdc) | Clock limits of `dsptest`: 67.5 MHz for all 4 clocks |
| [`monitor.cst`](monitor.cst) | Pins of `monitor` |
| [`monitor.sdc`](monitor.sdc) | Clock limits of `monitor` |
| [`hdmi_test.cst`](hdmi_test.cst) | Pins of `hdmitest` |
| [`hdmi_test.sdc`](hdmi_test.sdc) | Clock limits of `hdmitest` |
| [`.gitignore`](.gitignore) | Ignores `build/` and `__pycache__/` |

### Subfolders

| Index | What it is |
|---|---|
| [`asm/README.md`](asm/README.md) | Programs for the board designs |
| [`formal/README.md`](formal/README.md) | Formal proof of the CPU. Has `bus/` for the parts around it |
| [`rtl/README.md`](rtl/README.md) | Verilog of the board designs. Has `video/` for HDMI |
| [`tb/README.md`](tb/README.md) | Simulation tests. Has `bench/`, `compare/`, `singlestep/` and `snescpu/` |
| [`tools/README.md`](tools/README.md) | PC tools: load, test, monitor, tables |
