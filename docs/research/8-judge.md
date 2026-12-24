# 8. Judge: which design is the most correct W65C832

Status: ready. Date 2026-12-24. Repo at 533c2ed, not changed.
Marks: [S] = I simulated it on a copy of the real core (Icarus). [P] = I read the data sheet page as an image.
[W] = I read the source on the web. [R] = from another report, not repeated by me.

## 1. Recommendation

**D6 = the current core with these changes:**
1. FB is a pure XCE (C<->E8) in all modes. 42 FB is XFE (C<->E8 and V<->E16) in all modes. 42 with another byte stays a 2-byte NOP.
2. The new 65816 stack instructions may leave page 1 in 6502 emulation (rule STACK goes away).
3. In 65816 mode, bits 31:16 of X and Y are always 0.
4. MVN/MVP stay as they are: 1 byte with 32 bit X/Y, else 3 bytes.

**This changes the decision of 2026-12-04 (FB stays XFE). The user decides.**

## 2. The 8 checks

| # | Claim | Result |
|---|---|---|
| 1 | D1 leaves 65816 mode on unchanged code | **Confirmed** [S][W] |
| 2 | 42 FB cannot be split, length is always 2 | **Confirmed** [S] |
| 3 | Hidden X/Y bits change by an IRQ | **Confirmed** [S]. Not an error against WDC. A real weakness |
| 4 | MVN/MVP with 8 bit X/Y in 65832 mode | **Decided: keep 3 bytes.** The literal text says 1 byte |
| 5 | Rule STACK is an error | **Confirmed** [P][W][S] |
| 6 | 13 disputed (dp,X) tests | **Corrected: the ROM is right.** Its author ran the case on a real SNES |
| 7 | Read-modify-write writes the high byte first | **Confirmed** [P], and in the 65816 vectors |
| 8 | DBR after an interrupt in emulation: no change | **Confirmed** [P][W] |

### Check 1: FB in D1
| Program (V = 0) | D1 | D2, D6 |
|---|---|---|
| `clc, xce, sec, xce` | E16,E8 = 0,1 (65832, 32 bit A) | 1,1 (6502), correct |
| `clc, xce, clc, xce` | 0,0 (65832) | 1,0 (65816), correct |
| ProDOS 8 clock driver, end part | 0,1, X stays 32 bit, the next code is lost | correct |
| X16 ROM `jsrfarn` | 0,0, `phy` pushes 4 bytes | correct |
| X16 ROM native IRQ/BRK path (shape) | crash | correct |

These are copies of the code parts, not the whole programs.

Is V really not controlled?
- **X16 ROM `interrupt.s`:** from handler entry to `sec, xce` no instruction writes V. V comes from the interrupted program.
- **X16 ROM `jsrfar.inc`:** `php, sei, xce, bcc`. V comes from the caller.
- **ProDOS 8 `CCLOCK.S`:** worse than "not controlled". The last writer of V is `SBC #100` on the year. For 2000 to 2027 the result
  is 0 to 27, so V = 0 **always**. D1 fails each time. (For 1999 and before, V comes from the toolbox.)
- **GNO/ME `kern.asm` CopVect:** starts with `clc, xce` in native mode. V comes from the caller.

### Check 2: 42 FB
I made the D2 change from the diff of report 7 again, by hand, on a copy.
- By reading: the core looks for interrupts only in STATE_FETCH_OP_0. The only other place is the block move. 42 goes
  DECODE > STATE_WDM > FETCH_OP_0. A bus stall holds the whole state machine.
- [S] One program goes through all modes with 42 FB. I raised one event at each clock:

| Event | Runs | Wrong end state | Splits |
|---|---|---|---|
| IRQ / NMI | 757 / 757 | 0 / 0 | 0 |
| IRQ / NMI with random bus stalls | 570 / 570 | 0 / 0 | 0 |
| Reset, then the program runs again | 757 | 0 | 0 |

