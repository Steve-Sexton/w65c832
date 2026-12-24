# Report 2: compatibility with 6502, 65C02 and 65816 programs (P2, and P8 for 65816 software)

Status: ready. Date: 2026-12-24. Read only on the repo. "FACT" has a source. "CONCLUSION" is mine.

## 1. Short answer

- 6502 and 65C02 programs: D1 to D5 are equal. They do not use FB, 42 or EB as new opcodes.
- 65816 programs: **D1 fails P2.** FB is not XCE when the CPU is in 65816 mode and V = 0.
  Eyes and Lichty use the failing pattern in their own examples. Simulation confirms the failure.
- **D2 and D3 pass.** D5 passes only if the lock is ON after reset. **D4 fails** (no XBA).
- The rule STACK is wrong for a W65C832. The W65C832 data sheet says the opposite in 8.1. A real 65816 was tested too.
  It is a small and rare error, and it is separate from the FB question.

## 2. What the sources say (FACT)

| Topic | Text | Source |
|---|---|---|
| Promise | "total software compatibility with ... 16-bit CMOS 6500-series predecessors"; "complete hardware and software compatibility with W65C816 designs" | W65C832 PDF 8 (page 1) |
| XCE and XFE | Two instructions. "E8 ... is selected by the ... (XCE) instruction. The XFE instruction exchanges the Emulation (E8 and E16) ... flags with the Overflow and Carry Flags." | W65C832 1.9, PDF 10 |
| XCE | "the only means ... to shift between" modes. Flags changed: e, m, x, c. **Not V.** | Eyes and Lichty, PDF 423 |
| Way back to emulation | "first set the carry bit, then execute an XCE". V is not named | same page; also Fragment 14.3, PDF 213 |
| XCE in any mode | "CLC, XCE, and BCS instructions themselves always behave the same regardless of mode" | same book, Fragment 8.3, PDF 117 |
| WDM | "escape hatch" for two byte opcodes. "WDM should never be used in a program". A 65816 runs it as a 2 byte NOP | same book, PDF 421 |
| WDM | "The WDM opcode will be used on future microprocessors" | W65C832 8.17, PDF 60; W65C816S 7.16, page 52 has "may be used" |
| MVN, MVP | 3 bytes on the 65816. DBR = second byte. In emulation they move data in 0000 to 00FF only | W65C816S 7.18 and 7.8.3.2 |
| Stack | "The following opcodes ... will increment or decrement beyond this range": JSL, JSR (a,x), PEA, PEI, PER, PHD, PLD, RTL (the 832 also lists d,s and (d,s),y) | W65C832 8.1, PDF 57; W65C816S 7.1, page 50 |
| Stack | "new 65816 opcodes executed in the emulation mode will not wrap the stack". JSL with S = $0101 writes its last byte at $00FF | Eyes and Lichty, PDF 278 |

Files: https://www.westerndesigncenter.com/wdc/documentation/w65c816s.pdf (March 13, 2024),
http://archive.6502.org/datasheets/wdc_65816_programming_manual.pdf (Eyes and Lichty).

## 3. How real programs use XCE

### Sample
- 89 public GitHub repos: 37 Apple IIGS, 19 SNES, 33 boards, OS, monitors, Commander X16, Foenix, C64/PET, Atari.
- How chosen: by hand, plus GitHub repo searches ("65816", "65c816", "apple iigs", "snes disassembly", "foenix"), best stars first.
  Newest commit on 2026-12-24. Only text source (.s .asm .src .inc .a65 ...).
- My script reads each `xce` and the instructions around it. It also reads `.byte $FB` with an xce comment.
- Left out: opcode lists and test files (31 uses), and strager/supermetroid (data that is decoded as code, 1112 false hits).
- Result: **1285 uses in 69 repos.**
- Limits: it is not a random sample. One repo (antoinevignau/source) has 551 of the 1285 uses. The numbers without it are also given.
  I did not find Apple IIGS ROM or GS/OS source in public. ProDOS 8 (Apple code, disassembled) is in the sample.

### Count

