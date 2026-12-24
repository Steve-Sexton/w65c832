# 13. View of the chip designers: what we would take to silicon

Status: ready. Date 2026-12-24. Repo at 533c2ed, not changed. A role, not a survey. None of these designs was ever silicon.
Marks: [F] fact with source, [M] measured by us today, [J] judgement from the role. Lines without a file name are in `src/w65c832.v`. DS = W65C832 data sheet (1991 cover, text layer).

## 1. Choice

| | What | Reason |
|---|---|---|
| **First** | **The D6 rules, with (dp,X) open until a real W65C816S is measured. In a new, cycle-exact CPU with the WDC bus.** D1 and its proofs become the reference model | Right opcodes for ever. A CPU chip needs a bus, and D1 has none |
| Second | The same rules in the present RTL, as a small system chip (CPU, RAM, UART, SPI). No claim of the W65C832 pinout | Much less work. But it is another product |
| Reject | D1 as it is, D3, D4, D5, FT832, FT833 | Section 7 |

We wrote this choice down before we read report 12. We would **not** order masks for any design today.
Order of work: freeze the rules, new RTL on an FPGA, shared test wafer (shuttle), then our own mask set.

## 2. Instruction set: what we freeze

| Item | Freeze in silicon | Why | How sure [J] |
|---|---|---|---|
| FB | XCE only, C<->E8, all modes | DS Table 6-1 and 6-4. FB = XFE breaks 65816 programs [F: reports 2, 7, 8] | Very |
| XFE | 42 FB, one 2 byte instruction. No interrupt inside | WDC gives no opcode. 42 is the only reserved one, "will be used on future microprocessors" (DS 8.17) | High. It is our choice, not WDC's |
| 42 + other byte | 2 byte no-op. Manual: "reserved, do not use" | Keeps room for a later chip | High |
| MVN/MVP, 32 bit X/Y | 1 byte. DBR does not change | DS says "shorter by two bytes" in 3 places | High |
| MVN/MVP, 65832 mode, 8 bit X/Y | Build 3 bytes. Manual: "**reserved, do not use**" | DS text says 1 byte, all cores use 3. A program that never uses it cannot break | High for the manual, medium for the length |
| Stack in 6502 emulation | The new 65816 instructions may leave page 1, then SH = 01 | DS 8.1, and traces of a real chip [F: report 8] | Very |
| X/Y[31:16] in 65816 mode | Always 0 | No hidden state. Else an IRQ can change a value that nobody sees (report 6) | High |
| Read-modify-write | High byte first | DS Table 6-5. An I/O register can see it | High |
| (dp,X), DL not 0, pointer at $xxFF | **Open. Measure first** | The only chip results come from an SNES CPU and an Atari test suite. No trace of a W65C816S. If we cannot measure: same page, as D6 | See section 8 |
| DBR after an interrupt in emulation | Kept, against DS 8.12.2 | A real 65816 keeps it [F: report 8, check 8] | High |
| Reset | Read the vector at 00FFFC | DS 2.13. D1 starts at $4000 or $C000 (lines 670-674) | Very |
| E8/E16 in an interrupt | Not pushed, as DS. Manual gives the save recipe | Another stack frame would break old handlers | High |

### Configurable or not

| Type | Items | Reason |
|---|---|---|
| **Never** | Meaning of FB and 42 FB, instruction lengths, stack rule, vectors, reset state | Two settings = two CPUs. Tools and users cannot see which one they have. Each option doubles the test work |
| **Never** | The lock of D5, or any mode bit that is not in P, E8 or E16 | No interrupt saves it. An NMI while it is open breaks an old handler (report 6) |
| Not needed | A strap "65816 only" | 42 FB is a no-op on a 65816. Only `wdm #$FB` sees the difference |
| Bond option or strap | Pin mode: 65816 pinout, or separate address pins and more status pins | It changes the package, not the program |
| Mask option (spare cells, metal change). No fuse for the instruction set | (dp,X) only, if the measurement comes late | A metal change costs less than a full mask set. It is not a user setting |

### When the data sheet gives no answer
1. Do what a real 65816 does. Measure it, do not guess. A W65C816S is for sale.
2. If a 65816 cannot answer (32 bit modes): take the rule with no hidden state, and with the smallest change from 65816 mode.
3. If there are still two good answers: build one, and write "reserved, do not use" in the manual.
4. Record each choice with its reason. Never let the code decide in silence: the comment at line 1134 is still "FIXME: This is XFE in 32 bit mode?".

## 3. From FPGA RTL to chip RTL

