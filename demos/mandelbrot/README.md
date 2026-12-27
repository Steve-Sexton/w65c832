# Deep Mandelbrot, 16 against 32 bits

The color LCD of page 2 shows the same place of the Mandelbrot set two times, side by side. The left half is
calculated with 16 bit numbers, the right half with 32 bit numbers. The program zooms in, up to 16384 times. The
left half becomes blocks. The right half stays sharp, and a small copy of the complete set comes out.

**From which zoom on is the left half worse?**

- It is a little worse at each zoom, also at zoom 1. Up to zoom 64, 1 to 3 % of its pixels are wrong.
- At zoom 512, 6 % (first place) and 16 % (second place) are wrong.
- From zoom 4096 on, more than half of the pixels are wrong, and you see blocks.

**State:** the demo passed in simulation. On 2026-12-26 it ran on the real board (Tang Nano 20K v3923).
A person saw it there: it looks good and works.

## Start it

You need a Tang Nano 20K with the design `monitor`. [HDMI monitor](../../docs/hdmi-monitor.md) says how to build and load it.
Run this in the folder `tangnano20k`:

    python tools/monitor.py ../demos/mandelbrot/mandelbrot.asm

1. Press **+** until the tool says `full speed`.
2. Press **P** for page 2.

| Where | What you see |
|---|---|
| COLOR LCD | Left 16 bits, right 32 bits. Large blocks come first, then the picture becomes finer in 3 steps |
| TEXT LCD | The zoom, the number of bits, and `GOOD`, `ERRORS` or `BLOCKS` for the left half when the picture is complete |
| PROGRAM OUTPUT | 3 lines of explanation, then one line for each zoom: how many pixels of the two halves are different |

The words for the left half:

| Word | What it means |
|---|---|
| GOOD | 5 % wrong pixels or less. It does not mean that all pixels are right |
| ERRORS | More than 5 % wrong pixels, but each pixel has its own 16 bit number c |
| BLOCKS | Many pixels have the same 16 bit number c. More than half of the pixels are wrong |

The words are part of the list of pictures. The program does not calculate them. The test compares them with the
exact set.

| Button | What it does |
|---|---|
| S1 (IRQ) | Other colors. The picture stays, nothing is calculated again |
| S2 (NMI) | The picture stays. Press it again to go on |

If S1 makes a reset, press **U** in the tool one time.

There are two places with 6 pictures each. After the last picture, the program starts again.

## What is special about the 65832 here

| Feature | Use |
|---|---|
| 32 bit registers | One pixel at zoom 16384 is 1/262144 wide. A 32 bit number has 30 bits after the point, a 16 bit number only 14. So 16 x 16 pixels get the same 16 bit number |
| XFE | It changes the size of A from 32 to 16 bits, and back. The program must set C and V before it. The program does this for each pixel |
| 32 bit ADC and SBC | A complete number in one instruction. The left loop uses the same method with 16 bit instructions |
| Flags at 32 bits | C and V say that z is outside of the circle. A compare is necessary only in 3 of 100 passes |
| 32 bit STA to 0x8001 | One store writes the byte and starts the SPI port of the LCD |
| Decimal mode | It counts the different pixels in decimal digits |

**There is no multiplier.** One pass of the loop has 3 squares, and no other product:

- `2 |re im| = re^2 + im^2 - (|re| - |im|)^2`
- A number has 3 digits of 10 or 11 bits (32 bits), or 2 digits of 7 and 8 bits (16 bits).
- `2ab = (a + b)^2 - a^2 - b^2`. So tables of squares and additions are enough.
- Loads from addresses that are not aligned replace most of the shifts.

**The comparison is fair.** Both halves use this method, and both round to the nearest number: the squares and the
number c. The 16 bit square has the smallest possible error, half a step. The 32 bit square rounds its parts, so its
error is less than 4 steps. But a 32 bit step is 65536 times smaller.

## Measured numbers

