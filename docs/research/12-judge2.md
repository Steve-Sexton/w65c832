# 12. Judge, part 2: the new cores in the same table

Status: ready. Date 2026-12-24. Repo at 533c2ed, not changed.
Marks: [S] = I simulated it (Icarus). [R] = I read it in the source or on the page. [P] = from another report, not repeated by me.

## 1. Answer

- **D6 stays the most correct design.** No new core comes near it.
- **FT832 and FT833 are not correct W65C832 cores.** They are bad in P1, P2, P3 and P4.
- They have E8, E16 and 32 bit A, X, Y, so they are class A by name. In fact they are own 32 bit CPUs with segments and tasks, based on the 65832.
- One D6 rule becomes stronger: **(dp,X) in emulation mode. Change it now, do not wait for a chip test.** I found an older, independent
  hardware test suite that wants the same result as the SNES ROM.
- Two old scores change: D5 on P4 from bad to acceptable, and D3 on P2 from good to acceptable. No final result changes.
- **D6 is still a design on paper.** Its proofs, the full test suites and the board have not run. Rules 4 and 5 were never built.
- D6 changes the decision of 2026-12-04 (FB stays XFE). The user decides.

## 2. Full table

| | P1 WDC | P2 compat. | P3 logic | P4 interrupts | P5 tools | P6 evidence | P7 cost | P8 old code | Final result |
|---|---|---|---|---|---|---|---|---|---|
| D1 | **bad** | **bad** | acceptable | acceptable | acceptable | good | good | good | **Not correct** |
| D2 | acceptable | good | acceptable | acceptable | acceptable | good | good | acceptable | Right opcodes. Correct only with the STACK fix |
| D3 | **bad** | acceptable (was good) | good | good | good | acceptable | acceptable | acceptable | Not correct for P1. Best for tools |
| D4 | **bad** | **bad** | **bad** | **bad** | **bad** | **bad** | not measured | **bad** | **Not correct** |
| D5 | acceptable | acceptable | acceptable | acceptable (was bad) | acceptable | acceptable | good | acceptable | Not correct while the lock is open |
| **D6** | acceptable, best of all | good | good | good | acceptable | acceptable until the proof runs | good | acceptable | **Most correct** (on paper) |
| **FT832** (new) | **bad** | **bad** | **bad** | **bad** | acceptable | **bad** | **bad** | **bad** | **Not correct** |
| **FT833** (new) | **bad** | **bad** | **bad** | **bad** | acceptable | **bad** | **bad** | **bad** | **Not correct** |

The reasons for D1 to D6 are in 8-judge.md, section 5. They stay the same, except D3 on P2 and D5 on P4 (section 4).

**Cannot be judged (no public code):** V65C32 / V65832 (VLSI Concepts, commercial; its pages do not name the 65816 or the WDC data sheet [P]).
The VHDL core of AssassinK786 [P].

## 3. Reasons for the new rows

| | FT832 | FT833 |
|---|---|---|
| P1 | FB also swaps V and E16 [S]. MVN is 3 bytes with 32 bit X/Y [S]. An interrupt pushes 6 bytes [S]. Stack rule as D1 [S] | FB as FT832 [S]. MVN 3 bytes [S]. 65832 interrupt: task switch or 8 bytes [S]. Stack rule as D1 [S] |
| P2 | **The normal 65816 start fails** (see below) [S]. **`dp,X` never wraps in the zero page**: `lda $80,x` with X = $90 reads $0110, a 6502 reads $0010 [S]. `(dp,X)` and `(dp),Y` also leave the page [S] | The same faults [S]. FB clears X/Y[15:8] in 65816 mode [S]. Decimal SBC has no driver [R, and yosys warns] |
| P3 | In 65832 mode PHP + PLP loses 1 stack byte each time [S]. FB sets M = X = 1 in 65816 mode [S] | PHP + PLP as FT832 [S]. FB destroys X/Y high bytes with no message [S] |
| P4 | RTI does not return in 65832 mode after a normal vector [S]. RTI needs a loaded segment table in all modes [S]. No IRQ before the first TXS or TCS [S] | 6502 and 65816 mode: right bytes, RTI returns [S]. 65832 mode: RTI does not return, with task vectors on or off [S] |
| P5 | Normal 65816 assemblers give the right MVN length. The new 42 xx opcodes need the author's own assembler | The same |
| P6 | One bench that only prints. No check | No bench. **The published source does not compile**: it includes `FT833misc_task.v`, but the file is `.sv` [S] |
| P7 | yosys: 85,554 LUT1-4 + 20,384 small RAM cells. Most of it is the task memory. The author says about 10,561 LUTs | yosys: 24,845 LUT1-4 + 3,328 small RAM cells. The author says 20 MHz and "not good performance" |
| P8 | MVN length, stack frame, segments: Mike Kohn's programs need changes. LGPL | The same problems. BSD-3 |