| # | What must change | Where | Work |
|---|---|---|---|
| 1 | **External bus.** `mem_address`, `mem_read`, `mem_write` go only to `memory_bus` inside the module. No address, data, R/W-, VDA, VPA, ML-, VP-, E8/E16 or M/X pin | 87-93, 2250-2295; port list 19-67 | **Large** |
| 2 | **Bus timing.** DS: 1 access in each PHI2 cycle, bank address on D0-D7 in the first half, data in the second half (DS 2.4, Figure 4-1). D1: 1 access takes 2 states of 2 clocks | 108-114, all `*_0` / `*_1` states | **Large** |
| 3 | **Clocks for each instruction**, see the next table. DS Table 6-5 lists each cycle, also the internal ones | 624-2248 | **Large** |
| 4 | Clock divider: has no reset. Remove it in a cycle-exact CPU | 103, 108, 114, 469-472 | Small |
| 5 | Power-up values: 17 in the CPU. See "Reset" below | 87-155, 214, 603-604 | Small |
| 6 | Reset is synchronous and needs a running clock. At power-up R/W- could be low and write to memory. Set the bus outputs and the state at once (asynchronous), release with the clock | 625-661 | Small |
| 7 | Reset vector 00FFFC, stack cycles with R/W- high. Remove the 12000 step wait | 651, 662-680 | Small |
| 8 | Reset does not set these: ports, UART send strobe, SPI start, SPI and UART states | `peripherals.v` 58-95, `spi.v` 23, `uart.v` 34-44 | Small (only for the system chip) |
| 9 | RAM and ROM are arrays with `$readmemh`. Use memory blocks of the fab, with a chip enable (FIXME at `memory_bus.v:94`) and memory self test | `ram.v:21-28`, `rom.v:22-30`, `sd_card.v:52` | Medium (system chip). None for a CPU chip |
| 10 | IRQ, NMI: the core wants synchronous inputs. The synchronizers are in the board file. Move them in, and keep the WDC latency | 56-59, 605-616; `tangnano20k/rtl/tang20k_top.v:46-59` | Small |
| 11 | RDY: `mem_bus_halted` stops the state machine, so the idea is there. The pin must also go low in WAI (DS 2.12) | 93, 631 | Small to medium |
| 12 | ABORT: no input. All registers must keep the old value until the instruction ends. Now A, X, Y, S and PBR change in the middle | 520-522, 539, 2073-2116 | **Large** (small if we leave ABORT out and say so) |
| 13 | BE: switches the output pins off, asynchronous | none today | Small |
| 14 | WAI works by polling in DECODE. The clock runs on | 1065-1068 | Small, plus clock gating |
| 15 | STP goes to HALTED, but the clock runs on (FIXME). DS 8.15 stops the clock | 1126-1128, 1157, 2235-2246 | Small to medium |
| 16 | State register: 6 bits, no `default` in the `case`. States 58 to 61 hang for ever. The halt button also changes flag bit 4 | 632-2247; 2239, 2241 | Small |
| 17 | Scan test: nothing there. Good base: one clock, one edge, no latch [M] | all | Small (a tool adds it) |
| 18 | Language: see below | many | Small |

**Clocks for each instruction** [M, Icarus, raw clocks] against DS / 65816 cycles [F]:

| Instruction | D1 | WDC | | Instruction | D1 | WDC |
|---|---|---|---|---|---|---|
| NOP | 6 | 2 | | INC abs, 8 bit | 28 | 6 |
| LDA #, 8 bit | 16 | 2 | | JSR abs | 26 | 6 |
| LDA dp | 22 | 3 | | RTS | 16 | 6 |
| LDA abs | 24 | 4 | | LDA #, 32 bit | 28 | 5 |
| LDA (dp),Y | 30 | 5 | | INC abs, 32 bit | 52 | 12 |

- D1 needs 3 to 8 times as many clocks, about 5 times on average (192 against 38 for nine 8 bit cases). At 80 MHz that is like a 16 MHz 65816.
- The number of useful accesses is already right: 4 for LDA abs with 8 bits, 7 with 32 bits [M]. Only the empty clocks are too many.

**Reset** [M]: we removed the 17 start values from a copy and held reset for 100 clocks.
- Result: `clock_div`, `state`, `pc` and all flags stay unknown in simulation. With a reset on `clock_div` alone, the core starts in a run of NOPs.
- In real silicon the divider wakes up as 0 or 1 and then counts, so the chip would probably start. But a tester cannot predict the clock phase.
- So only one CPU register really blocks: line 103. This is good news. It was one short run, not a proof.

