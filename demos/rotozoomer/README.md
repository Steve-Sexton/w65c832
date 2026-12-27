# Rotozoomer

A picture turns and zooms on the color LCD of page 2 (96 x 64 pixels). It shows the text `W65C832` on a
blue board. It never stops. The LCD shows 30.36 pictures each second, and no screen has parts of two pictures.

**State:** the demo passed in simulation. On 2026-12-26 it ran on the real board (Tang Nano 20K v3923) with
30.3 pictures each second, and a person saw it there: it looks good. The version before it had only one
picture in the LCD (remap 0x32), and the picture tore.

## Start it

The design `monitor` must be on the board, **in a version with two pictures** in the color LCD
([Pictures without tearing](../../docs/hdmi-monitor.md#pictures-without-tearing)). With an older version the
picture has wrong colors. Run this in the folder `tangnano20k`:

    python tools/monitor.py ../demos/rotozoomer/rotozoomer.asm

1. Press **+** until the tool says `full speed`.
2. Press **P** for page 2.

| Where | What you see |
|---|---|
| COLOR LCD | The picture turns, zooms and moves |
| PROGRAM OUTPUT | 6 lines of explanation, and the number of the frame. It counts |
| TEXT LCD | Name, size, speed, buttons |

| Button | What it does |
|---|---|
| S1 (IRQ) | Other colors: normal, more blue, more red, more green |
| S2 (NMI) | The picture turns the other way |

If S1 makes a reset, press **U** in the tool one time.

## What is special about the 65832 here

| 32 bit feature | Use |
|---|---|
| 32 bit ADC | One register holds the two coordinates of a pixel: 8 bits and an 8 bit fraction for across (U), 6 bits and an 8 bit fraction for down (V). So **one ADC** moves across and down together. With 16 bit registers this needs 2 ADC |
| 32 bit AND | The picture starts again at its edges. Across, the register does this alone. Down, one AND does it |
| 32 bit STA to 0x8001 | Byte 0 is the pixel. Byte 2 goes to 0x8003 and starts the SPI port. One instruction does both |
| 32 bit X | It holds the start of the line, U and V. TXA brings it back for each pixel |
| 32 bit MVN | One pixel of code is copied 95 times by one instruction |
| Decimal mode | One ADC counts 8 decimal digits |

Two more tricks:

- **The program writes its own loop.** The code for a line is 96 copies of 26 bytes in RAM, with no branch.
  Before each frame, the program writes the steps for this angle and zoom into the 96 ADC.
- **Stores that overlap.** The top byte of U and the line number of V make the address in the texture. Two 32 bit
  stores put them side by side. So no shift is necessary.

**The fractions have 8 bits.** A place in the texture is never more than 1/128 of a texture pixel away, across or down, from the
place with 32 bit coordinates. In 400 frames this changed 0.07 % of the pixels, and 22 of 6144 in the worst frame.

**Three pixels have a wrong color. This is not a fault.** The program must start at 0x4000, and the texture
is there too. So the first 3 pixels of the texture, at its top left corner, are the jump to the program.

There is no multiplier and no division. Sine, cosine and zoom come from tables. Two short
multiplications (10 steps of shift and add) are enough for a frame.

## No tearing

The LCD has two pictures (remap 0xF2). The program fills one of them while the screen shows the other one:

1. It sends 6144 pixels.
2. It calculates the steps of the next frame.
3. It waits until the picture is on the screen. Then it sends the next one.

A new picture can come only at the start of a new screen, each 444,600 clocks (1440 x 741 dots at 64.8 MHz,
16.47 ms). So a frame must fit in a whole number of screens. This one fits in 2.

## Measured numbers

All numbers come from the simulation of the complete monitor design. The clocks are from its own counter.

| What | Before, one picture | Now, two pictures |
|---|---|---|
| Clocks from pixel to pixel in a line | 147 | 126 |
| Clocks of work for one frame | 943,216 | 819,796 (mean of 7 frames), 819,893 (the most in 19 frames, 12 of them at special angles) |
| Clocks in 2 screens | | 889,200 |
| Free | | 7.8 % |
| Pictures each second on the screen | 28.63, with tearing | **30.36**, each one stays exactly 2 screens |

The old program needs more than 2 screens for a frame. With the wait it would show only 20 pictures each second
(calculated).

**No pixel is lost.** A start of the SPI port is lost while a byte is sent. The next start comes 126 clocks
later. So the program does not wait and does not ask. The test compares complete pictures.

| SPI divider | Clocks for one byte, measured with `src/spi.v` alone | Result |
|---|---|---|
| 0 (the demo uses this) | 19 | No start is lost |
| 1 | 73 to 76 | No start is lost |
| 2 | 145 to 152 | Starts are lost, and the test finds it |
| 3 | 289 to 304 | Starts are lost |

## Test

Run this in this folder. It needs no board. It took about 3 minutes with 3 simulations side by side.

    python -B check.py

It needs the same tools as `tangnano20k/tb/run_lcd_tb.py`: OSS CAD Suite, g++ and naken_asm (or `NAKEN_ASM`).

The real PC tool loads the program into the design in Verilator. The test stops the CPU after a frame. Then it
compares the picture for the HDMI encoder with a Python model that uses the same numbers. All 6144 pixels
and the variables must be the same.

Before the reset, the test fills the 8 KB RAM with random bytes. So it finds a variable that the program does
not set.

| Job | What it tests |
|---|---|
| tables | The `.inc` files are the output of `make_tables.py` |
| frames | The first 8 frames, and the clocks of work for a frame. At least 0.5 % of 2 screens must be free. The serial text must have the right number |
| angles (2 jobs) | 12 angles, zoom from 0.50 to 2.50, and the ends of the number range |
| buttons | S1 and S2 on the pins, in the middle of a frame |
| screens | 48 screens, one after the other, at full speed. Each one must be exactly one frame, and each frame must stay 2 screens |
| speed | More than 100 frames without a stop, then a comparison. Also the serial text and the text LCD, with the pictures each second |
| defect (9 jobs) | SPI too slow (divider 2), a step with no fraction, stores in the wrong order, a wrong AND, a missing start, a variable that is not set, no wait for the screen, the mode with one picture (0x32), too much work for 2 screens. Each one must be found |

**Not tested:**

- On the board: each pixel. There was only a look and a measurement of the speed.
- A real SSD1331 LCD. It does not have the mode with two pictures.
- The wait for the last byte of a frame (`last_pixel`). The program needs it only as a rule: it calculates the
  next steps first, and that takes much longer than a byte. So a version without this wait does the same, and
  no test can find it.

## Files

| File | What it is |
|---|---|
| `README.md` | This page |
| `rotozoomer.asm` | The program. Its first lines have the memory map |
| `rotozoomer.hex`, `rotozoomer.lst` | Output of naken_asm: the machine code (Intel HEX), and the listing with the address and the bytes of each instruction. Made by [`assemble.py`](../../tangnano20k/tools/assemble.py) |
| `texture.inc` | The texture: 256 x 64 pixels, one byte each. Made by `make_tables.py` |
| `tables.inc` | Sine and zoom tables. Made by `make_tables.py` |
| `make_tables.py` | Draws the texture and calculates the tables. `python -B make_tables.py` writes both files. With a file name, it also saves the texture as a PPM picture |
| `check.py` | The test |
