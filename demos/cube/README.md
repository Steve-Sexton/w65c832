# Cube and ring: the CPU alone against the math unit

**Short answer:** with the math unit you see 2.1 times as many pictures. The objects then turn 2.1 times as fast.

| Pictures each second, on the real board | CPU alone | **Math unit** | Factor |
|---|---|---|---|
| Cube, 1016 points | 29.1 | **60.7** | 2.09 |
| Ring, 1024 points | 28.9 | **60.7** | 2.10 |

A cube and a ring turn around 3 axes, with perspective, on the color LCD of page 2 (96 x 64 pixels). Both are made of points.
Both methods make the same picture from the same points. No screen has parts of two pictures.

**State:** all tests passed in simulation. **On 2026-12-26 the user looked at it on the real board** (Tang Nano 20K v3923), and it was good:
the picture, the visible change of the speed, S1 and S2 by hand, and the text LCD.
The numbers above were measured there too. Each one is from 15 seconds, from the angles 0, 0, 0.
After that, only the numbers in the texts changed (29 and 61, before 28 and 60), the bar for the CPU by one character, and the time
until the change of the method with the CPU, from 114 to 116 pictures. This last version ran on the board too: the same speed, and the
text LCD shows 29 and 61.

## Start it

The design `monitor` must be on the board, **in a version with two pictures** in the color LCD
([Pictures without tearing](../../docs/hdmi-monitor.md#pictures-without-tearing)). Run this in the folder `tangnano20k`:

    python tools/monitor.py ../demos/cube/cube.asm

1. Press **+** until the tool says `full speed`.
2. Press **P** for page 2.
3. **Wait and look.** Each 4 seconds the method changes. The object turns fast with the unit, and slowly with the CPU.

| Where | What you see |
|---|---|
| COLOR LCD | The cube in blue and white, or the ring in red and yellow. A bright color is near, a dark one is far away |
| TEXT LCD | The object, the method with its pictures each second, a bar for the speed, the buttons |
| PROGRAM OUTPUT | 7 lines of explanation, with the clocks |

| Button | What it does |
|---|---|
| S1 (IRQ) | The other method. After the first press, the method does not change alone any more |
| S2 (NMI) | Cube or ring |

- The text LCD shows fixed numbers, rounded: 29 and 61. The CPU has no clock to measure them. The test measures them again: with the CPU
  for 4 seconds from the angles 0, 0, 0.
- Without the unit in the design, the text LCD shows `NO UNIT: CPU` after S1. The method then does not change alone.
- If S1 makes a reset, press **U** in the tool one time.

## Where the time goes

Clocks for one picture, from the simulation. The CPU has 27 MHz, and one screen has 444,600 clocks.

| | Cube, CPU | Cube, unit | Ring, CPU | Ring, unit |
|---|---|---|---|---|
| Math and drawing | 765,400 | **222,400** | 770,200 | **224,200** |
| Sending the picture, and the rest | 160,700 to 174,000 | 160,700 to 174,000 | 163,600 to 188,900 | 163,600 to 188,900 |
| All, the most in the test | 939,600 | **395,500** | 959,100 | **410,900** |

- **Math and drawing are 3.4 times as fast with the unit.** The drawing is in this number, because both methods draw a point
  as soon as they know its place.
- The complete picture is only 2.1 times as fast, for two reasons. Sending takes the same time for both. And the screen does
  not show more than 60.7 pictures each second, so the unit waits for it.
- With the unit, each picture stays exactly 1 screen. With the CPU, it stays 2 or 3.

**Before this version** the cube had 8 points and 12 lines, and the ring had 512 points:

| Pictures each second | CPU alone | Math unit |
|---|---|---|
| Cube | 60.7 | 60.7 |
| Ring | 30.2 | 42.6 |

So nobody could see a difference for the cube, and only a small one for the ring.

## How the program uses the unit

The routine is `draw_unit` in `cube.asm`. The program of the unit is [`turn.math`](turn.math). The CPU loads it one time, at the start.

1. For each picture, the CPU writes the 3 angles. `rot` of the library makes the matrix. `prepare` makes the other numbers.
2. For each point, the CPU writes **one** number of 32 bits. This write also starts the program `point` (automatic start).
3. `point` does all the work: it finds x, y and z, turns them, and divides by the depth. It needs 181 clocks.
4. The CPU reads **one** number of 32 bits: the place in the picture and the number of the color.
5. **While the CPU draws this point, the unit works on the next one.**

The version before used `project` of the library. It moved 6 numbers for each point, and it needed 570 clocks for each point. Now it is 219, with the drawing.

- `point` divides with multiplications, as `project` does. It knows that the depth is from 1.37 to 3.38, so it needs fewer steps.
- The program reads the ID at 0x803F one time, at the start. 0x31 means that the unit is there.
- Without the unit, a read of 0x803F gives the byte of the last I/O read again. So the program first reads 0x8005. That register has only
  3 bits, so the byte cannot be 0x31.

## The CPU version has no multiplication

The 65832 has no multiplier in this design. A normal multiplication with shift and add is slow. So the CPU version (`draw_cpu`) does not multiply at all:

| Step | The trick |
|---|---|
| Matrix from 3 angles | sin a x cos b = half of sin(a+b) + sin(a-b). So all 9 numbers are sums of sines from a table |
| Turn of a point | Each coordinate has 4 digits, and a digit is -3, -1, 1 or 3. One digit of x, y and z together has 64 cases. Before the points, the program adds these 64 sums for each digit. Then a point needs only 4 loads for the depth |
| Column and row | Both are in one number of 32 bits. So 4 loads and 3 additions give both |
| Perspective | A division is a subtraction of logarithms. One table gives the logarithm, one gives the place in the picture |

**Is it a fair partner?** It is not slow on purpose. It needs about 750 clocks for each point, with the drawing. The version before
needed 1,340. A better idea can still make it faster.

| | CPU version | Math unit |
|---|---|---|
| Points | Only odd numbers from -255 to 255. **The same 4 bytes for both** | |
| Angles | 4096 steps for a turn | 32 bit numbers |
| RAM for the math | 2.2 KB | None |
| Tables for the math | 19.5 KB | None |

**The same places.** The formula is column = 48 + 64 x / z and row = 32 + 64 y / z. Against floating point:

| | CPU version | Math unit |
|---|---|---|
| Numbers in the same pixel | 97.8 % | 99.9 % |
| The others are in the next pixel. The exact place is so near to the border | 0.14 pixel or less, in 8,096 sets of angles | 0.02 pixel or less |

## What is special about the 65832 here

| 32 bit feature | Use |
|---|---|
| 32 bit STA and LDX at 0x8030 | One instruction sends a complete point, one gets a complete result |
| 32 bit ADC | One addition for column and row together |
| 32 bit LDA | One load looks at 4 pixels of the picture in RAM. Most of them are black, and then the program sends 4 black pixels at once |
| 32 bit STY to 0x8003 | It starts a black pixel, and it takes 22 clocks. The SPI port needs 19. So no wait is necessary |
| Loads from any address | A load at T+3 gives byte 3 of T, with no shift |
| 32 bit INC in the handlers | One instruction counts a button, and it changes no register |

**The picture**

- The program makes the picture in RAM, only the columns 16 to 79. The objects never leave them.
- It sends only these columns. The LCD keeps the others black.
- A nearer color is always a larger number, and a pixel keeps the larger one. So near things cover far things, with no sort.
- After it sends 4 pixels, it makes them black again. So there is no extra loop that clears the picture.

## Memory

| What | Bytes |
|---|---|
| RAM: picture | 4,096 |
| RAM: sums for the turn (CPU version) | 2,048 |
| RAM: variables, sines, matrix, stack | 512 |
| Points: 4 bytes for each, and a 0 behind each object | 8,168 |
| Program, text, and the program of the unit | 3,541 |
| Tables | 19,776 |

Free: 577 bytes at 0x4000 and 670 bytes at 0xC000. So more points do not fit.

## Test

Run this in this folder. It needs no board. It runs 3 simulations at the same time and takes about 6 minutes.

    python -B check.py

It needs the same tools as `tangnano20k/tb/run_lcd_tb.py`: OSS CAD Suite, g++ and naken_asm (or `NAKEN_ASM`).

The real PC tool loads the program into the design in Verilator. The test compares all 6144 pixels for the HDMI encoder and
the variables with a Python model. For the unit, the model runs `turn.math` bit by bit, and each place is compared with floating point.
Before the reset, the test fills the 8 KB RAM with random bytes, and the LCD has an old picture.

| Job | What it tests |
|---|---|
| tables | The `.inc` files are the output of their tools. The bytes give the right points |
| places | Both methods against floating point, 80 sets of angles. All places are in the picture |
| screens (4 jobs) | Each screen at full speed is exactly one picture, for both objects and both methods |
| angles | 11 special angle sets (quarter turns, ends of the number range), and 21 random ones. The clocks |
| moments (2 jobs) | IRQ and NMI at exact instructions: while the unit works, with 8 and 32 bit registers, between two pixels |
| auto | The method changes alone, and not after S1 |
| speed (4 jobs) | The pictures each second at full speed, from the angles 0, 0, 0. The text LCD shows this number, rounded |
| clocks | The clocks in the serial text are right. A black pixel has enough time |
| start | The old picture goes away, all is black, then the first picture comes. No wrong color comes between |
| buttons | S1 and S2 on the pins at full speed |
| no unit | The program looks for the ID at an address that has no register. Then the CPU does the math |
| reset | 3 resets while the unit works |
| defect (23 jobs) | Planted faults in both programs. For the unit: a wrong center, a wrong sign, a missing digit, a wrong depth, only one step of the division, a point that comes too early, no last point. Each one must be found |

**Not tested:**

- On the board: the last change of the numbers in the texts.
- A real design without the unit: the test only changes the address of the ID.
- IRQ and NMI in the first instructions, before the 65832 mode is on.
- The 4 seconds as one complete run. The test checks the number of pictures and their speed.

## Files

| File | What it is |
|---|---|
| `README.md` | This page |
| `cube.asm` | The program. Its first lines explain both methods and have the memory map |
| `cube.hex`, `cube.lst` | Output of naken_asm: the machine code (Intel HEX), and the listing with the address and the bytes of each instruction. Made by [`assemble.py`](../../tangnano20k/tools/assemble.py) |
| `turn.math` | The program of the math unit: `prepare` for each picture, `point` for each point |
| `turn.hex`, `turn.lst`, `turn.inc` | Output of [`math_asm.py`](../../tangnano20k/tools/math_asm.py): the words, the listing, and the bytes that `cube.asm` loads into the unit |
| `points.inc` | The points of the cube and the ring, and the tables for the sine and the depth. Made by `make_tables.py` |
| `tables.inc` | The tables for logarithm, places and colors, and the numbers of the camera. Made by `make_tables.py` |
| `make_tables.py` | The shape of the objects, and all tables. `python -B make_tables.py` writes the two `.inc` files |
| `check.py` | The test |

After a change of `turn.math`: `python tools/math_asm.py ../demos/cube/turn.math`, then `python tools/assemble.py ../demos/cube`, both in
the folder `tangnano20k`.
