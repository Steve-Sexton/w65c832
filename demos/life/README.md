# Life, 32 cells at a time

Conway's Game of Life on the color LCD of the `monitor` design: 96 x 64 cells, about 60 generations
each second. One 32 bit register of the W65C832 holds 32 cells, and the program calculates all 32
together.

The demo passed in simulation. On 2026-12-26 it ran on the real board (Tang Nano 20K v3923). A person saw it there: it looks good,
and it goes on after many presses of the buttons.

[Up](../README.md)

## What you see

Look at page 2 of the HDMI screen.

- The number **65832** stands on the color LCD for about 1 second. Then it breaks up and starts to live.
- **White:** a new cell. **Green:** a cell that lives on. **Blue:** a cell was alive here a moment ago.
- The text above the picture shows the generation. The text LCD shows the name of the pattern.
- **S1** or **S2** brings the next pattern: `65832`, a glider gun, the acorn (7 cells that grow for a long
  time), random cells, and then `65832` again. You can press at any time.
- With no button, the next pattern comes when the picture only repeats itself (after 1, 2, 3 or 6
  generations), or after 3000 generations. The picture `65832` lives for 1068 generations.

**The glider gun** does not live for ever. Its gliders come back over the edges and hit it after about 750
generations. From generation 1345 on, only 39 cells are left. They repeat after 768 generations, and the
program does not look for such a long time. So this almost empty picture stays for about 25 seconds, until
generation 3000. Press S1 or S2 if you do not want to wait.

**The edges:** there are none. The left side touches the right side, and the top touches the bottom. A
glider that leaves on one side comes back on the other side.

## How to start it

You need a Tang Nano 20K with the design `monitor`. [HDMI monitor](../../docs/hdmi-monitor.md) says how to build and load it.
Run this in `tangnano20k`:

    python tools/monitor.py ../demos/life/life.asm

Then press **+** until the tool says `full speed`, and **P** for page 2.
Do not press U: after U, S1 is the reset and S2 does nothing here.

## What is special about the 65832 here

| What | How |
|---|---|
| 32 cells in A | One row is three words. `ROL` and `ROR` move all cells of a row one place, and the carry takes a cell from one word to the next |
| 8 neighbors, added for 32 cells at once | `AND`, `EOR` and `ORA` add bit by bit. No loop over cells, no table, no multiplier |
| One instruction sends one pixel | A 32 bit store to 0x8000 writes the color to the SPI data register and the start bit to the SPI control register |
| D points to a row | Three rows with all their sums fit into one direct page. The next row is one `TCD` |
| 8 decimal digits | `SED` and one 32 bit `ADC` count the generations |
| `MVN` with 1 byte | It copies the start patterns and the sums of the edge rows |

## Measured numbers

Simulated clocks, from the counter `Clocks` of the monitor. The CPU runs at 27 MHz.

| Pattern | Generation | Cells alive | Calculation | Picture and text | Both together, for each second |
|---|---|---|---|---|---|
| `65832` | 1 | 526 | 138,351 | 310,942 | 60 generations |
| `65832` | 82 | 239 | 138,351 | 279,759 | 65 generations |
| `65832` | 487 | 403 | 138,351 | 315,231 | 60 generations |
| Random cells | 1 | 1,698 | 138,351 | 490,565 | 43 generations |
| Random cells | 427 | 400 | 138,351 | 310,895 | 60 generations |

The last column is 27,000,000 divided by the sum of the two columns before it.

| The same calculation | Clocks | |
|---|---|---|
| A with 32 bits, 3 steps for a row | 138,351 | 1 |
| A with 8 bits, 12 steps for a row | 354,287 | 2.6 times the clocks |

It is not 4 times, because the bus has 8 bits: 32 bits still need 4 accesses to memory. The gain comes
from the opcodes and addresses that the CPU does not read again. `check.py` makes the 8 bit version from
`life.asm`: only the steps over the words change. Its generation 1 has the same cells and pixels.

The calculation always needs the same time. The picture needs more time for groups of 8 cells that are
not all black. It sends all 6,144 pixels each time.

## The test

    python demos/life/check.py          # about 15 minutes, no board

It needs the same tools as `tangnano20k/tb/run_lcd_tb.py`. The real PC tool loads the program into the
whole monitor design (without the HDMI signal) in Verilator. A breakpoint stops the CPU after a
generation. Then the test compares with its own model:

- all 6,144 cells in RAM,
- all 6,144 pixels of the color LCD, with their colors,
- the generation in RAM and in the text, and the text LCD.

The model is a Python set of cells. It counts the 8 neighbors of each cell one by one.

| Jobs | What they show |
|---|---|
| `start` | The 4 start patterns and each of their first 12 generations. S1 and S2 |
| `clocks` | The numbers above. Between them the program runs with no stop, up to generation 487. Then the cells and the pixels must still be right |
| `alone` | The next pattern comes with no button, at the generation of the model |
| `limit` | The next pattern comes after generation 3000. The job sets the counter to 2998, so it does not run all 3000 |
| `reset` | A reset in the middle of a picture. All starts again, with the same random cells |
| `buttons` | IRQ and NMI about 1500 times, one of them or both together. A has 8 or 32 bits. The program must go on at the same place with the same registers. Then the cells and the pixels must be right |
| `press` | A press in each part of the program brings the next pattern, one time. Also 2 presses, one directly after the other |
| `defect` | 9 planted defects. The test finds each of them. One is an older handler of the buttons that is right only if A has 32 bits |

Not tested: 3000 generations with no change of the counter.

## Files

| File | What it is |
|---|---|
| [`life.asm`](life.asm) | The program |
| [`life.hex`](life.hex), [`life.lst`](life.lst) | Output of naken_asm: the machine code (Intel HEX), and the listing with the address and the bytes of each instruction. Made by [`assemble.py`](../../tangnano20k/tools/assemble.py) |
| [`check.py`](check.py) | The test, with the Python model and the planted defects |
| [`README.md`](README.md) | This page |
