# Math unit

**Short answer:** the math unit is a small calculator beside the CPU, at 0x8030 to 0x803F. The CPU writes
numbers, starts a program of the unit, and reads the results. It is good for 3D points, matrices, sine and
cosine. In the cube demo, math and drawing need 3.4 times fewer clocks than with the CPU alone.

- **`monitor`, `system`, `cardtest` and `iotest` have it** (define `MATH_UNIT`). `prime`, `cputest`, `sst` and iceFUN do not.
- In `monitor` it runs at 27 MHz, in the other three at 67.5 MHz. The clocks are the same. `system` and `iotest` [passed on the board](testing.md#math-unit-in-system-tbrun_system_tbpy). `cardtest` was not on it.
- It has 32 registers of 32 bits, a sum of 64 bits, and a memory for its own programs.
- It works with whole numbers and fixed point numbers. It has no floating point and no divide instruction.
- The CPU can do other work while the unit calculates.

| You want to | Go to |
|---|---|
| Know if it helps you | [Speed](#speed) |
| Use it now | [First program](#first-program) |
| Look up an address | [Registers](#registers) |
| Turn points, make a sine | [Library](#library) |
| Sleep until it is ready | [WAI and interrupt](#wai-and-interrupt) |
| Write a program for the unit | [Your own programs](#your-own-programs) |

## Speed

Clocks of the CPU, 27 MHz. Less is better.

| Job | CPU alone | With the unit | Faster |
|---|---|---|---|
| Math and drawing of the cube demo, 1,016 points | 765,400 | 222,400 | 3.4 times |
| Math and drawing of the ring demo, 1,024 points | 770,200 | 224,200 | 3.4 times |
| Complete cube demo, on the board | 29.1 pictures each second | 60.7 pictures each second | 2.1 times |
| Complete ring demo, on the board | 28.9 pictures each second | 60.7 pictures each second | 2.1 times |

**Why is it not more?**

- **The bus is slow.** The CPU moves each number to the unit and back, one byte at a time. The demo before moved 6 numbers for
  each point, and one point needed about 570 clocks. Now it moves 2 numbers, and the CPU draws while the unit calculates: 219 clocks.
- The CPU must also send the picture to the LCD. This takes the same time for both.
- The screen does not show more than 60.7 pictures each second.
- The CPU version of the demo is already fast. It uses tables and additions, no multiplication.
- The unit does not draw. A picture with little math does not get much faster.

**Rule:** use the unit when it does much work for each number that you send. Pack small numbers into one of 32 bits. One single multiplication is a bad job for it.

## First program

It turns the point (1, 2, 3) a quarter turn around z. The result is (-2, 1, 3).

```
.65832
DATA      equ 0x8030
CONTROL   equ 0x8038
REG       equ 0x8039
START_LIB equ 0x803b
M33P      equ 0x00        ; math_library.inc has all these names
RESULT    equ 0x0200

.org 0x4000
start:
  sei
  clc
  xce                     ; 65816 mode
  sec
  clv
  .db 0x42, 0xfb          ; xfe: 65832 mode
  rep #0x30               ; A, X and Y have 32 bits

  sep #0x20               ; A has 8 bits
  stz CONTROL             ; no automatic start, no interrupt
  stz REG                 ; the next number goes to r0
  rep #0x20               ; A has 32 bits
  ldx.l #0
send:                     ; r0 to r2: the point. r3 to r11: the matrix
  lda numbers,x
  sta DATA                ; the unit goes to the next register alone
  inx
  inx
  inx
  inx
  cpx.l #48
  bne send

  sep #0x20
  lda.b #M33P
  sta START_LIB           ; start
  rep #0x20
  lda DATA                ; waits for the end, then reads r12 = x
  sta RESULT
  lda DATA                ; r13 = y
  sta RESULT+4
  lda DATA                ; r14 = z
  sta RESULT+8
stop:
  bra stop

numbers:
  .dc32 0x00010000, 0x00020000, 0x00030000    ; the point 1, 2, 3 in 16.16
  .dc32 0, 0xc0000000, 0                      ; a quarter turn around z, in 2.30
  .dc32 0x40000000, 0, 0
  .dc32 0, 0, 0x40000000
```

RAM from 0x0200 then has `fffe0000`, `00010000`, `00030000`. This is -2, 1, 3 in 16.16.

Start it in `tangnano20k`: `python tools/monitor.py first.asm`. See [hdmi-monitor.md](hdmi-monitor.md).

**What happens:**

1. REG says where the next number goes. After each number, the unit goes to the next register.
2. The write to START_LIB starts the program. The CPU does not wait here.
3. The first read of DATA waits until the program has ended. So no wait loop is necessary.
4. The program says which register the CPU reads first. For `m33p` it is r12.

**Is the unit there?** Read 0x803F: it is 0x31. Without the unit, this address gives the byte of the last read again. So read a
register first that cannot be 0x31, for example 0x8005. `demos/cube/cube.asm` does this.

## Registers

| Address | Name | Read | Write |
|---|---|---|---|
| 0x8030 to 0x8033 | DATA | Register RP, low byte first. Byte 3: RP goes up by 1 | Byte 3 stores register WP. Then WP goes up by 1 |
| 0x8034 | STATUS | See below. **Never waits** | 1 in a bit sets it to 0: bit 6, 2 or 1. 1 in bit 7 is STOP |
| 0x8035 to 0x8037 | STATUS | The same byte | Nothing |
| 0x8038 | CONTROL | As written | See below |
| 0x8039 | REG | WP | Sets WP and RP |
| 0x803A | START | No meaning | Starts at this address of the user page |
| 0x803B | START_LIB | No meaning | Starts at this address of the library |
| 0x803C | AUTO_PC | As written | Address of the automatic start |
| 0x803D | PROGRAM | Next byte of the page in CONTROL | Next byte, always of the user page |
| 0x803E | PADDR | No meaning | Word address for PROGRAM |
| 0x803F | ID | 0x31. **Never waits** | Nothing |

WP is the register of the next write, RP of the next read.

| STATUS bit | Name | 1 means |
|---|---|---|
| 7 | BUSY | A program runs |
| 6 | DONE | A program has ended. The next start sets it to 0 |
| 2 | OVERFLOW | A result of MUL, MULU or RND did not fit in 32 bits. It stays 1 until you clear it |
| 1 | ERROR | A wrong operation, or the time limit. It stays 1 until you clear it |
| 0 | FLAG | Result of the last CMP of the program |

`bit 0x8034` puts BUSY in N and DONE in V, with A of 8, 16 or 32 bits.

| CONTROL bit | Meaning |
|---|---|
| 7 | Automatic start on |
| 6 | Page of the automatic start and of a PROGRAM read: 1 = library, 0 = user page |
| 5 | Interrupt on |
| 4 to 0 | LAST: the register that starts the program |

**Rules:**

- All accesses, but not STATUS and ID, wait while a program runs. Nothing is lost. The monitor shows `BUS WAIT`.
- **A CPU that waits takes no interrupt.** The longest library program needs 500 clocks (19 microseconds). A program with
  no end stops after 1,048,576 clocks (39 ms) with ERROR = 1.
- Do not use INC, ASL and so on at DATA. They write the high byte first.
- Do not mix DATA and PROGRAM inside of one number.
- Only one of the two can use the unit: the program or its interrupt handler. Else they mix their numbers.
- A reset stops the unit. The 32 registers and the user page keep their content.

## Automatic start

For many points with the same matrix. The third number of a point starts the program, so there is no write to START_LIB.
WP then goes back to r0 for the next point.

```
  ; the matrix is in r3 to r11, A has 8 bits
  lda.b #0x00             ; m33p
  sta 0x803c              ; AUTO_PC
  lda.b #0xc2             ; automatic start, library, after r2
  sta 0x8038              ; CONTROL
  stz 0x8039              ; REG: the next number goes to r0
  rep #0x20
  ldx.l #0
next_point:
  lda points,x
  sta 0x8030              ; r0
  lda points+4,x
  sta 0x8030              ; r1
  lda points+8,x
  sta 0x8030              ; r2. This write starts m33p. Then WP is 0 again
  lda 0x8030              ; x. Waits for the end
  sta 0x0200,x
  lda 0x8030              ; y
  sta 0x0204,x
  lda 0x8030              ; z
  sta 0x0208,x
  txa
  clc
  adc.l #12
  tax
  cpx.l #24
  bne next_point
```

**Faster:** read the result, send the next point, then store the result. The unit works while the CPU stores. The routine
`draw_unit` in [`demos/cube/cube.asm`](../demos/cube/cube.asm) does this with `rot` and its own program,
[`turn.math`](../demos/cube/turn.math).

## WAI and interrupt

The interrupt request is 1 while DONE = 1 and "interrupt on" = 1. Write 0x40 to 0x8034 to end it. A new start ends it too.

### The short way: WAI, no handler

```
  sei                     ; I = 1: an interrupt only ends WAI. No handler runs
  sep #0x20
  lda.b #0x20
  sta 0x8038              ; CONTROL: interrupt on
  lda.b #0x80             ; rot
  sta 0x803b              ; START_LIB. This also sets DONE to 0
sleep:
  wai
  bit 0x8034              ; V = DONE. S1 ends WAI too, so look
  bvc sleep
  lda.b #0x40
  sta 0x8034              ; DONE = 0: the request ends
```

- If the unit is ready before WAI, nothing is lost. The request waits.
- If somebody presses S1 here, the press waits until I is 0. Until then WAI does not sleep. The loop still works.

### With a handler

**The IRQ of `monitor` has two sources: the unit and button S1 (or key 1 of the PC).** They can come at the same time. So the
handler must look at both:

| Source | How the handler sees it |
|---|---|
| Math unit | Bit 6 of 0x8034 is 1 |
| S1 or key 1 | Bit 0 of 0x8000 is 1 |

The bit at 0x8000 is set at the entry of the handler, and it keeps its value until the next IRQ. This works only while
the buttons are interrupts (the normal case, see key U of `monitor.py`).

```
irq_handler:
  sep #0x20               ; A has 8 bits
  pha
  lda 0x8034              ; STATUS. This read never waits
  and.b #0x40
  beq not_the_unit
  sta 0x8034              ; DONE = 0: the request of the unit ends
  inc JOBS                ; here: use the result, or start the next job
not_the_unit:
  lda 0x8000
  and.b #1                ; 1 = S1 or key 1 was waiting too
  beq not_the_button
  inc PRESSES
not_the_button:
  pla
  rti

.org 0xffde               ; IRQ vector of the 65832 mode
  .dw irq_handler
```

- `JOBS` and `PRESSES` are bytes in RAM that count.
- If the handler does not set DONE to 0, the CPU enters it again and again.
- A program that never sets "interrupt on" needs no change.

### In `system`

- The unit and the pin `irq_n` (low = request) share the IRQ. S1 is the reset. Bit 0 of 0x8000 is S2.
- The handler looks at bit 6 of 0x8034, as above. The pin is a level. If it is still low when the handler ends, the CPU enters
  the handler again. So no request is lost.
- **A handler needs an SD card in `system`:** the vectors are in bank 3, on the card. Without a card, use `SEI` and `WAI`.

## Library

The library is in the bitstream. The CPU cannot change it. The names are in
[`math_library.inc`](../tangnano20k/tools/math_library.inc). Start them with 0x803B.

| Program | Start | What it does | In | Out | Clocks |
|---|---|---|---|---|---|
| `m33p` | 0x00 | 3 x 3 matrix times point | r0 to r2 point, r3 to r11 matrix | r12 to r14 | 69 |
| `m34p` | 0x0D | 3 x 4 matrix times point | r0 to r2 point, r3 to r14 matrix | r15 to r17 | 78 |
| `m44p` | 0x1D | 4 x 4 matrix times 4 numbers | r0 to r3 numbers, r4 to r19 matrix | r20 to r23 | 115 |
| `mm34` | 0x32 | 3 x 4 matrix times 3 x 4 matrix | r3 to r14, r15 to r26 | r3 to r14 | 303 |
| `sincos` | 0x6F | Sine and cosine | r0 angle | r1 sine, r2 cosine | 142 |
| `rot` | 0x80 | 3 angles to a matrix, Rz x Ry x Rx | r0 to r2: angles around x, y, z | r3 to r5, r7 to r9, r11 to r13 | 500 |
| `project` | 0xBA | `m34p`, then the place on the screen | As `m34p`. r29 size, r30 and r31 center, r24 to r26 constants | r15, r16 place, r17 depth | 170, or 87 behind the camera |

The clocks are only the time of the unit. The CPU needs more time to move the numbers.

A matrix comes one row after the other. In a 3 x 4 matrix, the last number of each row is the move: r6, r10 and r14.

### Formats

| Number | Format | 1.0 is |
|---|---|---|
| Matrix, sine, cosine | 2.30 | 0x40000000 |
| Point and move | Any, for example 16.16. Both the same | 0x00010000 in 16.16 |
| Angle | A full turn is 2^32 | A quarter turn is 0x40000000 |

### Limits

The unit does not check these. A wrong number comes with no sign, or only with OVERFLOW.

| Limit | Why |
|---|---|
| All numbers of a point and of a move: below 2^30 | The sum has 64 bits and can wrap. Nothing shows it |
| Each result, with the move: below 2^31 | ADD has no check. OVERFLOW does not show it |
| `mm34`: one of the two matrices has no number larger than 1.0 | The same sum |
| `project`: depth z from more than 0 to below 2^30 | FLAG = 0 says: behind the camera. Then r15 and r16 are not places |
| `project`: x and y from -1.99 z to 1.99 z | Nothing shows a point that breaks this |
| `project`: r29 from 0 to 2^30 - 1. The places with the center below 2^31 | The same |
| Results can be 1 unit of the last bit too low | MUL and RND cut, they do not round |

Largest error in the test: 0.000001 for sine and cosine, 0.000003 for the matrix of `rot`, 0.05 pixel for `project`.

With point and move numbers below 2^29 and a matrix that only turns, the first two rows are always right.

### Registers that a program changes

**`project` needs 3 constants in r24 to r26:** 0xB4B4B4B5, 0x78787878, 0x80000000. `rot` puts them there. Some programs
write over them:

| Program | Changes also | Send again before `project` |
|---|---|---|
| `rot` | r0, r15 to r28 | Nothing. It keeps the move and r29 to r31 |
| `project` | r21 to r23, r27 | Nothing |
| `mm34` | r27 to r30. Its second matrix is in r15 to r26 | r24 to r26, r29, r30 |
| `sincos` | r21 to r28 | r24 to r26 |
| `mm33` (user page) | Its result is in r21 to r29 | r24 to r26, r29 |

## Your own programs

The user page has 256 words. [`math_asm.py`](../tangnano20k/tools/math_asm.py) assembles a `.math` file.

**1. Write `dot.math`:**

```
.page user
# In: r0 to r2 and r3 to r5, in 16.16. Out: r6 = r0 x r3 + r1 x r4 + r2 x r5, in 16.16.
.program dot
  MACC r0,r3; MACC r1,r4; MACC r2,r5; RND r6,16
  END r6
```

**2. Assemble it:** `python tools/math_asm.py dot.math` in `tangnano20k`, with the path of your file. It writes `dot.hex`, `dot.lst`
and `dot.inc`. The file `dot.inc` has the bytes and these names: `MATH_DOT`, `DOT_FIRST`, `DOT_BYTES`, `dot_code`.

**3. Load it and start it.** Put `.include "dot.inc"` in front of this code, and jump over its bytes:

```
  sep #0x20               ; A has 8 bits
  stz 0x8038              ; CONTROL
  lda.b #DOT_FIRST
  sta 0x803e              ; PADDR: the first word
  ldx.l #0
load:
  lda dot_code,x
  sta 0x803d              ; PROGRAM: the unit goes to the next byte alone
  inx
  cpx.l #DOT_BYTES
  bne load

  ; now send r0 to r5, as in the first program. Then:
  sep #0x20
  lda.b #MATH_DOT
  sta 0x803a              ; START: a program of the user page
```

Load it one time after the FPGA starts. A reset does not delete it.

| Operations | Work | Clocks of each |
|---|---|---|
| MACC, MUL, MULU | Multiply. MACC adds to the sum | 6 |
| RND | Sum to a register, with a shift. Then the sum is 0 | 4 |
| ADD, SUB, AND, OR, EOR, ABS, MIN, MAX, CLZ, MOV, CMP | Simple math | 3 |
| SHR, SHL, SHRV, SHLV | Shift | 4 |
| LDC | A constant of 32 bits | 5 |
| CNT, LOOP, BF, BNF, JMP, CAL, RET | Loop, branch, subroutine | 2 or 3 |
| END | The end. Its register is the first that the CPU reads | 1 |

A start needs 2 clocks more. The first lines of `math_asm.py` show how to write each operation. The table in
[`math_model.py`](../tangnano20k/tb/math_model.py) has the exact rules.

**Examples:** [`math_user.math`](../tangnano20k/tools/math_user.math) has `mm33` (3 x 3 matrix times 3 x 3 matrix, 201 clocks) and `mandel`
(up to 64 Mandelbrot steps, 2,436 clocks). [`math_library.math`](../tangnano20k/tools/math_library.math) is the source of the library.

## How it is tested

| Test | What it shows |
|---|---|
| [`tb/test_math.py`](testing.md#programs-of-the-math-unit-tbtest_mathpy) | Assembler, library and model. 10,000 cases for each library program against floating point numbers |
| [`tb/run_system_tb.py`](testing.md#math-unit-in-system-tbrun_system_tbpy) | `system` in simulation: the real CPU, `rot` and `project` against the model, the wait, WAI, a reset with S1 in a job |
| [`tb/run_math_tb.py`](testing.md#math-unit-tbrun_math_tbpy) | The Verilog of the unit alone. 100,000 random programs are the same as in the model. The bus port at each clock |
| On the board, 2026-12-26 | 1,536 of 1,536 numbers of `rot` and `project` are the same as in the model. 15 of 15 tests of the monitor passed |
| The programs on this page | They ran in the simulation of the complete `monitor` design, with the right results. The handler counted the unit and 3 presses of key 1 |

On 2026-12-26 the build with the interrupt (`536d57e23b5c...`) passed on the real board (v3923): 5 of 5 tests of
`tools/math_board.py`, with 271,003 interrupts of the unit and 40 of 40 presses of key 1, and 15 of 15 tests of
`tools/monitor_board.py`. The user pressed the button S1 by hand in the cube demo, with the unit: it works.

## Size

In `monitor`, the build that ran on the board. Another placement can be a little different.

| | With the unit | Limit or need |
|---|---|---|
| LUT4 | 15,070 (73%) | 20,736 |
| Block RAM | 45 | 46 |
| CPU clock | 62 MHz | Needs 27 |
| Pixel clock | 167 MHz | Needs 64.8 |

The unit uses one block RAM for its programs, and one multiplier block (`MULT36X36`). nextpnr does not check the time of the path through
the multiplier. So the unit gives it 3 clocks. The [test of these blocks on the board](testing.md#multiplier-blocks-and-block-ram-dsptest) found no wrong product with 3 clocks.

In `system` and `iotest`, from the builds of 2026-12-27. Both need 67.5 MHz.

| | `system` | `iotest` |
|---|---|---|
| LUT4 | 8,707 (42%) | 9,375 (45%) |
| Block RAM | 7 | 7 |
| CPU clock | 75.95 MHz | 78.80 MHz |

These designs also have the [multiplier](../README.md#peripheral-registers) at 0x8020. It uses a second multiplier block.

**One difference to `monitor`:** `src/memory_bus.v` sets the parameter `HALT_REGISTER` of the unit to 1. Then the decoding of the
address for the wait has a register. Without it, one of two placements reached only 72.80 MHz. A program needs the same clocks with it.

## What is not done

- `cardtest` with the unit was not on the board.
- There is no formal proof of the bus port. Tests check it, but a proof looks at all cases.
- There is no divide instruction. `project` calculates 1 / z with multiplications.
- The unit cannot read the RAM. The CPU must move each number.
- 4 x 4 matrix times 4 x 4 matrix does not fit in the 32 registers. Use `m44p` 4 times, or a 3 x 4 matrix.

## Files

| File | What it is |
|---|---|
| [`src/math_unit.v`](../src/math_unit.v) | The unit. Its first lines have the registers and the rules of the bus |
| [`src/peripherals.v`](../src/peripherals.v) | Connects it at 0x8030 |
| [`tangnano20k/rtl/monitor_system.v`](../tangnano20k/rtl/monitor_system.v) | Joins its interrupt with S1 |
| [`tangnano20k/rtl/tang20k_system.v`](../tangnano20k/rtl/tang20k_system.v) | Joins its interrupt with the pin `irq_n` in `system` |
| [`demos/cube`](../demos/cube/README.md) | The demo. S1 changes between the CPU and the unit |

The logic of the CPU did not change. `src/w65c832.v` only has one more output, `math_irq`, with the define `MATH_UNIT`.
