# 5. Compilers, run time libraries and operating systems

Date 2026-12-24. Scope: P5, P8, and P3 and P4 from the view of software.
Marks: **[F]** = fact with source. **[S]** = I simulated it. **[C]** = my conclusion. **[?]** = not confirmed.

Simulation [S]: Icarus, a copy of `src/w65c832.v` (D1), and a test copy that I changed to D2 (42 FB = XFE, FB = pure XCE).
The D2 copy only has what these tests need. It is not a finished D2 core. D3, D4 and D5 were not simulated.

## 1. Result

1. **No WDC W65C832 compiler exists that I could find.** All 65816 compilers would need a new back end.
2. **D2 is the best design for compilers and operating systems.** D3 is almost equal: it costs 2 more bytes for each MVN.
3. **D1 fails with real 65816 system software.** The native interrupt handler and the far call of the Commander X16 KERNAL
   use `xce` in 65816 mode, with a V flag that they do not control. D1 then goes to a 65832 mode.
4. **D1 is good enough for new software.** It can save and restore each mode, but only with a rule that is easy to miss (section 5).
5. **D4 breaks compiled code.** All six native 65816 compilers that I checked (WDC, Calypsi, vbcc, ORCA/C, tcc, R65) emit XBA (EB).
6. **D5 works, but the lock is one more hidden state.** An operating system must save it for each task.
7. The choice of D2 changes the decision of 2026-12-04 (FB stays XFE).

## 2. Compilers for the 65816 today

