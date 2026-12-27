# SHA-256 of a typed line

Type a line on the PC. After each key, the CPU calculates the SHA-256 of the line and draws its 256 bits. Change one
letter, and about half of the bits change.

**State:** the demo passed in simulation. On 2026-12-26 it ran on the real board (Tang Nano 20K v3923).
The hash of `abc` was right on the screen. A person saw it there: the picture, S1 and S2 worked.

## Start it

You need a Tang Nano 20K with the design `monitor`. [HDMI monitor](../../docs/hdmi-monitor.md) says how to build and load it.
Run this in the folder `tangnano20k`:

    python tools/monitor.py ../demos/sha256/sha256.asm

1. Press **+** until the tool says `full speed`.
2. Press **P** for page 2.
3. Press **T**, type a line, and press ENTER. ESC ends the typing.

| Where | What you see |
|---|---|
| COLOR LCD, left | The 256 bits of the hash of the line as it is now. Each of the 8 words has its own color |
| COLOR LCD, right, top | The hash of the picture before |
| COLOR LCD, right, below | White: the bits that changed |
| TEXT LCD | Length of the line, number of blocks, number of bits that changed |
| PROGRAM OUTPUT | After ENTER: the hash, the clocks for one block, and how many bits are different from the result before |

At the start it shows `abc`, an example of the standard. The program compares its result with the published one.

| Button | What it does |
|---|---|
| S1 (IRQ) | The next letter in the last place: `abc`, `abd`, `abe`. If no line is open, it uses the last line and prints the result |
| S2 (NMI) | Compares A with 8, 16 and 32 bits. If a line is open, it waits until ENTER. If the table is already the last text, S2 does nothing |

If S1 makes a reset, press **U** in the tool one time.

| Case | What happens |
|---|---|
| Empty line | It has a hash too: `e3b0c442 ...` |
| Long line | 183 letters are possible (3 blocks). Then other letters do nothing, and the text LCD says `Line is full. ENTER` |
| BACKSPACE | Deletes the last letter. In an empty line it does nothing |
| Other control keys | Nothing |

## What is special about the 65832 here

SHA-256 works with words of 32 bits. Each word fits in A.

| Trick | How |
|---|---|
| Rotate by 8, 16 or 24 bits | A word is in memory two times, one after the other. A 32 bit load that starts 1, 2 or 3 bytes later gets the rotated word. Only the rest, at most 6 bits, needs shifts |
| No copy of the 8 working words | After each round, all 8 words get a new name. Here D goes down by 4 (TDC, SBC, TCD), and each word has its new name |
| The message moves too | The last 16 words of the message schedule are in the same direct page. The same change of D moves them |
| No byte swap | SHA-256 wants the first letter at the top of a word. The line is stored backward in memory, so each 32 bit load is right |
| Same time for each text | The code of a block has no branch that depends on the text |
| Decimal mode | One ADC adds 8 decimal digits, to print the numbers |

## Measured numbers

All numbers come from the simulation of the complete monitor design.

| What | Clocks | At 27 MHz |
|---|---|---|
| One block of 64 bytes, counter of the monitor | 87,258 | 3.23 ms |
| One key with a line of one block: hash, text LCD, picture | 467,854 | 17.3 ms |

**The comparison (S2)** is only for the 7 additions of 32 bits in one round, not for all of SHA-256:

| Size of A | Clocks | Speed |
|---|---|---|
| 8 bits | 651 | 1.00 |
| 16 bits | 357 | 1.82 |
| 32 bits | 216 | 3.01 |

- All three use the same CPU, the same words in the direct page, and get the same sums.
- 32 bits are about 3 times faster than 8 bits here, and 1.65 times faster than 16 bits. There are two reasons:
  - One load or ADC of 32 bits takes 17 clocks. The same with 8 bits takes 4 x 11 clocks, with 16 bits 2 x 13.
  - The 8 and 16 bit code must also move the carries from the low half to the high half.
- The 8 and 16 bit code is written for speed: partial sums stay in registers, and there are 4 copies of a part of the
  code, one for each number of carries. We know no code that is much faster, but we cannot prove that there is none.
- The clocks of the 8 and 16 bit code depend a little on the words. 600 random groups of words took 648 to 665 clocks
  (8 bits) and 354 to 368 clocks (16 bits). 32 bits always take 216.
- The change of the size of A is not counted.

**The program measures its own clocks.** The design has no timer, so it uses the SPI port of the text LCD with its chip
select off. The first lines of "The clock" in `sha256.asm` say how. For a block it measures one time, at the start (less
than 0.4 s). The screen can be some clocks wrong: the test permits 0.05 % for a block and 1 clock for the additions.

**Do not stop the CPU in a measurement**, at the start or after S2, for example with SPACE. The program does not find
each stop, and then its clocks are wrong. To measure again, press **R** for a block, or S1 and then S2 for the table.

## Test

Run this in this folder. It needs no board. It took less than 6 minutes with 2 simulations side by side.

    python -B check.py

It needs the same tools as `tangnano20k/tb/run_lcd_tb.py`: OSS CAD Suite, g++ and naken_asm (or `NAKEN_ASM`).

The real PC tool loads the program into the design in Verilator, and its key T types the lines. The expected hashes come
from `hashlib` of Python. Before the reset, the test fills the 8 KB RAM with random bytes.

| Job | What it tests |
|---|---|
| start | The first screen with both LCDs. The clocks on the screen against the counter of the monitor. The sums of the comparison, also for 16 other groups of words: each part of the 8 and 16 bit code runs |
| lengths | 183 random letters, one by one: the hash of each length. 7 pictures with all 6144 pixels. A full line. BACKSPACE over the ends of the lines on page 2 |
| texts | 40 lines with ENTER: the empty text, `abc`, the 56 byte text of NIST, 55, 56, 63, 64, 119, 120 and 183 letters, random texts. Each byte of the serial port |
| buttons | 36 x S1 and 65 x S2, most of them at random clocks, also in the first measurement and in an open line. S1 after lines with 3, 6 and 183 letters. No press is lost, and S2 does not push the result off page 2 |
| defect (9 jobs) | A wrong rotate, a wrong number of blocks, a wrong constant, RAM that is not cleared, 2 wrong sums in the comparison, S1 with a fixed length, 2 wrong interrupt handlers. Each one must be found |

**Not tested:** how the picture looks while it changes. On the board there was only a short look, no test of each pixel.

## Files

| File | What it is |
|---|---|
| `README.md` | This page |
| `sha256.asm` | The program. Its first lines have the tricks and the memory map |
| `sha256.hex`, `sha256.lst` | Output of naken_asm: the machine code (Intel HEX), and the listing with the address and the bytes of each instruction. Made by [`assemble.py`](../../tangnano20k/tools/assemble.py) |
| `check.py` | The test. Exit code 0 only if all is right |
