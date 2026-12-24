# 7 Experiments: measured cost and effect of D1, D2, D3, D5

Status: ready. All runs used copies of commit 533c2ed. The repo was not changed. Date 2026-12-24.
"M" = measured by me. "C" = counted from the source. "O" = my opinion.

## The exact variants

| | FB | How XFE is done | MVN/MVP with 32 bit X/Y |
|---|---|---|---|
| D1 | XCE in 6502 emulation, XFE in all other modes | FB | 1 byte |
| D2 | XCE (C<->E8) in all modes | 42 FB, in all modes, also from 6502 emulation. Other second bytes: 2 byte no-op | 1 byte |
| D3 | as D2 | as D2 | 3 bytes: opcode, dst bank, src bank |
| D5 | XCE in 6502 emulation. XFE in 65832 modes. In 65816 mode: XCE while locked, XFE while open | 42 32 opens the lock. Reset, and each FB that ends in 6502 emulation, closes it | 1 byte |

- **D3 bank rule (my choice):** source = src bank:0000 + X, destination = dst bank:0000 + Y, 24 bit sum. DBR = dst bank, as in
  data sheet 8.19. So `54 00 00` moves the same bytes as the 1 byte form of D1, but it sets DBR to 0.
- **D5 detail:** the lock counts only in 65816 mode. In a 65832 mode FB is always XFE, so there is always a way back.

## Main table

| Measurement | D1 | D2 | D3 | D5 |
|---|---|---|---|---|
| SingleStepTests, 254,400 tests (-n 500): pass / rule / fail (M) | 254,122 / 278 / 0 | 254,375 / 25 / 0 (1) | 254,375 / 25 / 0 (1) | 254,375 / 25 / 0 (1) |
| of the "rule" cases: XFE / STACK (M) | 253 / 25 | 0 / 25 | 0 / 25 | 0 / 25 |
| snes-tests, 1610: pass / rule / disputed / fail / hang (M) | 1585 / 12 / 13 / 0 / 0 **with help** (2) | 1588 / 9 / 13 / 0 / 0 no help | same as D2 | same as D2 |
| snes-tests with no help (M) | **374 / 0 / 0 / 158 / 1078** | see above | see above | see above |
| 65816 program, V = 0, `sec, xce`, 6502 code (M) | **fails** | works | works | works. Fails if the lock is open |
| 65832 program with block move and IRQ (M) | works | works | works | works |
| Benches, original tests (M) | all pass | 3 fail | 4 fail | 3 fail |
| Benches, tests changed to the design (M) | - | all pass | all pass | all pass |
| yosys LUT1-4 (M) | 4573 | 4640 (+67) | 4661 (+88) | 4535 (-38) |
| yosys ALU / MUX2 / DFF / BSRAM (M) | 1329 / 693 / 855 / 5 | 1333 / 769 / 855 / 5 | 1349 / 834 / 855 / 5 | 1330 / 657 / 856 / 5 |
| nextpnr LUT4 (M) | 6039 | 6106 (+1.1 %) | not run | not run |
| nextpnr max MHz, seeds 1-4, needs 27 (M) | 80.0 to 82.4 | 82.1 to 83.8 | not run | not run |
| Lines in src/w65c832.v (M) | 0 | +38 -27 | +46 -39 | +25 -4 |

(1) The first run gave 1000 "fail" in each of D2, D3 and D5, all in 42.n and 42.e. Cause: these cores read the second byte of
WDM, and the vectors give no value for it (the bus list has `null` there). The harness calls that a stray read. In two of the 500
native tests of D2 and D3 the random value was FB, so XFE ran. I then gave the harness a second byte that is not FB or 32. Result:
0 fail. All 20,000 WDM and 20,000 XCE vectors also pass in D2, D3 and D5. This is a harness change, not a core fault.
The real 65816 does a bus cycle there but marks it as not valid (no VDA, no VPA) in the vectors.

