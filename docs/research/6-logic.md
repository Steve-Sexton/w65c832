# Report 6: mode logic (P3 and P4)
Status: ready.

## 1. Answer
- **D2, D3, D5 (prefix form) and D6 are sound.** D1 is sound for new programs, but it breaks 65816 programs. D4 is not sound.
- **Opcode FB cannot be the way into 65832 mode without a break of the 65816 rule.** This is a proof, not an opinion (section 4).
- The simplest safe entry is a 2-byte instruction, **42 FB = XFE**. A lock (D5) needs more state and has an interrupt problem.
- **I found one more fault in the current core.** It has nothing to do with the opcode. The upper 16 bits of X and Y stay hidden in
  65816 mode. An IRQ in that time can set them to 0. The result then depends on the time of the IRQ. The RTL shows it (section 6).
- The best design for P3 and P4 is **D6** = D2 + "X and Y bits 31:16 become 0 in 65816 mode". D3 already does both.
- This recommendation **changes the user's decision of 2026-12-04** (keep FB as XFE).

Mode names: `6502` (E16,E8 = 1,1), `816` (1,0), `N16` (0,0, A max 16 bit), `N32` (0,1, A max 32 bit).

## 2. Method
Facts:

- A Python model has E16, E8, M, X, C, V, the 32 bit X, the high byte of S, and B. It checks all legal states (52 for each design).
- D1 comes from `src/w65c832.v`: OP_XCE (1129-1154), begin_interrupt (523-543), REP/SEP (1802-1803), PLP (1884), RTI (1966-1993),
  X/Y clear (703-706), block move (1999-2126). Also `src/reg_mode.v`.
- D3 comes from jdswain/Verilog65C816 `cpu_65c816.v` (992-1012) and `docs/65C832.md`. D4 comes from paulatwilson/w65c832-ts `src/cpu.ts`
  (906-960, 1127-1155, 1254-1268, 2094-2103).
- A second model runs MVN with an IRQ after each byte and seven different handlers.
- **Check of the model against the real RTL of D1** (iverilog, a copy of `src/`, own test bench): 5,952 runs. 5,917 are equal in PC, PBR,
  A, X, Y, S, DBR, mode, P (without Z) and memory. The other 35 are all runs where the handler returns in the wrong mode
  (H4 and H6 below). There the program runs into garbage in both, so the end states are not comparable.
- Negative control: with two planted faults in the RTL copy the number of differences goes from 35 to 496. So the check can fail.

Not done: D2 to D6 have no RTL check here. The interrupt part of D4 comes from reading the source, not from a run.

## 3. Results
### 3.1 One instruction against a real 65816 (all 20 states of a 65816)
| Design | Other result than a 65816 |
|---|---|
| D1 | FB: 8 of 20 states. These are all 816 states with V = 0. |
| D2, D3, D6 | FB: none. 42 FB: 15 of 20 (it is a NOP on the 65816; WDC reserves it). |
| D4 | FB: 6 of 20 (M and X become 1 in `816` mode). EB: 20 of 20 (no XBA). |
| D5, lock closed | none. Lock open: FB 8 of 20, as D1. |

Exact rule for D1: FB is equal to a true XCE only if the CPU is in 6502 emulation or V = E16. This holds in all states.

### 3.2 Shortest 65816 program that fails (search over all state pairs from reset)
| Design | Program | 65816 | Design |
|---|---|---|---|
| D1 | `clc, xce, xce` (V = 0; the core clears V at reset) | 6502 | N32 |
| D1 | `clc, xce, sec, xce` (the usual way back) | 6502 | N32 |
| D1 | `clc, xce, clc, xce` (make sure of native mode) | 816 | N16 |
| D4 | `xba` | B and A change | mode change to N16 |
| D4 | `clc, xce, rep #$30, clc, xce` | M = X = 0 | M = X = 1 |
| D2, D3, D6 | none without WDM; `wdm #$FB` is the only one | | |
| D5 | none while the lock is closed | | |

For D2, D3 and D6 the search closed: no sequence of CLC, SEC, CLV, SEP, REP, XBA and XCE gives another result.

