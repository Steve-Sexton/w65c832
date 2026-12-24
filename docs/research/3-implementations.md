# 3. Other implementations of the W65C832

Date: 2026-12-24. Method: source read only. No downloaded program was run. "Fact" = seen in the source. "My view" = conclusion.

## Short names and versions

| Name | Project | Commit | Kind |
|---|---|---|---|
| THIS | Steve-Sexton/w65c832 `src/w65c832.v` (D1) | 533c2ed | Verilog |
| KOHN | https://github.com/mikeakohn/w65c832 `src/w65c832.v` | cff6303 | Verilog, upstream of THIS |
| JDS | https://github.com/jdswain/Verilog65C816 `cpu_65c816.v`, `docs/65C832.md` | 75b6b2d | Verilog |
| EM16 | https://github.com/jdswain/65Tools `em16/src/EmCore.Mod` | da92472 | Emulator (Oberon), copy of the JDS design |
| PW | https://github.com/paulatwilson/w65c832-ts `src/` | 0c480d0 | Emulator (TypeScript) |
| ICE | https://github.com/IcePanorama/65C832-emu `src/` | b220afd | Emulator, only started |
| FT832 | https://github.com/robfinch/Cores `FT816/trunk/rtl/verilog/FT832.v` | 671797c | Verilog, superset with its own ideas |

dragon-fly-65 (a8db894) has the same emulator as PW: `cpu.ts`, `opcodes.ts` and `constants.ts` show no difference. JDS and EM16 have the same author.
So there are 4 independent designs that execute code: KOHN/THIS, JDS/EM16, PW, FT832.

## A. Modes and mode switch

| | THIS (D1) | JDS / EM16 (D3) | PW (D4) | FT832 |
|---|---|---|---|---|
| Table 1-1 (M, X, E8, E16 to widths) | Same. README "Register / Memory Fetch Sizes" | Same. `cpu_65c816.v:116-125`; `EmCore.Mod:209-225` | Same. `state.ts:80-113` | Same widths. `FT832.v:823-845` |
| FB in 6502 emulation | XCE only. `w65c832.v:1129-1138` | XCE only. `:992`; `EmCore:464` | XCE only. `cpu.ts:906-918` | **Always XFE**: C and V. `FT832.v:1986-1995` |
| FB in 65816 mode | **XFE** (C, V). `:1135` | XCE only | XCE only | **XFE** |
| FB in 65832 mode | **XFE** | XCE only: switches A between 16 and 32 | XCE only | **XFE** |
| Opcode of XFE | FB outside 6502 emulation | **42 FB**. `:1001-1010`; `EmCore:416-422` | **EB**. `opcodes.ts:478` | FB |
| XFE pairs | C-E8, V-E16 | C-E8, V-E16 | **C-E16, V-E8 (wrong)**. `cpu.ts:942-946` | C-E8, V-E16 |
| XFE direct from 6502 emulation to 65832 | No, two steps | Yes | Yes | Yes |
| Forced values, new mode = 6502 emulation | M = X = 1, SH = 01, X/Y to 8 bit. `:1146-1152` | Same. `:994-998`, `:1003-1006` | Same. `cpu.ts:2094-2103` | M = X = 1 each time that C = 0. `:1991-1994` |
| New mode = 65816 | M, X kept. X/Y[31:16] kept but hidden | M, X kept. X/Y[31:16] set to 0 (decided). `:1007-1009` | **M = X = 1 forced, X/Y cut to 8 bit**. `cpu.ts:2095-2098` | M = X = 1 |
| XBA | Yes, EB. `:1069` | Yes, EB. `:988` | **Missing**: EB is XFE | Yes |
| WDM (42) | 2-byte NOP. `:945` | Prefix. Unknown second byte = 2-byte NOP | **Missing**: error | Prefix for many new instructions |
| REP/SEP | M, X only outside 6502 emulation | Same. `:748-757` | Same. `cpu.ts:851-885` | Same, plus a 16-bit form that sets the mode bits |

ICE: opcode table only. FB = XCE, EB = XBA, 42 = WDM reserved (`opmatrix.c:249,265,80`). No XFE. `main.c` prints one opcode and stops. It has no CPU behavior to compare.

