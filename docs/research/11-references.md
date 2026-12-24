# 11. Reference 65816 cores and FT832

Status: ready. Date 2026-12-24. By reading only: I ran no core and no test. Repo not changed.
Marks: [S] = I read the source line. [H] = commit message or page text. [V] = my conclusion. No final scores here.

## 1. Result

1. **No strong 65816 core supports D1 for FB.** In all of them FB swaps only C and E. V has no effect. Only FT832 is like D1, and it is not a strong 65816.
2. **No strong core supports rule STACK.** The 7 cores of table 3 and the new MAME core leave page 1.
3. **Four of them had the D1 stack behaviour (or a part of it) before.** They removed it after tests on a real chip: CLK (2023), Mesen2 (2023),
   ares (PLB, 2023), srg320 (2024).
4. **(dp,X) at $xxFF is not unanimous.** ares, bsnes, Mesen2, old MAME and srg320 agree with D6. CLK, the MiSTer IIgs core, snes9x and
   the new MAME core agree with the present core.
5. Read-modify-write: all cycle-exact cores write the high byte first, as D6 says.
6. **FT832 is no evidence for D1.** Read in full, it fails 6502 and 65816 programs in more places than FB.

## 2. The best 5 (class C)

| | Core | Language, licence | Commit, last CPU change | Evidence |
|---|---|---|---|---|
| R1 | ares `ares/component/processor/wdc65816` (Near and team). https://github.com/ares-emulator/ares . bsnes (GPL-3) has the same logic | C++, **ISC** | 620acad, 2024-10 | be8fa76e: all of `cputest-full.sfc` passes [H]. e589f8d9: PLB "Reproduced and verified on real hardware" [H]. Runs the SNES library |
| R2 | Mesen2 `Core/SNES/SnesCpu*` (Sour). https://github.com/SourMesen/Mesen2 | C++, GPL-3 | b9fa69d, 2024-12 | Fixed with SingleStepTests (346b43ea) and with snes-tests (010d4a63, c0ea1245). Passes 9 named NMI/IRQ ROMs (59f106b8) [H] |
| R3 | CLK `Processors/65816` (Tom Harte). https://github.com/TomHarte/CLK | C++, **MIT** | d80960d, 2026-10 | **Source of SingleStepTests.** Corrected after the real chip reports ProcessorTests 38, 39, 40 [H] |
| R4 | MiSTer Apple IIgs `rtl/65C816/P65C816.sv` (srg320, Alan Steremberg and others). https://github.com/MiSTer-devel/Apple-IIgs_MiSTer | **SystemVerilog**, GPL-3 | 7adecde, 2026-12-17 | Comment at `:881`: "validated against 504/512 SingleStepTests". It does not name the 8 files. Runs on FPGA with the IIgs ROM |
| R5 | MiSTer SNES `rtl/65C816/*.vhd` (srg320). https://github.com/MiSTer-devel/SNES_MiSTer | **VHDL**, GPL-3 | 03fd652, 2026-08 | f1f83f8: "fix instructions in emulation mode (gilyon's test)" [H]. Most used 65816 HDL core; SNESTang, Analogue Pocket, C64 SuperCPU cores use it |

Also read as witnesses: MAME `g65816` (BSD-3; PR 12079 fixed "all CPU bugs" found by snes-tests), MAME `m6502/w65816` (BSD-3, new, no test named),
snes9x (own licence, not for commercial use).

## 3. Agreement table

"=" means the same behaviour as the design. Lines are in the files of table 2.