- These event runs used the D6 copy. Its XFE code is the same as in D2.
- [S] 42 with each of the other 255 bytes, in 4 modes: PC moves 2, no register changes. D2 and D6.
- [S] Truth table for FB and 42 FB: 104 start states (mode, M, X, C, V), 0 differences from the rules in section 4. D2 and D6.
- The halt button stops the core for good in the middle of any instruction. This is not new.
- XFE from 6502 emulation: allow it. The data sheet gives no limit (1.9, PDF 10), and 8.9.1 (PDF 59) says "all opcodes function in all modes".
  It also makes XFE its own inverse in each mode. That gives one save and restore recipe for all modes.

### Check 3: hidden X and Y bits
[S] X = $12341000 in 65832 mode. Go to 65816 mode, MVN of 6 bytes there, go back. The IRQ handler is a correct 65816 handler.

| Core | No IRQ | IRQ in the 65816 part |
|---|---|---|
| D1, D2 | 12341006 | 00001006 in 27 / 28 of the runs, 12341006 in 24 |
| with the fix | 00001006 | 00001006 always |

- The data sheet: 1.8 (PDF 10) forces the high bytes to 0 only for X = 1. 8.11 (PDF 59) covers the change to 6502 emulation and says that
  values must be stored before. Nothing covers bits 31:16 in 65816 mode. So this is allowed, but the result depends on the time of an IRQ.
