# Cube and ring: the first program for the math unit

A wire cube turns around 3 axes, with perspective, on the color LCD of page 2 (96 x 64 pixels). S2 changes it to a ring of 512 points.
No screen has parts of two pictures.

The math unit at 0x8030 does the math. S1 gives the math to the CPU, so you can compare both.

**State:** all jobs with the unit passed in simulation. The complete test did not run to its end in this version: the jobs of the CPU version and
most planted faults are missing. They passed in the version before the unit. On 2026-12-26 this program ran on the real board (Tang Nano 20K v3923),
and the pictures each second were measured there. **No person has judged the picture yet.**

## Start it

The design `monitor` must be on the board, **in a version with two pictures** in the color LCD
([Pictures without tearing](../../docs/hdmi-monitor.md#pictures-without-tearing)). Run this in the folder `tangnano20k`:

    python tools/monitor.py ../demos/cube/cube.asm

1. Press **+** until the tool says `full speed`.
2. Press **P** for page 2.

| Where | What you see |
|---|---|
| COLOR LCD | The cube in blue and white, or the ring in red and yellow. A bright color is near, a dark one is far away |
| TEXT LCD | The object, its pictures each second, who does the math, the buttons |
| PROGRAM OUTPUT | 8 lines of explanation, with the clocks for the math |

| Button | What it does |
|---|---|
| S1 (IRQ) | Math unit or CPU. The program starts with the unit if it is there. In a design without the unit it starts with the CPU, and S1 gives `NO MATH UNIT: CPU` |
| S2 (NMI) | Cube or ring |

If S1 makes a reset, press **U** in the tool one time.

## Measured numbers: CPU against unit

The CPU has 27 MHz, and one screen has 444,600 clocks.

| | CPU | **Math unit** | Where measured |
|---|---|---|---|
| Math for the cube, clocks | 25,043 | **5,968** | Simulation |
| Math for the ring, clocks | 551,759 | **291,736** | Simulation |
| Cube, pictures each second | 60.7 | **60.7** | Real board |
| Ring, pictures each second | 30.2 | **42.6** | Real board, 25 seconds from the same angles |

- **The unit makes the math of the ring 1.9 times as fast.** The ring then shows 1.4 times as many pictures.
- **The cube does not get faster.** It already has a new picture on each screen.
- With the unit, a picture of the ring stays 1 or 2 screens. With the CPU, it stays 2 or 3.

The other work is the same for both. These clocks are from the simulation with the CPU version:

| Clocks for one picture | Cube, 8 points | Ring, 512 points |
|---|---|---|
| Drawing in RAM | 54,200 | 132,800 |
| Sending the picture, and the rest | 188,900 | 209,800 |

## How the program uses the unit

The routine is `transform_unit` in `cube.asm`.

1. It writes the 3 angles and starts the library program `rot`. This makes the matrix.
2. It writes the move (the distance 2.375), the size 64 and the center of the picture.
3. It sets the automatic start: the third number of a point starts the library program `project`.
4. For each point it reads column, row and depth. The first read waits until `project` ends.
5. It writes the next point immediately. **The unit works on the next point while the CPU stores this one.**

- After the last point, the unit gets one more point. Nobody reads its result.
- The points are 16 bit numbers. One read of 32 bits gives a number in the format 16.16, after an AND.
- The program reads the ID at 0x803F one time, at the start. 0x31 means that the unit is there.
- Without the unit, a read of 0x803F gives the byte of the last I/O read again. So the program first reads 0x8005. That register has only
  3 bits, so the byte cannot be 0x31.

## The CPU version has no multiplication

The 65832 has no multiplier in this design. A normal multiplication with shift and add is slow. So the CPU version does not multiply at all:

| Step | The trick |
|---|---|
| Matrix from 3 angles | sin a x cos b = half of sin(a+b) + sin(a-b). So all 9 numbers are sums of sines from a table |
| Turn of a point | Each coordinate has 4 digits, and a digit is -3, -1, 1 or 3. One digit of x, y and z together has 64 cases. Before the points, the program adds these 64 sums for each row of the matrix. Then a point needs 4 lookups, 3 additions and 3 double shifts for a row |
| Perspective | A division is a subtraction of logarithms. One table gives the logarithm, one gives the pixel |

**This is the fair partner for the unit, and it uses its freedom:**

| | CPU version | Math unit |
|---|---|---|
| Points | Only odd numbers from -255 to 255, prepared by the PC as digits | Any 16 bit numbers here. The unit takes 32 bits |
| Angles | 4096 steps for a turn | 32 bit numbers |
| RAM for the math | 848 bytes | None |
| Program memory: tables | 15.7 KB | Only the colors |
| Program memory: 520 points | 8.3 KB, as digits | 3.1 KB |

**The same places as the unit.** The formula is the one of `rot` and `project`: column = 48 + 64 x / z and row = 32 + 64 y / z.
Against floating point, the CPU version is never more than 1 pixel away. 98 % of the numbers are in the same pixel. The others are in the next pixel,
and there the exact place is 0.11 pixel or less from the border.
A direct comparison of both on the real board, 3 random sets of angles for each object: at most 1 pixel apart. For the
ring, 95 to 97 % of the places were equal, for the cube 7 or 8 of 8.

## What is special about the 65832 here

| 32 bit feature | Use |
|---|---|
| 32 bit ADC | One addition for a row and a digit, with 18 bits after the point |
| 32 bit LDA | One load looks at 4 pixels of the picture in RAM. Most of them are black, and then the program sends 4 black pixels at once |
| 32 bit STY to 0x8003 | It starts a black pixel, and it takes 22 clocks. The SPI port needs 19. So no wait is necessary |
| Loads from any address | They read bits 31:16 of a number with no shift |
| 32 bit INC in the handlers | One instruction counts a button, and it changes no register |

**The picture**

- The program makes the picture in RAM, only the columns 16 to 79. The objects never leave them.
- A nearer color is always a larger number, and a pixel keeps the larger one. So near things cover far things, with no sort.
- After it sends 4 pixels, it makes them black again. So there is no extra loop that clears the picture.

## Memory

| What | Bytes |
|---|---|
| RAM: picture | 4,096 |
| RAM: places of the points | 2,084 |
| RAM: sums for the turn | 768 |
| RAM: variables, sines, stack | 512 |
| Program and text | 3,727 |
| Points as digits, and lines | 8,416 |
| Points as 16 bit numbers | 3,122 |
| Tables | 15,695 |

## Test

Run this in this folder. It needs no board. It runs 2 simulations at the same time. **The complete test did not run to its end yet in this version.**
Run it before you change the program.

    python -B check.py

It needs the same tools as `tangnano20k/tb/run_lcd_tb.py`: OSS CAD Suite, g++ and naken_asm (or `NAKEN_ASM`).

The real PC tool loads the program into the design in Verilator. The test compares all 6144 pixels for the HDMI encoder, the places in RAM and
the variables with a Python model. The model draws a line from its formula, not step by step.
The test reads the places of the unit from RAM. It compares them with floating point, and it makes the expected picture from them.
The jobs without the word `unit` give the math to the CPU.
Before the reset, the test fills the 8 KB RAM with random bytes, and the LCD has an old picture.

| Job | What it tests |
|---|---|
| tables | The `.inc` files are the output of `make_tables.py`. The digits give the right points |
| places | The numbers of the CPU version against floating point: the cube at all 4096 angles of the program, the ring at 256 of them, both at 400 random angles. All places are on the screen |
| start | The old picture goes away, all is black, then the first picture comes. No wrong color comes between |
| pictures | The first pictures of both objects, and the clocks |
| angles (2 jobs), angles with unit (2 jobs) | 12 special angle sets (quarter turns, ends of the number range), and random ones. A place of the unit can be 1 pixel away from floating point, and a depth 2 / 1024 |
| buttons | S1 and S2 on the pins at full speed, and all texts of the text LCD |
| moments (2 jobs) | IRQ and NMI at 40 exact instructions: in the math, in the drawing, between two pixels, with 8 and 32 bit A |
| moments with unit (2 jobs) | S1 changes the method, and S2 the object, at bad moments: while the program sends a point, and while the unit works |
| unit (2 jobs) | The texts at the start and after S1, with the unit and without it. For "without", the program looks for the ID at an address that has no register |
| screens (4 jobs) | Each screen at full speed is exactly one picture. Pictures each second for both objects, and for the ring with the unit. S2 in the middle of the run |
| speed (2 jobs) | CPU and unit. Both objects without a stop, then a comparison. The numbers in the texts are right |
| defect (18 jobs) | Planted faults: old picture not cleared, wrong sign in the matrix, a digit is missing, no wait for the screen, a wrong distance and a wrong center for the unit, and others. Each one must be found |

**Not tested:**

- On the board: no person has judged the picture yet.
- A reset while the unit calculates.
- A real design without the unit: the test only changes the address of the ID.
- IRQ and NMI in the first instructions, before the 65832 mode is on.

## Files

| File | What it is |
|---|---|
| `README.md` | This page |
| `cube.asm` | The program. Its first lines explain the method and have the memory map |
| `cube.hex`, `cube.lst` | Output of naken_asm: the machine code (Intel HEX), and the listing with the address and the bytes of each instruction. Made by [`assemble.py`](../../tangnano20k/tools/assemble.py) |
| `points.inc` | The points of the cube and the ring as digits, and the 12 lines of the cube. Made by `make_tables.py` |
| `points_16.inc` | The same points as 16 bit numbers x, y, z, for the math unit. Made by `make_tables.py` |
| `tables.inc` | Sine, logarithm and pixel tables, colors, and the numbers of the camera. Made by `make_tables.py` |
| `make_tables.py` | The shape of the objects, and all tables. `python -B make_tables.py` writes the three `.inc` files |
| `check.py` | The test |