| Point | D1 | D6 | R1 ares | R2 Mesen2 | R3 CLK | R4 IIgs | R5 SNES | MAME g65816 | snes9x |
|---|---|---|---|---|---|---|---|---|---|
| FB and V | swaps V too | C, E only | =D6 `other:82-92` | =D6 `:1125-1139` | =D6 `Impl:820` | =D6 `:561-570` | =D6 `P65C816.vhd:390` | =D6 `op.ipp:1455` | =D6 `cpuops:2519` |
| JSL, RTL, PEA, PEI, PER, PHD, PLD, JSR (a,x) | page 1 | leave page 1 | =D6 `memory:44-50`, `other:171-248`, `pc:78-141` | =D6 `:409-489`, `:774-838` | =D6 `Storage:258-734` | =D6 `:437-481`, `:933-995` | =D6 `:352-355`, `:580` | =D6 `:871-985` | =D6 `:1639`, `:2078`, `:2847`, `:2947` |
| PLB from $0200 | $0100 | $0200 | =D6 `other:205` | =D6 `:822` | =D6 (a65551f) | =D6 `:972` | =D6 `MCode:1561` | =D6 `:968` | **=D1** `:2033` |
| S high byte after it | always 01 | 01 at next opcode | =D6 | =D6 | =D6 `Impl:74` | =D6 `:481` | no: stays until the next old push | =D6 | =D6 |
| (dp,X) high byte, pointer $xxFF, DL not 0 | next page | same page | =D6 `memory:62-67` | =D6 `Shared:515-531` | **=D1** `Impl:426-429` | **=D1** `:923` | =D6 `:573-578` | =D6 `g65816.cpp:326` | **=D1** `cpuaddr:414` |
| 16 bit read-modify-write | low first | high first | =D6 `modify:18-29` | =D6 `Shared:456` | =D6 `Storage:203` | =D6 `mcode:2184` | =D6 `MCode:2170` | =D1 (*) | =D6 `cpumacro:354` |
| DBR after interrupt, emulation | kept | kept | same `other:54-65` | same `Instr:505` | same `Impl:499` | same `:627` | same `:437` | same `cpp:646` | not read |
| MVN/MVP length | 1 or 3 | 1 or 3 | 3 | 3 | 3 | 3 | 3 | 3 | 3 |
| MVN: DBR = dst bank | before byte 1 | as D1 | same `other:31` | same `:719` | same `Impl:792` | same | same `:444` | same | same |
| MVN and interrupt | after each byte, PC -3 (or -1) | as D1 | same `other:38` | same | same `Impl:795` | same | same `AddrGen:80` | same | same |

(*) MAME `g65816` is not cycle-exact: `g65816_write_16_normal` is a common helper. So this is not evidence. The new MAME `w65816` leaves page 1 but reads (dp,X) as D1.

- All cores read the MVN/MVP operands again for each byte. This core reads them one time. It matters only if the move overwrites its own instruction [V].
- R5 shows a different (dp,X) base when `D low + dp + X` crosses a page with DL not 0: it loses the carry of X (`AddrGen.vhd:152`). ares, Mesen2, CLK and the
  chip test in ProcessorTests 40 keep it. So R5 passes the ROM but is not a full reference here [V, not run].

## 4. What this means for the list of D6

| D6 item | Checked against class C | Result |
|---|---|---|
| Must 1: FB = pure XCE | 8 of 8 cores (table 3 and the new MAME core) | **Confirmed, stays "must".** No strong core supports D1 |
| Must 1: 42 FB = XFE | 42 is a 2-byte NOP in these cores. FT832 and V65C816 use 42 as a prefix for new opcodes, but both leave 42 FB free | Confirmed: no conflict found |
| Must 2: stack leaves page 1 | 8 of 8. The rule "SH = 01 at the next opcode" is the rule of ares, CLK and R4 | **Confirmed, stays "must"** |
| Must 2: PLB too | 7 of 8. Second witness for the real chip: ares commit e589f8d9 | Confirmed, better than before |
| Should 3: X/Y[31:16] = 0 | A 65816 has no such bits | **Class C cannot decide.** Only analogy: all cores clear XH and YH when X = 1 |
| Should 4: (dp,X) | 5 for, 4 against | **Weaker than report 8 says.** At most "should". Can wait for a chip test. See below |
| Should 5: high byte first | All cycle-exact cores | **Confirmed.** Mesen2 had D1's order until 2023-03 and changed it |
| Leave: MVN/MVP, DBR, vectors | All agree with 3 bytes, DBR = dst, interrupt after each byte, DBR kept | Confirmed for 65816 mode |

(dp,X) in detail:
- For D6: one test on a real SNES (gilyon, 2023-10-26: "This fails on SNES despite matching the documentation"). ares, Mesen2, MAME and R5 all follow **this one**
  ROM. They are not five independent witnesses.
- For D1: Bruce Clark's tutorial (section 5.11) draws the high byte at D+dp+X+1 for DL not 0, with no chip trace. CLK, snes9x and R4 fit it. SingleStepTests come from CLK,
  so they are not independent of CLK.