### 3.3 Reachability (number of instructions, worst case over C, V, M, X)
| From > to | D1 | D2, D3, D6 | D4 | D5 lock bit | D5 WDM first |
|---|---|---|---|---|---|
| 6502 > 816 | 2 | 2 | 2 | 2 | 2 |
| 6502 > N16 / N32 | 4 / 3 | 2 / 3 | 2 / 3 | 6 / 5 | 3 / 4 |
| 816 > 6502 | 2 | 2 | 2 | 2 | 2 |
| 816 > N16 / N32 | 2 / 3 | 2 / 3 | 2 / 3 | 4 / 5 | 3 / 4 |
| N16 > 6502 / 816 / N32 | 2 / 3 / 3 | 2 / 3 / 2 | 2 / 3 / 2 | 4 / 5 / 2 | 3 / 4 / 2 |
| N32 > 6502 / 816 / N16 | 2 / 3 / 2 | 2 / 3 / 2 | 2 / 3 / 2 | 4 / 5 / 2 | 3 / 4 / 2 |

Each design can reach and leave each mode. There is no trap. There is no SEV instruction, so use `sep #$40` (or `sep #$41` for C and V).

### 3.4 Is the old mode known from C and V after the switch?
| Design | Result |
|---|---|
| D2, D3, D4, D5 (WDM first), D6 | Yes, always. XFE swaps both bits in each mode. |
| D1, D5 (lock bit) | Only if V = 1 before FB. With V = 0, `6502` and `N32` give the same C and V. Reason: in emulation FB does not touch V. |

Save and restore, `php, set C and V, switch, php, body, plp, switch, plp`:

| Target mode | D1 | D2, D6 |
|---|---|---|
| 816 | Correct from all modes | Correct (D6 and D3: bits 31:16 of X and Y are 0 after) |
| N16, N32 | One FB from 6502 is not enough (it needs two) | Correct |
| 6502 | **Wrong mode after the return, from N16 and N32 (32 of 32 states).** FB in emulation cannot bring E16 back. | Correct mode |

So D1 needs a special case (a branch) for a routine that goes to 6502 mode and must return to a 65832 mode.

### 3.5 Lost information
| Event | Lost | Source |
|---|---|---|
| Any mode to 6502 | S high byte, X and Y bits 31:8, M and X flags. A and B stay. | WDC 8.11 (PDF 59) says so and says "store before" |
| X flag = 1 (SEP, PLP, RTI) | X and Y bits 31:8 | WDC 1.8 (PDF 10) |
| 65832 to 816 | D3, D6: X and Y bits 31:16. D1, D2: nothing at once, but see section 6. | WDC does not say |
| 816 or N16 mode, A[31:16] | Not lost, but not visible (same idea as B) | the core |

### 3.6 A subroutine that does not know its mode
It can find the mode. The sequence is the same in D1 and D2 (`xfe` = FB in D1, 42 FB in D2, D3, D6):

    php ; clc ; sep #$40 ; xfe      -> always 816 mode, all of A, S, M and X flags kept

| Old mode | C | V |
|---|---|---|
| 6502 | 1 | 1 |
| 816 | 0 | 1 |
| N16 | 0 | 0 |
| N32 | 1 | 0 |

The way back is `plp` of a P that was pushed after the switch, then `xfe`, then `plp`.

Length of the opcodes (from the opcode rules, PDF 31 and 41):

- 12 opcodes change their length in each design: 09 29 49 69 89 A9 C9 E9 (M) and A0 A2 C0 E0 (X).
- 44 and 54 also change, except in D3. So 242 opcodes have a fixed length in D1, D2, D6, and 244 in D3.
- Same meaning in all modes: flag instructions, branches, JMP, JSR, JSL, RTS, RTL, PEA, PEI, PER, PHP, PHB, PHK, PHD, PLB, PLD, NOP, 42 xx.
  (REP and PLP cannot clear M and X in 6502 mode.)
- Not safe if the mode is not known: all 12 immediates, MVN/MVP, PHA, PHX, PHY and their pulls (width), RTI, BRK, COP (3 or 4 byte frame).
- FB has the same meaning in all modes only in D2, D3, D5 with the lock closed, and D6. In D1 it has two meanings.

## 4. How to allow XFE (question 4)
**Proof that FB alone cannot do it.** A 65816 program can reach all 20 legal states with E16 = 1 (the search confirms 20 of 20). In each of
them the 65816 defines what FB does, and E16 stays 1. An entry through FB must set E16 to 0 in at least one of these states. So it gives
another result than the 65816 there. The same is true for each other opcode with a 65816 meaning. Only 42 (WDM) is reserved. WDC 8.17
(PDF 60) says: "The WDM opcode will be used on future microprocessors." So one of two things is necessary: a WDM form, or a state bit
outside the 65816 model.

