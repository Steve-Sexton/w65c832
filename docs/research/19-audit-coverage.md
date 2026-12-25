ready

Verdict: the board tests cover most of the CPU, but five things that the core claims have no board test that can fail:
read-modify-write order, 32 bit decimal, MVN in 65816 mode, four of the eight 65832 width modes, and the clock divider reset.

Commit 5d9138e. I did not use the board. "Board" below means: the test passed on the board (docs/testing.md at 33fb1b9 and audit/reports/board.md),
and I checked in simulation or in the source what that test can see.

## How I checked

I put planted defects in copies of the core. I ran them in the real board design `sst` (Verilator, serial bit time 4 clocks, not 27)
with the same tests that the PC tool sends: default selection, seed 1, 50,408 + 32,493 = 82,901 tests. The totals agree with the board.
The correct core passes all 82,901. I also ran the defects in `irqtest` (4 modes, IRQ, 3 delays) and `iotest` (short form of run_board_tb.py).

| Planted defect | sst + vectors: tests that fail | irqtest | iotest |
|---|---|---|---|
| Read-modify-write writes the low byte first | **0** | pass | pass |
| Store writes the high byte first | **0** | not run | not run |
| Every write is done twice | **0** | pass | pass |
| Store reads its target first | **0** | pass | pass |
| No reset of the clock divider | **0** | pass | pass |
| 32 bit decimal does only 4 digits | **0** | pass | pass |
| MVN with 16 bit X/Y steps Y by 2 | **0** | pass | pass |
| Wrong operand size in 3 width modes of the 65832 | **0** | pass | pass |
| STP is a jump to itself | **0** | pass | pass |
| X/Y bits 31:16 kept by 42 FB into 65816 mode | 4 | pass | pass |
| (dp,X) reads the high byte from the next page | 3 | not run | not run |
| FB also swaps V and E16 | 169 | not run | not run |
| 42 with any byte is XFE | 221 | not run | not run |
| 42 FB does not swap V (830 tests only) | 827 | not run | not run |

`board.py klaus` was not run with the defects. From the source: its decimal suite must end with no bus access, so it can see the STP defect.

What the tools compare (read in singlestep_board.py `judge`, sst_memory_bus.v):
A, X, Y, S, D, DBR, PBR:PC, P, E8, E16, the last value of each listed memory byte, and the number of writes to other addresses.
Not compared: write order, double writes, reads, number of accesses, cycle count. For WAI and STP only "did not go on" is compared.

## D6 rules

| Rule | Best evidence | Which test, how many |
|---|---|---|
| FB = XCE, V does not change | **Board** | V=0/V=1. 6502: 45/55. 65816: 54/46. 65832 E8=1: 45/51. 65832 E8=0: 13/19 |
| 42 FB = XFE | **Board** | Each sst test uses it to set and read the mode, from all 4 modes. 32 vectors with random C, V, X, Y start in 65832 modes |
| 42 + other byte = 2 byte NOP | **Board** | 200 SingleStepTests (always EA), 96 vectors (random byte). All 255 bytes: simulation only (tb_65832 D76) |
| NMI next to 42 FB | **Board** | irqtest, NMI kind. Planted wrong PC after 42 FB: 8 errors in delays 0 to 400 |
| IRQ next to 42 FB | Simulation or proof only | formal/run.py. irqtest has I = 1 at each 42 FB: the same planted defect gives 0 errors (all 3585 delays) |
| X/Y[31:16] = 0 in 65816 mode | **Board**, thin | 4 vectors |
| 9 stack instructions leave page 1 | see next table | |
| (dp,X) at $xxFF, DL not 0 | **Board** | Default run: 3 tests (21, 41, C1). `--count 1000`: 32 tests, all 8 opcodes |
| Read-modify-write order, 16 and 32 bit | Simulation or proof only | formal/run.py, tb_65832, singlestep/run.py. 8 bit has one byte: no order |
| Clock divider reset | Simulation or proof only | formal fv_step rule 18, tb_reset_bus. All designs run on the board, but none can fail for this |

Tests that leave page 1, by run. The board agent ran `--count 1000` today (503,947 pass). I made the same selection (503,947) and counted:

| | JSL | JSR (a,X) | PEI | PEA | PER | PHD | PLD | RTL | PLB |
|---|---|---|---|---|---|---|---|---|---|
| Default, 100 per file | **0** | **0** | **0** | 1 | **0** | 1 | 1 | 1 | 2 |
| `--count 1000` | 9 | 5 | 4 | 9 | 3 | 8 | 13 | 14 | 4 |

So: the run that docs/testing.md gives does not test 4 of the 9. The defect "stays in page 1" passes there for those 4.
With `--count 1000` each of the 9 defects fails, and the (dp,X) defect fails in all 8 opcodes (30 tests). **Best evidence for all 9: Board, but only by today's longer run.**

## CPU

