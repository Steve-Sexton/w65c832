# tangnano20k/tb/compare

Runs the same random programs on the old CPU (commit `1239998`, fixed) and on the CPU in `src`, in Verilator.
It shows that programs see no difference when a rewrite changes the clocks or the states of the CPU.
Run `python tb/compare/run.py` from `tangnano20k`. It needs git, Verilator and g++.

[Up](../README.md)

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
| [`run.py`](run.py) | Builds and runs both CPUs. `--repo`, `--commit`, `--cases`, `--seed`, `--case`, `--selftest` |
| [`cmp_main.cpp`](cmp_main.cpp) | Makes the programs and the interrupts, is the memory of each CPU, compares |
| [`cmp_top.v`](cmp_top.v) | Test wrapper. Its marked part is the only place that knows the inside of the CPU |
| [`.gitignore`](.gitignore) | Ignores `build/` |

## What it compares

- **At the start of each instruction:** A, X, Y, S, D, DBR, PBR, PC and all flags with E8 and E16.
- **For each case, in order:** all writes, and all reads of the I/O area `0x8000` to `0xbfff`, with address and value.
  Each one must happen exactly one time. The same writes in the same order also give the same memory.
- **While WAI or STP stops the CPU:** the registers without PC, and what wakes it.
- **Not the clocks**, and not the reads of memory without an effect.

## The cases

- Half of the cases start with a given opcode: all 256 opcodes in all 13 modes, in turn. The others are programs
  of 4 to 43 instructions.
- The registers and operands are often at an edge: page, bank, stack, I/O registers, `D` with and without a low byte.
- One case in 4,096 starts with a reset.
- The old and the new CPU get different SD card waits. In each clock without valid data the memory gives a wrong byte.
- The run fails if an opcode did not run in a mode, or if a kind of interrupt, a cut block move, a sleep, a stop, a reset
  or an I/O access never came.

## When the interrupts come

The two CPUs need different numbers of clocks. So a clock number is no common moment. The test uses two others:

- **The start of an instruction.** The line goes up in the clock after it. The CPU takes the interrupt after this
  instruction.
- **The first read after a given number of writes.** This hits a block move between two bytes, and an NMI
  in the middle of an interrupt entry.

IRQ goes down at the start of a later instruction. NMI is a pulse of one clock, or lasts for 2 instructions.

**Left out:** an interrupt that comes in the last clocks of an instruction. A faster CPU can take it one
instruction earlier or later, and both are correct. `tb_irq.v` and the proofs look at these moments.

## When the CPU changes

- **Other states or registers:** change the marked part of `cmp_top.v`. The text there says what the signals must do.
- **Early memory ports:** `run.py` looks for `.early_address` in `w65c832.v`. A CPU with these ports runs with all of the
  memory fast, none of it, and a mix. The I/O area is never fast. The test also checks that `early_address` and
  `early_write` agree with the access that follows.
- **The self test does not find its text:** give the defect in `run.py` its new text. Do not remove it.

The self test also makes a trial CPU with the early ports from the old CPU. It must show no difference.

## What it cannot see

- An error that is in both CPUs. The other tests look for these.
- Code that runs in the I/O area. A case ends there.
- The halt button, the debug port and the monitor.
- The real `memory_bus.v` and its parts. The memory here is a model.
