# Rotozoomer

A picture turns and zooms on the color LCD of page 2 (96 x 64 pixels). It shows the text `W65C832` on a
blue board. It never stops.

**State:** the demo passed in simulation and did not run on the real board yet.

## Start it

The design `monitor` must be on the board. Run this in the folder `tangnano20k`:

    python tools/monitor.py ../demos/rotozoomer/rotozoomer.asm

1. Press **+** until the tool says `full speed`.
2. Press **P** for page 2.

| Where | What you see |
|---|---|
| COLOR LCD | The picture turns, zooms and moves |
| PROGRAM OUTPUT | 5 lines of explanation, and the number of the frame. It counts |
| TEXT LCD | Name, size, speed, buttons |

| Button | What it does |
|---|---|
| S1 (IRQ) | Other colors: normal, more blue, more red, more green |
| S2 (NMI) | The picture turns the other way |

If S1 makes a reset, press **U** in the tool one time.

## What is special about the 65832 here

| 32 bit feature | Use |
|---|---|
| 32 bit ADC | Each coordinate is a 16.16 number in one register. One ADC with a 32 bit operand gives the coordinate of a pixel. So a pixel needs only 2 ADC |
| 32 bit registers | The integer part, 0 to 65535, is the complete texture. When the register starts again at 0, the picture does too. No mask is necessary |
| 32 bit STA to 0x8001 | Byte 0 is the pixel. Byte 2 goes to 0x8003 and starts the SPI port. One instruction does both |
| 32 bit X and Y | They hold the start of the line, U and V. TXA and TYA bring it back for each pixel |
| 32 bit MVN | One pixel of code is copied 95 times by one instruction |
| Decimal mode | One ADC counts 8 decimal digits |

Two more tricks:

- **The program writes its own loop.** The code for a line is 96 copies of 31 bytes in RAM, with no branch.
  Before each frame, the program writes the steps for this angle and zoom into the 192 ADC.
- **Stores that overlap.** The top byte of U and the top byte of V make the address in the texture. Two 32 bit
  stores put them side by side. So no shift by 24 bits is necessary.

**Three pixels have a wrong color. This is not a fault.** The program must start at 0x4000, and the texture
is there too. So the first 3 pixels of the texture, at its top left corner, are the jump to the program.

There is no multiplier and no division. Sine, cosine and zoom come from tables. Two short
multiplications (10 steps of shift and add) are enough for a frame.

## Measured numbers

All numbers come from the simulation of the complete monitor design. The clocks are from its own counter.

| What | Number |
|---|---|
| Clocks from pixel to pixel in a line | 147 |
| Clocks for one frame | 943,216 (mean of 107 frames without a stop) |
| Frames each second at 27 MHz | 28.63 |

**No pixel is lost.** A start of the SPI port is lost while a byte is sent. The next start comes 147 clocks
later. So the program does not wait and does not ask. The test compares complete pictures.

| SPI divider | Clocks for one byte, measured with `src/spi.v` alone | Result |
|---|---|---|
| 0 (the demo uses this) | 19 | No start is lost |
| 1 | 73 to 76 | No start is lost |
| 2 | 145 to 152 | Starts are lost, and the test finds it |
| 3 | 289 to 304 | Starts are lost, and the test finds it |

## Test

Run this in this folder. It needs no board. It took less than 2 minutes with 3 simulations side by side.

    python -B check.py

It needs the same tools as `tangnano20k/tb/run_lcd_tb.py`: OSS CAD Suite, g++ and naken_asm (or `NAKEN_ASM`).

The real PC tool loads the program into the design in Verilator. The test stops the CPU after a frame. Then it
compares the picture for the HDMI encoder with a Python model that uses the same 16.16 numbers. All 6144 pixels
and the variables must be the same.

Before the reset, the test fills the 8 KB RAM with random bytes. So it finds a variable that the program does
not set.

| Job | What it tests |
|---|---|
| tables | The `.inc` files are the output of `make_tables.py` |
| frames | The first 8 frames, and the clocks |
| angles (2 jobs) | 12 angles, zoom from 0.50 to 2.50, and the ends of the number range |
| buttons | S1 and S2 on the pins, in the middle of a frame |
| speed | More than 100 frames without a stop, then a comparison. Also the serial text and the text LCD |
| defect (5 jobs) | SPI too slow (divider 2), a step with no fraction, stores in the wrong order, a missing start, a variable that is not set. Each one must be found |

**Not tested:** the real board, a real SSD1331 LCD, and how the picture looks while it changes. The LCD shows
each pixel at once, so a frame on the screen can have a part of the frame before it.

## Files

| File | What it is |
|---|---|
| `README.md` | This page |
| `rotozoomer.asm` | The program. Its first lines have the memory map |
| `texture.inc` | The texture: 256 x 64 pixels, one byte each. Made by `make_tables.py` |
| `tables.inc` | Sine and zoom tables. Made by `make_tables.py` |
| `make_tables.py` | Draws the texture and calculates the tables. `python -B make_tables.py` writes both files. With a file name, it also saves the texture as a PPM picture |
| `check.py` | The test |