For P7: D1 has 4,573 LUT1-4 with the same tool [P]. The Tang Nano 20K has 20,736 LUT4. As published, neither core fits.
The yosys options can differ from report 7. The FT832 number says more about its memories than about its logic.

Two equal bads are not equal in size: **FT832 and FT833 are worse than D1 on P2.** D1 fails when a 65816 program goes back to 6502 mode.
The two FT cores fail already when it starts:

    clv, clc, xce, rep #$30, ldx #$1234, ldy #$5678      (V = 0)
    FT832 and FT833 [S]: E16 = 0, E8 = 0. ldx takes 4 data bytes, X = 78A01234. The next opcode is 56. The program is lost.

## 4. Changed old scores

| Design | Old | New | Reason |
|---|---|---|---|
| D5, P4 | bad: lock open + NMI | acceptable | Too hard. The fault is an old 65816 handler that runs `clc, xce` in 65816 mode while FB is XFE. In D1 the "lock" is always open, so D1 has this fault always, and it got "acceptable" on P4 (counted in P2). D5 cannot be worse than D1 here. The interrupt logic is right [P]. The final result of D5 stays "not correct" |

| D3, P2 | good | acceptable | I ran the published core (jdswain/Verilog65C816, 75b6b2d). With DL = 0 in emulation, `lda ($ff),y` and `lda ($ff,x)` read the pointer high byte from $0100 [S]. A 6502 and a 65816 read it from $0000. Its README describes this as intended [R]. It touches plain 6502 code. It is rare, because the pointer must start at $FF. The same fault counts against FT832 and FT833. The rule set of D3 on another core does not have it |

Checked and **not** changed:

| Point | Why it stays |
|---|---|
| D1, P4 acceptable | The FT cores show what "bad" is: RTI does not return. D1 returns in all modes [P] |
| D2, P2 good | The (dp,X) and STACK faults are real, but rare. They never touch plain 6502 code: they need DL not 0 or a new 65816 instruction |
| D3, P3 and P4 good | PHP + PLP in 65832 mode is right [S]. Its stack leaves page 1 for PEA [S], as WDC says |
| D3, P1 bad | FT832 and FT833 have the same 3-byte MVN and it also counts as bad |
| D6, P2 good | With rule 4 (dp,X). Without rule 4 it is still "good", but with one known fault |

## 5. The five checks

### Check 1: FT832 and FT833 - simulated
Bench: my own memory model and my own simple parts for BUFGCE, vtdl and the BCD units (they are not in these repos). For FT833 I gave the include
file the name that the source wants. For the FT832 RTI tests I loaded the segment table with one full segment. No other help.

FB, start in 6502 mode, C and V as given:

| Sequence | V at start | After the first FB: E16,E8 | End: E16,E8 | On a 65816 |
|---|---|---|---|---|
| `clc, xce, sec, xce` | 0 | **0,0 (65832)** | 1,1 | The end is right, the middle is wrong |
| `clc, xce, clc, xce` | 0 | **0,0 (65832)** | 1,0 | As above |
| `clc, xce, sec, xce` | 1 | 1,0 | 1,1 | right |
| `clc, xce, clc, xce` | 1 | 1,0 | 1,0 | right |
| `clc, xce, clv, sec, xce` | 1 | 1,0 | **0,1 (65832)** | wrong |

Both cores give the same result. The short sequence ends right because the first FB sets V = 1. It is not a sign of compatibility.