| Way | Safe for 65816 programs | 65832 mode by software | Problem |
|---|---|---|---|
| Build switch | Yes if off, no if on | No if off | Never both. Good only for old programs. |
| Register bit outside the CPU | Yes while closed | Yes | One more state bit that no interrupt saves. If an NMI comes while it is open, a 65816 handler with `clc, xce` goes to N16 (model). Needs an address that no 65816 program writes. |
| "WDM first", then FB | Yes, except `wdm, xce` | Yes | IRQ between the two: if the latch stays, the handler's XCE becomes XFE. If the IRQ clears the latch, the program's XFE becomes XCE after RTI. So it must block interrupts. Then it is the prefix 42 FB, but one byte longer. |
| A sequence of old opcodes | No | Yes | Each sequence already has a 65816 meaning. |
| Only from a mode where a 65816 program can never be | - | No | There is no such state (20 of 20 are used). |
| **42 FB as one instruction** | Yes, except `wdm #$FB` | Yes | No extra state, no interrupt window. |

**Exact rule (recommended for D5; it is then the same as D2):**

1. Opcode 42 reads its second byte, as now. If this byte is FB, then C and E8 change places and V and E16 change places, in all modes.
2. If the new E16 = E8 = 1: M = X = 1, S high = 01, X and Y bits 31:8 = 0.
3. If the second byte is not FB, 42 stays a 2-byte NOP.
4. The CPU takes interrupts before 42 or after FB, never between them.
5. FB swaps only C and E8, in all modes. Rule 2 applies if E16 = 1 and the new E8 = 1.

A program can find out if the CPU is a W65C832: in 816 mode do `clc, clv, 42 FB`. V = 1 after it means W65C832 (now in N16). V = 0 means 65816.
The prefix is a 2-byte NOP there, so the test is safe on a real 65816.

## 5. Interrupts
### 5.1 Vectors and the pushed state
Facts: WDC has three vector sets (Table 6-2, PDF 39): FFFx, FFEx, FFDx. WDC does not push E8 and E16. WDC 8.12.3 (PDF 60) says that RTI
"should always be executed from the same mode which originally generated the interrupt".

- D1, D2, D3, D6: the vector tells 6502, 816 or 65832. **N16 and N32 have the same vector.** So the handler does not know E8.
- It can read E8 without loss: `clv, sec, xfe` (D1: FB) or `sec, xce` (D2, D3, D6). The CPU is then in N32 and C is the old E8. P is
  already on the stack, so C and V are free. Before RTI: load C with the old E8, V = 0, and do the same switch again.
- A handler that saves all 32 bits of A must do this. In N16 mode PHA pushes only 16 bits. A handler that does not change A[31:16] need not do it.
- X and Y: `rep #$10` gives 32 bits in N16 and N32, so the handler can always save them.
- D4 uses the 6502 vectors in 816 mode (`e16 ? emulation : native`) and pushes 3 bytes, without PBR. It uses FFEx for 65832 mode. This does not
  agree with Table 6-2, and a normal 65816 program does not get its interrupts. **D4 fails P4.**

### 5.2 IRQ in the middle of MVN
Move of 6 bytes, IRQ after byte 1 to 5, all M and X values. "ok" = same end state as without an IRQ.
D1 was also run on the RTL. D1, D2, D3 and D6 give the same table (only H4 from 6502 mode differs: D1 ok, others not).

| Handler | 6502 | 816 | N16 | N32 |
|---|---|---|---|---|
| H0 RTI only | ok | ok | ok | ok |
| H1 `sep #$30, rti`, saves nothing | ok | X = 0 fails | X = 0 fails | X = 0 fails |
| H2 saves A, X, Y, uses M = X = 1, restores | ok | ok | ok | ok |
| H3 changes E8, restores it | ok | ok | ok | ok |
| H4 changes the mode with `clv, sec, xfe`, does not restore it | see above | fails | fails | ok (no change) |
| H5 goes to 816 mode, back, RTI | ok | ok | ok | ok |
| H6 goes to 816 mode, RTI there | fails | ok (no change) | fails | fails |

Conclusions:

- **PC - 1 or PC - 3 is always right.** The core picks it from X and E16 at the time of the MVN. RTI restores X with P, before MVN is read again.
  E16 is the same if the handler obeys WDC 8.12.3. The handler may change M, X and E8 as it wants.
- H1 is a handler fault. It also fails on a real 65816.
- H4 and H6 break the WDC rule. All designs fail there. From 32 bit X, H6 makes MVN read two wrong bank bytes in D1, D2 and D6. D3 keeps the
  length, but loses the upper bits of X and Y. So D3 is not safer here in practice.

