ready

# Audit "goals": are the 14 requests complete?

Repo at 5d9138e. Method: read of the source, git history, `git ls-remote`, and naken_asm builds of the test programs. No proof, simulation suite or board test was run here.
"Board" below repeats docs/testing.md; the logs are deleted, and agent "board" checks it.

**Verdict:** 13 requests are complete (for the board parts, 3 and 12, as documented). Request 11 is complete in the core, with one README note missing that the study asked for.

## Requests

| # | Request | State | Evidence |
|---|---|---|---|
| 1 | Sweep, delete the FIXME | Complete | d8d8422. The note on `bus_halt` is gone. Two other FIXME notes of Michael Kohn stay in the same file (90, 94) |
| 2 | Tests of others, adapter for snes-tests | Complete | 5867cc0, `tangnano20k/tb/snescpu/run.py` |
| 3 | Load and run on the board | Complete as documented | docs/testing.md "Board tests" |
| 4 | Documents with graphics, arrows | Complete | 7333cb2, d04c88d. 6 SVG files, none uses `marker` now. The look was not checked |
| 5 | IRQ, NMI, color LED documented | Complete | 88a616e, README.md "Vectors", tangnano20k/README.md "Interrupts", "Color LED" |
| 6 | Color LED in the tests | Complete | e45fa29, src/peripherals.v (0x8014 to 0x8016), tools/board.py:304 |
| 7 | FPGA fabric, memory, pins | Complete | a3d6ffb, 324dae6, docs/fpga-*.md. v3923: docs/fpga-pins.md:14 |
| 8 | Update documents, 3 code notes | Complete | ee42c5d, 8a6447c (ram.v, build.py, singlestep_board.py) |
| 9 | Newest naken_asm, comparison | Complete | 533c2ed, docs/naken-asm.md. ab593fc is still the head of naken_asm (ls-remote) |
| 10 | Study | Complete | e33417d, docs/research (16 reports) |
| 11 | D6, 2 faults, clock divider, reports | Core complete, README partly | See the next two tables, and gap 1 |
| 12 | Board tests with D6, merge, push | Complete as documented | 7a98643. src, rtl, asm and tools are the same at 33fb1b9 and 5d9138e |
| 13 | simple.asm line 42, push | Complete | 592cc40. test/simple.asm:42 is `.db 0x54`. Assembled: byte 54, then `asl` (0e 23 02) |
| 14 | naken_asm patch, documents, push | Complete | 5d9138e, tools/naken_asm (2 patches), docs/naken-asm.md. The patches were not applied here |

## D6 rules in src/w65c832.v (Read only)

| Rule | Result | Lines |
|---|---|---|
| 1. FB = XCE, 42 FB = XFE, other 42 = 2-byte NOP | Agrees | task `exchange` 539, STATE_WDM, decode 999 |
| 2. 9 stack instructions leave page 1, then S high = 01 | Agrees, all 9 opcodes | `stack_16` 229 on, STATE_PUSH_2, STATE_POP_WB |
| 3. X/Y[31:16] = 0 in 65816 mode | Agrees. Set on entry; 16 bit writes touch only 15:0 | `exchange`, WRITEBACK_X/Y, POP_WB, MOVE_BLOCK_5 |
| 4. (dp,X) high byte from the same page | Agrees | STATE_FETCH_INDIRECT_2 |
| 5. Read-modify-write high byte first, stores low first | Agrees | `is_store`, `wb_byte`, WRITEBACK_MEM_0 |
| 6. MVN/MVP 1 byte with 32 bit X/Y, else 3 | Agrees | STATE_MOVE_BLOCK_0, _5 |
| 7. DBR kept at an interrupt | Agrees | task `begin_interrupt` |
| 8. Vectors and pushed bytes | Agrees with the README table | `begin_interrupt` calls |
| 9. TSC/TDC, reset address, no ABORT | Left as they were | OP_TSC, OP_TDC, STATE_DELAY_LOOP |
| M = X = 1, X/Y[31:8] = 0 on entry to 6502 mode | Agrees | `exchange` |

| Small fault | Result |
|---|---|
| MODE_NONE declared 2 times | Fixed: 1 line left, addressing_mode.vinc:13 |
| ioport_0 connected 2 times | Fixed: 1 connection left |
| Clock divider without reset | Fixed: `clock_div` gets 0 while button_reset is low. `count` has no reset, it drives only debug LEDs |

## Gaps

| # | Weight | Gap |
|---|---|---|
| 1 | Medium | README does not say that the 3-byte MVN/MVP with 8 bit X/Y in a 65832 mode differs from the literal data sheet. docs/research/8-judge.md check 4 says "write in the README that this differs". README also does not say that the reset address and cycle counts differ from WDC (section 4: "Keep them in the README") |
| 2 | Medium | The reference model and the proof specification name rules R1-R25 of `w65c832_32bit.md`. This file is not in the repo: formal/spec65832.v:2, tb/tb_65832.v:3, 1624, tb/tb_opcodes.v:2074 |
| 3 | Low | Bench headers name files of the old project: flat_memory_bus.v:1-33, tb_opcodes.v:3-26, tb_irq.v:1-2, 35, 975, tb_65832.v:1952, tb_klaus.v:5. tb_irq.v:10 and 618 also say that reset reads the vector at $FFFC. This core does not (docs/architecture.md, tb_irq.v:97) |
| 4 | Low | `ifdef SYS_CPU` blocks in flat_memory_bus.v, tb_65832.v, tb_irq.v: nothing in the repo sets SYS_CPU. Dead code from the old project |
| 5 | Low | tb/snescpu/snes_top.v is used by run.py, so it is not dead. But since 67b36cb it only renames sst_top |
| 6 | Low | src/memory_bus.v:101 says address[14:13]; the code uses [15:14]. Note of Michael Kohn, not found in request 8 |
| 7 | Low | Ignored files are left: tangnano20k/build (about 26 MB, bitstreams from 19:03 to 19:08) and 2 `__pycache__` folders. Agent "board" can need the bitstreams now |
| 8 | Info | FIXME notes left are all by Michael Kohn: w65c832.v:95, 1188, memory_bus.v:90, 94, sd_card.v:238, sd_card_sdhc.v:251 |
| 9 | Info | docs/research/8-judge.md:201 "Not run yet" and 12-judge2.md section 7 are from before the build. docs/research/README.md gives the present state |

No old statement about xce, xfe, page 1 or write order was found outside docs/research.

## Git

| Check | Result |
|---|---|
| main = origin/main | Yes, both 5d9138e (ls-remote) |
| upstream | main is cff6303, no branch of this work. The pull requests are 1, 2, 3 and 5. The head of 5 (51b49cf) has the same tree as cff6303, so it is older work |
| Local branches | feat/d6-xfe-wdm and feat/tang-nano-20k are both in main |
| Remote branches of the fork | feat/tang-nano-20k is in main. w65c832-instruction-fixes is not an ancestor, but its tree is the same as cff6303 |
| Stash, other worktrees | None |