(2) The harness sets V = 1 before an FB in 65816 mode. It did this 1243 times of 1613 in D1. In D2, D3 and D5 this step was off
(0 times). The three XFE "rule" cases (05a7, 05a9, 05ab) become a pass. The 9 STACK and 13 disputed cases do not change.

**Read "374 of 1610" with care:** it does not mean that 1236 instructions are wrong. The ROM uses FB in the setup of its tests.
One wrong mode change breaks the rest of that test. It shows what happens to a normal 65816 program that uses `sec, xce`.

## Which benches fail, and why (original tests)

| Bench | D1 | D2 | D3 | D5 |
|---|---|---|---|---|
| tb_65832 | pass | fail: D01e, D02, D04, D05a, random FB, 2 random WDM | also D40-D44c and all random MVN/MVP with 32 bit X/Y | fail: D01e, D02, D05a (lock closed) |
| tb_opcodes (369) | pass | 131 fail | 131 fail | 131 fail |
| tb_irq (40,505 checks) | pass | pass | fail: IRQ in MVN/MVP with 32 bit X/Y | pass |
| qa_test_1 | pass | pass | pass | pass |
| qa_test_move | pass | fail (time limit) | fail (time limit) | fail (time limit) |

- **All these fails expect D1.** Proof: I changed only the mode entry (and the MVN/MVP length and DBR for D3) in the tests.
  Then all five benches pass in D2, D3 and D5. **No real fault was found.**
- The 131 tests in tb_opcodes have one cause: they start with `clc, xce, sec, clv, xce` to enter a 65832 mode.
- tb_65832 for D5 ran with the lock open. The closed state is covered by the 65816 vectors.
- qa_test_1 passes on D2, D3 and D5 although it never enters 65832 mode there. It is a weak test for the mode.

## The two programs (step 3)

Program A (65816): `clc, xce, rep #$30`, 16 bit ADC with V = 0, `sec, xce`, then 6502 code with JSR, stack and BRK.
Program B (65832): enter E8 = 1, E16 = 0, 32 bit ADC, MVN of 32 bytes across a 64 KB border, back to emulation, same 6502 code.
For the interrupt test, each program ran once for each raw clock, with an IRQ that starts at that clock.

| | D1 | D2 | D3 | D5 |
|---|---|---|---|---|
| A, no IRQ | fails: E16 = 0, A and X stay 32 bit, `lda #$99` eats 4 bytes, code is lost | right | right | right |
| A with `sep #$30` before `sec, xce` | fails: code runs, but BRK uses the 65832 vector $FFD6 | right | right | right |
| A, IRQ at each clock | not run | 551 of 551 right | 551 of 551 | 551 of 551 |
| B, no IRQ | right | right | right | right |
| B, IRQ at each clock (also in the move, and near XFE) | 1005 of 1005 right | 1009 of 1009 | 1015 of 1015 | 1013 of 1013 |
| B of D1 without a change | right | fails | fails | fails |
| A with the lock open (`42 32` first) | - | - | - | **fails as in D1** |

- 42 FB is safe for interrupts: the core looks for interrupts only at an opcode fetch, not between 42 and FB.
- D3 with bank bytes `54 02 01` and 16 bit offsets in X and Y also moved 32 of 32 bytes. DBR was 2 after it, as the rule says.
  The next `sta $2000` then wrote to bank 2. A program must save DBR, as on a 65816.
- D1 needs `sep #$40` before `sec, xce`. Then it works (tests F29 in tb_opcodes).

## What must change in the repo (C, unless marked M)

| | D2 | D3 | D5 |
|---|---|---|---|
| Benches that I changed (M, lines) | tb_65832 8, tb_opcodes 4 | tb_65832 12, tb_opcodes 10, tb_irq 3 | tb_65832 1, tb_opcodes 3 |
| Vector harnesses (M: WDM byte +5, V step 1) | sst_main.cpp, snes_main.cpp. The XFE rule can go | same | same |
| Board test: XFE in its own code | sst_memory_bus.v, singlestep_board.py | same | same, plus 42 32 |
| Programs that enter or leave 65832 mode | 19 files, 31 places | 19 files, 31 places, and 3 moves with 32 bit X/Y | 19 files, about 22 places (one 42 32 after each entry to 65816) |
| Proof files | spec65832.v (XCE, WDM and its bus read), check_spec.py, text in run.py | also fv_move.v and the depth in run.py | spec65832.v, check_spec.py, and the lock as a new state bit in the proofs |
| Documents | README.md, docs/testing.md, docs/architecture.md | same, more in README (mvn/mvp part) | same |

