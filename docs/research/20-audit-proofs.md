# Report "proofs": what does "proved correct" mean here?

ready. Commit 5d9138e, core file sha256 2cebc8ce... (same as in the repo). No board used. Nothing in the repo changed.

**Verdict:** All proofs and simulations pass again. The core source is proved equal to `spec65832.v`. This does not prove that the FPGA
bits are right, or that the 32 bit rules are what WDC wanted.

## 1. Results of my runs

| Suite | Copied result lines | Time |
|---|---|---|
| formal/run.py | `3852 tasks, 3852 pass, 0 not` / `47/47 caught` / `101600 vectors, 101600 run, 101600 equal` / `RESULT: PASS` | 1121 s |
| formal/bus/run.py | `111/111 caught, in simulation and by the proof` / `98/98 properties have a defect that breaks them` / exit 0 | 147 s |
| tb/run_cpu_tests.py | `all benches passed` (17 benches; tb_65832: 32768 random + 1446 directed) | 582 s |
| run_cpu_tests.py --mutants | `all benches passed` (20 of 20 broken copies caught) | 663 s |
| tb/singlestep/run.py | `run 5080400, pass 5080136, exception 264, fail 0, not run 0` / `RESULT: PASS` | 15 s |
| singlestep --selftest | `SELF TEST: PASS` (13 faults, 35 file checks, all CAUGHT) | 87 s |
| tb/snescpu/run.py | `tests 1610: pass 1610, fail 0, hang 0, not run 0` / `RESULT: PASS` | 8 s |
| snescpu --selftest | `SELF TEST: PASS` (24 lines, all CAUGHT) | 80 s |
| tb/run_board_tb.py | `all benches passed` (tb_sst 41 of 41, 41 of 41 damaged found; 6 LED and 18 design defects found) | 242 s |

How I ran them: one copy of the repo for each lane. `formal/run.py` finds SingleStepTests only next to the repo folder and has no option. I
started it with a small wrapper that sets `check_spec.VEC`. The repo scripts were not changed.

## 2. Extra checks that the project does not have

| Check | Result |
|---|---|
| Unknown values (x) in the source. The solver path for fv_step, fv_move and the bus proofs reads x as 0. That could hide a fault. I ran them again with each x as a free value (`setundef -anyseq`) | fv_step and fv_move: 123 of 123 pass. Bus: all designs pass. fv_insn has free values already (437 inputs in the btor file) |
| Gate level simulation of the `sst` design after yosys `synth_gowin`, with SingleStepTests, E16/E8 mode tests, and 32 bit vectors | 523 of 523, and 512 of 512 (32 bit modes) |
| The same after nextpnr (placed netlist, carry chains as gowin_pack writes them) | 523 of 523, and 512 of 512 |
| The same from the bitstream (`gowin_unpack`) | Not possible with this tool version: it loses the global clock and long wires. No result |

Control: one changed LUT in the netlist: found, but only 1 of 523 vectors saw it (opcode 88). So a small sample can miss a fault in one LUT.

Cost: about 2 min to build and 5 to 7 min to run each, so a gate level check is cheap for `sst`. `cputest` uses SPX9 block RAM, and yosys has a
simulation model for it, so this check is possible too (not run). `system` uses one DPX9B (I expect the same in `iotest`), which has no model in
yosys. My runs are tests, not an equivalence proof. I wrote the model of the changed carry cells from the gowin_unpack rules, so it is not independent.

## 3. What the proof covers

| Covered | How strong |
|---|---|
| 254 opcodes in 13 modes, IRQ and NMI entry: registers, flags, each bus access in order, number of steps | Proof for all values. Bounded, but the bound is the full instruction |
| MVN, MVP any length; WAI, STP any time; bus stall any time | Proof by induction |
| Reset to first instruction; NMI edge; I flag delay | Proof |
| memory_bus, RAM, ROM, UART, SPI, SD reader, registers | Proof by induction, with input rules |
| Empty proofs | Checked: `a_reach` in each fv_insn task, `--presat` in the others, COVER points in the bus simulation. No VACUOUS result |

## 4. What it assumes, and can this hide a fault?

| Assumption | Can it hide a fault? |
|---|---|
| Legal state at each instruction start | No. Each task proves it again at its end, and reset reaches it |
| One clock per CPU step (`cpu_enable` = 1 in the copy) | No. fv_step proves on the real clock that registers hold between steps |
| Memory answers in one step or stalls | No for `system`: proved for RAM, ROM, I/O and the SD reader. **Yes for `cputest` and `sst`:** their memory modules have no proof |
| irq and nmi synchronous to the clock | Not in the core. The two flip-flops in `tang20k_top.v` are only read |
| `button_halt` = 1 | Small. The board ties it to 1 |
| The step from single instructions to whole programs | It is an argument on paper (invariant + same function), not one machine-checked theorem. I find it sound. Klaus, qa and snes-tests support it |
| One solver for each property, one Verilog reader (yosys) for proof and build | A yosys reader fault could hit both. Icarus and Verilator read the same source and agree |
| 47 mutations | They test the harness on named tasks, not each of the 3852 tasks |