| Compiler | State | 65832 | M and X | MVN / MVP | Source |
|---|---|---|---|---|---|
| WDC816CC | 65816 native, 4 memory models, v3.49 | not in manual | A 16 bit, `sep #$20` for each 8 bit access | not in 15 test outputs; library [?] | [manual](https://www.westerndesigncenter.com/wdc/datasheets/816cc.pdf), [outputs](https://github.com/BubbleZapGames/snes-compiler-benchmarks) |
| Calypsi 5.19 | 65816 native, closed source, 11 Dec 2026 | not named | A and X/Y 16 bit, `sep` for 8 bit | not in 15 outputs; library [?] | [site](https://www.calypsi.cc/) |
| vbcc65816 r2 | 65816 native, SNES and IIgs | not named | "assumes 16bit mode", short changes to 8 bit | none in the library source of the zip | [manual ch. 12](http://www.ibaug.de/vbcc/doc/vbcc.pdf) |
| ORCA/C | 65816 on the IIgs, active (Nov 2026) | no | 16 bit; `short`/`long` macros | **yes**: struct copy and `~Zero` use `mvn` with fixed banks. `memcpy` uses a `[dp],y` loop | [Gen.pas 6864](https://github.com/byteworksinc/ORCA-C), [ORCALib cc.asm 1257, string.asm 351](https://github.com/byteworksinc/ORCALib) |
| tcc-65816 (PVSnesLib) | 65816 native, SNES | no | 16 bit, `sep` for 8 bit | **yes**: `memcpy` writes the banks into an MVN in RAM, then calls it. Struct copy calls `memcpy` | [libc.asm 20-37, crt0_snes.asm 28, 290](https://github.com/alekmaul/pvsneslib) |
| cc65 | 65816 only in the assembler. The C compiler makes 65C02 class code | no | none | none | `src/cc65/main.c` 389 only sets macros |
| llvm-mos | CPU `mosw65816` = 65C02 family + 65816 assembler instructions. The benchmark calls it "6502-family code in emulation mode" | no | none | none | [MOSDevices.td 120-124](https://github.com/llvm-mos/llvm-mos) |
| JCC816 | early C compiler for the SNES | no | [?] | [?] | [repo](https://github.com/Iacon1/JCC816) |
| JSR Launcher Lite | not found in two searches | [?] | [?] | [?] | - |

Counts in 15 compiled test programs for each compiler [F, my count in `results/listings`, commit 2949c7a]:

| | WDC | Calypsi | vbcc | tcc | R65 | cc65, llvm-mos |
|---|---|---|---|---|---|---|
| REP + SEP | 100 | 106 | 326 | 102 | 127 | 0 |
| XBA | 10 | 10 | 71 | 13 | 16 | 0 |
| XCE, WDM, MVN | 0 | 0 | 0 | 0 | 0 | 0 |

ORCA/C is not in that suite, but its code generator emits XBA too (`Gen.pas` 5995, 6940, 6980).

[C] What this shows:
- Compiled programs change M and X all the time. They change E only in the start code (`clc, xce` from reset). This is safe in D1.
- The XCE risk of D1 is in hand written system code: KERNAL, firmware, interrupt handlers (section 4).
- The 3 byte MVN is a real problem for compilers: the banks are fixed in the code. PVSnesLib must write code in RAM. ORCA/C
  does not use MVN for `memcpy`.

**A 32 bit relative.** [m65832](https://github.com/benjcooley/m65832) (commit 01540b3, March 2026) is another design ("extends the 65816").
It claims an LLVM back end, picolibc and compiler-rt. It is **not** the WDC W65C832: it has a 64 x 32 bit register window and two mode
bits W1:W0. Three of its choices matter here: XCE stays XCE; 42 stays WDM outside the 32 bit mode; and an interrupt pushes the *extended* P,
so the mode is on the stack. I did not test its claims.

## 3. What a W65C832 back end needs

| Need | What the data sheet gives | Effect of the design |
|---|---|---|
| 32 bit `int` | E16=0, E8=1, M=0: A 32 bit (Table 1-1, PDF 17) | same in all |
| 32 bit pointers | X/Y 32 bit in all 65832 modes with X=0. With DBR = 0, `lda 0,x` reaches all 16 MB and `lda off,x` reads a struct field. No copy to the direct page as in WDC C | same in all. **DBR = 0 must stay true**: D3 `mvn 0,0` sets DBR to 0, so it is safe |
| `char` | `sep #$20`, as today | same |
| `short` (16 bit) | A is 16 bit only with E8=0. **"A 16 bit, X/Y 32 bit" = E16=0, E8=0.** No mode has 8, 16 and 32 bit A | needs a cheap E8 change, next line |
| E8 change | exchange C and E8 | D2, D3, D4: `clc, xce` = 2 bytes, V is kept. D1, D5: `clc, clv, xce` = 3 bytes, V is lost. If you forget `clv`, the CPU can go to 65816 mode |
| Stack locals | `d,s` reaches 255 bytes = 63 `int`. `(d,s),y` uses a 16 bit base + DBR | same. Enough for small functions. For larger ones, `tsc, tcd` (WDC C) or `tsx` and `lda off,x` with 32 bit X |
| Large stack | S and D are 16 bit, in bank 0: all stacks and all direct pages share 64 KB | same. A limit of WDC, not of a design |
| memcpy | MVN with full addresses in X and Y | D1, D2: 1 byte. D3: 3 bytes, but `mvn 0,0` works for all addresses (bank:0000 + 32 bit X). No RAM code in any of them |
| Assembler | must know the width of A and X | D2: only `xfe` can change E16. D1: each FB can change it, and this depends on V at run time |

**16 bit store from 32 bit code** [S, D1 and D2 forms]: `sta` does not change C or V, so a second exchange restores the mode.

    D1:  clc / clv / .db $fb / sta dst / .db $fb      4 bytes extra
    D2:  clc / xce / sta dst / xce                    3 bytes extra

**Calling convention** [C]: A = first `int` and result, X = first pointer, the rest on the stack. A 32 bit `pha` puts the same bytes on the
stack as "push high word, push low word" on a 65816. So the WDC large model (32 bit pointers) can take its arguments from 65832 code.
Results differ: WDC C returns the high word in X and the low word in A. A small glue routine must join them.

**MVN length rule with 8 bit X/Y.** With 8 bit X/Y the 1 byte form can only reach 00:0000-00FF. A compiler never uses it.
For tools, the WDC text (length depends only on E16) is simpler than D1 (length depends on E16 and X). Both are possible.

## 4. Real 65816 system code on each design

Commander X16 ROM, commit fbe32a6, [x16-rom](https://github.com/X16Community/x16-rom):

| Place | Code | D1 with V = 0 | D2, D3 |
|---|---|---|---|
| `kernal/x16/65c816/interrupt.s` 79-80, native IRQ and BRK | `sec, xce` "enter emulation mode". V comes from the interrupted program | goes to 65832 with 32 bit A, not to 6502 | correct |
| `inc/jsrfar.inc` 142-146, far call from native mode | `php, sei, xce, bcc` with C = 0, to test the mode | goes to 65832. Then `phy` pushes 4 bytes, all stack offsets are wrong | correct |
| `bannex/hbload.s` 34-54, save and restore | `clc, xce, php ... plp, xce` | wrong also from 6502 mode: the last `xce` runs in 65816 mode, and V = 0 gives 65832 | correct |
| `kernal/drivers/x16/memory.s` 165-166, boot | `rep, mvn ..., sec, xce` | wrong if V = 0 at that point | correct |

[S] I ran the *shape* of the first three rows (not the ROM itself), with V = 0. The start mode is 65816, in the last line 6502:

| Test | D1 | D2 |
|---|---|---|
| `sec, xce`, then 6502 code | E16,E8 = 01, wrong widths, store lost | E16,E8 = 11, correct |
| far call test, then `phy` | S goes down by 4 | S goes down by 2, correct |
| `clc, xce, php, rep, ldx.w #7 ... plp, xce` from 65816 mode | crash (does not reach the end) | correct |
| the same from 6502 mode | ends in E16,E8 = 01 (65832), not 6502 | ends in 6502 mode, correct |

[C] The interrupt case is the worst: V belongs to the interrupted program. The error comes and goes, and a test can miss it.
Users cannot fix this from outside. The 65832 side cannot protect an old routine, because the routine changes V itself.

## 5. Operating system needs

What the vectors tell (Table 6-2; core README "Vectors"): there are 3 sets. The set gives E16 and "6502 or 65816". Only in 65832 mode is E8 unknown.
No instruction pushes E8 or E16, and RTI does not restore them (8.12.3, PDF 60: RTI must run in the same mode).
XFE puts them in C and V, so `xfe, php` saves the mode and `plp, xfe` restores it.

| Need | D1 | D2, D3 | D4 | D5 |
|---|---|---|---|---|
| Start in 6502, go to 65832 | 2 exchanges | 1 exchange | 1 exchange | open the lock, then 2 |
| Call old 65816 code and return | works if the old code has no `xce` | works | old code with XBA fails | works if you close the lock first and open it after |
| Handler does not know E8 | works | works | works | works if the lock is open |
| One handler for 6502, 65816 and 65832 | only with the "through 65816" rule | simple | simple | as D1, plus the lock |
| Task switch | works | works | works | save the lock too; it must be readable |
| Old 65816 OS as a task | not safe | safe | not safe | safe only with a closed lock |

[S] Handler that saves and restores everything (A 32, X 32, Y 32, D, DBR, P, E8, E16). It destroys all registers and visits 65816 mode in the
middle. Entry with BRK, 4 modes x M, X, C, V, random registers, 156 cases for each run:

| Handler | D1 | D2 |
|---|---|---|
| simple: `sec, clv, xfe, php, rep #$30, pha ...` | 144 of 156. **All 12 cases from 6502 mode crash** | 156 of 156 |
| through 65816: `clc, sep #$40, xfe, php, sec, clv, xfe, ...` | 156 of 156 | 156 of 156 |

Why: in D1, FB in 6502 mode does not exchange V and E16. So V does not hold E16 after it. "First go to 65816 mode with V = 1" gives the correct value from
each mode. This works in D1 only because the core keeps X[31:16] and Y[31:16] in 65816 mode. If a later version clears them
(jdswain's core does), this handler loses the high halves of X and Y.
IRQ and NMI at random clocks were not tested here; `tb_irq` does that for a handler that stays in one mode.

Two more hidden states for an OS:
- D1 keeps A[31:16], X[31:16] and Y[31:16] while old code runs. A task switch during old code must save all 32 bits, or a 65832 caller loses them.
- After an old routine, X has a new low half and an **old high half**. [S] X = $89ABCDEF, old code does `ldx #$1234`, then X = $89AB1234.
  Rule for glue code: always mask or extend a 16 bit result.

## 6. Example for each design

Common part. 32 bit A, X, Y. `xfe` is a macro. [S] = D1 and D2 ran in the simulator: start, call, and a copy of 32 bytes from
$00FFF0 over the bank border to $000210 were correct.

| | D1 | D2 | D3 | D4 | D5 |
|---|---|---|---|---|---|
| `xfe` macro | `.db $fb` | `.db $42,$fb` | `.db $42,$fb` | `.db $eb` | `.db $fb`, lock open |
| `memcpy` core | `.db $54` | `.db $54` | `mvn 0,0` | 3 byte `mvn` | `.db $54` |

**Start (from reset, 6502 mode)**

    D1:  clc / xce                       ; 65816 first
         sec / clv / .db $fb             ; E8 = 1, E16 = 0
         rep #$30
    D2, D3:  sec / clv / .db $42,$fb / rep #$30     ; one step
    D4:  clc / sep #$40 / .db $eb / rep #$30        ; C is E16, V is E8 (the other way round)
    D5:  sta LOCK_OPEN, then as D1

**Call an old 65816 routine and return**

    D1:  clc / sep #$40 / .db $fb        ; E8 = 0, E16 = 1
         rep #$30
         jsl old816
         php                             ; only if you need C as a result. PLP it after the return
         sec / clv / .db $fb / rep #$30  ; back
    D2, D3:  the same with .db $42,$fb
    D4:  sec / clv / .db $eb ... clc / sep #$40 / .db $eb
    D5:  as D1, and  sta LOCK_CLOSE  after the first exchange,  sta LOCK_OPEN  before the second

**memcpy(A = n, X = source, Y = destination)**

    D1, D2, D5:  cmp.l #0 / beq done / dec a / .db $54 / done: rts
    D3:          cmp.l #0 / beq done / dec a / phb / mvn 0,0 / plb / done: rts
    65816:       write both banks into an MVN in RAM, or use a [dp],y loop

**Where a mistake is easy**

| Mistake | Designs | Result |
|---|---|---|
| `xce` without control of V | D1, D5 open | wrong mode, depends on old data |
| `sec, clv, xfe` in 6502 mode | D1, D5 | stays in 6502 mode |
| Bare `mvn` in today's naken_asm | D1, D2, D5 | 2 zero bytes too many: BRK runs |
| n = 0 | all | copies 4 GB (32 bit A) or 64 KB |
| E8 = 0 at MVN | all | the count is only 16 bits |
| `mvn` changes DBR | D3 (and WDC 8.19, PDF 61) | next `lda abs` reads the wrong bank. Keep DBR = 0, or use `phb/plb` |
| `php` between the arguments and the `jsl` | all | the old routine reads arguments at a wrong offset. Save the mode before you push arguments |
| Carry result of an old routine is lost in the mode change | all | save P first |
| X/Y high half after old code | D1 and [?] others | see section 5 |
| C and V in the other order | D4 | wrong mode |

## 7. Tools (P5) and existing programs (P8)

- D2 and D3 share the opcode 42 FB with [Verilog65C816](https://github.com/jdswain/Verilog65C816) and the 65Tools assembler and emulator
  (`xfe` is known there, `docs/65C832.md` 39). So one assembler exists already for D2, except the 1 byte MVN.
- A disassembler can see 42 FB. For D1 it must know V at run time to find the width of the next immediate value.
- 42 on a 65816 is a 2 byte no-operation. So 42 FB does nothing there, and a program can detect the CPU safely.
- D2 cost for existing code: each second `xce` (`clc, clv, xce`) needs one $42 before it. In this repo, 20 source files use `xce`
  (14 in `test/`, 2 in `qa/`, 4 in `tangnano20k/asm/`), and four `_FULL` macros in `test/registers.inc`. Not all of them need a change.
  Without the change the program stays in 65816 mode.
- A D1 / D2 build switch in the core would keep Mike Kohn's programs. Programs would then exist in two forms [C].

## 8. Scores (view of software)

| Design | P3 soundness | P4 interrupts | P5 tools | P8 existing code |
|---|---|---|---|---|
| D1 | acceptable: all modes can be saved, but only through 65816 mode | bad for old native handlers with `xce`; good for new ones | acceptable: width after FB depends on V | good: no change |
| D2 | good: one exchange from each mode, always readable | good: 156 of 156, one handler | good: `xfe` is a separate opcode, already in 65Tools | acceptable: one byte in each mode change |
| D3 | good, as D2 | good (reasoned) | good: MVN length never changes | acceptable: as D2, and each 1 byte MVN changes |
| D4 | bad: XBA is lost | acceptable, but old handlers use XBA (X16 KERNAL) | bad: six of six native compilers emit XBA | bad |
| D5 | acceptable: one more hidden bit | acceptable: the handler must save and open the lock | acceptable: width depends on V and the lock | acceptable: programs must open the lock |

**D6 from the view of software [C]:** D2 plus two small rules.
1. When the CPU goes from E16 = 0 to E16 = 1, clear X[31:16] and Y[31:16] (jdswain does this). Then no stale high half comes back.
   The data sheet does not say this. Do not add it to D1: its handler needs these bits (section 5).
2. The MVN length depends only on E16, as in the WDC text. A tool then needs one mode, not two.
P1 and P2 of these rules belong to the other reports.

## 9. Not confirmed

- JSR Launcher Lite; the MVN use in the closed libraries of WDC and Calypsi; the llvm-mos wiki (HTTP 403).
- "No 65832 compiler" is a search result, not a proof. GitHub code search hit its limit after a few queries.
- The X16 ROM was read, not run. I ran only short copies of its mode changes.
- D3, D4 and D5 are reasoned from their documents. The m65832 claims are from its own README.
- V at the boot step of the X16 KERNAL was not traced.
