# Race of 8, 16 and 32 bits

[Up](../README.md)

One CPU does the same job in 3 lanes on the color LCD. The lane with 32 bit code is first at the top.

## What you see

Press P for page 2 of the HDMI monitor.

- **Color LCD:** 3 lanes, each 32 x 64 cells of Conway's Game of Life. 3 spaceships fly up in each lane.

| Lane | Code | A row of 32 cells is | Color |
|---|---|---|---|
| Left | 8 bits, 6502 emulation | 4 bytes | Red |
| Middle | 16 bits, 65816 mode | 2 words | Yellow |
| Right | 32 bits, 65832 mode | 1 long word | Green |

- The number of a lane gets bright when its ships are at the finish line (generation 112).
- **Text LCD:** the generation of each lane, and the CPU time that it used, in 1000 clocks (`KCLK`). The CPU
  times are almost the same until a lane is at the finish. In the test they differed by 3 `KCLK` at most,
  because a lane always completes its unit of 2 rows. At the end you see the speeds.
- **Text at the top:** at the end, a table with the clocks, the speed and a checksum of the cells of each lane.

A race takes 12 s. After about 8 s the next one starts.

## What is special about the 65832

- One program changes between 6502, 65816 and 65832 mode more than 100 times for each picture,
  while the 8 bit and the 16 bit lanes run. When only the 8 bit lane runs, it is about 43 times.
- One 32 bit instruction works on 32 cells at the same time.
- The checksums show that all 3 lanes have the same result.

## The result

Clocks for one generation of 32 x 64 cells, in the simulation:

| Lane | True clocks | The program shows | Speed |
|---|---|---|---|
| 8 bits | 113,496 | 113,587 | 1.00 |
| 16 bits | 66,913 | 66,904 | 1.70 |
| 32 bits | 44,081 | 44,080 | 2.57 (the program shows 2.58) |

**32 bits are 2.6 times faster than 8 bits here, not 4 times.** The bus has 8 bits, so a long word still needs 4
accesses. The gain comes from fewer instructions.

## Why the race is fair

- **The same steps.** The 3 lanes use the same macros (`LEFT`, `COUNT`, `RULE`). Only the width of a step is different.
  The code has no branch that depends on the cells, so each generation takes the same clocks.
- **The same tools.** The 8 bit lane also uses the D register and `trb`. A real 6502 does not have them and is slower.
- **The same CPU time.** For each picture, each lane gets 75,000 clocks. A lane always completes its unit
  of 2 rows. If this takes too long, it gets less for the next picture.
- **Drawing is not counted.** All lanes use the same code to draw, outside of the measured time. So the race is in slow
  motion: 12 s for 25 million clocks of work, which is less than 1 s at 27 MHz.
- **The mode change is not counted.** A real program changes its mode one time, not for each unit of work.

All other work of a real program is counted: the step to the next rows and the test for the last row.

## The clock

The design has no timer. The program makes one from SPI port 1:

1. Chip select is off, so the text LCD ignores the port.
2. With the largest divisor (7), the port makes a step each 256 clocks. Its divider never stops, so a transfer ends
   a fixed time after the end of the one before: 19 x 256 = 4,864 clocks.
3. The program waits for an end, starts the next transfer, calculates 2 rows, and counts the turns of a loop until the
   transfer ends. More work gives fewer turns.
4. An empty unit gives the turns for no work. The program measures 64 empty units for each lane at its start. The
   difference x 23 clocks is the work. The mode change is in both, so it falls out.

One turn has 23 clocks, but the sum of many units is much better: the ends come at all places of the loop. This needs an
odd number of clocks. With a loop of 22 clocks the 16 bit lane was 0.17 % wrong.

Limits:

- The numbers are right only at full speed (key `+`). If you stop the program or step it, the unit of that moment is wrong.
- One unit must be shorter than a transfer. The longest one has 3,528 clocks.

## How to start it

You need a Tang Nano 20K with the design `monitor`. [HDMI monitor](../../docs/hdmi-monitor.md) says how to build and load it.
In the folder `tangnano20k`:

    python tools/monitor.py ../demos/race/race.asm

Then press these keys in the PC window:

1. Press **+** until the tool says `full speed`. After power-on this is 3 times.
2. Press **P** for page 2.

After power-on the CPU runs only 5 instructions each second. At this speed page 2 stays empty for more than 10 minutes.

## Test

    python demos/race/check.py

It runs the program in the simulated design, 3 simulations side by side. It took 6 minutes. Needs Verilator, g++ and
naken_asm, as `run_lcd_tb.py`.

| Job | What it checks |
|---|---|
| `clocks` | Measures the true clocks with the Clocks counter of the monitor, at the start and the end of each unit |
| `race` | The program as it is, one race of 170 pictures. At each picture: all cells against a Python model, and the CPU time of each lane. At each 12th picture and at the end: all 6,144 pixels and the text LCD. At the end: the table and the checksums |
| `random` | 2 short races from a random start pattern, with the same checks |
| `defect` | 10 planted defects. The right check must find each one |

**Tables:** each job compares the start pattern, the background and the colors with fixed checksums. The jobs with a
random start do not compare the start pattern. If you change a table, look at the picture and write the new checksum in
`check.py`.

**Tolerance:** the clocks on the screen must be within 0.15 % of the true clocks. A speed can have 0.005 more, because it
has 2 digits after the point. The largest error of the clocks was less than 0.1 %, also with 8 random start patterns. If
the clock does not start again after the copy of a lane, the error was 0.19 % or more.

**On the real board** (Tang Nano 20K v3923, 2026-12-26) one complete race gave 113577, 66904 and 44082 clocks, the speeds 1.00, 1.70
and 2.58, and three equal checksums. A person saw it and said that it looks good.

## Files

| File | What it is |
|---|---|
| [`README.md`](README.md) | This page |
| [`race.asm`](race.asm) | The program: the 3 lanes, the clock, the pictures and the text |
| [`race.hex`](race.hex), [`race.lst`](race.lst) | Output of naken_asm: the machine code (Intel HEX), and the listing with the address and the bytes of each instruction. Made by [`assemble.py`](../../tangnano20k/tools/assemble.py) |
| [`check.py`](check.py) | The test. Exit code 0 only if all is right |