Same source and defines? Same five core files. The proof uses `TANG_NANO`; the board uses `TANG_NANO` and `RGB_LED`. In the core `RGB_LED` adds only
an output. `peripherals_rgb` covers the registers. The proof edits a copy (clock enable, boot check), and the edits are checked by count.

## 5. Between the proved source and the FPGA bits

| Step | Check in the project | Gap |
|---|---|---|
| yosys synth_gowin | none | No equivalence check. My gate simulation (sample, `sst` only) found no fault |
| nextpnr | Timing report: `sst` 80.7 MHz, needs 27 | The log has no hold time check. The source says that an older clock had hold errors |
| gowin_pack | none | Open source, reverse engineered data. No read back |
| FPGA | Board tests only | Work of the agent "board" |

So for the bits, the evidence is **Board** (tested), never "proved".

## 6. Choices of the project in the specification (not from WDC and not from a real chip)

"WDC other" = the data sheet says something else. "WDC silent" = no statement.

| # | Rule in the specification | WDC | Support |
|---|---|---|---|
| 1 | XFE = 42 FB; 42 with another byte is a NOP | silent | jdswain's core; Empson 2002 |
| 2 | XFE pairs C-E8, V-E16 | two readings | Table 6-1 and Figure 1-5 |
| 3 | (dp,X) in emulation stays in the page when DL is not 0 | silent | snes-tests, Acid800. SingleStepTests says no |
| 4 | PLB can leave page 1 | not in the list of 8.1 | snes-tests, SingleStepTests |
| 5 | X, Y[31:16] = 0 in 65816 mode | silent | own reasoning |
| 6 | MVN/MVP: 1 byte only with 32 bit X/Y, else 3 bytes | **other** (native mode, any X) | none |
| 7 | MVN/MVP count is 32 bit only if A and X/Y are 32 bit | silent | none |
| 8 | 1 byte MVN keeps DBR | silent | follows from no bank byte |
| 9 | DBR is kept on an interrupt in emulation | **other** (8.12.2 clears it) | SingleStepTests (BRK, COP) |
| 10 | Reset starts at $4000 or $C000, no vector read | **other** ($FFFC) | board choice |
| 11 | S low = $FF, A = X = Y = 0 after reset; long delay | silent | none |
| 12 | TSC, TDC with 32 bit A clear A[31:16]; else kept | silent | jdswain's core keeps the bits |
| 13 | A[31:16] is kept in all modes; TAX, TAY with 32 bit X copy hidden bits of A | only the "destination size" rule | none |
| 14 | 32 bit BIT, XBA, decimal, V in decimal, invalid BCD | silent | extension of the 16 bit rules (these are in SingleStepTests) |
| 15 | 32 bit read-modify-write order 3, 2, 1, 0 | "Bytes 3-1", no order inside | 16 bit order is in SingleStepTests |
| 16 | 32 bit push and pull order; E8 and E16 are not saved by an interrupt | no quote in 1-wdc.md; gap G8 | extension |
| 17 | CLI, SEI, PLP, REP, SEP change the IRQ mask one instruction later, RTI at once | silent (G10) | 6502 behavior; no outside vector tests it |
| 18 | Operand bytes are all read before JSL and JSR (a,x) push; BRK/COP signature not read; own step counts; no ABORT | **other** (Tables 6-5, 6-2) | none. Visible only on the bus |

Rules from WDC or outside tests: register sizes, addressing, flags, vectors, stack frames, FB = XCE, 8 stack instructions of 8.1, high byte
first. `check_spec.py` tests the specification against 101,600 SingleStepTests vectors, all with E16 = 1. MVN and MVP are not in it.

## 7. The 65832 modes (E16 = 0)

| Support | Weak point |
|---|---|
| 8 of the 13 proof modes are E16 = 0 | Proves only "equal to the specification" |
| tb_65832: own reference model, 32768 random tests | Model and specification cite the same rules R1-R25 |
| Board vectors (make_vectors.py) | Expected values come from the same tb_65832 model |
| The same logic runs the 8 and 16 bit modes, which outside tests cover | True for the shared logic only |

`spec65832.v` and `tb_65832.v` cite `w65c832_32bit.md`. **This file is not in the repo.** A reader cannot check the rules.
Report 3 names an outside test: jdswain `make test832`, 2,506 checks. It uses 42 FB too, but its MVN, TSC and count rules differ. Nobody ran it here.

## 8. Not checked

The other three bitstreams at gate level, bitstream content, hold times, a second solver, the data sheet itself (I used 1-wdc.md), the board.
