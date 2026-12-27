W65C832 In An FPGA
==================

This is a W65C832 (32 bit 6502) CPU implemented in an FPGA.

The original author is Michael Kohn (mikeakohn/w65c832, MIT license):
https://www.mikekohn.net/micro/w65c832_fpga.php

Overview
========

* The W65C832 was not made as a chip. The source for its behavior is the
  preliminary data sheet from WDC.
* The core has an 8 bit data bus and 24 bit addresses.
* This fork adds instruction fixes, IRQ and NMI pins, a color LED, a Tang Nano
  20K build and tests.
* Test code is assembled with the naken_asm assembler.

![CPU layout: decoders, flags, registers, ALU, state machine and bus port](docs/images/cpu-layout.svg)

Research and key conclusions:

* WDC never made the W65C832. Its data sheet is preliminary and gives no opcode for XFE, so each core
  must choose. A [study](docs/research/README.md) of the designs found D6 the most correct. All rules of D6
  are in this core.
* In this core `FB` is always XCE and `42 FB` is XFE. The second is [a choice](docs/w65c832-rules.md#choices-of-this-project).
* The CPU is [proven](docs/testing.md#what-proved-and-tested-mean) to do what its specification says. A proof
  is not better than its specification. The FPGA bits are only tested.
* The 65832 modes have no outside test. They are checked only against the rules of this project.
* [Not tested](docs/testing.md#known-limits): a real SD card, wires on the header pins, a real 65816 or
  65832 chip, and cycle counts.

More documents:

* [Architecture](docs/architecture.md): CPU, data bus, memory map, modules
* [Buses and board connections](docs/buses.md): how wide each bus is, and which pin and part each peripheral uses
* [CPU rules](docs/w65c832-rules.md): what each instruction does in the 65832 modes, and where each rule comes from
* [CPU speed](docs/cpu-speed.md): about 5 times faster than at the start, what each change did, what can come next
* [Testing](docs/testing.md)
* [Tang Nano 20K](tangnano20k/README.md)
* [HDMI monitor](docs/hdmi-monitor.md): see the CPU work on a screen
* [Math unit](docs/math-unit.md): a calculator beside the CPU for 3D points, matrices, sine and cosine, in `monitor`, `system`, `cardtest` and `iotest`.
  The [cube demo](demos/cube/README.md) shows 2.1 times as many pictures with it
* Tang Nano 20K, what is used and what is free: [FPGA fabric](docs/fpga-fabric.md),
  [memory](docs/fpga-memory.md), [pins](docs/fpga-pins.md)
* [Study of W65C832 designs](docs/research/README.md): why the core has these rules
* [naken_asm](docs/naken-asm.md): what to write for xfe, mvn and mvp, and two optional patches
* [Index of the docs folder](docs/README.md) and [of the graphics](docs/images/README.md)

Folders
-------

| Folder | Content |
|---|---|
| [`src`](src/README.md) | Verilog source of the core and its modules |
| [`demos`](demos/README.md) | Demo programs for the HDMI monitor, each with a test |
| [`tangnano20k`](tangnano20k/README.md) | Tang Nano 20K build, tests and formal proofs |
| [`tangnano20k/asm`](tangnano20k/asm/README.md) | Programs for the board designs |
| [`tangnano20k/formal`](tangnano20k/formal/README.md) | Formal proof of the CPU |
| [`tangnano20k/formal/bus`](tangnano20k/formal/bus/README.md) | Formal proof of the bus and the parts on it |
| [`tangnano20k/rtl`](tangnano20k/rtl/README.md) | Verilog of the board designs |
| [`tangnano20k/rtl/video`](tangnano20k/rtl/video/README.md) | HDMI text output and font |
| [`tangnano20k/tb`](tangnano20k/tb/README.md) | Simulation tests |
| [`tangnano20k/tb/bench`](tangnano20k/tb/bench/README.md) | Speed benchmark |
| [`tangnano20k/tb/compare`](tangnano20k/tb/compare/README.md) | Old CPU against new CPU, random programs |
| [`tangnano20k/tb/singlestep`](tangnano20k/tb/singlestep/README.md) | SingleStepTests 65816 runner |
| [`tangnano20k/tb/snescpu`](tangnano20k/tb/snescpu/README.md) | SNES CPU test ROM runner |
| [`tangnano20k/tools`](tangnano20k/tools/README.md) | PC tools of the board |
| [`test`](test/README.md) | Assembly programs for the ROM. See [Programs](#programs) |
| [`qa`](qa/README.md) | Assembly tests of the instructions |
| [`tools`](tools/README.md) | Python helper scripts |
| [`tools/naken_asm`](tools/naken_asm/README.md) | Optional [naken_asm patches](docs/naken-asm.md) |
| [`docs`](docs/README.md) | Documents |
| [`docs/images`](docs/images/README.md) | Graphics of the documents |
| [`docs/research`](docs/research/README.md) | Study of W65C832 designs |

Files in the root folder:

| File | What it is |
|---|---|
| [`README.md`](README.md) | This page: overview, registers, instructions, memory map and peripheral registers |
| [`Makefile`](Makefile) | iceFUN build and one target for most programs. Its `tang_nano` target does not build |
| [`icefun.pcf`](icefun.pcf) | Pins of the iceFUN board |
| [`tangnano20k.cst`](tangnano20k.cst) | Old pin file of the `tang_nano` target. No pins for the SD card |
| [`LICENSE`](LICENSE) | MIT license, Michael Kohn |
| [`.gitignore`](.gitignore) | Files that git ignores |
| [`.ignore`](.ignore) | Lets ripgrep search the `graft/` folder |

Build
-----

### iceFUN (iCE40 HX8K)

Use the `Makefile` in the root folder. Needs yosys, nextpnr-ice40, icepack,
iceFUNprog, naken_asm and Python 3.

    make blink      # assembles test/blink.asm to rom.txt
    make            # builds w65c832.bin
    make program    # loads the board

### Tang Nano 20K

Needs OSS CAD Suite, naken_asm, Python 3, pyserial and openFPGALoader. First
time: [from a fresh clone to a green LED](tangnano20k/README.md#quick-start).

    cd tangnano20k
    python build.py system
    python tools/board.py load build/system.fs

The color LED is blue while the self test runs, then green.

The root `Makefile` also has a `tang_nano` target. **It does not build.** Its
pin file `tangnano20k.cst` has no pins for the SD card, so nextpnr stops with
`Unconstrained IO:sd_card_di_OBUF_O`. Use `build.py`: the tests use it too.

### HDMI monitor (Tang Nano 20K)

The design `monitor` shows the CPU on an HDMI screen (1280 x 720): registers, flags,
counters, the next instruction, the last 8 instructions, the stack and memory.
You can run, step and stop a program, and set breakpoints. Page 2 shows the text
of the program, a text LCD and a color LCD. The two buttons make an IRQ and an
NMI.

    cd tangnano20k
    python build.py monitor
    python tools/board.py load build/monitor.fs
    python tools/monitor.py

How to use it: [docs/hdmi-monitor.md](docs/hdmi-monitor.md).

Programs
--------

How to run a program of the folder `test`:

* HDMI monitor: `python tools/monitor.py ../test/uart.asm`. This loads it into
  the running design. See
  [the programs with an LCD](docs/hdmi-monitor.md#programs-with-an-lcd).
* iceFUN: for example `make blink`, then `make`. This puts it into the ROM.
* Tang Nano 20K, design `system`: put it into the ROM, see
  [the example](tangnano20k/README.md#example-set-the-color).

`tangnano20k/tb/run_lcd_tb.py` runs the 4 programs for an LCD in a
[simulation](docs/testing.md#hdmi-monitor). `tangnano20k/tb/bench/run.py` runs
`lcd_multiplier.asm` and `print_decimal.asm`. No test runs the other programs in
`test`.

The programs in `qa` run in the
[simulation](docs/testing.md#cpu-benches-tbrun_cpu_testspy).

These programs do not do all that you can expect:

| Program | State |
|---|---|
| `test/simple.asm` | Stops at the `brk` in line 25. The code after it does not run |
| `test/read_winbond.asm` | Reads address 0xc000, then ends at a `brk` |
| `test/winbond_data.asm` | Only data, no code |

`brk` does not stop the CPU. It is a software interrupt and jumps through its
[vector](#vectors). The vectors are on the SD card. Without a card, the CPU waits
for ever. (The design `monitor` has them in its program memory.) To stop a program, use `stp` or a loop that jumps to itself.

Registers
=========

* A (8/16/32 bit accumulator)
* X (8/16/32 bit index x)
* Y (8/16/32 bit index y)

Note: If A is in 16 bit mode and X is 8 bit mode, using an
instruction such as TXA (transfer X to A) will only transfer the lower 8
bits of X to A and clear bits 15:8 of A. Bits 31:16 of A are kept. Most
other instructions will leave the upper bits of the registers alone.

While X and Y are 8 bit, their upper bits are 0.

In W65C816 mode, bits 31:16 of X and Y are always 0. Bits 31:16 of A are kept.

There's also
* SP  (16 bit stack pointer; see [Stack in emulation mode](#stack-in-emulation-mode))
* PC  (16 bit program counter)
* DR  (16 bit Direct Register to extend the zero page)
* DBR (8 bit Data Bank Register to extend data moves to 24 bit)
* PBR (8 bit Program Bank Register to extend PC to 24 bit)

Flags (Status Register)
=======================

P = { N, V, M, X, D, I, Z, C }

* N negative (set if the top bit of the result is set)
* V overflow
* M
* X / break
* D decimal
* I interrupt disable
* Z zero     (set if the result is 0 at the operand size)
* C carry    (set if there is a carry out of the top bit: bit 7, 15 or 31;
             after SBC, CMP, CPX and CPY it is set when there is no borrow,
             as on the 6502; a shift or rotate puts the bit that leaves in C)

Outside of the status register there is an E8 flag (added for 65C816)
and a new E16 flag (added for 65C832).

Overflow is set if adding two positives comes out negative or adding
two negatives comes out positive.

When D is set, ADC and SBC use BCD arithmetic (as on the 6502, 65C02 and
65C816). The core adjusts one BCD digit per CPU step, so a decimal ADC or SBC
takes 2, 4 or 8 extra CPU steps for an 8, 16 or 32 bit operand. The 32 bit (8
digit) form follows the same rules; the W65C832 data sheet does not define
it.

Register / Memory Fetch Sizes
=============================

M flag sets the size of A and memory fetches.
X flag sets the size of X and Y, and of the memory operand of LDX, LDY,
CPX and CPY.

Each byte of an operand is one memory access:

| Access | Order |
|---|---|
| Reads and stores | Low byte first |
| The write of asl, lsr, rol, ror, inc, dec, tsb and trb | High byte first |

The order is important only for I/O registers.

E16 and E8 change the emulation mode. At startup, all 4 flags are 1.

    // E16  E8   M   X    A    X,Y    Mode
    //  0    0   0   0   16    32     W65C832 Native
    //  0    0   0   1   16     8     W65C832 Native
    //  0    0   1   0    8    32     W65C832 Native
    //  0    0   1   1    8     8     W65C832 Native
    //  0    1   0   0   32    32     W65C832 Native
    //  0    1   0   1   32     8     W65C832 Native
    //  0    1   1   0    8    32     W65C832 Native
    //  0    1   1   1    8     8     W65C832 Native
    //  1    0   0   0   16    16     W65C816 Emulation
    //  1    0   0   1   16     8     W65C816 Emulation
    //  1    0   1   0    8    16     W65C816 Emulation
    //  1    0   1   1    8     8     W65C816 Emulation
    //  1    1   1  BRK   8     8     W65C02  Emulation

Mode Switching
--------------

Two instructions change E8 and E16. Both work in all modes.

| Bytes | Name | Action |
|---|---|---|
| `FB` | xce | Swaps C and E8 |
| `42 FB` | xfe | Swaps C and E8. Also swaps V and E16 |
| `42 xx` (xx is not `FB`) | wdm | No operation, 2 bytes |

The data sheet (Table 6-1) defines the xfe exchange, but gives no opcode for
it. The use of `42 FB` is a choice of this core. naken_asm does not know the
name xfe: write `.db 0x42, 0xfb`. An [optional patch](docs/naken-asm.md) adds
the name.

**Breaking change:** Michael Kohn's original core uses `FB` for xfe in all modes
except W65C02 emulation. A program for a 65832 mode does not work the same way
on both cores.

When xce or xfe changes the mode:

| New mode | Effect |
|---|---|
| W65C02 emulation | M = 1, X = 1, SP high byte = 0x01, bits 31:8 of X and Y = 0 |
| W65C816 | Bits 31:16 of X and Y = 0 |

A and DR do not change.

To switch from W65C02 emulation to W65C816 mode:

    clc
    xce

To switch from W65C816 mode to W65C832 mode:

    clc
    clv
    .db 0x42, 0xfb      ; xfe

### Test for this CPU

A program in W65C816 mode can find out if the CPU is this core:

            clc
            clv
            .db 0x42, 0xfb      ; this core: V = 1. A 65816: no operation
            bvc not_w65c832
            .db 0x42, 0xfb      ; go back to W65C816 mode
            ; code for this core
            jmp done
    not_w65c832:
            ; code for a 65816
    done:

* On a 65816, V stays 0.
* On this core, the first `42 FB` sets V = 1 and goes to a W65C832 mode (E16 = 0,
  E8 = 0, C = 0).
* To go back, run `42 FB` again immediately. C is 0 and V is 1, so E8 = 0 and
  E16 = 1.
* An interrupt between the two `42 FB` uses the W65C832 vectors.

Stack in Emulation Mode
-----------------------

In W65C02 emulation, SP is in 0x0100-0x01ff between instructions.

* JSL, JSR (abs,X), PEA, PEI, PER, PHD, PLD, RTL and PLB count SP in 16 bits.
  They can read and write outside page 1. At their end, SP is in page 1 again.
* All other stack instructions, and interrupts, stay in page 1.

Addressing Modes
================

Zero Page / Direct Page
-----------------------

    Format: OPCODE, zp_address

    ea = { 0x00, dr + zp_address }        (all modes)
    ea = { 0x00, dr + zp_address + X }    (zp, X; zp, Y the same with Y)

Direct page operands are always in bank 0, and an operand of more than one
byte wraps from 0x00ffff to 0x000000. In W65C02 emulation with the low byte
of dr equal to 0, zp, X and zp, Y wrap inside the page (as on a 6502).

Stack relative (sr, s) works the same way: ea = { 0x00, sp + offset }.

Absolute
--------

    Format: OPCODE, address_low, address_high

    ea = { dbr, address_high, address_low }   (all modes)

Absolute, X
-----------

    Format: OPCODE, address_low, address_high

    ea = { dbr, address_high, address_low } + X[7:0]
    ea = { dbr, address_high, address_low } + X[15:0]
    ea = { dbr, address_high, address_low } + X[31:0]

X (and Y for Absolute, Y) is added to the 24 bit address made of the data
bank register (dbr) and the 2 bytes from the opcode; the sum can carry into
the next bank. The size of X and Y (8 bits, 16 bits, 32 bits) depends on the
current mode of the CPU based on flag_x and flag_e16.

The operand bytes of an instruction (immediate values, addresses) are read
from the program bank and wrap inside it.

Indirect
--------

    lda (zp + dr, X)
    lda (zp + dr), Y

    ea = { dbr, [ zp + dr + X ] }
    ea = { dbr, [ zp + dr ] } + Y

The pointer is always read from bank 0; only the data it points to uses dbr.
In W65C02 emulation, a 2 byte pointer whose low byte is at address 0x..ff can
take its high byte from 0x..00 of the same page:

| Mode | When |
|---|---|
| (zp, X) | Always, for any low byte of dr |
| (zp), Y and (zp) | The low byte of dr is 0 (as on a 6502) |

In all other cases the high byte comes from the next address.

Instructions
============

From https://llx.com/Neil/a2/opcodes.html

Bit structure is:

    aaabbbcc

cc = 00
-------

|aaa|opcode|
|---|------|
|000|
|001|bit
|010|jmp
|011|jmp (abs)
|100|sty
|101|ldy
|110|cpy
|111|cpx

|bbb|addressing mode|
|---|---------------|
|000|immediate
|001|zero page
|010|
|011|absolute
|100|
|101|zero page, X
|110|
|111|absolute, X

Branches have the format xxy 100 00

|xx|flag|
|--|---------------|
|00|negative
|01|overflow
|10|carry
|11|zero

    bpl 0x10 - 000 100 00 Branch on Result Plus
    bmi 0x30 - 001 100 00 Branch on Result Minus
    bvc 0x50 - 010 100 00 Branch on Overflow Clear
    bvs 0x70 - 011 100 00 Branch on Overflow Set
    bcc 0x90 - 100 100 00 Branch on Carry Clear
    bcs 0xb0 - 101 100 00 Branch on Carry Set
    bne 0xd0 - 110 100 00 Branch on Result not Zero
    beq 0xf0 - 111 100 00 Branch on Result Zero

Other Instructions

    brk 0x00 - 000 000 00  Break (software interrupt, see Vectors)
    jsr 0x20 - 001 000 00  Jump Subroutine
    rti 0x40 - 010 000 00  Return From Interrupt
    rts 0x60 - 011 000 00  Return From Subroutine
    bra 0x80 - 100 000 00  Branch Always [65C816]

    php 0x08 - 000 010 00  Push Status Register
    plp 0x28 - 001 010 00  Pull Status Register
    pha 0x48 - 010 010 00  Push A
    pla 0x68 - 011 010 00  Pull A
    dey 0x88 - 100 010 00  Decrement Y
    tay 0xa8 - 101 010 00  Transfer A To Y
    iny 0xc8 - 110 010 00  Increment Y
    inx 0xe8 - 111 010 00  Increment X

    jmp 0x6c - 011 011 00  Jump (abs)

    clc 0x18 - 000 110 00  Clear Carry
    sec 0x38 - 001 110 00  Set Carry
    cli 0x58 - 010 110 00  Clear Interrupt Disable
    sei 0x78 - 011 110 00  Set Interrupt Disable
    tya 0x98 - 100 110 00  Transfer Y to A
    clv 0xb8 - 101 110 00  Clear Overflow
    cld 0xd8 - 110 110 00  Clear Decimal
    sed 0xf8 - 111 110 00  Set Decimal

    jmp 0x7c - 011 111 00  Jump (abs, x)
    jsr 0xfc - 111 111 00  Jump Subroutine (abs, x)

65C816 Instructions

    mvp 0x44 - 010 001 00  Block Move Positive
    mvn 0x54 - 010 101 00  Block Move Negative
    pei 0xd4 - 110 101 00  Push Effective Indirect Address
    pea 0xf4 - 111 101 00  Push Effective Absolute Address
    jml 0x5c - 010 111 00  Jump Long Absolute (jmp.l)
    jml 0xdc - 110 111 00  Jump Long Indirect [address]

    stz 0x64 - 011 001 00  Store Zero Direct Page
    stz 0x74 - 011 101 00  Store Zero Direct Page,X
    stz 0x9c - 100 111 00  Store Zero Absolute

    tsb 0x04 - 000 001 00  Test and Set Bit Direct Page
    tsb 0x0c - 000 011 00  Test and Set Bit Absolute
    trb 0x14 - 000 101 00  Test and Reset Bit Direct Page
    trb 0x1c - 000 111 00  Test and Reset Bit Absolute

cc = 01
-------

|aaa|opcode|
|---|------|
|000|ora
|001|and
|010|eor
|011|adc
|100|sta
|101|lda
|110|cmp
|111|sbc

|bbb|addressing mode|
|---|---------------|
|000|(zero page, X)
|001|zero page
|010|immediate
|011|absolute
|100|(zero page), Y
|101|zero page, X
|110|absolute, Y
|111|absolute, X

    bit 0x89 - 100 010 01  Bit test #imm (bit #imm).

cc = 10
-------

|aaa|opcode|
|---|------|
|000|asl
|001|rol
|010|lsr
|011|ror
|100|stx
|101|ldx
|110|dec
|111|inc

|bbb|addressing mode|
|---|---------------|
|000|immediate
|001|zero page
|010|accumulator
|011|absolute
|100|(dp)    (adc, and, cmp, eor, lda, ora, sbc, sta)
|101|zero page, X (stx, ldx: zero page, Y)
|110|
|111|absolute, X (ldx: absolute, Y)

Other Instructions

    txa 0x8a - 100 010 10  Transfer X to A
    tax 0xaa - 101 010 10  Transfer A to X
    dex 0xca - 110 010 10  Decrement X
    nop 0xea - 111 010 10  No Operation

    inc 0x1a - 000 110 10  Increment A (65C816)
    dec 0x3a - 001 110 10  Decrement A (65C816)
    phy 0x5a - 010 110 10  Push Y (65C816)
    ply 0x7a - 011 110 10  Pull Y (65C816)
    txs 0x9a - 100 110 10  Transfer X to SP
    tsx 0xba - 101 110 10  Transfer SP to X
    phx 0xda - 110 110 10  Push X (65C816)
    plx 0xfa - 111 110 10  Pull X (65C816)

Other 65C816 Instructions

    cop 0x02 - 000 000 10  Coprocessor Instruction (software interrupt, see Vectors)
    jsl 0x22 - 001 000 10  Jump Subroutine Long
    wdm 0x42 - 010 000 10  Reserved (2 byte no-op; 0x42 0xfb is xfe)
    xfe 0x42 0xfb          Exchange C with E8 and V with E16
    per 0x62 - 011 000 10  Push Effective Program Counter Relative Address
    brl 0x82 - 100 000 10  Branch Always Long
    ldx 0xa2 - 101 000 10  Load X Immediate
    rep 0xc2 - 110 000 10  Reset Status Bits
    sep 0xe2 - 111 000 10  Set Processor Status Bits

    stz 0x9e - 100 111 10  Store Zero Absolute,X

cc = 11
-------

65C816 Instructions

|aaa|opcode|
|---|------|
|000|ora
|001|and
|010|eor
|011|adc
|100|sta
|101|lda
|110|cmp
|111|sbc

|bbb|addressing mode|
|---|---------------|
|000|sr, s (2 bytes, stack relative)
|001|[dp] (2 bytes, direct page indirect long)
|010|
|011|absolute24 (4 bytes)
|100|(sr, s), y (2 bytes, stack relative indirect)
|101|[dp], Y (2 bytes, direct page indirect long indexed)
|110|
|111|absolute24, x (4 bytes, absolute long indexed)

Other 65C816 Instructions

    phd 0x0b - 000 010 11  Push Direct Register
    pld 0x2b - 001 010 11  Pull Direct Register
    phk 0x4b - 010 010 11  Push Program Bank Register
    rtl 0x6b - 011 010 11  Return from Subroutine Long
    phb 0x8b - 100 010 11  Push Data Bank Register
    plb 0xab - 101 010 11  Pull Data Bank Register
    wai 0xcb - 110 010 11  Wait for Interrupt
    xba 0xeb - 111 010 11  Exchange AH and AL

    tcs 0x1b - 000 110 11  Transfer A to SP
    tsc 0x3b - 001 110 11  Transfer SP to A
    tcd 0x5b - 010 110 11  Transfer A to Direct Register
    tdc 0x7b - 011 110 11  Transfer Direct Register to A
    txy 0x9b - 100 110 11  Transfer X to Y
    tyx 0xbb - 101 110 11  Transfer Y to X
    stp 0xdb - 110 110 11  Stop the Clock
    xce 0xfb - 111 110 11  Exchange C with E8

65C832 Notes
------------

The mvn/mvp instructions originally had the syntax:

    mvn {src bits [23:16]}, {dst bits [23:16]}

The instruction puts {dst bits [23:16]} into dbr.

The object code is in WDC order: opcode, dst bank, src bank (so
"mvn 0x01, 0x02" is 54 02 01). naken_asm emits this order from commit ab593fc
(2026-12-18). An older naken_asm emits the source bank first: get a newer one
and assemble the code again.

    mvn causes X/Y to increment on every byte copied.
    mvp causes X/Y to decrement on every byte copied.
    Index X is src.
    Index Y is dst.
    A is the number of bytes minus 1.

With 8 or 16 bit X/Y, the operands give the banks and X and Y give the
addresses in them.

With 8 bit X/Y, X and Y wrap from 0xff to 0x00 (and back for mvp)
inside page 0 of their banks. Their upper bits are 0.

With 32 bit X/Y, the mvn and mvp instructions don't have operands. X (src)
and Y (dst) point to 24 bit addresses, and all 32 bits of X and Y step. The
dbr register is not used and does not change.

The count is the 16 bit C (A[15:0]), also when A is 8 bit. A[31:16] is kept.
Only with 32 bit A and 32 bit X/Y, all 32 bits of A are the count.

Examples:

    mvn 0x01, 0x02   (In 8 or 16 bit X/Y mode)
    .db 0x54         (mvn in 32 bit X/Y mode)
    .db 0x44         (mvp in 32 bit X/Y mode)

In 32 bit X/Y mode, write the opcode with .db. naken_asm accepts mvn and mvp
without operands, but it adds two 0 bytes. The CPU runs these bytes as
instructions (0x00 is brk) and probably crashes. The same happens if you give
operands in this mode. An [optional patch](docs/naken-asm.md) for naken_asm
corrects the form without operands.

Vectors
-------

BRK and COP are software interrupts. They push PC + 2 and P (and, outside
W65C02 emulation, PBR first), set I, clear D and PBR, and jump through a
vector in bank 0 that depends on the mode (W65C832 data sheet Table 6-2):

    Mode                  COP      BRK      NMI      IRQ
    W65C02 Emulation      0xfff4   0xfffe   0xfffa   0xfffe
    W65C816 Emulation     0xffe4   0xffe6   0xffea   0xffee
    W65C832 Native        0xffd4   0xffd6   0xffda   0xffde

IRQ and NMI work the same way with the address of the next instruction. In
W65C02 emulation B is set in the pushed P for BRK, and clear for IRQ and NMI.
RTI returns from all of them.

* irq is a level (1 = request) and is taken while I is 0. A change of I by
  CLI, SEI, PLP, REP or SEP counts one instruction later, as on a 6502.
* nmi is taken on its rising edge.
* WAI waits for either. If I is 1, an IRQ only ends the wait.
* MVN and MVP can be interrupted between two bytes and go on after RTI.
* Reset sets I.

Both inputs have to be synchronous to raw_clk. They exist when TANG_NANO is
defined and NO_INTERRUPT_PINS is not; other builds have them tied to 0. There
is no ABORT input.

With the memory map below, the vectors are in Bank 3 (SD card), so a program
that uses interrupts has to put them there.

Differences from the WDC data sheet
-----------------------------------

| Item | WDC data sheet | This core |
|---|---|---|
| mvn and mvp with 8 bit X/Y in a W65C832 mode | 1 byte | 3 bytes, as with 16 bit X/Y |
| Reset | Reads the start address at 0xfffc | Starts at 0x4000 or 0xc000. Reads no vector |
| Cycle counts | Its own table | Different. One CPU step takes 1 clock. Each byte read from or written to an I/O register or the SD card takes 1 more. RAM and ROM take no more |
| ABORT | Input and vectors | None |
| dbr after an interrupt, brk or cop in W65C02 emulation | 0 | Does not change. The SingleStepTests vectors for the 65816 have the same result for brk and cop |
| jsl and jsr (abs, x) | Push before the last operand byte is read | Read all operand bytes, then push |
| brk and cop | Read the second byte | Skip the second byte |

The data sheet does not answer all questions, for example the opcode of xfe.
[CPU rules](docs/w65c832-rules.md#choices-of-this-project) has all choices of
this project, with the reasons.

Memory Map
----------

![Data bus: CPU, memory_bus, the modules behind it, outside pins and the memory map](docs/images/system-bus.svg)

This implementation of the W65C832 has 4 banks of memory in the first 64KB.

* Bank 0: 0x0000-0x3FFF: RAM (4096 bytes, repeated)
* Bank 1: 0x4000-0x7FFF: ROM (4096 bytes from rom.txt, repeated)
* Bank 2: 0x8000-0xBFFF: Peripherals
* Bank 3: 0xC000-0xFFFF: SD card, read only

All addresses from 0x010000 to 0xFFFFFF also go to the SD card. The card is
read 512 bytes at a time into a buffer in the FPGA. The byte address on the
card is the CPU address. The CPU waits while a page loads.

Build with the define `SD_SECTORS`, for example `-DSD_SECTORS=4`, for a faster reader
(`src/sd_cache.v`):

* The buffer holds this number of pages: 2, 4, 8 and so on. With another number the build stops. A new page takes the place of the
  oldest one. A program that uses a few pages in turn does not load them again.
* The CPU goes on when its byte is there. It does not wait for the full page.
* A write to the card area does not load a page.

Without the define the buffer holds one page. `tangnano20k/build.py` sets 4 for `system` and
`iotest`.

Both readers (`src/sd_card.v` and `src/sd_cache.v`) send byte addresses, so SDHC and
SDXC cards do not work.

On start up the chip will execute code from Bank 1. If the program
select button is pushed on reset code will start from location 0xc000
in Bank 3.

Peripheral Registers
--------------------

The peripherals area contains the following:

* 0x8000: input from push button: bit 0 is 1 while it is pressed. In `monitor`, it says if S1 was the reason of an
  interrupt: see [Math unit](docs/math-unit.md#with-a-handler)
* 0x8001: SPI_TX0
* 0x8003: SPI_CTRL0: write bit 1: SPI start, read bit 0: busy
* 0x8004: SPI_RX0
* 0x8005: SPI_DIVISOR0: 0 to 7
* 0x8008: ioport0 output, 1 pin (bit 0)
* 0x8009: MIDI note value (60-96) to play a tone on the speaker or 0 to stop
* 0x800a: ioport1 to ioport4 outputs (bits 0 to 3)
* 0x800b: UART TX buffer
* 0x800c: UART RX buffer
* 0x800d: UART CTRL - bit 2: sending, bit 1: rx_ready, bit 0: tx_busy. See below
* 0x800e: SPI_TX1
* 0x800f: SPI_RX1
* 0x8010: SPI_CTRL1: write bit 1: SPI start, read bit 0: busy
* 0x8011: SPI_IO1: bit 0: cs
* 0x8012: SPI_DIVISOR1: 0 to 7
* 0x8013: SD card load count (number of times a page was loaded)

UART CTRL, read only:

| Bit | Name | Without a send buffer | With a send buffer (define `UART_BUFFER`) |
|---|---|---|---|
| 0 | tx_busy | 1 while a byte is sent | 1 while there is no room for a byte |
| 1 | rx_ready | 1 when a byte came | The same |
| 2 | sending | Always 0 | 1 until all bytes have left the pin |

* **Before each byte, wait until bit 0 is 0.** Then the program is right with and without a buffer.
  A byte that is written while bit 0 is 1 is lost.
* **Do you need to know that all bytes are sent?** Wait until bits 0 and 2 are both 0
  (`and.b #5`). This is also right with and without a buffer.
* The buffer is off without the define. Its value is the number of bytes, a power of 2:
  `-DUART_BUFFER=2048`, and add `src/uart_buffer.v` to the sources. `tangnano20k/build.py` does this
  for `system`, `iotest` and `cardtest`. 2048 bytes need one block RAM.
* When nothing waits, a program can write 2049 bytes with no wait: 2048 in the buffer and one on the line.
* The buffer does not make the line faster. It only takes away the wait for it.
* A reset of the CPU does not delete the bytes that wait. They still go out.

Multiplier, 32 x 32 bits = 64 bits, no sign (define `MULTIPLIER`):

| Address | Register | Access |
|---|---|---|
| 0x8020 to 0x8023 | Operand A, low byte first | Read and write |
| 0x8024 to 0x8027 | Operand B, low byte first | Read and write |
| 0x8028 to 0x802f | Product A x B, low byte first | Read only |

* **Write the operands, then read the product.** There is no start and no busy bit: the product is ready
  for the first read after the write, also with a direct page address.
* The bytes can come in any order, with 8, 16 or 32 bit instructions. INC, ASL and so on work too.
* All 32 bits of A and B count. For 8 or 16 bit code, set the upper bytes to 0 one time at the
  start. Power-up and reset also set them to 0.
* **An interrupt handler that uses it** must save A and B (8 bytes) and write them back at its end.
  Then the product is right again too. It does not matter where the interrupt came.
* **Numbers with a sign:** the low half of the product is right when both operands have a sign and 32 bits.
  So for a 16 bit value, extend the sign to 32 bits, or take the sign out before and put it back. For
  the high half of 32 x 32 bits: if A is negative, subtract B from it. If B is negative, subtract A from it.
* The part does not exist without the define. Then add `src/multiplier.v` to the sources too.
  `tangnano20k/build.py` does this for `system`, `iotest` and `cardtest`, not for `monitor`.
* With the define `MULTIPLIER_BLOCK` too, it uses a multiplier block of the Gowin FPGA. Programs see no difference.
* Example: `test/lcd_multiplier.asm`, the Mandelbrot of `test/lcd.asm`.

```
lda.w #1234          ; 16 bit A. The upper halves of the operands are 0
sta 0x8020
lda.w #5678
sta 0x8024
lda 0x8028           ; bits 0 to 15 of the product
ldx 0x802a           ; bits 16 to 31
```

**Division by a fixed number:** `test/divide.inc` multiplies by 2^k / d and then shifts. It needs a
32 bit A. `python tools/divide_constant.py 10` gives the line for a divisor. Each divisor from 2 to
0xffffffff works, and the quotient is right for each 32 bit number. Example: `test/print_decimal.asm`
prints numbers on the serial port.

| Simulated clocks, with the remainder | Shift and subtract | With the multiplier |
|---|---|---|
| One division by 10 | about 2650 | about 215 |
| One division by 7 (33 bit constant), old CPU | about 3580 | about 310 |
| One division by 1000000007 (33 bit constant, 30 shifts), old CPU | about 3110 | about 500 |
| `test/print_decimal.asm` with 111 numbers | 1981225 | 304822 |

Measured on 2026-12-26 with `tangnano20k/tb/bench/run.py`. The two lines with "old CPU" are from before RAM and
ROM got the address one clock early. They were not measured again and need fewer clocks now.

Math unit (define `MATH_UNIT`, in the designs `monitor`, `system`, `cardtest` and `iotest`):

| Address | Register | Access |
|---|---|---|
| 0x8030 to 0x8033 | DATA: a number for the unit, or a result. Low byte first | Read and write |
| 0x8034 to 0x8037 | STATUS: bit 7 busy, 6 done, 2 overflow, 1 error, 0 flag | Read. Write only 0x8034 |
| 0x8038 | CONTROL: automatic start, interrupt | Read and write |
| 0x8039 | REG: number of the register for DATA | Read and write |
| 0x803a | START: starts a program of the user page | Write only |
| 0x803b | START_LIB: starts a program of the library | Write only |
| 0x803c | AUTO_PC: address of the automatic start | Read and write |
| 0x803d | PROGRAM: next byte of the program memory | Read and write |
| 0x803e | PADDR: address for PROGRAM | Write only |
| 0x803f | ID: 0x31 | Read only |

How to use it, with examples: [docs/math-unit.md](docs/math-unit.md).

SPI clock: raw_clk / 2 with divisor 0, raw_clk / 2^(n + 2) with divisor n = 1
to 7.

Color LED registers, 8 bits each, read and write:

| Address | Register |
|---|---|
| 0x8014 | Red |
| 0x8015 | Green |
| 0x8016 | Blue |

* These registers exist only in builds with the define `RGB_LED`.
  `tangnano20k/build.py` sets it. The root `Makefile` does not.
* Power-up and reset set them to 0 (LED off).
* The LED on the Tang Nano 20K is very bright. A value of 0x10 is enough.
* [Example program](tangnano20k/README.md#example-set-the-color)

The UART speed is set at build time: raw_clk divided by UART_CLKS_PER_BIT.
The default (1250) gives 9600 baud at 12 MHz (iceFUN). The Tang Nano 20K build
uses 115200 baud (67.5 MHz, 586). Reading from UART RX clears rx_ready.

The speaker notes and the SD card clock are right for a 12 MHz clock. For a faster
clock, build with the define `RAW_CLK_HZ`, for example `-DRAW_CLK_HZ=67500000`.
Without it, the notes are too high and the SD card starts with a faster clock.
`tangnano20k/build.py` sets it for `system` and `iotest`.