| Class | Uses | Without the big repo | Repos | On D1 |
|---|---|---|---|---|
| `clc, xce` plain | 771 | 347 | 67 | Safe from 6502 emulation. Not safe if the CPU is already native |
| `clc, xce, php` (save old mode) | 61 | 61 | 8 | The restore with `plp, xce` fails if V = 0 |
| `clc, xce, bcc/bcs/rol` (test mode or CPU) | 12 | 10 | 7 | The step back fails if V = 0 |
| `sec, xce` | 353 | 230 | 37 | Fails if V = 0 |
| `plp, xce` and similar (restore) | 66 | 66 | 7 | Fails if V = 0 |
| `xce` again with the old carry | 17 | 17 | 8 | Fails if V = 0 |
| Other, not clear | 5 | 3 | 4 | Not known |

- `sec, xce` is in **37 of the 69 repos**. Not counting SNES: 35 of 51. SNES: 2 of 18 (SNES games go native once and stay there).
- V before `sec, xce`: in no case does the near code set V = 1. One case clears V (a CPU test). In all others V comes from old
  ADC, SBC, BIT or PLP work. CONCLUSION: the programmer did not think about V, because XCE does not use it.
  V = 0 is the usual value, because ADC and SBC set V only on signed overflow.
- `clc, xce` while already native: 112 uses follow an earlier `clc, xce` in straight line code, and 62 more have 16 bit code just before.
  In total 174 uses in 16 repos, 141 of them in the big repo. This is an estimate: a JSR between them can change the mode.
  On D1 with V = 0 this enters a 65832 mode, with 32 bit X/Y after REP #$30.

### Examples (all read by me)