- The other fix (keep the bits also through SEP #$10) is not enough: a handler that goes to 6502 mode clears them.
- **Report 5 is right:** the D1 handler recipe that goes through 65816 mode needs these bits. [S] With the fix, D1 loses X[31:16]
  from both 65832 modes. The direct D1 recipe fails from 6502 mode. So D1 cannot have both a clean X/Y rule and one handler for all modes.
- **D2 has no such conflict.** [S] `sec, clv, 42 FB, php` works from all 4 modes with the fix. Do the fix only together with 42 FB.

### Check 4: MVN/MVP with 8 bit X/Y in 65832 mode
For 1 byte (literal WDC):
- 3.5.24 (PDF 29), Table 3-2 note 6 and Table 6-5 note 18 (PDF 51) say "native mode".
- WDC had other words for the index width. Note 17, one line above note 18, says "32-bit Index Register mode". So the wording looks intended.

For 3 bytes (D1):
- WDC gives the reason: the index register "contains the entire source address; therefore, the instruction is shorter".
  With 8 bit X/Y this is true only for addresses 000000 to 0000FF.
- **Mike Kohn's own test uses it.** `qa/test_move.asm` test 4 (his commit 67ddf9e5, 2025-09-02) runs `mvn 0x01, 0x00` with 8 bit X/Y in a
  65832 mode. Test 6 does the same with mvp. A 1-byte rule breaks both.
- All other implementations use 3 bytes there [R]. The 1-byte form would lose bank access and gain almost nothing.

**Decision: keep 3 bytes, and write in the README that this differs from the literal text.** About 60 to 40. It changes no 65816 program.
D3 (always 3 bytes) is different: it breaks the WDC rule also where the reason is true.

### Check 5: rule STACK
- [P] 8.1 (PDF 57): in emulation "The following opcodes and addressing modes will increment or decrement beyond this range when accessing
  two or three bytes. JSL; JSR(a,x); PEA, PEI, PER, PHD, PLD, RTL; d, s; (d,s), y".
- [W] ProcessorTests issue 39: traces of a real 65816 for PLD, RTL, PHD, PER, PEI, PEA, JSL. I read the PLD trace: with S = $01FE it reads
  $01FF and $0200. JSR (a,x) was not tested on the chip. The text and the vectors cover it.
- PLB is not in the WDC list. The snes-tests author changed the PLB test to $0200 ("Fix PLB", commit 589b395). Vectors agree.
- [S] I changed the core (about 6 lines: S counts in 16 bits for 22 FC F4 D4 62 0B 2B 6B AB; SH = 01 at the next opcode fetch).
  I ran a part of the vectors, mostly at the page edges:

| 16 opcodes, emulation, 6,173 vectors | D1 | D6 |
|---|---|---|
| The 9 opcodes above | 509 wrong | 0 wrong |
| PHA PLA PHP PLP JSR RTS RTI (must still wrap) | 0 wrong | 0 wrong |

**Yes, the present rule is an error**, against WDC and a real chip. It is rare (S must be at the edge of page 1).

### Check 6: the 13 disputed (dp,X) tests
- 8.2.3 (PDF 58) gives only a range, "000000 to 00FFFF". It does not say where the second pointer byte is. It supports the core only weakly.
- **New evidence** [W]: gilyon/snes-tests commit bf38f8c (2023-10-26): "Disable (dp,X) E=1 test that fails on real SNES".
  The code note says: "This fails on SNES despite matching the documentation". The failed test wanted the high byte at $0200 for a pointer at $01FF.
  That is what this core does. Three days later (6079eef) the author wrote the present test: high byte from the same page.
- ares and Mesen2 then followed the ROM. SingleStepTests come from an emulator. Issue 40 (real chip) does not test $xxFF.
- **So the core is probably wrong here: about 90 %.** Limits: one author, no published trace, and an SNES CPU (65816 core in a Ricoh chip).
- `docs/testing.md` says "Nobody checked a real chip". That is not correct.

### Check 7: read-modify-write order
- [P] Table 6-5, 2b (PDF 44): step 6a writes "Bytes 3-1" at AA+3-1, then step 6 writes "Byte 0". High byte first.
- 65816 vectors: INC abs 4,971 of 4,971 and TSB abs 5,059 of 5,059 16 bit cases write the high byte first.
- The core writes the low byte first (lines 1727-1753), and `formal/spec65832.v:419` has the same order. So the proof cannot see it.
- RAM result: the same. It matters only for 16 or 32 bit INC, DEC, shifts, TSB, TRB on I/O registers. Rare. Normal stores write the low byte first (correct).

### Check 8: DBR
- [P] 8.12.2 (PDF 60) says DBR becomes 00 in emulation. 8.4.1.3 (PDF 58) says it too.
- [W] ProcessorTests issue 38: a real 65816 ran BRK in emulation with DBR = 3. DBR was still 3. Only BRK was tested, not IRQ or COP.
- **No change is right.** Here P1 and P2 cannot both be met. The real chip and old programs win.

## 3. Contradictions between the reports

| Point | Solved |
|---|---|
| MVN, 8 bit X/Y: report 1 says 1 byte; reports 3 and 6 say 3 bytes is fine | 3 bytes, check 4 |
| D3 on P1: "bad" (report 1), "acceptable" (report 3) | Bad. It breaks a rule that stands three times, also with 32 bit X/Y |
| (dp,X): report 1 for the core, report 2 for the ROM | The ROM, check 6 |
| D1 on P4: "good" (7), "acceptable" (6), "bad" (5) | Acceptable. The interrupt logic is right. Old native handlers fail because of FB, which counts in P2 |
| D3 "best" for tools (4), D2 "best" for software (5) | Tools are P5. They cannot win against P1 |
| Is 42 WDC's opcode for XFE? | Not known. WDC only reserves 42. It is the only opcode that breaks no 65816 opcode |

## 4. Exact rules of D6

| Item | Rule |
|---|---|
| FB (XCE) | 1 byte. C<->E8. V and E16 do not change. All modes |
| 42 FB (XFE) | 2 bytes. C<->E8 and V<->E16 at the same time. All modes |
| 42 nn | nn not FB: 2-byte NOP |
| New mode E16 = E8 = 1 | M = X = 1, S[15:8] = 01, X[31:8] = Y[31:8] = 0. A, B, D, DBR do not change |
| New mode E16 = 1, E8 = 0 | M, X, S kept. X[31:16] = Y[31:16] = 0, all the time in this mode |
| New mode E16 = 0 | No forced values |
| A[31:16] | Kept in all modes |
| Interrupts | Only before 42 or after FB. Vectors and pushed bytes as now. E8 and E16 are not pushed (WDC) |
| MVN/MVP | 1 byte with 32 bit X/Y (DBR does not change). Else 3 bytes: opcode, dst bank, src bank; DBR = dst bank. PC goes back 1 or 3 on an interrupt |
| Stack in 6502 emulation | JSL, JSR (a,x), PEA, PEI, PER, PHD, PLD, RTL, PLB count S in 16 bits, then S[15:8] = 01. All others stay in page 1 |
| Test for the CPU | In 65816 mode: `clc, clv, 42 FB`. V = 1 means W65C832. On a 65816 it does nothing |

**Must change (error against WDC or a real 65816)**
1. FB = XCE only, 42 FB = XFE.
2. Rule STACK.

**Should change**
3. X/Y[31:16] = 0 in 65816 mode. Only together with item 1.
4. (dp,X) high byte from the same page when E16 = E8 = 1 and DL is not 0. The 264 vectors then become "disputed" the other way round.
5. Read-modify-write: high byte first. Change `spec65832.v` in the same step.

**Leave as it is**
- MVN/MVP lengths. DBR after an interrupt. Vectors and pushed bytes. TSC/TDC upper half = 0 with 32 bit A (WDC is silent).
- Reset address $4000/$C000, no ABORT, own cycle counts. They differ from WDC, but belong to the board and the design. Keep them in the README.

## 5. Score table

| | P1 WDC | P2 compat. | P3 logic | P4 interrupts | P5 tools | P6 evidence | P7 cost | P8 old code | Verdict |
|---|---|---|---|---|---|---|---|---|---|
| D1 | **bad**: FB is not XCE | **bad**: ProDOS 8, X16 parts fail | acceptable: FB has 2 meanings | acceptable | acceptable | good | good | good | **Not correct** |
| D2 | acceptable, but the STACK error is still in it | good, only rare stack and (dp,X) cases | acceptable: hidden X/Y | acceptable: IRQ can change them | acceptable | good | good | acceptable | Right opcodes. Correct only with the STACK fix |
| D3 | **bad**: MVN length | good | good | good | good | acceptable | acceptable | acceptable | Not correct for P1. Best for tools |
| D4 | **bad** | **bad**: no XBA | **bad** | **bad** | **bad** | **bad** | not measured | **bad** | **Not correct** |
| D5 | acceptable | acceptable: only while locked | acceptable: one more state | **bad**: lock open + NMI | acceptable | acceptable | good | acceptable | Not correct |
| **D6** | acceptable, best of all | good | good | good | acceptable | acceptable until the proof runs | good | acceptable | **Most correct** |

- No design gets "good" in P1. DBR cannot meet both WDC and the real chip. This core also has its own reset address and no ABORT.
- D4, D5, P5, and the P7 numbers (D2: +1.1 % LUT4, no speed loss) are [R]. I did not repeat them.

**How sure:** FB must be pure XCE: 97 %. 42 FB is the best XFE: 90 %. STACK: 97 %. X/Y rule: 85 %. MVN rule: 60 %. (dp,X): 90 %.
**What would change it:** a WDC paper with an XFE opcode; or a decision that 65816 programs do not matter. Then D1 is good enough.

## 6. What breaks

| Part | Effect |
|---|---|
| Programs here | 19 files, 31 places [R]. Programs that enter or leave a 65832 mode need 42 FB. The 4 `_FULL` macros in `test/registers.inc` cover a part |
| An old program that is not changed | No error message. It stays in 65816 mode, then reads 32 bit immediates with a wrong length |
| Mike Kohn's core | Upstream (cff63031) has the same FB rule as D1. The two cores become different until he takes the change. New programs do not run on his core: 42 FB is a NOP there |
| His programs | Must be assembled again with 42 FB. `qa/test_move.asm` keeps its 3-byte MVN tests |
| naken_asm patch | `xfe` must give 42 FB, not FB. The test line `xfe\|:01000000FB04` changes. The bare mvn/mvp part stays. Do not send the patch upstream before the decision |
| Benches | tb_65832 and tb_opcodes: only the mode entry [R]. New stack tests |
| Vector harnesses | Rules XFE and STACK go away. They need a value for the second byte of 42 |
| Proofs | `spec65832.v`: XCE, 42, stack, X/Y, (dp,X), RMW order. `check_spec.py`, `mutants.py`. Not run yet |
| Documents | README (xce/xfe, SP), docs/testing.md, docs/architecture.md |

**Build switch:** possible, for example `XFE_ON_FB`. In both builds 42 FB is XFE. With the switch on, FB also works as in D1.
The default must be **off**. I do not think it is worth it: it is a few lines of code, but each proof and test must run for two CPUs. All programs here
have source. Add it only if Mike Kohn or an old binary needs it. Never make it the default.

## 7. Plan

| Step | Work | Test |
|---|---|---|
| 0 | The user decides on FB / 42 FB. Ask or tell Mike Kohn | - |
| 1 | Core: FB, 42 FB. Change spec, benches, harness, macros and programs in the same commit | tb_65832, tb_opcodes, tb_irq, qa. The XFE rule count is 0. snes-tests with no V help. IRQ at each clock around 42 FB. Proof |
| 2 | X/Y[31:16] = 0 in 65816 mode | The program of check 3, IRQ at each clock. Proof |
| 3 | Rule STACK | The STACK rule count is 0. snes-tests stack cases pass. Proof |
| 4 | (dp,X) | The 13 tests pass. The 264 vectors become the named exception |
| 5 | Read-modify-write order | Spec with the new order. Bus list of the vectors |
| 6 | naken_asm patch: `xfe` = 42 FB | Its own comparison tests |
| 7 | README and docs. Full suites. Board build, timing, board tests | docs/testing.md |

Steps 2 to 5 do not depend on each other. Step 2 needs step 1. Steps 3, 4 and 5 are right also if the user keeps FB as XFE.

## 8. Strongest argument against this

"No W65C832 exists, and WDC gives no opcode for XFE. The only real user group is Mike Kohn's core and its programs, and they use FB.
42 FB is an invention. It makes working programs fail, for old programs that nobody runs on this board."

Answer:
- The place of XFE is not known. The meaning of FB **is** known: XCE, only C and E8, V does not change (Table 6-4, PDF 42 [P]). D1 breaks a written rule.
  42 FB only fills a gap, in the one opcode that WDC reserved for future processors (8.17, PDF 60).
- The data sheet promises 65816 compatibility. With D1 the ProDOS 8 clock driver fails each time for the years 2000 to 2027.
- The old 65832 programs are few, have source, and need one more byte for each switch. Old 65816 programs cannot be repaired.
- 42 FB is not only our idea: Verilog65C816 and 65Tools use it, and it was proposed in 2002 [R].
- If the only goal is to run Mike Kohn's programs, the argument wins. Then keep D1, but do not call it 65816 compatible.

## 9. Not confirmed

- The proofs, the full suites and the board were not run on D6. D3, D4, D5 were not simulated by me.
- Items 4 and 5 of section 4 were not built. No synthesis of D6.
- No whole 65816 program was run. The parts were short copies.
- The counts "37 of 69 repos", "374 of 1610", "19 files" and all LUT numbers are from the other reports.
- No published trace for (dp,X) at $xxFF or for PLB. JSR (a,x) was not tested on a real chip. DBR was tested only with BRK.
- Mike Kohn's opinion is not known.
