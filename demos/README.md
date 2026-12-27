# demos

Programs that show what the W65C832 can do. All but `prime` run on the `monitor` design of the Tang Nano 20K, on page 2 of the
HDMI screen. The two LCDs are a part of that screen: you need no other parts. `prime` has its own FPGA build and shows text on the PC.

[Up](../README.md)

| Demo | What you see | What it shows |
|---|---|---|
| [`cube`](cube/README.md) | A cube and a ring, each of about 1000 points, turn around 3 axes. With the math unit you see 60.7 pictures each second, with the CPU alone 29. The method changes each 4 seconds, or with S1. S2 changes the object. No tearing | What the math unit brings for 3D math: 2.1 times as many pictures, against a CPU without a multiplier |
| [`fibonacci`](fibonacci/README.md) | A decimal number grows from 1 digit to 576 digits | One 32 bit addition in decimal mode adds 8 digits. No multiplier, no conversion |
| [`life`](life/README.md) | The number 65832 breaks up and starts to live: Conway's Game of Life, about 60 generations each second | One 32 bit register holds 32 cells, and the program calculates all 32 together |
| [`mandelbrot`](mandelbrot/README.md) | A zoom into the Mandelbrot set, two times side by side. With 16 bits the picture becomes blocks, with 32 bits it stays sharp up to zoom 16384 | 32 bit numbers have enough steps for a deep zoom. No multiplier is used |
| [`mandelbrot-rotozoomer`](mandelbrot-rotozoomer/README.md) | The Mandelbrot set turns and zooms in, and it never stops. 30 pictures each second, with no tearing | One 32 bit addition does zoom and turn for 2 pixels. A PC made the texture, the CPU does the movement live |
| [`prime`](prime/README.md) | Text on the PC: 2^521 - 1, a number with 157 digits, is prime. The color LED is green for prime | 32 bit registers and the hardware multiplier at 67.5 MHz: 0.234 s in simulation. With 16 bit registers it takes 1.48 times as long |
| [`race`](race/README.md) | Three lanes do the same job with 8, 16 and 32 bit code. The 32 bit lane is first | 32 bit code is 2.58 times as fast as 8 bit code here, and why it is not 4 times |
| [`rotozoomer`](rotozoomer/README.md) | The text W65C832 turns, zooms and moves, 30 pictures each second, with no tearing | One 32 bit register holds both coordinates of a pixel, so one 32 bit addition moves across and down |
| [`sha256`](sha256/README.md) | You type a line. After each key the CPU draws its 256 bits. One changed letter changes the whole picture | Each word of SHA-256 fits in the 32 bit A. The 32 bit additions are 3.01 times as fast as with 8 bits |
| [`three-cpus`](three-cpus/README.md) | A 6502, a 65816 and a 65832 task take turns. S1 gives the CPU to the next one | One kernel for all three modes, with XFE |

## Start a demo of the monitor design

1. Build and load the design `monitor`. [HDMI monitor](../docs/hdmi-monitor.md) says how, and what the PC needs.
2. In the folder `tangnano20k`: `python tools/monitor.py ../demos/race/race.asm`
3. Press **+** until the tool says `full speed`. At the start speed of 5 instructions each second a demo looks dead.
4. Press **P** for page 2.

[`prime`](prime/README.md) has its own steps.

## The output of naken_asm

Each folder also has the machine code (`.hex`) and the listing (`.lst`) of its program. After a change of a program
or of an `.inc` file, run [`assemble.py`](../tangnano20k/tools/assemble.py) in the folder `tangnano20k` and commit the
new files with the change:

    python tools/assemble.py ../demos

The PC tool does not read these files. It assembles the `.asm` for each load, so the board always gets the present program.

## Test a demo

Each folder has a `check.py`. It loads the demo into the simulated board and compares the result with a Python model. It also
plants faults in a copy and must find them. The test starts with an old picture in the color LCD, as on a real board: a reset
does not clear it, so each demo must do that (not `prime`: it has no color LCD). It needs the tools of [the monitor tests](../docs/testing.md#hdmi-monitor).

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
