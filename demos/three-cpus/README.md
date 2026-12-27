# demos/three-cpus

Three CPUs, one chip. A small task switcher runs three tasks on one W65C832: the first as a 6502, the
second as a 65816, the third as a 65832. All three calculate the same Fibonacci numbers.

**Status:** the demo passed in simulation. On 2026-12-26 it ran on the real board (Tang Nano 20K v3923) with equal numbers.
A person saw it there and pressed S1: it works.

[Up](../README.md)

## What you see

Page 2 of the HDMI screen, at full speed:

| Place | What it shows |
|---|---|
| Color LCD | The names 6502, 65816 and 65832. The bright one runs now. One block = 8 bits of A: 1, 2 or 4 blocks. The bar grows with each number, up to F(47) |
| Text LCD | The number of each CPU, and how many ADC it needs for 32 bits: 4, 2 or 1. `>` = it runs now |
| Program output | One line for each CPU at the end of its run, with its mode and its result: all show 2971215073 |
| Color LED on the board | Orange, green or cyan, as the name that runs |
| Page 1 (key P) | The MODE box changes between 6502, 65816 and 65832 |

**Press S1 at any time.** The CPU that runs stops in the middle of its work, and the next one goes on.
Later the first one continues at the same place. The results stay equal. The last line of a round says it:
`3 CPUs, the same number. S1 came 0006 times, and nothing is lost.`

A round has 47 numbers for each CPU and takes about 9 seconds. After each 8th number a task gives the CPU to the next one (COP).
At its end there is a pause of about 2 seconds: you can read the results. The 6502 does the pause.

What S1 does, for each moment:

| When S1 comes | Who goes on | The line in the text |
|---|---|---|
| Two or three CPUs still have work in this round | The next CPU that has work | `S1: IRQ in 6502 mode. This task waits, the next CPU goes on.` |
| Only one CPU still has work | The same CPU | `S1: IRQ in 65832 mode. The other two are done, so this task goes on.` |
| The pause. It ends when the title comes again | The 6502, with the rest of the pause | No line. The results stay on the screen |

- The text LCD counts each press, also in the pause.
- The text shows the first 3 presses of a round. More lines do not fit on page 2.

## What is special about the 65832 here

- **The mode can be saved like a register.** `42 FB` (XFE) puts the old E8 into C and the old E16 into V. So
  the kernel saves the mode with `sec, clv, XFE, php`. Later `plp, XFE` brings it back. One kernel serves all three modes.
- **The first line of the kernel works in each mode.** COP and IRQ have a vector for each mode, but all of them
  point to the same code.
- **RTI does not restore the mode.** It must run in the mode of the interrupt. So XFE comes just before it.
- **The same 10 bytes of code add 8, 16 or 32 bits.** The macro `ADD` has the same five instructions with the same bytes in all three
  tasks. Only the width of the registers is different.
- The kernel uses 32 bit registers: one ASL moves a line of a name, and one decimal ADC adds 8 digits.

Rules: [w65c832-rules.md](../../docs/w65c832-rules.md), R21 (interrupts), R23 to R25 (change of the mode).

## Start it

You need a Tang Nano 20K with the design `monitor`. [HDMI monitor](../../docs/hdmi-monitor.md) says how to build and load it.
Run this in `tangnano20k`:

    python tools/monitor.py ../demos/three-cpus/three_cpus.asm

Then press **+** until the tool says `full speed`, and **P** for page 2. Now press **S1**.

If S1 starts the program again, press **U** one time. Then S1 is the interrupt again. The board keeps the
setting of U when you load a new program.

To see the change of the mode in single steps: go to page 1 (P), press **B**, then **I**, then S1. The CPU stops at the
first instruction of the kernel. Each **S** is one step. The MODE box changes after `XFE`, if
the task was a 6502 or a 65816.

## Measured numbers

All numbers are from the simulation.

| What | 6502 | 65816 | 65832 |
|---|---|---|---|
| One 32 bit addition (`clc` and all `ADD`) | 223 clocks | 133 clocks | 88 clocks |
| Time between two numbers, almost all of it is a wait loop | 44.3 ms | 44.1 ms | 44.1 ms |
| Kernel call SHOW: number to decimal, bar and text LCD | 0.80 ms | 0.80 ms | 0.80 ms |

- The 65832 addition is 2.5 times faster than the 6502 addition, not 4 times: the bus has 8 bits.
- These times are from the Clocks counter of the whole design, at 27 MHz.
- One round of the program as it is: 8.6 s with its pause, in the CPU bench. The LCDs and the serial port take no time there.
- The waits make the program slow enough for a person. They are constants at the start of the program.

## The test

    python -B check.py

It needs no board. It needs Verilator, g++ and naken_asm, as the runners in `tangnano20k/tb`. It takes about
6 minutes. It must say `22 of 22 jobs passed`.

| Part | What it checks |
|---|---|
| `design` | The whole monitor design, loaded by the real PC tool. S1 on its pin. All dots of the color LCD, both texts, and the MODE box, read from the picture. The registers of a task before and after an S1. S1 in the pause |
| `cpu` | The CPU with a flat memory. After each switch: the text, the text LCD and all 6,144 dots, and the color LED against a Python model. One round with the real waits. S1 at each clock of the pause and at the change to the next round. S1 when one or two CPUs are done. One changed bit in the number of each CPU must give the line `ERROR` |
| `sweep` | S1, and then S2, at each clock of three windows for each task: the first 320 clocks of the kernel after a COP, 160 clocks from its end (`leave`) on, and one step of the task. Then S1 before each of the 123 instructions of the tasks, and 300 presses at random clocks |
| `defect` | 6 planted defects, for example RTI without XFE. Each one must be found |

- `bench.cpp` compares A, X, Y, S, D, DBR, PBR, PC, P, E8, E16, the direct page and the stack of a task before and
  after each switch. Each task starts with known patterns in A, X, Y, D and DBR.
- The program has its own check too: at each entry the kernel compares D, DBR, the mode, and the upper half of A
  (not in the 65832 task, which uses it). At the end of a round it compares the three numbers. If one is wrong, the last line says `ERROR`.
- The interrupt windows of `sweep` start with a COP. For the first clocks after an IRQ there are only the random presses.
- Most jobs use a copy with shorter waits. All else in the copy is the same. Two jobs with S1 also use shorter rounds, with 3 numbers for each CPU.

## Files

| File | What it is |
|---|---|
| [`three_cpus.asm`](three_cpus.asm) | The program: the tables, the three tasks, the kernel, the drawing |
| [`three_cpus.hex`](three_cpus.hex), [`three_cpus.lst`](three_cpus.lst) | Output of naken_asm: the machine code (Intel HEX), and the listing with the address and the bytes of each instruction. Made by [`assemble.py`](../../tangnano20k/tools/assemble.py) |
| [`check.py`](check.py) | The test: the model, all jobs, the planted defects. Exit code 0 only if all is right |
| [`bench.cpp`](bench.cpp) | Part of the test: runs the CPU in Verilator, makes S1 and S2 at given clocks, compares the registers |