The clocks come from the simulation of the complete monitor design, from its own counter. The seconds are these
clocks at 27 MHz.

| One pass of the loop | Clocks (mean) |
|---|---|
| 16 bits | 905 |
| 32 bits | 1,466 |

So a 32 bit pass takes 1.62 times as long as a 16 bit pass, not 2 times.

| Place | Zoom | First rough picture, seconds | Complete, seconds | Wrong pixels left | Wrong pixels right |
|---|---|---|---|---|---|
| both | 1 | 0.23 | 5.9 | 24 | 0 |
| first | 8 | 0.13 | 2.2 | 34 | 0 |
| first | 64 | 0.13 | 2.3 | 34 | 0 |
| first | 512 | 0.14 | 3.4 | 187 | 0 |
| first | 4096 | 0.18 | 5.9 | 1,605 | 1 |
| first | 16384 | 0.30 | 13.8 | 2,620 | 11 |
| second | 8 | 0.21 | 6.0 | 85 | 0 |
| second | 64 | 0.14 | 2.9 | 80 | 0 |
| second | 512 | 0.16 | 4.6 | 479 | 0 |
| second | 4096 | 0.22 | 8.8 | 2,081 | 11 |
| second | 8192 | 0.30 | 14.2 | 2,385 | 24 |

- Each half has 3072 pixels. A complete picture stays for 2 to 12 seconds.
- "Wrong" means: not the same number of passes as an exact calculation in Python (120 bits after the point).
- At zoom 16384, 2299 of the wrong pixels on the left are more than 1 pass away. On the right it is 1 pixel.
- At this zoom, the 3072 pixels of the left half have only 15 different numbers c.
- A pixel without an end stops after 128 passes. It is black.

## Test

Run this in this folder. It needs no board. It took 14 minutes with 2 simulations side by side.

    python -B check.py

It needs the same tools as `tangnano20k/tb/run_lcd_tb.py`: OSS CAD Suite, g++ and naken_asm (or `NAKEN_ASM`).

The real PC tool loads the program into the design in Verilator. The test reads the picture for the HDMI encoder and
compares all 6144 pixels with a Python model. The model has its own places, colors, texts and calculation, with the
same number of bits. Before the reset, the test fills the 8 KB RAM with random bytes.
Some jobs use the opposite bytes. So a variable that is not set cannot be right by luck in all jobs.

| Job | What it tests |
|---|---|
| numbers | Both number sizes against the exact set, in Python. The words `GOOD`, `ERRORS`, `BLOCKS` and `SHARP` must be true. `SHARP`: 1 % wrong pixels or less |
| tables | `tables.inc` is the output of `make_tables.py` |
| picture (4 jobs) | All 11 different pictures, also after each rough step. Texts, time to draw (30 seconds or less), time that the picture stays |
| loop | The clocks of one pass, and that the text on the screen gives them |
| buttons | 90 interrupts at different places of the program, with A of 8, 16 and 32 bits. Hold, go on, other colors, the start after the last picture |
| defect (6 jobs) | A lost bit in the 16 bit square, 2 lost bits in the 32 bit square, a variable that is not set (2 jobs), a handler with `lda #`, S1 that does not draw. Each one must be found |

**Not tested:** a real SSD1331 LCD. On the board there was only a look, no test of each pixel.

## Files

| File | What it is |
|---|---|
| `README.md` | This page |
| `mandelbrot.asm` | The program. Its first lines have the method and the memory map |
| `mandelbrot.hex`, `mandelbrot.lst` | Output of naken_asm: the machine code (Intel HEX), and the listing with the address and the bytes of each instruction. Made by [`assemble.py`](../../tangnano20k/tools/assemble.py) |
| `tables.inc` | Tables of squares, colors and the list of pictures. Made by `make_tables.py` |
| `make_tables.py` | Calculates `tables.inc`. Change the places, zooms and colors here. `python -B make_tables.py` writes the file |
| `check.py` | The test. `python -B check.py loop` runs only the jobs with this word |
