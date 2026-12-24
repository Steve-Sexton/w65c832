# W65C832 on the Tang Nano 20K

This folder builds the core in `../src` for the Sipeed Tang Nano 20K
(GW2AR-LV18QN88C8/I7) with open source tools, and tests it: in simulation, by
formal proof, and on the board.

## What you need

- OSS CAD Suite (yosys, nextpnr-himbaechel, gowin_pack, iverilog, verilator).
  The scripts look in `C:\oss-cad-suite`, or in `OSS_CAD_SUITE`.
- openFPGALoader. On Windows, interface 0 of the board needs the WinUSB driver.
- naken_asm on the PATH, or its path in `NAKEN_ASM`.
- Python 3. The board tools also need pyserial.

## Build and load

    python build.py                 # all four designs
    python tools/board.py load build/system.fs

| Design | What it is |
|---|---|
| `system` | The full design with the self test in ROM |
| `cputest` | The CPU with 64 KB of RAM, for whole test programs |
| `sst` | The CPU for single instruction test vectors |
| `iotest` | The full design with test devices inside the FPGA (see below) |

Designs are loaded into SRAM only. A power cycle brings back what was in flash.

## The full design on the board

| Part | Use |
|---|---|
| S1 | Reset |
| S2 | Bit 0 of 0x8000 |
| LED 0 | PORT0 bit 0 (0x8008) |
| LEDs 1 to 4 | PORT1 bits 0 to 3 (0x800a) |
| LED 5 | SD card selected |
| USB serial port | 115200 baud, 8N1 |
| Pins 27, 28 | IRQ and NMI, low = request |

The interrupt vectors are at the top of bank 0, and this design reads them from
the SD card. Without a card, BRK, COP, IRQ and NMI wait for ever.

The speaker table is made for a 12 MHz clock. This board has 27 MHz, so the notes
are too high here.

Limits of `../src/sd_card.v`, not changed here:

- SDHC and SDXC cards do not work: it sends byte addresses.
- It reads the answer to CMD0 and CMD1 only from the second byte after the
  command. With a card that answers later, the CPU waits for ever.

## Tests in simulation

    python tb/run_cpu_tests.py
    python tb/run_board_tb.py <SingleStepTests/65816/v1>
    python tb/singlestep/run.py --vectors <SingleStepTests/65816/v1>
    python tb/snescpu/run.py --zip <snes-tests.zip>

The last one runs the 1610 CPU tests of gilyon/snes-tests (MIT) from their SNES
ROM. Get the zip with `gh release download v1.4 -R gilyon/snes-tests`.
"disputed" means that this ROM and SingleStepTests want different results and the
core agrees with SingleStepTests: 13 `(dp,X)` tests with the pointer at the end of a page.

## Formal proof

    python formal/run.py          # the CPU
    python formal/bus/run.py      # memory bus, RAM, ROM, UART, SPI, registers, SD card reader

## Tests on the board

    python tools/selftest_board.py
    python tools/selftest_board.py --buttons 240
    python tools/board.py load build/cputest.fs
    python tools/board.py klaus <6502_65C02_functional_tests>
    python tools/board.py irq
    python tools/board.py ram
    python tools/board.py load build/sst.fs
    python tools/singlestep_board.py sst <SingleStepTests/65816/v1>
    python tools/make_vectors.py build/v.txt
    python tools/singlestep_board.py vectors build/v.txt
    python tools/iotest_board.py

`iotest_board.py` needs no extra parts. Take the SD card out and connect nothing
to the header pins first: this test drives them.

The FPGA also holds a model of an SD card, a wire from output to input for each
SPI port, and a counter for the speaker. Every signal goes out to its pin and is
read back from the pin. The test checks the SD card reads, the data and clocks of
both SPI ports, 37 notes, the interrupt vectors from the card, a start from the
card, and the level of the LED pins. It does not test a real SD card, or the
wires and parts after the pins.

## Clean up

The test runners delete their files after a pass. This deletes the rest:

    python build.py clean

## Block RAM: do not use 1 bit wide blocks

A plain 64K x 8 memory becomes 32 block RAMs of 16K x 1. On our board, some
writes to such blocks also changed the byte at the address of the access before,
when the two addresses differed only in bit 0 or 1. 8 bit wide blocks do not do
this. `tools/board.py ram` checks every address.
