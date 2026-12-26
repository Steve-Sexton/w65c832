# CPU speed: what changed and how much faster it is

[Up](README.md)

## Short answer

- In the `system` design the CPU is **about 5 times faster** than on 2026-12-24: 2 times from fewer clocks for
  each instruction, and 2.5 times from a faster clock.
- In the `monitor` design it is about 2 times faster. Its CPU clock is still 27 MHz.
- **A program sees the same CPU.** The instructions, results, flags, interrupts and the order of the bus accesses did
  not change. Only the number of clocks is smaller. So a wait loop that counts instructions is shorter now.

## The numbers

Program: the Klaus functional test, 30,648,048 instructions in 6502 emulation.

| Version | Commit | Clocks for each instruction | Clock of `system` | Instructions each second | `system` | `monitor` |
|---|---|---|---|---|---|---|
| Before | before `fd3bb1b` | 16.24 | 27 MHz | 1.7 million | 1x | 1x |
| A CPU step on each clock, and the PLL | `fd3bb1b`, `b260640` | 10.63 | 67.5 MHz | 6.4 million | 3.8x | 1.5x |
| Rewrite step 1: two blocks | `d8c8389` | 10.63 | 67.5 MHz | 6.4 million | 3.8x | 1.5x |
| Rewrite step 2: early address | `2006d6a` | 8.13 | 67.5 MHz | 8.3 million | 5.0x | 2.0x |

The clocks for each instruction are measured in simulation. The last three columns are calculated from them and
from the clock. Other programs have other numbers, because their instructions are different.

Rewrite step 2 against the version before it, both measured:

| Program | Clocks before | Clocks now | Faster |
|---|---|---|---|
| `test/print_decimal.asm`, shift and subtract | 2,690,429 | 1,981,225 | 1.36x |
| `test/print_decimal.asm`, with the multiplier | 384,367 | 304,822 | 1.26x |

Code and data on the SD card gain less: there the CPU waits for the card.

## What each change does

1. **A CPU step on each clock.** Before, the CPU made one step in two clocks. Now it makes one step on each clock. Only a
   bus access takes one clock more.
2. **A faster clock.** A PLL makes 67.5 MHz from the 27 MHz of the board, for `system` and `iotest`.
   [FPGA fabric](fpga-fabric.md#clock-speed) says why it is not faster.
3. **Rewrite step 1: two blocks.** One block calculates the next values and one stores them. This gives no speed. It makes
   the next steps possible. See [architecture](architecture.md#the-two-blocks-of-the-state-machine).
4. **Rewrite step 2: early address.** RAM and ROM get the address one clock early, so the CPU does not wait for them. I/O
   registers and the SD card still take one clock more. See [architecture](architecture.md#timing).

## How we know that the CPU is still right

- The proofs, the simulations and the board tests of [testing.md](testing.md) passed for each step.
- `tangnano20k/tb/compare/run.py` runs the old and the new CPU side by side. 1,000,000 random cases gave 0 differences.

## Measure it again

```
cd tangnano20k
python tb/bench/run.py --only klaus
```

It needs the tools of [the benchmark](testing.md#benchmark-how-fast-do-programs-run). The numbers are the same on each PC.

## What can come next

A test copy of the CPU needed 2.96 clocks for each instruction of the same program. That is about 11 times faster than the
start, at 54 MHz. This is a trial, not a finished CPU: it had no SD card wait, no monitor and no proofs.

| Step | What | Clocks for each instruction |
|---|---|---|
| 3 | A signal "instruction done", so that tests and proofs need no state numbers | 8.1, no change |
| 4 | Join small steps | about 6.0, estimated |
| 5 | Start the next instruction before the last one ends | 2.96, measured in the trial |
| 6 | Make the longest path shorter, then choose the clock again | no change |

A 32 bit data bus is a separate decision. It helps 32 bit programs, not this one.