- In 2025 and 2026, yasnes, L-Spiro, an FPGA core (boogermann) and CBongo questioned one (dp,X) vector (DL = 0). They did not question the DL not 0 vectors.
- **A third reading exists.** harrowm/m65c816 (Rust, Apache-2.0) passes both test sets because it treats them as two chips: the Ricoh 5A22 of the SNES wraps, the WDC chip
  does not. Its README calls this "an inference" and says that nobody there compared the two chips.
- This matters here: the W65C832 is a WDC design, and the only chip result comes from a Ricoh chip.
- **My view [V]: D6 is still more probable, because it has the only chip result. But the "about 90 %" of report 8 is too high for a WDC chip. I would say 70 to 75 %.**
  A test on a real W65C816S (D = $011A, X = $EE, `lda ($F7,X)`: high byte from $0200 or $0300?) would close it. Before that, a change is a choice, not a repair.

Also for the docs: `docs/testing.md:103` says "Nobody checked a real chip". The author of the ROM did.

## 5. FT832 (robfinch/Cores 671797c, `FT816/trunk/rtl/verilog/FT832.v`, all 5,776 lines and `FT832misc_task.v`)

| Point | FT832 |
|---|---|
| Kind, licence, state | Verilog, LGPL-3 or later. File from 2013-2017. "Approx 10561 LUTs". BIOS and Nexys Video SoC in the repo. **Test: one bench that only prints; it checks nothing** (`FT832_tb.v`). The PDF gives no test result |
| FB | C<->E8 and V<->E16 in **all** modes, also from 6502 emulation. `:1986-1995` |
| XFE | No separate opcode. Other ways to set the mode: `42 C2` / `42 E2` (REP/SEP with 16 bits, `:1546`, `:1569`), far jump JMF (`:3701`), PLP in 32-bit mode |
| 42 FB | Not defined: 2-byte NOP (falls to `default`, `:3931`) |
| M, X at a mode change | Set to 1 only if C = 0, so also when it goes 65816 to 65816. Not set when it enters 6502 emulation (widths are 8 anyway) |
| X/Y upper bits | The comment at `:1984` says they become 0. **The code does not do it.** SEP clears them, PLP does not (`:4357`, commented out) |
| MVN/MVP | 3 bytes. 32-bit mode: X and Y alone, banks ignored, DBR not changed. Else DBR = dst, but only **after the last byte** (`:5206`). An IRQ handler sees the old DBR |
| Vectors | As WDC (`:48-68`). If the high byte of the vector is 00 or 01, it is a **task number** and not an address (`:4406`), in all modes. `TASK_VECTORING` is declared but not used |
| Interrupt pushes | **6 bytes in every mode, also in 6502 emulation: CS (2), PBR, PC (2), P** (`:4432`, `:4966-5029`). RTI pulls 6. Corrects report 3, which said PBR, PC, P |
| RTI in 32-bit mode | Always pulls a task number first (`:2116`). After a normal vector the stack holds P and PC there. So only task vectors work [V] |
| Interrupt enable | IRQ and NMI are off until TXS or TCS runs (`gie`, `:1715`, `:1446`) |
| Stack, 6502 emulation | All instructions stay in page 1, as D1 (`misc_task:35-91`, `:150-173`) |
| (dp,X), 6502 emulation | **Never wraps in the page, also with DL = 0** (`:1173`, `:2607-2617`). dp,X is the same. This breaks 6502 programs |
| 16 or 32 bit read-modify-write | Low byte first (`:4819-4841`), as D1 |
| Decimal, 32 bits | **Wrong.** The BCD unit has 16 bits: A[31:16] becomes 0 (`:1722`). From memory it adds only the low byte, also with 16 bits (`b8`, `:1126`) |
| Other 65816 errors [V] | BIT #imm changes N and V (`:1833`). TSC with M = 1 loads only 8 bits (`:1691`). TCD sets no flags (`:1717`). JMP (a) and JMP (a,x) read the pointer in bank DBR (`:3580`, `:3622`) |
| 32-bit mode | S has 32 bits. dp + X is a 32-bit sum, not bank 0 (`:1181`). PHP pushes 2 bytes, but S goes down by 3 (`tsk_push` then `set_sp`) [V] |
| Address bits | 32, with segments |