FT832 effect (my view, from source, not run): `clc, xce` from reset with V = 0 goes to a 32-bit mode. So a normal 65816 boot fails. FT832 shows the D1 problem in its worst form.

## B. MVN and MVP

| | THIS | JDS / EM16 | PW | FT832 |
|---|---|---|---|---|
| Length, 32-bit X/Y | **1**. `:2003` | 3. `:550`, `:1366` | 3 | 3. `FT832.v:3895-3904` |
| Length, 65832 mode with 8-bit X/Y | 3 | 3 | 3 | 3 |
| Address, 32-bit X/Y | X, Y alone (24 bits) | **bank:0000 + X**, mod 2^24 (decided). `:1368`, `:1675` | bank + X[15:0]: **32-bit X not used**. `cpu.ts:1794-1798` | X, Y alone; banks ignored. `:1178-1179` |
| DBR, 32-bit X/Y | Not changed | Loaded. `:1367` | Loaded. `:1802` | Not changed. `:5191-5210` |
| Count | 32 bits only if A = 32 **and** X/Y = 32. `:2105` | 32 bits if E16 = 0 and E8 = 1, for any M or X. `:125`, `:1677`; `EmCore:995` | Width of A. **8 bits if M = 1 (wrong for a 65816)**. `:1790-1791` | 32 bits in 65832 mode. `:4221` |
| Interrupt inside the move | Yes: PC back 1 or 3. `:2109-2121` | Yes: PC back 3. `:1680-1682`; `EmCore:999` | No: one step does all bytes | Yes: PC stays on the opcode until the end |

Source of the 1-byte form: GitHub issue 4 of KOHN (user ksherlock, 2025-08). The text quotes 3.5.24 and adds "That would suggest it doesn't overwrite the dbr either."
Kohn then changed the core (504818e). https://github.com/mikeakohn/w65c832/issues/4

`docs/65C832.md` of JDS does **not** mention the "shorter by two bytes" text. So this deviation from WDC is not explained there. "decided" covers only the address rule.

With bank operands 00,00 the JDS and FT832 forms move the same bytes as the 1-byte form. The JDS form adds a base bank.

## C. Vectors, stack and interrupts

| | THIS | JDS / EM16 | PW | FT832 |
|---|---|---|---|---|
| 6502 emulation vectors | FFF4, FFFE, FFFA | Same | Same | Same |
| 65816 vectors | FFE4, E6, EA, EE. `:718-720`, `:745`, `:935` | Same. `:1166`, `:1364-1365` | **Uses the emulation vectors** (test is E16 only). `cpu.ts:1127-1129` | Same as WDC. `:53-58` |
| 65832 vectors | FFD4, D6, DA, DE | Same, and ABORT FFD8. `:1111` | **FFE4 to FFEE (wrong)**. `constants.ts:12-17` | FFD4 to FFDE. `:63-68` |
| Pushed in 65816 mode | PBR, PC, P | PBR, PC, P. `:1071-1085` | **PC, P only**. `:1137` | PBR, PC, P |
| Pushed in 65832 mode | PBR, PC, P. `:531` | PBR, PC, P | PBR, PC, P | PBR, PC, P (not read in full) |
| E8, E16 saved? | **No** | **No**, and the doc says so | **No** | **No** for a normal vector. A vector below $0200 is a task number and starts a task switch. `:4403-4425` |
| RTI | 3 or 4 bytes by mode. `:756` | Same. `:1636-1645` | By E16 only: wrong in 65816 mode | By mode |
| ABORT | No input | Yes, with state restore. `:1090-1116` | Function call; does not undo | Yes |
| WAI | Yes | Yes. `:1772` | **Missing** | Yes |

JDS gives a recipe for a handler that must change the mode (`docs/65C832.md`, "Interrupts"): save A, X, Y whole; `xfe, php`; work; `plp, xfe`; RTI in the same mode.
XFE leaves old E8 in C and old E16 in V, so PHP saves the mode. My view: the same recipe works on THIS with FB, except in 6502 emulation, where the mode is known.

## D. Address width, decimal mode, transfers

