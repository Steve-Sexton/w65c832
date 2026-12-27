# Fibonacci number with 576 digits

The CPU adds decimal numbers with 576 digits, and the digits go direct to the screen. The numbers grow from 1
digit to 8 full lines. One ADC adds 8 decimal digits.

**State:** the demo passed in simulation. On 2026-12-26 it ran on the real board (Tang Nano 20K v3923), and a
person saw it there. At first the remains of the demo before stayed at the top and the bottom of the color LCD.
Now the program clears the complete LCD at its start.

## Start it

You need a Tang Nano 20K with the design `monitor`. [HDMI monitor](../../docs/hdmi-monitor.md) says how to build and load it.
Run this in the folder `tangnano20k`:

    python tools/monitor.py ../demos/fibonacci/fibonacci.asm

1. Press **+** until the tool says `full speed`.
2. Press **P** for page 2.

If S1 makes a reset, press **U** in the tool one time.

## What you see

| Step | PROGRAM OUTPUT |
|---|---|
| 1 | 3 lines of explanation |
| 2 | 1, 1, 2, 3, 5, 8, 13 and so on. Each number is a new line. It starts slowly, then it is fast |
| 3 | From 72 digits on: a new page each time one more line is full, up to 8 lines. The last number is F(2757), the last Fibonacci number with 576 digits |
| 4 | 3 bars: the CPU makes the same 2756 additions with 8, 16 and 32 bits. A short bar is fast |

Then it starts again.

| Where | What you see |
|---|---|
| COLOR LCD | Each square is one digit of the present number, and each digit has its own color. The number grows from the lower right corner |
| TEXT LCD | The clocks for one addition of 576 digits with 8, 16 and 32 bits |

| Button | What it does |
|---|---|
| S1 (IRQ) | Stop, and go on. In step 4 the program stops after the present bar |
| S2 (NMI) | Other colors on the color LCD: 4 sets. While a page or a bar comes, the new colors wait for its end |

The buttons do not clear the text. The window of the PC tool shows a dot where page 2 starts a new page.

## What is special about the 65832 here