| Point | FT832 | FT833 |
|---|---|---|
| FB | C<->E8 and V<->E16 in all modes [S] | The same [S] |
| X/Y after FB | The comment says "zeros the upper part". **The code does not**: X stays 12345678, hidden [S] | Bits 31:8 = 0 at each FB, also 65816 to 65816 [S] |
| M, X after FB | Set to 1 if C = 0 [S] | Set to 1 if C = 1 [S] |
| MVN | 3 bytes in all modes. 65832: banks ignored, DBR not changed. Else DBR = dst, but only after the last byte [S] | The same [S] |
| MVP | Same code path [R] | Same code path [R] |
| Interrupt pushes, 6502 | **6 bytes**: CS (2), PBR, PCH, PCL, P [S] | 3 bytes, right [S] |
| 65816 | 6 bytes, the same [S] | 4 bytes, right [S] |
| 65832 | 6 bytes [S] | As published: no push, the vector is a task number. With `TASK_VECTORING` = 0: 8 bytes, CS (4), PBR, PC, P [S] |
| RTI pulls | 6 bytes in 6502 and 65816. In 65832 it takes P and PCL as a task number and does not return [S] | 3 or 4, right. In 65832 it does not return [S] |
| Vectors | The WDC addresses in all modes [S] | The WDC addresses in all modes [S] |
| Stack in emulation | PEA, PHD, JSL stay in page 1 [S] | The same [S] |
| (dp,X) at $xxFF, emulation | High byte from the next page, also with DL = 0 [S] | The same [S] |
| dp,X past $FF, emulation, DL = 0 | Goes to page 1, no wrap [S] | The same [S] |
| 16 bit INC | Low byte first [S] | The same [S] |

- **Report 11 is right on the push of FT832. Report 3 was wrong.**
- Report 9 is right on FT833. New: PHP writes 2 bytes but S goes down by 3 (both cores). Report 11 had this as an opinion. Now it is simulated.
- Not tested: a full task table, NMI, COP, ABORT, an IRQ in the middle of MVN, decimal mode (the BCD units are mine).

### Check 2: (dp,X), E = 1, DL not 0, pointer at $xxFF - read in source
**Decision: change D6 now** (high byte from the same page). About 93 %. This is between the old numbers of report 8 (90 %) and report 11 (70 to 75 %),
but now with better evidence.

| Evidence | Says | Weight |
|---|---|---|
| **Acid800, `cpu_65c816.s:311-325`** (Avery Lee) [R] | D = 1, `($FE,X)` with X = 0: high byte from the **same** page. The error text is "crossed page boundaries with DL=1" | **New, strong.** Its README says the tests "all pass on real hardware". The 65C816 test can run on the Veronica cartridge, which has a real 65C816 |
| Altirra 3.90, 2020-06-14 [R] | Changelog: "(dp,X) ... now always wraps in emulation mode when accessing high byte regardless of DP". Not in 3.20 | **3 years before the SNES ROM**, so it does not come from it |
| Altirra manual, section 3.8 [R] | Low byte $01FF, high byte $0100 for D = 1, `($FF,X)`, X = $FF | Same author |
| gilyon/snes-tests bf38f8c, 6079eef (2023-10) [R] | Same page. "This fails on SNES despite matching the documentation" | Strong, a Ricoh chip |
| ares, Mesen2, MAME g65816, srg320 [P, ares read] | Same page | Weak: ares names the ROM as its source |
| CLK [R] | Next page. Changed on 2026-10-14 (1e8bcfb9), but only for DL = 0. Its source is Bruce Clark's text (issue 1887) | Not a chip test |
| SingleStepTests [R] | Next page (264 vectors) | Made with CLK. Not independent |
| Bruce Clark, section 5.11 [R] | Next page. Gives no chip test | A document |
| ProcessorTests 40, real 65816 [R] | The low byte does not wrap. The pointer was at $720F, so it says nothing about $xxFF | Neutral |
| WDC 8.2.3 [R] | "the direct addressing range is 000000 to 00FFFF". A range, no rule for the second byte | Neutral |

- The "5 to 4" count of report 11 is right as a count, but the "next page" side has no chip test at all.
- The idea "the Ricoh chip wraps, the WDC chip does not" (harrowm/m65c816) is, in its own words, an inference. Acid800 speaks against it.
- Nobody could guess this strange rule. Two authors found it on two different systems, without a copy. That is the main reason for the high number.
- Limit: Avery Lee gives no trace. The README sentence is about the whole suite. Which chip and which run is not written.
- A test on a W65C816S is still good, but it is not a condition.

### Check 3: V and FB, and the stack in emulation mode - read in source
**Confirmed for two cores, ares (620acad) and CLK (d80960d).**

| | ares | CLK |
|---|---|---|
| FB | `swap(CF, EF)`. V is not there. `instructions-other.cpp:82` | `set_emulation_mode(carry)`, carry = old E. V is not there. `65816Implementation.hpp:820` |
| JSL, PEA, PEI, PER, PHD, PLD, PLB | `pushN` / `pullN` with 16 bit S, then `S.h = 0x01` | `CyclePushNotEmulation` / `CyclePullNotEmulation` |
| JSR (a,x) | The same, `instructions-pc.cpp:92` | The same, but only since 2026-10-16 (801b7b1d) |