| | THIS | JDS / EM16 | PW | FT832 |
|---|---|---|---|---|
| Address bits | 24 | 24 | 24 | 32 |
| abs,X with 32-bit X | DBR:addr + X, 24-bit sum | Same. `:1466-1468` | **Cut to 16 bits, no bank carry**. `cpu.ts:231-238` | 32-bit sum |
| dp,X | Bank 0, 16-bit wrap | Same | Same | 32-bit sum, not bank 0. `:1181` |
| Decimal ADC/SBC, 32 bits | 8 digits. `:544-572` | 8 digits. `:675-712` | **Ignored** in all modes. `cpu.ts:2148` | Has BCD (not checked) |
| TSC, TDC with 32-bit A | A[31:16] = 0. `:1101-1121` | A[31:16] **kept** (decided). `:973-981` | TDC missing | Not checked |
| Opcodes present | All 256 | All 256 | About 153. PEA, PEI, PER, TCD, TDC, TXY, TYX, WAI, WDM, XBA, BRL are missing | All, plus many new |

WDC says that a standard chip has 24 address bits and that the top byte exists only in the ASIC core (section 3.5, before 3.5.1). So 24 bits is correct for THIS and JDS.

## E. Tests, licence, activity

| | Tests | Licence | Activity (first / last commit, stars) |
|---|---|---|---|
| THIS | Formal proof of all opcodes and modes, 5,080,400 SingleStepTests (0 fail, 5,544 "rule"), board tests (`docs/testing.md`) | MIT | Active |
| KOHN | Two qa programs | MIT | 2024-10 / 2026-12-17, 78 stars, 12 forks. No fork seen with a different mode switch |
| JDS | SingleStepTests: 5,079,989 pass, 411 fail. 44 of these (e1, fc in emulation) are open; the rest are MVN/MVP cut in the middle. `make test832`: 2,506 checks, with BRK, IRQ, NMI and ABORT in 65832 mode (author's numbers, README:37, README:156-180). No formal proof. No CI folder | CERN-OHL-S-2.0 | 2026-10-14 / 2026-12-21, 0 stars, very active |
| EM16 | Runs the JDS vectors and `test832` images. No NMI or ABORT | GPL-3.0 | 2019 / 2026-12-20, very active |
| PW | About 180 unit tests. No outside vectors. Tests assert the wrong XFE pairs (`emulator.test.ts:2078-2125`) | MIT (dragon-fly-65: GPL-3.0) | 2 commits, 2026-06-24 |
| ICE | None | None | 14 commits, 2026-04 / 2026-06 |
| FT832 | One test bench, not judged | LGPL-3.0 | FT832.v last changed 2017-06 |

Licence note: do not copy JDS (CERN-OHL-S) or EM16 (GPL) code into this MIT repo. Ideas are free to use.

JDS targets the **same board** (Tang Nano 20K). Its SoC does not fit with the 65832 modes, so the board build uses `C832=0` (a 65816). The 65832 part is tested only in simulation (`docs/65C832.md`, "Building").

## F. Reasons that the authors give

| Topic | Author | Reason (source) |
|---|---|---|
| XFE = 42 FB | Jason Swain | WDC gives no opcode. With the prefix, `XCE` is untouched, and 65816 code that uses SEC/CLC and XCE "behaves as it always did" (`docs/65C832.md`, "Modes") |
| XFE = FB | Mike Kohn | No reason written. The source still has "FIXME: This is XFE in 32 bit mode?" (`w65c832.v:1134`) |
| XFE = FB | Joe Davisson (tested the KOHN core) | The intended XFE "remains a mystery to me", but the upgrade of XCE "makes perfect sense", "no additional opcode required". https://joedavisson.com/software/w65c832/w65c832.html |
| XFE = EB | PW | None for the opcode. The doc says that Kohn wrote xce "where they meant xfe" and that E8 must not change E16 (dragon-fly-65 `docs/processor-design.md:125-129`) |
| No decimal mode | PW | "no near-term payoff" (`processor-design.md:214-218`) |
| 65816 rules win when WDC is silent | Jason Swain | "always so that 65C816 code runs exactly as before" (`docs/65C832.md`, top) |

Own mistake of PW: their assembler emits EB for `xba` (dragon-fly-65 `src/assembler/table.ts:261`), but their CPU runs EB as XFE.

### Older opinions (before KOHN, JDS and PW)

| Who, when | Text | Link |
|---|---|---|
| David Empson, 2002-04-09 | XFE needs a two byte opcode, "probably WDM (0x42)", with "the XCE opcode being a likely candidate" for byte 2. This is exactly 42 FB | https://groups.google.com/g/comp.sys.apple2/c/WFLL5olpkDo |
| Andrew Jacobs, 2009 and 2012 | 2009: no free opcode, perhaps WDM. 2012: a COP instruction, WDM, or "having XCE adjust E16 and E8 when in 32 or 16 bit mode" (this is D1) | http://forum.6502.org/viewtopic.php?p=8029 , https://6502.org/forum/viewtopic.php?f=1&t=2112&start=15 |
| BigEd, 2013-09-28 | Reuse of XCE in 16-bit mode: if V is generally clear, "it would usually pop into 32 bit mode, which would make it rather incompatible" | http://forum.6502.org/viewtopic.php?f=4&t=2695 |

These are opinions, not WDC facts. But BigEd named the D1 problem 11 years before KOHN started (2024), and Empson proposed 42 FB 22 years before.

## G. A second edition of the data sheet

PW has `docs/wdc_w65c832_preliminary_mar_1991.pdf` (70 pages, **with** a usable text layer). The 6502.org news page also lists a March 1991 edition.
- Only the cover and one contents page say MARCH 1991. The other pages say MARCH 1990.
- Same text for our questions: 1.8 and 1.9 (PDF 16), 3.5.24 (PDF 35), note 6 (PDF 37), XFE (PDF 47), vectors (PDF 48), matrix (PDF 49: FB = XCE, EB = XBA, 42 = WDM), note 18 (PDF 58), 8.17 (PDF 69), 8.19 and 8.21 (PDF 70).
- So the newer edition does **not** give an opcode for XFE. I compared these places, not each page.
- Similar scan: https://downloads.reactivemicro.com/Electronics/CPU/WDC%2065C832%20Datasheet.pdf (64 pages, text layer).

## H. Who agrees with the data sheet?

They agree, THIS does not:

| Point | WDC | Who agrees | THIS |
|---|---|---|---|
| H1. FB is XCE and exchanges only C and E8 | Table 6-1, matrix, 1.9 | JDS, EM16, PW, ICE (table) | FB also changes V and E16 outside 6502 emulation. **Largest difference** |
| H2. XCE exists in 65832 mode (E8 alone) | 1.9: E8 is "selected by" XCE | JDS, EM16, PW | No instruction changes E8 only. FB in 65832 mode with V = 1 leaves the mode |
| H3. MVN/MVP load DBR | 8.19, no exception | JDS, EM16, PW | Not with 32-bit X/Y. But then there is no second byte, so 8.19 cannot apply |
| H4. TSC/TDC are "always 16-bit transfers" | 8.21 | JDS, EM16 (upper half kept) | Upper half set to 0 with 32-bit A. WDC does not say what happens to it. Small, both can be right |

THIS agrees, they do not:

| Point | WDC | THIS | Others |
|---|---|---|---|
| H5. MVN/MVP shorter by 2 bytes | 3.5.24, note 6, note 18 | Yes, with 32-bit X/Y | JDS, EM16, PW, FT832: 3 bytes |
| H6. X and Y hold the entire address | 3.5.24 | Yes | FT832 yes. JDS adds a bank. PW no |
| H7. 65832 vectors FFD4 to FFDE | Table 6-2 | Yes | PW no |
| H8. XFE pairs C-E8, V-E16 | Table 6-1, 1.9, Figure 1-5 | Yes | PW no |
| H9. 65816 mode keeps M, X, vectors, 4-byte push | Table 1-1, 6-2, 8.12 | Yes | PW no |
| H10. Direct page always in bank 0 | 3.5.4, 3.5.10 | Yes | FT832 no (in 65832 mode) |

Nobody follows the literal text for "65832 native mode with 8-bit X/Y" (1 byte). All use 3 bytes there. An 8-bit X cannot hold an entire address, so 3 bytes is the only useful form.

## I. Not a W65C832

| Name | What it is |
|---|---|
| FT832 (Rob Finch) | Claims 65832 compatibility, and vectors and widths do match. But: 32-bit S, segments, tasks, FB different. A superset, not a reference |
| M65832 (benjcooley, 01540b3) | Own 32-bit CPU with register window and MMU. $02 and $42 are prefixes. Not WDC |
| Bad-Mango back-pocket-emulator `Cpu65832` (3ae9fe0) | Own concept with privilege levels. `Step()` throws NotImplementedException |
| WDC W65C832PXB ("Terbi") | FPGA **board** from WDC. Data sheet (2014) names W65C02 GPMCU demo code (Appendix B), no 65832 core. https://westerndesigncenter.com/documentation/W65C832PXB.pdf |
| W65T32 Terbium | WDC plan, no public core found. The forum mixes its data sheet with the W65C832 one |
| RTF65002 (OpenCores), 65Org16, 65GZ032 | Different CPUs. From search results and general knowledge, source not read |

One more real core exists but I found no source: GitHub user AssassinK786 wrote a VHDL W65C832 "from the WDC data sheet" (comment of 2026-12-11, https://github.com/mikeakohn/w65c832/pull/5).
The user says it agrees with KOHN on 16-bit MVN/MVP, E16/E8 and "the mode switches", for programs that "could be adapted". This hints at FB = XFE there, but does not prove it. 32-bit MVN is not in the list.

## J. What this core can learn (my view)

| # | Change | Why | Size |
|---|---|---|---|
| 1 | XFE = 42 FB, FB = pure XCE (D2) | Fixes H1 and H2. Two older proposals and JDS use the same code, so tools can agree. WDC 8.17 keeps WDM for future processors. **Changes the decision of 2026-12-04** | Small in the core, old .65832 programs need `42` before FB |
| 2 | If FB stays: a build switch like `C832` in JDS (0 = E16 stays 1) | Gives a pure 65816 build (one form of D5). Does not fix FB in the 65832 build | Small |
| 3 | Keep the 1-byte MVN/MVP | 3 other designs use 3 bytes, but WDC says shorter in 3 places | None |
| 4 | Clear X/Y[31:16] on entry to 65816 mode, or document it | JDS clears. THIS keeps old hidden bits, which come back in 65832 mode. Not a 65816 error | Small |
| 5 | Count of MVN/MVP: think again about M = 1 with E8 = 1 | On a 65816 the count is C for any M. JDS keeps this idea at 32 bits. WDC is silent | Small |
| 6 | Document the `xfe, php ... plp, xfe` recipe | E8 and E16 are not on the stack in any design | Text only |
| 7 | Do not copy PW | It fails 65816 programs: no XBA, wrong vectors, 3-byte push | - |

## K. Scores (P1, P3, P4, P6 only)

| Design | P1 WDC | P3 logic | P4 interrupts | P6 evidence |
|---|---|---|---|---|
| D1 (THIS) | bad: FB is not the XCE of WDC in 65816 mode | acceptable: all modes reachable, but the exit to 6502 needs V = 1 and E8 cannot change alone | good: 4 vectors per mode, move restarts | good: formal proof, but 5,544 "rule" results (XFE and stack) |
| D2 (42 FB, 1-byte move) | good: FB, XFE pairs and MVN all match; 42 FB is a free choice | good: prefix, no opcode lost | good: same as D1; the prefix must be atomic, as in JDS `:1345-1355` | acceptable: JDS tests the mode switch; this exact mix is not built yet |
| D3 (JDS, EM16) | acceptable: only the MVN/MVP length differs | good: length never depends on mode | good: also ABORT; PC back 3 always | acceptable: vectors and 2,506 checks, 44 open fails, no proof |
| D4 (PW) | bad: pairs swapped, XBA lost, 65832 vectors wrong | bad: an opcode is lost | bad: wrong vectors and push in 65816 mode, move not interruptible | bad: own unit tests only, and they assert the errors |
| D5 (lock or switch) | acceptable: FB correct only while locked | acceptable: FB has two meanings, one more state | acceptable: a handler must know the lock state; a build switch has no such problem | acceptable: JDS has a build switch with tests; nobody has a run-time lock |

Order on these parameters: **D2, then D3, then D5, D1, D4.**

## Not confirmed

- No program was run. Behavior comes from reading the source. Test numbers of other projects are the authors' numbers.
- FT832 was read only at the mode switch, vectors, moves and address parts.
- The code search on GitHub hit its rate limit; GitLab search gave nothing useful; Codeberg refused the search; OpenCores was seen only through web search. Other cores can exist.
- "About 153 opcodes" for PW comes from a pattern count of `opcodes.ts`. The names listed as missing were checked by name.
