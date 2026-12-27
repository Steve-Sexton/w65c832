# Prime test of 2^521 - 1

[Up](../README.md)

The CPU shows that a number with 157 digits is prime. It needs 0.234 seconds. Then it tests 2^523 - 1 and
shows that this number is not prime.

**State:** the demo passed in simulation. On 2026-12-26 it ran on the real board (Tang Nano 20K v3923).
Both answers and the last remainder were right (compared with Python), in 0.234 s and 0.235 s.

## Start it

The demo is a design of its own: the design `system` (67.5 MHz) with this program in ROM. It does not use the
HDMI monitor. So the keys **+**, **P** and **U** of the monitor tool are not necessary. The text goes to the PC.

You need OSS CAD Suite (with openFPGALoader), naken_asm, Python 3 and pyserial. The links and the settings are in
[What you need](../../tangnano20k/README.md#what-you-need).

Run this in the folder `tangnano20k`. Write your port in place of `COM9`:

    python build.py prime
    python tools/board.py load build/prime.fs
    python -m serial.tools.miniterm COM9 115200

Then press **S1**. The text starts again from the top. To stop the terminal, press Ctrl and `]`.

| Where | What you see |
|---|---|
| Terminal on the PC | The number, the last remainder, PRIME or NOT prime, and the time. The first answer comes after 0.4 s, the second after 1.9 s. All text is there after 2.9 s |
| Color LED | Blue: the answer is not there yet. Green for 1 second: the number is prime. Then blue again. Yellow: the second number is not prime. So yellow at the end is right |

| Button | What it does |
|---|---|
| S1 | Reset. The program starts again |
| S2, or a key on the PC | Starts again after the last line. Before that, it does nothing |

The old text stays in the terminal. New text comes below it.

After each answer, the program waits until the serial port has sent all text. Then it sets the color and waits for
1 second. So the color and its text come together. This wait is not in the measured time.

## What the text says

    Is 2^521 - 1 a prime number? It has 157 digits:
      6864797660130609714981900799081393217269435300143305409394463459
      1855431833976560521225596406614545549772963113914808580371219879
      99716643812574028291115057151
    Start with 4. Square it, subtract 2, divide by this number, keep the remainder.
    Do this again and again. If the last remainder is 0, the number is prime.
    The last remainder:
      0
    2^521 - 1 is PRIME. 519 steps in 0.234 s.

This is the Lucas-Lehmer test. The time is measured by the program. It is not a fixed text. The last lines of
the program also give the time with 16 bit registers. That one is a fixed text, and the test compares it with a
measurement.

## What is special about the 65832 here

| 32 bit feature | Use |
|---|---|
| 32 bit LDA and STA | One instruction gives a complete number of 32 bits to the multiplier (32 x 32 bits) or takes half of the product |
| 32 bit ADC | The square has 34 words. One ADC adds a complete word. With 16 bits, two are necessary |
| 32 bit X | It holds the high half of a product while A works on the low half |
| Decimal mode | One ADC doubles 8 decimal digits. So the program prints 158 digits without a division |

Three more tricks:

- **One carry for many products.** Loads and stores do not change the carry. So one chain of ADC goes through
  up to 8 products.
- **No division.** Modulo 2^521 - 1, the number 2^521 is 1. So the high half of the square is moved down and
  added to the low half. The multiplier also does this shift.
- **The serial port is the clock.** `system` has no timer. The port needs 5861 clocks for each byte. While the
  program calculates, it keeps the send buffer full with carriage returns, which you do not see. The number of
  these bytes is the time.

## Measured numbers

All numbers come from the simulation of the complete `system` design, with 2^521 - 1.

| What | 32 bit registers | 16 bit registers | Factor |
|---|---|---|---|
| Clocks for the complete test | 15,793,884 | 23,307,047 | 1.48 |
| Time at 67.5 MHz | 0.2340 s | 0.3453 s | 1.48 |
| Clocks for one step of 519 | 30,019 | 44,362 | 1.48 |
| Program in ROM | 2,563 bytes | 3,730 bytes | |

- **The comparison is fair.** Both programs come from the same file and do the same steps in the same order. Both
  use all 32 x 32 bits of the multiplier. The 16 bit program runs in 65816 mode with 16 bit A, X and Y.
- **Why not 2 times faster?** The data bus has 8 bits. So 4 bytes always need 4 accesses. The 32 bit program saves
  the instructions, not the data.
- 2^523 - 1 needs 15,853,389 clocks (0.235 s).
- The FPGA design reaches 77.39 MHz in the report of nextpnr. It needs 67.5 MHz.

## Test

Run this in this folder. It needs no board. It took about 2 minutes with 2 simulations side by side.

    python -B check.py

It needs the same tools as `tangnano20k/tb/run_lcd_tb.py`: OSS CAD Suite, g++ and naken_asm (or `NAKEN_ASM`).

The program runs in the `system` design in Verilator. Python calculates the same numbers. After each step, the
test compares all bits of the number in RAM. The RAM starts with random bytes, so the test finds a variable that
the program does not set.

| Job | What it tests |
|---|---|
| small (2 jobs) | 2^127 - 1 (prime) and 2^113 - 1 (not prime), 32 and 16 bits |
| cases (4 jobs) | One step from 52 special and random numbers, for both numbers, 32 and 16 bits |
| program | The program as it is: 1040 numbers, all text, the time, the colors of the LED. Each color must come with its text and stay for 1 second |
| width | The same with 16 bit registers. Its time must be the one in the text |
| reset (2 jobs) | S1 at 24 random clocks, also while it calculates. Then a complete run |
| buttons | S2 and bytes from the PC at the right and the wrong time, with IRQ on all the time |
| defect (8 jobs) | A lost carry, a wrong bit 521 or 523, a short borrow, a missing step, a variable that is not set, a clock that misses bytes, lost digits, an LED that is ahead of its text. Each one must be found |

**Not tested:** NMI, and a real terminal (on the board, a small Python script read the text). The PLL is not in the
simulation, but on the board it worked. The program does not use interrupts. IRQ stays off. The vector of NMI is on the SD card, so do not use pin 28 with this demo.

## Files

| File | What it is |
|---|---|
| `README.md` | This page |
| `prime.asm` | The program. `WIDTH equ 16` makes the one with 16 bit registers |
| `prime.hex`, `prime.lst` | Output of naken_asm: the machine code (Intel HEX), and the listing with the address and the bytes of each instruction. Made by [`assemble.py`](../../tangnano20k/tools/assemble.py) |
| `check.py` | The test |
| `sim_top.v` | The `system` design for the test, with the lines that the test looks at |
| `sim_main.cpp` | Clock, buttons and serial port for the test |
