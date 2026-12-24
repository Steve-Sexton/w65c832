# Common brief: which design gives the most correct W65C832?

User request, word for word:
"create 5 to 10 subagents to evaluate the WDCs, naken_asm's, other 68c832 implementations, compilers, logic and
ramifications, determine which solutions present the most correct CPU in terms of parameters you determine relevant
and critical."
("68c832" means the W65C832.)

## Parameters (set by the main session)
Critical (a design that fails one of these is not "correct"):
- P1 WDC conformance: agrees with each explicit statement of the W65C832 data sheet.
- P2 Compatibility: unchanged 6502, 65C02 and 65816 programs run correctly. The data sheet promises this.
- P3 Logical soundness: each mode can be entered and left; no hidden loss of state; the length of each instruction is
  decidable; no opcode is lost.
- P4 Interrupt safety: IRQ, NMI, BRK, COP and RTI work in each mode, also in the middle of a block move.
Relevant (they decide between designs that are equal above):
- P5 Tools: assemblers, compilers and debuggers can support it.
- P6 Evidence: tests and proofs exist or are easy to make.
- P7 Cost: FPGA logic, speed, number of changes.
- P8 Fit with existing code: Mike Kohn's core and the programs written for it.

## Designs to compare
- D1 Current core: FB is XCE in 6502 emulation, and XFE (C<->E8, V<->E16) in all other modes. MVN/MVP: 1 byte with 32 bit
  X/Y, else 3 bytes.
- D2 42 FB = XFE (WDM as prefix), FB = pure XCE in all modes. MVN/MVP as in D1.
- D3 As D2, but MVN/MVP always 3 bytes (jdswain/Verilog65C816 and 65Tools).
- D4 EB = XFE, no XBA (paulatwilson/w65c832-ts; it also swaps C with E16 and V with E8).
- D5 As D1, but the V<->E16 part works only when it is allowed first (a lock, a register bit or a build switch), so that
  FB is a pure XCE for 65816 programs.
- D6 Any better design that you find. Describe it exactly.
Judge also the rule for MVN/MVP in 65832 native mode with 8 bit X/Y (1 byte if you read WDC literally, 3 bytes in D1).

## Known facts (checked today; repeat only if your task says so)
- The chip was never made. Data sheet: https://downloads.reactivemicro.com/Electronics/CPU/W65C832%20CPU%20Datasheet%20v2.0.pdf
  (61 pages, MARCH 1990, no usable text layer: use pdftoppm and look at the page images with the Read tool).
- MVN/MVP: 3.5.24 (PDF 29) "the instruction is shorter by two bytes and two cycles per byte moved"; Table 3-2 note 6 (PDF 31);
  Table 6-5 note 18 (PDF 51). All say "W65C832 native mode", not "32 bit X/Y". 8.19 (PDF 61) says that MVN/MVP load DBR from the
  second byte, with no exception.
- XFE: Table 6-1 (PDF 38) "Exchange Carry and Emulation E8 and Exchange Overflow and Emulation E16"; also 1.9 (PDF 10) and
  Figure 1-5 (PDF 17). No opcode anywhere. In the matrix (PDF 41) FB = XCE, EB = XBA, only 42 (WDM) is reserved.
- D1 from 65816 mode (E16 = 1, E8 = 0): FB with V = 0 goes to a 65832 mode. So "sec, xce" of a 65816 program reaches 6502
  emulation only if V = 1. "clc, xce" from 6502 emulation is safe.
- The user decided on 2026-12-04 to keep FB as XFE. This study may recommend something else, but must say that it
  changes that decision.
- naken_asm (https://github.com/mikeakohn/naken_asm, ab593fc): bare mvn gives 54 00 00 with no error, xfe is unknown. A tested
  patch exists: after .65832 bare mvn/mvp = 1 byte, xfe = FB. File: ../judge/naken_65832_mvn_xfe.patch
- Projects: mikeakohn/w65c832, jdswain/Verilog65C816, jdswain/65Tools, paulatwilson/w65c832-ts, paulatwilson/dragon-fly-65,
  IcePanorama/65C832-emu.
- All test suites of the repo pass today: docs/testing.md. XFE and the stack are counted as documented "rules".