**Language:** the files are not clean Verilog. `run_cpu_tests.py:91-99` makes 4 edits before Icarus takes them [F, and M: Icarus refuses them without]:
- `MODE_NONE` has two values, 0 and 7 (`addressing_mode.vinc:4,14`). Yosys takes the last. Another tool could stop or take the first.
- Flags are used before they are declared (141-145 against 217-218). One port is connected two times (2264-2265).
- `<=` in `always @ *` (`reg_mode.v`, `memory_bus.v:107`), and one `=` in the clocked block (954).

**Size and speed** of D1 CPU logic in real open cell libraries [M: yosys + abc, typical corner, no wires, no scan, no clock tree, no pads]:

| Library | Cells | Area | Gate equivalents (NAND2) | Longest logic path |
|---|---|---|---|---|
| SKY130 hd, 1.8 V | 8,582 | 0.060 mm2 | 15,950 | 7.3 to 8.1 ns |
| IHP SG13G2, 1.2 V | 9,938 | 0.112 mm2 | 15,470 | 4.7 ns |

- This agrees with the 17,000 of the main session. After place, wires and margin, expect a clearly lower speed than 1 / path time.
- Scan flip-flops add about 5 % (466 x 6.3 um2 in SKY130) and flip-flops with asynchronous reset about 4 % [M, from the cell areas].
- The CPU is tiny. Pads will be larger than the logic. So **logic cost must not decide between D1 to D6** [J].

## 4. Keep this RTL or write a new CPU?

**New CPU for a W65C832 pin part. Keep this RTL for the system chip and as the reference model.**

- Each state is built around "set address, wait, take data". One cycle for each access needs a new sequencer and a new address path. That is most of the 1,600 line block.
- A bridge around D1 can give the pinout, but not the cycle table. Then VDA, VPA, ML- and DMA timing differ from the data sheet.
- Do not start from D3: its README says "not cycle accurate" [F], and its licence covers the whole chip source (section 6).

| Asset | Use again | How |
|---|---|---|
| `formal/spec65832.v` (442 lines), `optable.txt` | Most | It has no reference to the core [M: 0 names of internal signals]. Change FB, 42 FB, stack, X/Y upper bits, write order |
| `fv_bcd.v`, `fv_boot.v`, `fv_irq.v` | Partly | No internal names, but they fit this core and its start |
| `fv_insn.v`, `fv_move.v`, `fv_step.v` | Method only | 54, 49 and 37 lines name internal signals or states [M]. Needs a standard "instruction done" port |
| SingleStepTests, 5,080,400 | All, and more | The files list each bus cycle with its type [M]. D1 cannot use that part. A new CPU can. Limit: they come from an emulator, 65816 only |
| snes-tests, Klaus suites, qa | All | Programs do not see the RTL |
| `tb_65832`, 32,493 board vectors | All, after the mode entry changes | The reference model comes from this project |
| 33 mutations, 110 planted defects | The method | Write new ones for the new RTL |

## 5. Verification before sign-off

| Gap today | Needed |
|---|---|
| **Spec and RTL can have the same error.** The write order was wrong in both, so the proof passed (`spec65832.v:419`, report 8) | A second team writes the spec from the data sheet. Run the core against JDS as a judge from outside |
| No source outside this project checks the 32 bit modes, except the author's own tests of JDS | Compare cores, instruction by instruction, with random programs. Each difference needs a written decision |
| No cycle check at all | Table 6-5 as properties, plus the cycle lists of SingleStepTests |
| No real 65816 was compared (`docs/testing.md`, "Known limits") | W65C816S on a board: same programs, record the bus. First (dp,X), PLB, DBR, WAI, RDY |
| Nothing checks the netlist | Equivalence check RTL to gates, simulation with delays, timing in all corners |
| Start without FPGA values | Unknown-value simulation of reset, at each clock phase |
| Asynchronous pins | Clock crossing check, IRQ and NMI at each time inside a cycle, RDY and BE in each state |
| No ABORT, no scan, no pads, no power check | New tests for each. Test pattern coverage goal set with the fab |
| No operating system or large old program was run (we found none in `docs/testing.md`) | Boot old 65816 software on the FPGA version for a long time |

**D6 is on paper. For us this means:** it is a specification, not a design. Rules 1 to 3 ran in small simulations on a copy; rules 4 and 5 were never built
[F: report 8]. There is no proof, no full suite and no board run. We can freeze the rules on paper. We cannot sign off RTL that does not exist.
A D6 build in the FPGA core is the cheapest next step: it tests the rules before anybody pays for a new CPU. Nobody has asked for it yet.

## 6. Licences (we are designers, not lawyers)