| Code | Where |
|---|---|
| ProDOS 8 clock driver: back to emulation after a toolbox call | markpmlim/ProDOS8, [CCLOCK.S line 129](https://github.com/markpmlim/ProDOS8/blob/a292fcb62ae866753f6dc461809a0f77b33e0cea/MLI.SRC/CCLOCK.S#L129) |
| ProDOS 8 quit code: `sec, xce` many times | same repo, [SEL2.S line 112](https://github.com/markpmlim/ProDOS8/blob/a292fcb62ae866753f6dc461809a0f77b33e0cea/MLI.SRC/SEL2.S#L112) |
| GNO/ME kernel: `plp, xce, rti` at the end of an interrupt | GnoConsortium/gno, [kern.asm line 960](https://github.com/GnoConsortium/gno/blob/2b1afe29bf79b59c8609928b7ba663c83ca2d5e7/kern/gno/kern.asm#L960) |
| Commander X16 ROM, far call: `xce, bcc, xce, plp` | X16Community/x16-rom, [jsrfar.inc line 144](https://github.com/X16Community/x16-rom/blob/fbe32a60704f555c0515fe8d3cb76857eb56d670/inc/jsrfar.inc#L144) |
| OF816 Forth: `sec, xce`, ProDOS call, `clc, xce` | mgcaret/of816, [platform-lib.s line 61](https://github.com/mgcaret/of816/blob/8c923624520fab2196d5c75a97ab94da599d420a/platforms/IIgs/platform-lib.s#L61) |
| Interrupt hook: `php, clc, xce, bcc, xce, plp` | lscharen/silky-gs, src/rom/rom_exec.s line 374 |
| Mode test with `.byt $FB` two times | zuiko21/minimOS, forge/eh_basic/ehbasic.s line 509 |
| `clc, xce` again while native, main loop of a game | GBirkel/merryo_trolls, [MAIN.S line 466](https://github.com/GBirkel/merryo_trolls/blob/0799f2f56533ba844c39b45bd01bd053536a5902/src/MAIN.S#L466) |
| SNES CPU test: `clv ... sec, xce, xce` (V = 0 on purpose) | PeterLemon/SNES, CPUTest/CPU/TRN/CPUTRN.asm line 2999 |

## 4. Simulation (Icarus, copy of the core, RAM model of the repo)

"Pure" = the same core with FB as a plain C<->E8 exchange. That is what FB does in D2, D3 and in D5 with the lock on.
Marks: a BRK handler writes 02 (6502 vector FFFE), 16 (FFE6) or 32 (65832 vector FFD6).

| Test | D1 | Pure XCE |
|---|---|---|
| T1a native 16 bit, V = 0, `sec, xce, lda #$11, ldx #$22, sta $0200, stx $0201` | **Wrong.** E16=0 E8=1, 32 bit A and X. Immediates take 4 bytes. The program runs into a BRK | Correct: 11 22 |
| T1b the same with V = 1 | Correct: 11 22 | Correct |
| T2 `clc, xce` while native, V = 0, `rep #$30, ldx #$1234` | **Wrong.** E16=0, 32 bit X. LDX eats 2 bytes of the next instruction | Correct |
| T3 mode test `php, sei, clc, xce, bcc, xce, plp`, then BRK | **Wrong mode**, 65832 vector used (32) | Correct (02) |
| T4 save and restore `clc, xce, php, rep, plp, xce`, then BRK | **Wrong mode**, 65832 vector used (32) | Correct (02) |
| T5 CPU test of Eyes and Lichty, Listing 14.6, then BRK | **Wrong mode**, 65832 vector used (32) | Correct (02) |
| T6 emulation, S = $0100, `pea $1234` | Low byte at $01FF. A real 65816 writes it at $00FF (rule STACK) | The same: this error does not depend on FB |
| T7 `sep #$41, xce` in place of `sec, xce` | Correct | Correct |

What happens on D1 (CONCLUSION):
1. If the program used 16 bit registers before `sec, xce`: it fails at once (T1a).
2. If M = X = 1: the code goes on, because A, X and Y stay 8 bit. But the CPU is in a 65832 mode. The stack is not kept
   in page 1, and the next IRQ, NMI or BRK uses the wrong vector and pushes 4 bytes. This fault shows up late and is hard to find.
3. The result depends on V. So the same program can work one time and fail the next time.
4. T7 is a repair for source code. But then the program is not "unchanged".

## 5. WDM (42): the cost of D2 and D3

| Use found | Signature bytes | Note |
|---|---|---|
| OF816 Forth, trace and halt marks | $80 to $90, $10, $FF | Most only in a debug build |
| libSFX `break` macro | $00 | Debug build only |
| undisbeliever test ROMs and game engine | $00, $01, $02, and computed | Emulator breakpoints |
| emu816 example | $FF | Stops the emulator |
| mike42 boot sector | $42 | Data mark, not run |
| KEGS and GSplus emulators | $C7, $EA, $FC, $FD, $FF; the demo "Bouncin Ferno" uses $8D | Calls from the emulated ROM to the host ([sim65816.c](https://github.com/digarok/gsplus/blob/master/gsplus/src/sim65816.c), do_wdm) |

- **No program in the sample uses 42 FB.** SNES wiki: WDM is "a popular way to insert debug breakpoints" (https://sneslab.net/wiki/WDM).
- CONCLUSION: D2 costs almost nothing if ONLY 42 FB is XFE, and 42 with any other byte stays a 2 byte NOP.
- Extra gain: on a real 65816, 42 FB does nothing. So a program can test safely for a 65832. With D1 this is not possible.
- WDC reserved 42 for exactly this purpose.

## 6. Other differences from a real 65816

These belong to the core, not to the choice D1 to D5.

| Difference | Who is right | How often | Result |
|---|---|---|---|
| Rule STACK: PEA, PEI, PER, PHD, PLD, JSL, RTL, JSR (a,x) stay in page 1 | **The 65816 way.** W65C832 8.1, W65C816S 7.1, Eyes and Lichty PDF 278, and tests on a real chip for 7 of the 8 (all but JSR (a,x)): [ProcessorTests #39](https://github.com/SingleStepTests/ProcessorTests/issues/39) | Very rare. The stack must be at the edge of page 1 ($0100, $0101 or $01FE, $01FF) in emulation mode | 1 or 2 bytes at another address. A push and pull pair in this core still agrees with itself |
| PLB with S = $01FF: a real chip reads $0200, the core $0100 | 65816 way, by snes-tests and SingleStepTests. WDC does not list PLB | Very rare | One wrong byte |
| 13 disputed (dp,X) tests: E = 1, DL not 0, pointer at $xxFF | **Probably the ROM, not the core.** See below | Almost never: needs emulation mode and a D that is not page aligned | Wrong pointer high byte |
| DBR after an interrupt in emulation: the core keeps it. W65C832 8.12.2 (PDF 60) says it becomes 00 | Compatibility: keep it. A test on a real 65816 shows that DBR does not change ([ProcessorTests #38](https://github.com/SingleStepTests/ProcessorTests/issues/38)), and all 10000 BRK vectors agree. The 2024 W65C816S sheet has no DBR text here | Rare | A conflict between P1 and P2. Keep the core as it is |
| Cycle counts | Not equal to a real chip (docs/testing.md) | Matters for programs with timing loops | Same for all designs |
| 65C02 RMB, SMB, BBR, BBS | Not on any 65816 or 65832 (W65C816S, page about the instruction set) | Only Rockwell or WDC 65C02 code | A WDC decision. Same for all designs |

### The 13 disputed tests
- The core and SingleStepTests read the high byte from the next page. snes-tests reads it from the start of the same page.
- snes-tests describes it as "undocumented behavior" that applies "only to this addressing mode"
  (https://github.com/gilyon/snes-tests/tree/main/cputest).
- Two exact SNES emulators changed their code to follow the ROM: ares (commit be8fa76e, "wraparound bug") and Mesen2 (commit c0ea1245).
  snes9x does it the way of the core.
- SingleStepTests come from an emulator (CLK), not from a chip. In October 2026 their (dp,X) tests were corrected, but only for DL = 0
  ([PR 11](https://github.com/SingleStepTests/65816/pull/11)). The local copy already has this change.
- A real chip test exists for (dp,X) with DL not 0 ([ProcessorTests #40](https://github.com/SingleStepTests/ProcessorTests/issues/40)).
  But its pointer is at $720F, not at $xxFF. So it does not answer the question.
- CONCLUSION: the ROM is more probable, but nobody has shown a chip trace for this exact case. No effect on real programs.

### Is the rule STACK "right" for a W65C832?
No. It is against an explicit sentence of the W65C832 data sheet (P1), and against a real 65816 (P2).
The importance is low, because a program must be at the edge of page 1. My script found 51 possible uses of these instructions in emulation
code (most in one game); I found none at the edge, but the address of S is not visible in source code.
The change is small: for these opcodes count S in 16 bits, and set the high byte to 01 at the end of the instruction.
The proof files, the two "rule" lists and the board vectors must change with it.

## 7. Each design

| Design | Difference from a real 65816 (besides section 6) | How often | Then |
|---|---|---|---|
| D1 | FB in 65816 mode also does V<->E16. V changes. With V = 0 the CPU goes to a 65832 mode | 37 of 69 repos have `sec, xce`; 40 of 69 have at least one risky pattern | Wrong register sizes, or wrong vectors at the next interrupt |
| D2 | 42 FB is not a NOP | 0 of 69 repos | None seen |
| D3 | As D2. MVN and MVP are 3 bytes in 65816 mode in D1, D2 and D3, so no difference for old programs | 0 | None seen |
| D4 | EB is not XBA | XBA: 6392 uses in 59 repos | Almost every 65816 program fails |
| D5, lock ON after reset | None in old programs | 0 | None. The unlock step must not be possible by accident |
| D5, build switch | Correct in one build, D1 in the other | - | Two different CPUs: bad for tools and tests |

MVN and MVP with 8 bit X/Y in 65832 native mode: no effect on old programs. They never enter that mode (except by the D1 fault).

## 8. Scores (P2, and P8 for 65816 software)

| Design | P2 | P8, 65816 software |
|---|---|---|
| D1 | **bad**: `sec, xce` depends on V | **bad**: ProDOS 8, GNO/ME, X16 ROM, OF816 have risky patterns |
| D2 | **good**: FB is a true XCE. 42 FB is not used by programs | **good** |
| D3 | **good**: the same as D2 for old programs | **good** |
| D4 | **bad**: no XBA | **bad**: 59 repos use XBA |
| D5 lock | **good** if locked after reset | **good**; one more mode bit to learn |
| D5 switch | acceptable: only one of the builds is correct | acceptable |

Best for this task: **D2 (or D3)**, with 42 FB only, and with the rule STACK changed to the WDC text (I call this D6).
This changes the user decision of 2026-12-04 (FB stays XFE). Programs written for Mike Kohn's core that enter
the 65832 modes with FB must then use 42 FB. I did not count them.

## 9. Not confirmed

- How often V = 0 in running programs at each `sec, xce`. I saw source code, not running programs.
- No real 65816 program was run on D1. The tests are short copies of the patterns.
- Apple IIGS ROM and GS/OS source: not found, so not counted.
- (dp,X) at $xxFF on a real chip.
- XBA and FB of D4 are taken from the brief. I did not open that repo. I did not simulate 42 FB, D3, D4 or a lock.
- The stack of the other projects (jdswain, paulatwilson, IcePanorama) was not checked here.