The 19 files are: 13 of test/*.asm, test/registers.inc, qa/test_1.asm, qa/test_move.asm, iotest.asm, irqtest.asm, selftest.asm.
For D5, multiple_move.asm replaces registers.inc. I did not change or run the programs in test/ and the board programs.
The proofs were **not** run for D2, D3 or D5.

## Scores (O)

| | P2 compatibility | P4 interrupts | P6 evidence | P7 cost |
|---|---|---|---|---|
| D1 | **bad**: a 65816 program that uses `sec, xce` with V = 0 is lost | good: all runs right | good: all suites and proofs exist | good: no change |
| D2 | good: all 65816 FB tests pass with no help | good: all runs right | good: a real 65816 test ROM now checks FB. Proofs must be changed | acceptable: +1.1 % LUT4, no speed loss, 31 program places |
| D3 | good: as D2 | good: all runs right | acceptable: as D2, also the move proof | acceptable: +2 % LUT in yosys, most changes |
| D5 | acceptable: right while locked, wrong as D1 when open | good: all runs right | acceptable: one more hidden state bit in each proof | good: +1 flip-flop, smallest core change |

- The LUT differences are small. D5 is smaller than D1 although it has more logic, so about 1 % is noise of the tool.
- The speed difference between D1 and D2 is also about the size of the noise.
- **Cost does not decide between the designs. Compatibility does.** D2 has the best result for the least new rules.
- D2 changes the decision of 2026-12-04 (FB as XFE).

## Not confirmed

- Proofs, board tests, `run_board_tb.py`, Klaus suites and the full 5,080,400 vectors were not run on D2, D3 and D5.
- NMI, COP and ABORT were not in my programs. tb_irq checks NMI and passes.
- Only one D5 rule was built. Another lock (register bit, build switch) can have other numbers.
- 8 bit X/Y in 65832 mode: all variants keep 3 bytes. The 1 byte reading was not built.
- D4 was not built.

## Diff of D2
```diff
@@ -325,0 +326,2 @@ parameter STATE_DECIMAL           = 57; // decimal ADC/SBC, one BCD digit per st
+parameter STATE_WDM               = 58; // second byte of WDM
+
@@ -513,0 +516,21 @@ endtask
+// XCE (FB): exchange C with E8. XFE (42 FB): also exchange V with E16.
+// When the result is 6502 emulation (E8 = E16 = 1) apply the 65816 rules:
+// M = X = 1, S high byte = 0x01, X and Y high bytes = 0. A and D are kept.
+task exchange(input xfe);
+  begin
+    flags[FLAG_C]  <= flag_e8;
+    flags[FLAG_E8] <= flag_c;
+    if (xfe) begin
+      flags[FLAG_V]   <= flag_e16;
+      flags[FLAG_E16] <= flag_v;
+    end
+    if (flag_c && (xfe ? flag_v : flag_e16)) begin
+      flags[FLAG_M] <= 1;
+      flags[FLAG_X] <= 1;
+      sp[15:8] <= 8'h01;
+      reg_x[31:8] <= 0;
+      reg_y[31:8] <= 0;
+    end
+  end
+endtask
+
@@ -944,2 +967,8 @@ always @(posedge raw_clk) if (cpu_enable) begin
-                    // WDM is a 2-byte NOP (was STATE_ERROR).
-                    OP_WDM: begin pc <= pc + 1; state <= STATE_FETCH_OP_0; end
+                    // WDM: 42 FB is XFE. Other second bytes: 2-byte NOP.
+                    OP_WDM:
+                      begin
+                        mem_address <= { pbr, pc };
+                        mem_bus_enable <= 1;
+                        pc <= pc + 1;
+                        state <= STATE_WDM;
+                      end
@@ -1129,25 +1158 @@ always @(posedge raw_clk) if (cpu_enable) begin
-                      OP_XCE:
-                        begin
-                          flags[FLAG_C]  <= flag_e8;
-                          flags[FLAG_E8] <= flag_c;
-
-                          // FIXME: This is XFE in 32 bit mode?
-                          if (! is_emulation_8) begin
-                            flags[FLAG_V]   <= flag_e16;
-                            flags[FLAG_E16] <= flag_v;
-                          end
-
-                          // When this XCE leaves the CPU in emulation
-                          // mode (new E8 = C, new E16 = V, or E16 kept when
-                          // already in emulation) apply the 65816 rules: M = X
-                          // = 1, S high byte = 0x01, X and Y high bytes = 0
-                          // (bits 31:8 in this 32-bit core). A (and B) and D
-                          // are kept. XCE used to only swap the flags.
-                          if (flag_c && (is_emulation_8 || flag_v)) begin
-                            flags[FLAG_M] <= 1;
-                            flags[FLAG_X] <= 1;
-                            sp[15:8] <= 8'h01;
-                            reg_x[31:8] <= 0;
-                            reg_y[31:8] <= 0;
-                          end
-                        end
+                      OP_XCE: exchange(0);
@@ -2125,0 +2131,6 @@ always @(posedge raw_clk) if (cpu_enable) begin
+      STATE_WDM:
+        begin
+          mem_bus_enable <= 0;
+          if (mem_read == 8'hfb) exchange(1);
+          state <= STATE_FETCH_OP_0;
+        end
```

## Diff of D5
```diff
@@ -213,0 +214,3 @@ reg [10:0] flags;
+// 1 after 42 32: FB in 65816 mode is XFE, not XCE. Reset and each FB that ends
+// in 6502 emulation clear it. In the 65832 modes FB is always XFE.
+reg xfe_on = 0;
@@ -244,0 +248,2 @@ assign flag_c   = flags[FLAG_C];
+wire xfe = !flag_e16 || (!flag_e8 && xfe_on);
+
@@ -325,0 +331,2 @@ parameter STATE_DECIMAL           = 57; // decimal ADC/SBC, one BCD digit per st
+parameter STATE_WDM               = 58; // second byte of WDM
+
@@ -644,0 +652 @@ always @(posedge raw_clk) if (cpu_enable) begin
+          xfe_on <= 0;
@@ -944,2 +952,8 @@ always @(posedge raw_clk) if (cpu_enable) begin
-                    // WDM is a 2-byte NOP (was STATE_ERROR).
-                    OP_WDM: begin pc <= pc + 1; state <= STATE_FETCH_OP_0; end
+                    // WDM: 42 32 allows XFE. Other second bytes: 2-byte NOP.
+                    OP_WDM:
+                      begin
+                        mem_address <= { pbr, pc };
+                        mem_bus_enable <= 1;
+                        pc <= pc + 1;
+                        state <= STATE_WDM;
+                      end
@@ -1135 +1149 @@ always @(posedge raw_clk) if (cpu_enable) begin
-                          if (! is_emulation_8) begin
+                          if (xfe) begin
@@ -1146 +1160,2 @@ always @(posedge raw_clk) if (cpu_enable) begin
-                          if (flag_c && (is_emulation_8 || flag_v)) begin
+                          if (flag_c && (xfe ? flag_v : flag_e16)) begin
+                            xfe_on <= 0;
@@ -2125,0 +2141,6 @@ always @(posedge raw_clk) if (cpu_enable) begin
+      STATE_WDM:
+        begin
+          mem_bus_enable <= 0;
+          if (mem_read == 8'h32) xfe_on <= 1;
+          state <= STATE_FETCH_OP_0;
+        end
```