- **Decimal mode with 32 bits.** After SED, one ADC adds 8 decimal digits. A 6502 adds 2. See
  [The ADC, step by step](#the-adc-step-by-step).
- **No conversion.** The number in the RAM has decimal digits. The program only adds 0x30 to each digit to get the
  character. There is no multiplier and no division, and the program does not need them.
- **The carry stays.** INX and DEY do not change the carry. So one short loop of 72 steps adds the complete number:

      loop:
        lda A_NUMBER,x
        adc B_NUMBER,x
        sta A_NUMBER,x
        inx
        inx
        inx
        inx
        dey
        bne loop

- **Nothing is copied.** The sum goes to the place of the older number. The next addition goes the other way.
- **One store for a pixel.** A 32 bit STA to 0x8001 writes the pixel, and its byte 2 starts the SPI port at 0x8003.

**The rule for the 32 bit decimal ADC is a choice of this project.** The data sheet of the W65C832 does not speak
about it. This core uses the rule of the 65816 for 8 digits. See R7 in
[the CPU rules](../../docs/w65c832-rules.md#r7-decimal-mode).

## The ADC, step by step

**ADC = "add with carry".** Here it is the name of a CPU instruction, not an analog to digital converter. It does this: `A = A + number in memory + carry`. The carry is one bit in the CPU. After the
addition it is 1 if the result was too large for A.

### Decimal mode: SED and CLD

SED switches the CPU to decimal mode, CLD switches it off. In decimal mode, each group of 4 bits is one digit, 0 to 9:

| 8 + 5 | Result in A |
|---|---|
| Binary mode | 0D (this is 13 in hexadecimal) |
| Decimal mode | **13** (the digits 1 and 3) |

So the number in the RAM already has the digits that go to the screen.

### One ADC with 32 bits

A has 32 bits = 8 digits. This is the step from F(24) and F(25) to F(26):

      A          00046368
    + memory     00075025
    + carry             0
      --------------------
      A          00121393      carry = 0

### Two ADC in turn: the carry goes on

F(41) + F(42) has 9 digits, so it needs two steps. The low 8 digits come first:

| Step | A | + memory | + carry | = A | New carry |
|---|---|---|---|---|---|
| 1, low digits | 65580141 | 67914296 | 0 | 33494437 | **1** |
| 2, high digits | 00000001 | 00000002 | **1** | 00000004 | 0 |

Read together: 4 and 33494437 = 433494437 = F(43). The loop does the same 72 times for 576 digits. **CLC** sets the carry to
0 one time, before the first step.

### The same ADC with 8, 16 and 32 bits

The instruction is the same in all three loops, also its machine code: `7D 00 04` = `ADC 0x0400,x` (see
[`fibonacci.lst`](fibonacci.lst)). Only the size of A is different. The mode of the CPU sets it.

| Loop | Size of A | Digits for one ADC | ADC for 576 digits | Clocks for one step of the loop, about |
|---|---|---|---|---|
| `add_8` | 8 bits | 2 | 288 | 54 |
| `add_16` | 16 bits | 4 | 144 | 66 |
| `add_32` | **32 bits** | **8** | **72** | 90 |

One step is the complete loop: LDA, ADC, STA, 1, 2 or 4 times INX, DEY and BNE. A step with 32 bits is slower, because it moves 4 bytes and
not 1. But it does 4 times as many digits.

### All ADC of the program

| Where in `fibonacci.asm` | Mode | What it adds |
|---|---|---|
| `add_32`, `add_16`, `add_8`, two loops each | Decimal | **The Fibonacci addition.** One loop does A = A + B, the other one B = B + A. So the program never copies a number |
| `next_number` | Decimal | 1 to the index n of F(n). So the index is ready for the screen too |
| `lane_ready` | Binary | 4 to the number of the bar: next bar |
| `unpack` | Binary | 287 to the start of the number: its last byte has the first two digits |
| `add_set` | Binary | The size of one set of colors: finds the set for S2 |
| `line_of_cells` | Binary | 32 to the first digit of a line: the end of the line on the color LCD |

## Measured numbers

All numbers come from the simulation of the complete monitor design. The clocks are from its own counter.

| One addition of 576 digits | Steps | Clocks | Speed |
|---|---|---|---|
| 8 bit ADC, 2 digits | 288 | 15,586 | 1.00 |
| 16 bit ADC, 4 digits | 144 | 9,538 | 1.63 |
| 32 bit ADC, 8 digits | 72 | 6,514 | 2.39 |

**32 bits are 2.4 times faster here, not 4 times.** The bus has 8 bits, so 8 digits still need 4 accesses.
The gain comes from fewer instructions. With loops that have less overhead, the factor is a little smaller, 2.2 to 2.3.

- The clocks are for the loop with SED, CLC and the start values of X and Y. The call and the change of the size of A
  are not in them.
- The 3 loops have the same form. Only the size of A and the number of INX are different. All 3 use 32 bit X and Y. A real
  6502 has only 8 bit X and Y, so it needs a more difficult loop for 288 bytes.
- The program has no timer. So the clocks in its texts are fixed numbers, and the test measures them again. The
  bars are live: the program writes one `#` after a fixed number of additions, about 0.04 s.

| What | Number |
|---|---|
| 2756 additions of 576 digits, with 8, 16, 32 bits | 1.61 s, 1.00 s, 0.69 s |
| From F(346), 72 digits, to F(2757), 576 digits, with pictures and text | 9.2 s |
| Clocks for one picture on the color LCD | 315,422 (0.012 s) |
| Clocks from pixel to pixel | 22 or 116. No pixel is lost at the fastest SPI clock (divider 0). With divider 1, pixels are lost, and the test finds it |

## Test

Run this in this folder. It needs no board. It took 9 minutes on a busy PC, with 2 simulations side by side.

    python -B check.py

It needs the same tools as `tangnano20k/tb/run_lcd_tb.py`: OSS CAD Suite, g++ and naken_asm (or `NAKEN_ASM`).

The real PC tool loads the program into the design in Verilator. The test compares with the numbers of Python:

- each byte on the serial port, so all digits of F(1) to F(346) and of the 8 pages,
- the 2 numbers in the RAM, all digits,
- all 6144 pixels of the color LCD, and each character of the text and of the text LCD in the HDMI picture.

Before the reset, the test fills the 8 KB RAM with random bytes. So it finds a variable that the program does
not set. The texts and the colors are in the test a second time, so it finds a wrong one.

| Job | What it tests |
|---|---|
| pages | All additions from F(346) to F(2757), and the 8 pages |
| race | The 3 bars: the digits after each one, and its length against its time. Then the start of the next round |
| buttons | S1 and S2 on the pins. Then hundreds of IRQ and NMI at random clocks, also in the loops with 8, 16 and 32 bit A and while text is sent |
| lines | F(1) to F(346) |
| clocks | The clocks of the table, for both loops of each size |
| start | 36 starts with one NMI: at each of the first 24 instructions, and at 12 random clocks after them |
| defect (9 jobs) | Lost carry, a missing step, a binary loop, wrong colors, SPI too slow, a variable that is not set, an old picture that stays on the color LCD, a wrong number on the text LCD, an IRQ handler that changes A. Each one must be found |

The test makes the waits for the visitor shorter. Some jobs write two numbers to the RAM, to jump to a later part.

**Not tested:** how the picture looks while it changes. On the board there was only a look, no test of each pixel. The screen shows the text 4 times each
second, so it can show a page that is not complete for 0.25 s.

## Files

| File | What it is |
|---|---|
| `README.md` | This page |
| `fibonacci.asm` | The program. Its first lines have the memory map. The loops are at `add_32`, `add_16` and `add_8` |
| `fibonacci.hex`, `fibonacci.lst` | Output of naken_asm: the machine code (Intel HEX), and the listing with the address and the bytes of each instruction. Made by [`assemble.py`](../../tangnano20k/tools/assemble.py) |
| `check.py` | The test |
