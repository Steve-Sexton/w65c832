# 9. Code hosts: more W65C832 cores

Status: ready. Date 2026-12-24. Research only. Source read only. Nothing from a download was run or built.

## 1. Result
- One new class A find: **Rob Finch FT833**. It is the successor of FT832. It is a superset, not a close WDC design.
- I found no other new public W65C832 core or emulator. This does not prove that none exists.
- The AssassinK786 VHDL core: I found no public copy.

## 2. Class A: FT833

- Link: https://github.com/robfinch/FT833 , commit `1d2fd6e39a9b504132e166040c9436859ccb8d2e` (2024-02-10).
- Author: Robert Finch. Language: SystemVerilog. Licence: BSD 3-Clause (file header of `FT833.sv`).
- README: "Proposed 65832 CPU compatible". "Has not been worked on in a while". "Does not currently have good performance".
- State: no test bench in the tree. Not built, not run by me. Some parts look incomplete (decimal SBC).
- Files: `trunk/rtl/FT833.sv` (5546 lines), `trunk/rtl/FT833misc_task.sv`. Lines below are in `FT833.sv`.

| Item | Source fact | Where |
|---|---|---|
| Opcode | FB (`XCE`). No separate XFE | :119, :1777 |
| FB effect | `m816<=~cf; m832<=~vf; cf<=~m816; vf<=~m832`. In all modes, also from 6502 emulation. So C<->E8 **and** V<->E16 | :1777-1783 |
| Side effects of FB | X[31:8] and Y[31:8] = 0 on **each** FB. If old C = 1: M = X = 1 and S high = page 1 | :1784-1791 |
| Widths | Table on {E16, E8, M, X}. 32-bit A, X, Y exist | :764-780 |
| Second mode switch | `42` prefix + REP/SEP with 16 bits can set the mode bits | :1328-1372 |
| MVN/MVP length | Always 3 bytes (`pc+3`) | :3678-3686 |
| MVN/MVP address | 65832: X, Y alone, banks ignored. 65816: bank + 16 bits | :1064-1065 |
| MVN/MVP DBR | Loaded in 6502 and 65816 modes. **Not loaded in 65832 mode** | :5122-5136 |
| MVN/MVP count | 32 bits in 65832 mode, else 16 bits | :5126-5134 |
| Vectors | 6502 FFF4-FFFE. 65816 FFE4-FFEE. 65832 FFD4-FFDE. All as WDC | :60-76 |
| Interrupt, 65832 mode | `TASK_VECTORING = 1`: the vector gives a task number and the core switches task. No WDC stack frame. RTI returns by task link | :637, :3227, :1860-1878 |
| Interrupt, 6502 and 65816 | PC (2 bytes) or PBR+PC (3 bytes), then P | :3218-3262, :4994 |
| Stack in emulation | All pushes stay in page 1 (also PEA, JSL, PHD) | misc_task `fn_add_to_sp` :49, `set_sp` :67 |
| Stack in 65832 | Up to 28 bits, wrap size set by `stksz` | misc_task :49-60 |
| (dp,X) pointer at $xxFF, emulation | 16-bit sum, no page-1 wrap: the high byte comes from the next page | :1059, :2315-2326 |
| X/Y upper bits | Cleared by FB, and by SEP with X = 1 | :1789-1790 |
| Read-modify-write | Writes the low byte first (WDC: high byte first) | :1271, :5090 (read, not simulated) |
| Decimal, 32 bits | Only 4 digits: the BCD adder is 16 bits, upper half of A = 0 | :1003, :1011-1012 |
| Decimal SBC | The subtractor lines are comments. `bcso` has no driver | :1013-1014, :1605-1625 |

### Short view against the parameters (no score)
- P1: FB changes V and E16 in all modes. Task-switch interrupts in 65832 mode are not WDC.
- P2: `clc, xce` from reset also loads E16 from V. FB clears X/Y high bytes in 65816 mode.
- P6: no tests. Old code.
- It is near to FT832 (already judged) for FB, vectors and move length.

## 3. Class B (not WDC), one line each
| Name | Link | Why not class A |
|---|---|---|
| TOM-32 (new) | https://github.com/CrispulentCrisps/TOM-32 | Own 32-bit "6502-esque" CPU, work in progress |
| 651632 (new) | https://github.com/Astraedon/651632-Architecture | Own specification, "theoretical" |
| SW32VM (new) | https://github.com/ProxyPlayerHD/SW32VM-65816 | 32-bit virtual machine in 65816 software, not a CPU mode |
| MEGA65 45GS02 (from general knowledge, source not read) | https://github.com/MEGA65/mega65-core | 6502 family with a 32-bit register pair, not WDC |
| M65832 (known) | https://github.com/benjcooley/m65832 | Own CPU |