The others in report 11 are [P]. Acid800 also tests PEA, PER, PEI, JSL and PLB outside page 1. This is one more hardware witness for rule 2.
The real chip traces in ProcessorTests 39 agree.

### Check 4: Empson and the native vectors - read on the page
- **The statement does not fit the data sheet.** Table 6-2 gives a full set of vectors for the 32 bit native mode: IRQ 00FFDE, NMI 00FFDA,
  ABORT 00FFD8, BRK 00FFD6, COP 00FFD4. Section 2.9 also names FFDA for NMI.
- The statement itself is [P]. The archive was offline today, so I could not read it in its place.
- My reading: he means the ROM of an Apple IIgs. That ROM is older and has no useful data at FFD4 to FFDF. It is a system problem, not a CPU fault.
- **P4 does not change for any design.** All designs except D4 use these addresses.
- It helps the case against D1: if FB brings an old program into a 65832 mode by accident, the next IRQ uses a vector that an old ROM does not fill.
  This is already counted in P2 (bad).

### Check 5: the 1991 edition - read on the page
- The 6502.org link of report 10 gives error 404 today. I used the copy of ReactiveMicro
  (https://downloads.reactivemicro.com/Electronics/CPU/WDC%2065C832%20Datasheet.pdf, 64 pages, cover MARCH 1991, "PRELIMINARY").
- I put these pages next to the edition of part 1: 1.9 (XFE), 3.5.24 (MVN), Table 6-1, Table 6-2, Table 6-5 parts 21b-21h and 24b with notes 1-18,
  8.12 to 8.17. **The text is the same.** The pages still say MARCH 1990 at the bottom.
- **No score changes.** XFE still has no opcode. WDM is still "will be used on future microprocessors". Note 18 still says "Native mode".
- I read 8.1, 8.2, 8.11 and 8.19 to 8.23 only in the 1991 text. They agree with the quotes in report 8.
- I did not compare the other pages. The 70 page file of 6502.org can be a different scan.

## 6. Final rule list of D6

| # | Rule | Class | Change against report 8 | How sure |
|---|---|---|---|---|
| 1 | FB = XCE only (C<->E8), all modes. 42 FB = XFE (C<->E8, V<->E16), all modes. 42 with another byte = 2-byte NOP | **must** | None. FT832 and FT833 swap V with FB, but they show the damage | FB 97 %, 42 FB 90 % |
| 2 | JSL, JSR (a,x), PEA, PEI, PER, PHD, PLD, RTL, PLB may leave page 1 in 6502 emulation, then S[15:8] = 01 | **must** | None. One more hardware witness (Acid800) | 97 % |
| 3 | X/Y[31:16] = 0 in 65816 mode. Only together with rule 1 | should | None. FT833 shows the limit: clear only bits 31:16. Bits 15:8 must stay when X = 0 | 85 % |
| 4 | (dp,X) in emulation, DL not 0: high byte from the same page | **should, do it now** | Was open after report 11. Do not wait for a chip test | 93 % |
| 5 | Read-modify-write: high byte first. Change `spec65832.v` in the same step | should | None | [P] |
| 6 | MVN/MVP: 1 byte with 32 bit X/Y, else 3 bytes | leave | None. FT832 and FT833 use 3 bytes always, but they give no reason | 60 % |
| 7 | DBR after an interrupt in emulation: kept | leave | None | [P] |
| 8 | Vectors as Table 6-2. Pushed bytes as now | leave | Confirmed again on the page | sure |
| 9 | TSC/TDC upper half, reset address, no ABORT, cycle counts | leave | None | - |

With rule 4 the 13 "disputed" snes-tests must pass, and 264 SingleStepTests vectors become a named exception.
`docs/testing.md:103` says "Nobody checked a real chip". This is not correct and must change with rule 4 or before it.

## 7. Not confirmed

- D6 has not gone through the proofs, the full test suites or the board. Rules 4 and 5 were not built by anyone.
- No published chip trace exists for (dp,X) at $xxFF. I did not run Acid800.
- The FT cores ran only in my small bench: no real program, no task table, no original BCD parts. The LUT numbers are from yosys only, with no place and route.
- D1, D2, D4, D5 and D6 were not simulated again. Their old scores come from reports 1 to 8. D3 got only 7 small programs.
- I did not check 65Tools (the other D3 project) for the pointer fault.
- Where only [P] stands, I did not repeat the work.