| Feature | Best evidence | Note |
|---|---|---|
| 256 opcodes, 6502 and 65816 mode | **Board** | 511 of 512 files. 54.n (MVN) has 0 tests, 44.n has 3 |
| 256 opcodes, 65832: A32/X32, A32/X8, A8/X32 (E8=1), A16/X32 (E8=0) | **Board** | About 8,120 vectors each |
| 65832: A8/X8 (E8=1); A16/X8, A8/X32, A8/X8 (E8=0) | Simulation or proof only | 0 vectors start there. A8/X32 with E8=0 runs a little in irqtest and iotest |
| Decimal, 8 bit | **Board** | Klaus decimal, all operand pairs; sst |
| Decimal, 16 bit, 65816 mode | **Board** | 456 sst tests |
| Decimal, 32 bit, and 16 bit in 65832 | Simulation or proof only | make_vectors.py sets D = 0 for ADC/SBC. irqtest uses SED but compares only with its own first run |
| MVN/MVP, 65832 form | **Board** | 256 vectors; iotest 600 bytes from the SD model over a sector border |
| MVN/MVP, 65816 and 6502 form | MVP: **Board**, thin (3 and 2 tests). MVN 65816: Simulation or proof only. MVN 6502: 1 test | irqtest runs MVN but has no fixed expected value |
| BRK, COP | **Board** | 400 sst tests; only 8 vectors in 65832; iotest: vector number in 4 modes |
| IRQ, NMI | **Board** | irqtest at 3585 clocks, 4 modes; Klaus interrupt; iotest vectors |
| WAI | **Board** | irqtest: IRQ with I=0 and I=1, NMI, in 4 modes |
| STP | **Board** in 6502 mode (Klaus decimal). Other modes: only "did not go on" | |
| Reset | **Board** | S1, link stop/start, iotest second start. Reset values of D, DBR and flags: not compared on the board |
| Bus stall (bus_halt) | **Board** | Only iotest, with the SD card model: loads, vectors, block move |
| Cycle count | Read only (against a real chip); proof for the core's own count | No board test compares it |
| button_halt | Not verified | Tied to 1 in all designs |

## Board parts

| Part | Best evidence | Note |
|---|---|---|
| UART | **Board** | selftest: 3 x 3072 bytes, 254 byte values |
| SPI 0 and 1 | **Board**, inside the FPGA | iotest loops at the pins. No external device |
| SD card, start from SD | **Board** with a model in the FPGA | Real card: Not verified. `--sd` prints 16 bytes, checks nothing |
| Speaker | **Board**, counter in the FPGA | Notes right for 12 MHz only (known). No sound part |
| LEDs 0 to 5 | **Board** | iotest reads the pin level |
| S1, S2 | **Board** | A person pressed them |
| Color LED | **Board** | iotest reads the pin; a person saw it |
| IRQ, NMI, program select pins | **Board**, driven by the FPGA | No external signal: Not verified |
| Header wiring, external parts | Not verified | |
| ROM 4 KB, RAM 4 KB | **Board** | selftest. RAM only 0x0400 to 0x0FFF for all bits |

## The four designs

Same source files and same defines in all four: `w65c832.v`, `addressing_mode.v`, `reg_mode.v`, `-DTANG_NANO -DRGB_LED` (build.py). 27 MHz, no PLL.

| | system | iotest | cputest | sst |
|---|---|---|---|---|
| Bus module | src/memory_bus.v | the same | 64 KB RAM | test stream |
| Stalls | yes (SD) | yes (SD model) | none | none |
| CPU test on the board | self test only | 11 groups | Klaus, irq, ram | vectors |
| Max MHz (estimate) | 77 | 80 | 66 | 81 |

Each design has its own synthesis and placement. The opcode tests ran on `sst`, not on the gates of `system`. In `system` itself only the self test ran:
65832 mode with X at 32 bits, no interrupt, no decimal, no block move.

## Gaps and the smallest board test for each

| # | Gap | Smallest test | New bitstream? | Tried in simulation |
|---|---|---|---|---|
| 1 | Read-modify-write order | Program for `cputest`: delay 0, I = 0, `TSB $BFFC` with A = $0100. High byte first: no IRQ. Low byte first: 1 IRQ | No | Yes, 16 and 32 bit: correct core 0, defect 1. It shows the order of the lowest two bytes |
| 2 | 32 bit decimal | Vector file with D = 1 for `singlestep_board.py vectors` | No | Yes: 120 vectors, correct core passes, defect fails 60 |
| 3 | MVN/MVP in 65816 mode | Vector file with moves of 1 to 14 bytes | No | Yes: 40 vectors, correct core passes, defect fails 10 |
| 4 | Four width modes of the 65832 | make_vectors.py with the 4 other E8, M, X settings | No | Yes: 8,124 vectors, correct core passes, defect fails 3,670 |
| 5 | Stack edge and (dp,X) in the normal run | Folder with the 17 files (9 stack, 8 dp,X), `--count 3000`: 51,000 tests, about 1 min | No | Selection counted: each file has 5 or more edge cases. `--count 1000` on this folder ran in simulation: all 10 defects are found |
| 6 | Write order, double writes, extra reads | Counters and an order number in sst_memory_bus.v, sent with the answer | Yes | No |
| 7 | IRQ next to 42 FB | irqtest with I = 0 in `enter` and `leave` | No | No |
| 8 | STP in the other 3 modes | Program with STP on `cputest`; the tool must see no bus access | No | No |
| 9 | Clock divider reset | No useful board test: the core runs with either phase. Keep the proof | - | - |
| 10 | Real SD card | SDSC card (not SDHC) with known data, `selftest_board.py --sd` with a check | No | - |
| 11 | Header pins | Wires: MOSI to MISO, PORT to pins 27 and 28, on `system` | New ROM | - |

## Not checked

- I did not run defects through Klaus, `board.py ram` or the self test. My irqtest runs used 3 delays, not 3585.
- The store order defect ran only in `sst`. Reads were not checked in any board design.
- The IRQ defect next to 42 FB ran over all delays 0 to 3584 in 65832 E8=1 mode only (0 errors); in E8=0 mode for delays 0 to 400.
- No planted defect ran on the real board.
