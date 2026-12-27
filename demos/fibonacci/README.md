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

- **Decimal mode with 32 bits.** After SED, one ADC adds 8 decimal digits. A 6502 adds 2.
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