Not class A and not class B:
- https://github.com/dariogreggio/6502-FPGA (commit f5413c7): derived from the Kohn core, but cut to an 8-bit 6502.
- https://github.com/Bad-Mango-Solutions/back-pocket-emulator : `Cpu65832.cs` is still a stub (commit 3ae9fe0, 2 `NotImplementedException`). Issue 920 (closed) is a design for a "protected 65816".
- naken_asm `simulate/65816.cpp`: no 65832 support.

## 4. Forks and related people
- Forks of mikeakohn/w65c832: 12 (with this repo). 10 have no commit of their own on `main`. JoeDavisson has 2 small commits (XBA Z flag, PLX case, bootloader). No change to FB or MVN.
- jmstein7 and IridiumFX forks: 0 commits ahead.
- AssassinK786: the comment of 2026-12-11 on pull request 5 confirms "a separate W65C832 core I wrote from the WDC data sheet (VHDL ...)". I looked at the repo names (about 68) and 3 gists: no such core is public. The comment reports agreement on "16 bit MVN/MVP ... and the mode switches". It does not give the XFE opcode.
- Repos, gists and stars of the authors: filtered by name and description. No new class A, except FT833 (Rob Finch).

## 5. Search log
| Place | Words / method | Hits | Opened |
|---|---|---|---|
| GitHub repo search | 65832, 65C832, W65C832, w65c832s, 65x32, "65816 32-bit", "32 bit 6502", "32-bit 65816", "65832 emulator/verilog/vhdl", "6502 32 bit extension", "65C816 verilog", "terbium 65" | 15, 1, 3, 0, 0, 0, 2, 0, 0, 0, 0, 4 | known + none new |
| GitHub README search | 65832 (69), 65C832 (4), W65C832 (7), W65C832S (0), "65816 32-bit" (153, first 100 seen), "XFE 65816" (2), "E16 E8 65816" (2), "exchange carry and emulation" (1), 65x32 (1), "32-bit 65816" (0), "32 bit 6502" (6), Terbium (0) | as given | 14 repos (tree and README), 3 cloned |
| GitHub topics | 65832, 65c832, w65c832, "65816 verilog" | 0 | 0 |
| GitHub topic | "65816 emulator", Rust | 3 | 0 new |
| GitHub code search (6 calls) | 65C832; "65832 XFE"; "XFE carry emulation"; w65c832 VHDL; 65832 Verilog; "E16 E8 65816 emulation" | many noise, 0, 0, 0, noise, 0 | no new core. The empty results are weak: this search does not index all repos |
| GitHub org freecores | 65832, 65816, "6502 32" | 0 | 0 |
| GitHub repo search, HDL | "tt 65816", "tt um 65832", "65816 amaranth/spinalhdl/chisel", "65816 successor verilog", "65832 assembler", "6502 successor 32-bit cpu", "65k cpu" | 1 (not 32-bit), else 0 | 0 |
| GitHub users | 13 authors (repos, gists, stars); 12 forks | - | - |
| GitLab API | 65832, 65c832, w65c832, 65816, 6502 | 4, 0, 0, 15, 100+ (first 100) | names only; no W65C832 |
| SourceForge | 65832, 65816 | only dev65 (known) | 0 |
| Web search | 8 queries (W65C832 core; XFE emulator; HDL languages; hosts; Tiny Tapeout/OpenCores; gist/Gitee; 65816 branches) | no new core | - |

Not used: a separate search for Chisel, Migen, Go, Zig, Python, Java and JavaScript on each host. The repo and README searches cover all languages.

## 6. Places that I could not search well
| Place | Why |
|---|---|
| Codeberg | The search API refused (HTTP 429, "high influx"). I did not go around it |
| Bitbucket | Repository search needs a sign-in |
| SourceHut | The project search gave no project for 65832 or 65816 |
| Gitee | The API gave an empty list, also for 65816. Not reliable |
| OpenCores | One search page read; no "65832" text. I am not sure that the page applies the search |
| Tiny Tapeout | The API request failed. Only GitHub and web search |
| LibreCores | Web search only (one newsletter about the Kohn core) |
| Gists | No gist search, only the gists of the authors |
| Stargazers of mikeakohn/w65c832 (78) | The list request gave HTTP 404. Their repos were not looked at |
| Private repos, ZIP files on personal sites | Not visible here (other agents search forums and archives) |

## 7. How complete
- GitHub names and READMEs: good. GitHub file content: weak.
- Other hosts: weak to medium.