| Source | Licence | For a sold chip |
|---|---|---|
| D1, D2, D5, D4 | MIT | Easy. Keep the notice in the documents. Our own RTL can stay closed. No patent text |
| D3 | CERN-OHL-S-2.0 | Selling is allowed. Section 4: each buyer gets the Complete Source of the product, or its address [F]. That is our whole chip source, not only the CPU. Cell libraries under a secrecy contract may not fit "Available Component" (1.7). **We do not mix it in** |
| FT832 | LGPL-3 | Written for software libraries. How a buyer "relinks" a mask is not clear. **Avoid** |
| FT833 | BSD-3 | Licence is fine. The design is not (reports 9, 12) |
| Klaus suites (GPL), JDS as a judge | - | Use only as test tools, do not ship them. Check first |
| WDC W65C816S | Commercial, soft core or hard core, price by negotiation [F: westerndesigncenter.com/wdc/w65c816s-core.php, wdc65xx.com/w65c816s-ip/, seen 2026-12-24] | The safe way to a 65816, but with no 32 bit mode |

The name "W65C832" and the pinout claim need a lawyer before the first data sheet. We would use another name in all documents.

## 7. The designs

| Design | Verdict | Reason |
|---|---|---|
| D1 | No | FB leaves 65816 mode in old programs. In an FPGA this is a patch, in silicon it is for ever |
| D2 | Only with changes | Right opcodes. Needs stack rule, X/Y upper bits, write order |
| D3 | No (as a judge: yes) | 3 byte MVN against 3 places in the data sheet, pointer fault at $FF [F: report 12], licence |
| D4 | No | Loses XBA. No RTL |
| D5 | No | Hidden state. Two meanings for one opcode |
| D6 | Only with changes: **our base** | Best rules. Not built. (dp,X) open. Needs a new CPU with a bus |
| FT832, FT833 | No | Fail at the normal 65816 start, no checking bench [F: report 12] |
| WDC W65C816S | Yes, if the customer does not need 32 bits | It exists, it is proven, no risk |

## 8. Against report 12
We agree on: D6 first, D2 next, D1 and D4 not correct, D5 no, both FT cores no. We differ in 4 points:

| Point | Report 12 | We | Why |
|---|---|---|---|
| (dp,X) | "Do it now", 93 % | Right for an FPGA. Not for a mask | 7 % risk for ever, against one test with a cheap chip. It is a condition for us |
| Reset vector, ABORT, cycles | "Leave" | **Must** (reset, cycles). Decide and write down (ABORT) | On an FPGA they belong to the board. On a chip they are the product |
| Write order | "Should" | Must | It costs nothing before the freeze |
| MVN with 8 bit X/Y | 3 bytes, 60 % | 3 bytes, but "reserved" in the manual | 60 % is too low for a promise |

## 9. Strongest argument against our choice
**Nobody can check a 32 bit chip that never existed, so a "correct W65C832" has no old software to be correct for.** The new CPU is the largest cost of the
project, and it buys cycle timing that only 65816 users need. They can buy a W65C816S now. New 32 bit users could take a small system chip with the present RTL,
or stay on an FPGA, where each error is a free update. If there is no customer for the pinout, our second choice is better, and no chip at all is better still.

## 10. Must be true before money is spent
1. A customer who needs 32 bits **and** this pinout. If not: second choice, or stay on the FPGA.
2. The rules are frozen on paper, and D6 runs on the FPGA with all proofs and suites.
3. (dp,X), PLB, DBR and the bus are measured on a real W65C816S.
4. A second reference model agrees in the 32 bit modes, or each difference has a decision.
5. New RTL passes the cycle table, on an FPGA, in a real 65816 socket. For this the pads, 5 V levels and timing of DS 4.3 must be possible at the fab.
6. A lawyer has answered on name, patents and licences.
7. First silicon on a shared wafer, not on our own mask set.

## 11. Not confirmed
- Area and speed are before layout. No corner, wire, pad or power result. The tool has no real clock and reset tree.
- "Small, medium, large" are judgements. We give no months and no price: that is the task of the fab view.
- Clock counts: one run, memory with no wait. WDC counts of the 32 bit cases come from Table 3-2 and report 1 (its tables disagree in places).
- The start test used only NOPs after reset. We did not run the proofs, the full suites or the board.
- We did not read each line of the datapath (lines 961 to 1054, 1421 to 1699 and 1771 to 1994 were not read in full).
- Checks made: simulation on copies, synthesis in 2 libraries, data sheet text for pins and timing, licence text, a count of internal names in the proofs.