[V] about P1 to P8 for the judge: P1 and P2 weak (FB, pushes, dp wrap, decimal). P4 weak. P6 none. It is the oldest design with "V in FB", so D1 had a
predecessor. But its author gives no reason for it, and I found no text by him that says XCE changes V.
Interesting: the older FT816.v of the same author has a pure XCE (`:1168-1178`).

## 6. Licences: can this MIT repo use the code?

| Core | Licence | Copy into MIT repo? |
|---|---|---|
| ares | ISC | **Yes**, keep the notice |
| CLK, SingleStepTests, snes-tests | MIT | **Yes**, keep the notice |
| MAME `g65816`, `w65816` | BSD-3 (file header) | Yes, keep the notice |
| pgate1/SNES_on_FPGA `mpu65c816.sflp` | MIT | Yes, but SFL+ language, and PEA stays in page 1 (`:212-224`) |
| harrowm/m65c816 (Rust) | Apache-2.0 | Yes, with notice; the file keeps Apache |
| srg320 VHDL, MiSTer IIgs, SNESTang, Mesen2, bsnes, V65C816 | GPL-3 | **No.** Read and compare only |
| FT816, FT832 | LGPL-3 | **No**, not under MIT |
| snes9x | Not for commercial use | **No** |
| jmstein7/soft_65c816, vinej/X816_Core | Repo says MIT, but the CPU folder has the srg320 file names | **Do not trust the MIT label** for the CPU |

I am not a lawyer. No copy is necessary: the D6 changes are a few lines and the behaviour is free to use.
A GPL core can still be a test partner outside the repo (co-simulation), if it is not distributed with it.

## 7. Other 65816 cores (one line each)

| Core | Note |
|---|---|
| FT816 (Rob Finch) | LGPL. Pure XCE. Stack in page 1. Decimal from memory uses `b8` as FT832. No checking test |
| jdswain/Verilog65C816 | Already in report 3 (D3). SingleStepTests, 411 fail, 44 of them open |
| Jabba63/V65C816 | VHDL, GPL-3, 2023. 42 is a prefix for about 11 new opcodes, not FB. No test in the repo |
| FPGApeeps/Verilog-65c816 | "In development", 2017 |
| Dan703/SNES-FPGA, SNESTang, X816, karabas, openFPGA-SNES, trx64 c64scpu | Copies or ports of srg320. c64scpu lists 7 fixes for 6502 emulation (NMI lost during an interrupt entry, RTI cycles, B flag) |
| boogermann (SingleStepTests issue 3) | Says 5,080,000 of 5,080,000 pass on a SystemVerilog core. **Source not found** |
| WDC W65C816S soft core | Verilog RTL, commercial. WDC says it is "equivalent to the original W65C816 hard core". No public source or result |
| OpenCores | T65: its page says 65C816 is incomplete (search result only). RTF65002: a different CPU |

## 8. Searches

| Place | Words | Result |
|---|---|---|
| gh search repos | 65816, 65c816, W65C816, P65C816, 65816 fpga, SNES_MiSTer, FT816, supercpu fpga, 65816 emulator and 8 more | More than 100 repos in lists. 24 cloned, some only as a file list |
| GitHub search API with language | VHDL 3, Verilog 4, SystemVerilog 1, SNES FPGA 37, Apple IIgs 264, C64 SuperCPU 6 | Two queries (65816 with Verilog and with VHDL) stopped at the rate limit |
| Web search | 6 queries | SingleStepTests issues 3, 6, 7, 11; CLK 1887; MAME 12079 |
| Code search | none used | - |

Two commit pages gave error 429. I used `git log` of a clone instead. An empty result is not proof.

## 9. Not confirmed

- I ran nothing. Pass numbers are the authors' numbers.
- (dp,X) at $xxFF: one chip test, on an SNES CPU, no trace. Nobody published a W65C816S trace.
- Which 8 of 512 files fail in R4. The test harness is not in the parts that I read.
- bsnes: I compared the important functions with ares, not each line.
- FT832: all from reading. Its PDF was searched by words, not read in full. The older FT816.v and FT833.v were read only in parts.
- The interrupt code of snes9x was not read.