### 5.3 MVN/MVP length
| Rule | Length depends on | Sound | Note |
|---|---|---|---|
| 1 byte with 32 bit X/Y (D1, D2, D6) | E16 and X, as LDX # | Yes, all tests ok | With 8 bit X/Y: bank from the operand, all banks usable |
| 1 byte in all of 65832 native (WDC, read literally) | E16 only | Yes, all tests ok (model) | With 8 bit X/Y it reaches only 00:0000 to 00:00FF. Almost no use. |
| Always 3 bytes (D3) | nothing | Yes | Easiest for tools. Against 3.5.24, Table 3-2 note 6 and Table 6-5 note 18. |

My reading: WDC gives a reason, "this X Index Register contains the entire source address ... therefore the instruction is shorter". The reason is
true only for 32 bit X and Y. The words say "native mode", so the D1 rule is an interpretation. P3 and P4 do not decide between these rules.

## 6. Fault in the current core: hidden X and Y bits in 816 mode
Program in N32 with X = $12341000: go to 816 mode, MVN of 6 bytes, go back to N32. The IRQ handler is a correct 65816 handler
(`rep #$30, pha, phx, phy, sep #$30, rep #$30, ply, plx, pla, rti`).

| | X after the return (RTL of D1) | D3 and D6 (model) |
|---|---|---|
| No IRQ | 12341006 | 00001006 |
| IRQ after any byte | 00001006 | 00001006 |

Reason: `reg_x[31:16]` stays in 816 mode, where no instruction can see or save it. `sep #$10` in the handler clears it. 65816 programs do not
see this. Only 65832 programs that call 65816 code can. WDC does not define these bits.

Fix: in STATE_FETCH_OP_0, if `size_x == SIZE_16`, set `reg_x[31:16]` and `reg_y[31:16]` to 0. This is the same place and the same idea as the
8 bit rule in lines 703-706. If you keep D1 as it is, write in the README: "save X and Y before you go to 65816 mode".

## 7. D6, exact description
1. Rules 1 to 5 of section 4 (42 FB = XFE, FB = XCE).
2. In 65816 mode bits 31:16 of X and Y are always 0 (section 6).
3. MVN/MVP: 1 byte with 32 bit X/Y, else 3 bytes. PC goes back by the same number on an interrupt.
4. Vectors, frames, forced values, REP, SEP, PLP, RTI: as in D1.
5. Optional build parameter, default off: FB works as in D1. It is only for old programs that use `clc, clv, xce`. 42 FB works in both
   builds, so new programs run in both.

Cost for old 65832 programs: without rule 5 an old `clc, clv, xce` in 816 mode stays in 816 mode. The next 32 bit immediate is then read with a wrong
length. Such programs must be assembled again with 42 FB.

## 8. Verdict for each design
| Design | Sound? | Shortest counterexample |
|---|---|---|
| D1 | New programs: yes. 65816 programs: **no** | `clc, xce, xce` with V = 0: N32, not 6502 |
| D2 | Yes. Weak point: hidden X and Y bits | N32 > 816 > IRQ > N32: upper X changes |
| D3 | Yes | none found |
| D4 | **No** | `xba` changes the mode; IRQ in 816 mode uses the wrong vector and frame |
| D5 lock bit | Only while closed | lock open, NMI, handler `clc, xce`: N16 |
| D5 as prefix 42 FB | Yes (= D2) | as D2 |
| D6 | Yes | none found |

| Design | P3 logical soundness | P4 interrupt safety |
|---|---|---|
| D1 | acceptable: all modes work, but FB has two meanings and the old mode is not always known | acceptable: all correct 65832 handlers work; a 65816 handler with `clc, xce` and V = 0 fails |
| D2 | good: XFE is its own inverse | acceptable: hidden X and Y bits depend on an IRQ |
| D3 | good | good |
| D4 | bad: XBA is lost | bad: wrong vectors and frames in 816 mode |
| D5 | acceptable (lock bit), good (prefix) | bad with an open lock, as D2 with the prefix |
| D6 | good | good |

## 9. Not confirmed
- D2 to D6 were checked only in the model, not in RTL. D3 was read, not run.
- How many real 65816 programs do `clc, xce` or `sec, xce` in 816 mode with V = 0. Not counted.
- If a real program uses `wdm #$FB`. Not searched.
- ABORT: D1 has no abort input. Not checked.
- "None found" for D3 and D6 is for the modeled instructions and handlers only.

The model has about 260 lines, so it is not in this report. Section 2 describes it.
