# Mandelbrot rotozoomer: a zoom with no end

The color LCD of page 2 (96 x 64 pixels) shows the Mandelbrot set. The picture turns and zooms in, and it
never stops. It shows 30.36 pictures each second, and no screen has parts of two pictures.

**State:** the demo passed in simulation. On 2026-12-26 it ran on the real board (Tang Nano 20K v3923). A person saw it
there: it looks great, and both buttons work.

## What is live, and what is not

| Part | Who does it |
|---|---|
| The Mandelbrot set | **The PC.** The script `make_tables.py` calculated it one time and made a texture (a small picture) |
| Turn and zoom | **The CPU, live**, for each pixel of each picture |

The CPU does **not** calculate the Mandelbrot set here. The demo [`mandelbrot`](../mandelbrot/README.md) does that live, but it
needs seconds for one picture.

## Start it

The design `monitor` must be on the board, **in a version with two pictures** in the color LCD
([Pictures without tearing](../../docs/hdmi-monitor.md#pictures-without-tearing)). Run this in the folder `tangnano20k`:

    python tools/monitor.py ../demos/mandelbrot-rotozoomer/mandelbrot_rotozoomer.asm

1. Press **+** until the tool says `full speed`.
2. Press **P** for page 2.

| Where | What you see |
|---|---|
| COLOR LCD | The set turns and zooms in |
| TEXT LCD | The zoom since the start as a power of 10. It counts. Also the speed and the buttons |
| PROGRAM OUTPUT | 7 lines of explanation, and the same zoom number |

| Button | What it does |
|---|---|
| S1 (IRQ) | Other colors: all, no blue (fire), no red (sea), no green (pink) |
| S2 (NMI) | The picture turns the other way. The zoom always goes in |

If S1 makes a reset, press **U** in the tool one time.

At the start, an old picture of another program can stay on the LCD for a moment. Then the program makes it black.

## Why the zoom has no end

The middle of the picture is the point c = -0.10109636 + 0.95628651 i. It is a special point of the set
(a Misiurewicz point). Deep in the set, the picture around it looks the same again after each **step**:

- a zoom of 1.3283, and
- a turn of 119.55 degrees.

So one step is enough for all zooms. The texture is one step. At its end, the program goes on at its
start, with the turn. Nobody can see this place.

**What is not exact:** "the same again" is exactly true only at an infinite zoom. The texture is the picture at a zoom of
about 100,000 and deeper. This table compares it with the real set. "10^-3" means: 64 pixels of the LCD are 0.001 wide.

| 64 pixels are | Pixels with another color: demo against the set | The same for the set at 10^-100 against the set here |
|---|---|---|
| 10^-1 | 46.2 % | 46.2 % |
| 10^-2 | 24.0 % | 23.4 % |
| 10^-3 | 5.1 % | 2.0 % |
| 10^-6 | 2.3 % | 0.0 % |
| 10^-100 | 2.3 % | 0.0 % |

- "Another color" means: red, green or blue is more than one step of the RRRGGGBB color away.
- The 2.3 % that stay come from the texture: a pixel takes the nearest place in it.
- So the demo does not show the way from the complete set down to this place. It starts deep, and stays right from there on.
- The number of the zoom starts again at 0 after 10^99999.999. That is after more than 6 days.

## What is special about the 65832 here

| 32 bit feature | Use |
|---|---|
| 32 bit ADC | **One ADC does zoom and turn for 2 pixels.** Each half of the register is a place in the texture |
| 32 bit AND | One AND does all edges of the texture for the 2 pixels |
| 32 bit STA to the direct page | One store writes 2 pointers of 16 bits |
| 32 bit STA to 0x8001 | Byte 0 is the pixel. Byte 2 goes to 0x8003 and starts the SPI port |
| Loads from any address | They read the integer part of a number with no shift |
| Decimal mode | One ADC counts the 8 digits of the zoom |

**The trick with one number.** The texture has rows (distance to the middle, logarithmic) and columns (angle). A zoom adds
to the row, a turn adds to the column. The script gives each place one number:

    number = (171 x row + 32 x column) mod 16384      (32 rows, 512 columns)

171 columns are the turn of one step. So the last row goes on at the first row with the right turn, and no
special case is necessary.

**5 textures.** Near the middle, one pixel covers many places of the texture. There the picture would flicker. So the
program uses smaller textures there: 256 x 16, 128 x 8, 64 x 4 and 32 x 2.

**Half a map.** A map has the number for each pixel. The pixel on the other side of the middle has the same distance
and the opposite angle. So the program reads one half of the map forward, then backward.

There is no multiplier and no division.

## Measured numbers

All numbers come from the simulation of the complete monitor design. The clocks are from its own counter.

| What | Number |
|---|---|
| Clocks from pixel to pixel in the loop | 120 (mean). The shortest time is 74, the longest 192 |
| Clocks of work for one picture | 840,899 (mean of 7 pictures), 840,902 (the most) |
| Clocks in 2 screens | 889,200 |
| Free | 5.4 % |
| Pictures each second on the screen | **30.36**, each one stays exactly 2 screens |
| Zoom | x 10 in 5.5 seconds |

A byte on the SPI port needs 19 clocks, so no start is lost.

## Test

Run this in this folder. It needs no board. It took about 3 minutes with 3 simulations side by side.

    python -B check.py

It needs the same tools as `tangnano20k/tb/run_lcd_tb.py`: OSS CAD Suite, g++ and naken_asm (or `NAKEN_ASM`).

The real PC tool loads the program into the design in Verilator. The test compares all 6144 pixels for the HDMI encoder
with a Python model. The model calculates distance and angle, row and column for each pixel. It does not use the one
number, the map or the half turn of the program. It takes the colors of the textures from `make_tables.py`.

Before the reset, the test fills the 8 KB RAM with random bytes, and the LCD has an old picture.

| Job | What it tests |
|---|---|
| tables | The `.inc` files are the output of `make_tables.py` |
| set | The LCD against a direct calculation of the set, for one of 11 pixels. The table above has all pixels |
| start | The old picture goes away. No wrong color comes before the first picture |
| pictures | The first 8 pictures, and the clocks of work. At least 2 % of 2 screens must be free |
| edges (2 jobs) | 12 special numbers for zoom and turn: the edges of the texture and of the number range |
| buttons | S1 and S2 on the pins, in the middle of a picture |
| moments | IRQ and NMI at 21 exact instructions, also with 8 bit A and in decimal mode |
| screens | 48 screens, one after the other, at full speed. Each one must be exactly one picture, and each picture must stay 2 screens |
| speed | More than 100 pictures (5 steps of zoom) without a stop, then a comparison. Also the serial text and the text LCD |
| defect (13 jobs) | Planted faults: old picture not cleared, SPI too slow, no half turn, no wait for the screen, and others. Each one must be found |

**Not tested:**

- On the board: each pixel. There was only a look.
- IRQ and NMI in the first instructions, before the 65832 mode is on.
- The start of the number of the zoom at 0 again is tested, but not a run of 6 days.

## Files

| File | What it is |
|---|---|
| `README.md` | This page |
| `mandelbrot_rotozoomer.asm` | The program. Its first lines explain the method and have the memory map |
| `mandelbrot_rotozoomer.hex`, `mandelbrot_rotozoomer.lst` | Output of naken_asm: the machine code (Intel HEX), and the listing with the address and the bytes of each instruction. Made by [`assemble.py`](../../tangnano20k/tools/assemble.py) |
| `texture.inc` | The large texture: 32 rows of 512 columns, one byte each. Made by `make_tables.py` |
| `tables.inc` | The 4 small textures, the map, the list of the runs, and the numbers for the movement. Made by `make_tables.py` |
| `make_tables.py` | Calculates the set, and makes the textures and the tables. `python -B make_tables.py` writes both files. With a file name, it also saves the large texture as a PPM picture |
| `check.py` | The test |
