# 10 Forums, archives, papers, WDC pages: more W65C832 work

Status: ready. Research only. Date of search: 2026-12-24.

## Short answer
- I found **no new public class A code** that follows the WDC data sheet.
- I found **one commercial core** that was not on the list: V65C32 / V65832 (VLSI Concepts). The source is not public.
- I found **one emulator plan** (BitWise, 2015). I found no code for it.
- I found **no WDC statement** that gives XFE an opcode or that adds to the MVN text.
- I found a **second data sheet edition** (cover MARCH 1991). On XFE and MVN it says the same as the 1990 text.

## Finds

| # | What | Who, date | Exists | Class | Link |
|---|---|---|---|---|---|
| 1 | V65C32 / V65832 soft core, VHDL, commercial | Dr. Edward L. Hepler, page (c) 2012 | Vendor claims code. Not public | B or unknown | http://vlsi-concepts.com/v65C32.html |
| 2 | SuperCPU128DX for MiSTer, "85832" | Alynna, 2022 (forum posts later) | Code, but the CPU is a copy of FT832 | Not new | https://github.com/alynna/SuperCPU128DX_MiSTer |
| 3 | 65832 emulator on PIC32 | BitWise (Andrew Jacobs), 2015-02-27 | Plan only | A (plan) | https://6502.org/forum/viewtopic.php?p=36769 |
| 4 | 65832 data sheet summary with XFE analysis | David Empson, 2002-04-09 | Talk (design note) | A (note) | https://groups.google.com/g/comp.sys.apple2/c/WFLL5olpkDo |
| 5 | Copy of that summary (Slovak site) | MIRKOSOFT, archived 2018 | Talk | - | http://web.archive.org/web/2021/http://www.mirkosoft.sk/65832.html |
| 6 | "A Report on the 65c832" | // Technical magazine, about 1988-89, author not named | Article | - | https://mirrors.apple2.org.za/apple2.caltech.edu/miscinfo/65xxx.chronology |
| 7 | Apple Assembly Line V8N7 | Bob Sander-Cederlof, April 1988 | Talk | - | https://www.txbobsc.com/aal/1988/aal8804.html |
| 8 | "Inspire 6502 32-bit" (65032) | Rick C. Hodgin, 2020-03-04 | Plan only | B | https://groups.google.com/g/comp.arch/c/zVbcsn3I51s |
| 9 | 65GZ032 (VHDL, not finished), 65m32, 65Org32 | Zweijtzer; Barry; 6502.org | Plans and partial work | B | https://forums.nesdev.org/viewtopic.php?t=18886 |

## Details

### 1. V65C32 / V65832 (VLSI Concepts)
- Cores page: "announce the availability of the V65C32/V65832, a 32-bit version of the popular V65C02".
- Product page: "object code compatible with ... 65C02 microprocessor, but adds modes that allows it to operate on 16 and 32 bit operands."
- "synthesizable VHDL ... no microcode; all control is implemented via state machines." It has JTAG debug hardware and a VHDL test bench.
- The pages do **not** mention the 65816, the WDC data sheet, XFE, XCE, MVN, E8 or E16.
- My conclusion: it claims 65C02 compatibility only. It cannot be judged on P1 to P4. It is not shown to be class A.
- Licence: commercial (lifetime, single use, or royalty). No date for the core. Archive copies go back to 2013.
- A 6502.org post (handyandy, 2018-09-29) calls it a licensed third-party 65832 core: https://6502.org/forum/viewtopic.php?f=1&t=5305

### 2. SuperCPU128DX (MiSTer)
- Repo has rtl/85832/FT832.v, header "(C) 2013-2017 Robert Finch", LGPL. Same file set in alynna/C128_MiSTer.
- README: "Note this may end up being the 85832 (32 bit 65xx compatible) so stay tuned."
- A search for "832" in SuperCPU128DX.qsf and SuperCPU128DX.sv gave no hit. My conclusion: the build does not use the core yet. I did not check all files.
- I did not compare this FT832.v with the one in robfinch/Cores. Repo last push: 2022-08-08.
- Forum thread (refused my fetch, 403; search snippets only): https://misterfpga.org/viewtopic.php?t=4916

### 3. BitWise emulator
- "Curiously my next project will be an emulation of the WDC chip that never was, the 65832, using a PIC32." (2015-02-27)
- His GitHub list (andrew-jacobs, name and description filter) shows 65816 emulators (emu816, em-65c816-esp32). It shows no 65832 emulator.
- Related design idea, 2012-04-13: "XFE might have been implemented as a co-processor instruction, with the WDM opcode or by having XCE adjust E16 and E8 when in 32 or 16 bit mode." https://6502.org/forum/viewtopic.php?t=2112&start=15

### 4. Empson analysis (quotes from the archived copy, item 5)
- "The new XFE instruction toggles the E16 and E8 flags with the V and C flags respectively."
- "We couldn't see any evidence that an opcode had been allocated for the new XFE instruction."
- XFE "would require a two byte opcode, probably WDM (0x42) followed by an unspecified second byte".
- Software in 32-bit native mode "would be necessary to operate with interrupts disabled, because the native interrupt vectors would not be implemented" (as quoted by the page; bold marks removed). I did not check this against the data sheet. Relevant to P4: the judge can check it.

### Other talk
- Hacker News, lproven, 2023-08-16: "Has anyone ever written an emulator for this?" The thread fetch showed no reply. https://news.ycombinator.com/item?id=37144662
- Hacker News, ack_complete, 2025-04-15: "It would have been better to repurpose the WDM opcode for a prefix or another switching instruction."

## WDC material and WDC people

### Data sheet, second edition
- http://6502.org/documents/datasheets/wdc/wdc_w65c832_preliminary_mar_1991.pdf (70 pages, has an OCR text layer).
- Cover and first pages: "MARCH 1991", "PRELIMINARY". Most page footers still say "MARCH 1990".
- Checked in the 1991 file (PDF page numbers):

| Point | 1991 file says | PDF page |
|---|---|---|
| XFE | Listed in Table 6-1: "Exchange Carry and Emulation E8 and Exchange Overflow and Emulation E16" | 47 |
| XFE opcode | None. Matrix and operation table give FB = XCE, EB = XBA, 42 = WDM, and no XFE row | 50 (table) |
| MVN/MVP | "In W65C832 native mode ... the instruction is shorter by two bytes and two cycles per byte moved." No X/Y width named | about 35 |
| Note 18 | "Subtract 2 bytes and 2 cycles when in W65C832 Native mode for MVN and MVP." | about 58 |
| 8.19 | MVN and MVP "change the Data Bank Register to the value of the second byte of the instruction (destination bank address)." | 70 |

- I did **not** do a full page by page compare with the v2.0 (1990) file.

### Statements
| Date | Who | Statement | Source |
|---|---|---|---|
| June 1988 | Mensch, reported | Goal: a chip "pin compatible with the 65c816". He mentioned a possible 65032 with 32-bit buses | item 6 |
| June 1988 | Mensch, reported | "Bill Mensch hinted that the '832 will use this opcode [WDM] as a prefix byte to other instructions to change their meaning." | item 6 |
| June 1988 | Magazine author | "a concept that WDC employees kick around all the time, but on which active work has yet to begin" | item 6 |
| before April 2002 | WDC, reported by Tom (Cturley2) | "We have no such manual our self now -- only made a dozen or so and mailed all of them out to clients many years ago." | https://6502.org/forum/viewtopic.php?t=1366&start=15 |
| about 2005 | Mensch email, quoted by Garth Wilson in 2012 | About Terbium (W65T32, not the 65832): "we now have a data sheet and rough draft of a developer guide" | https://6502.org/forum/viewtopic.php?t=2112&start=15 |
| 2006 | WDC web page | W65T32 Terbium, "software compatible with other WDC 65xx family predecessors". No 65832 text found on this page | http://web.archive.org/web/20060502044325/http://www.westerndesigncenter.com:80/wdc/microprocessors.cfm |

- **XFE:** nothing from WDC beyond the data sheet. The only Mensch hint (1988) is that WDM would be a prefix. It does not name XFE.
- **MVN length:** nothing from WDC beyond the data sheet.
- My conclusion: the 1988 hint gives a little support to a WDM prefix (design D2). It is second hand and older than the data sheet, which shows 42 as reserved and gives XFE no encoding.
- I found no WDC simulator, HDL model or 65832 prototype. An empty search is not proof.

## Searches

| Place | Words (short) | Result |
|---|---|---|
| Web search (about 35 queries) | 65832 / 65C832 with: core, emulator, XFE, MVN, Mensch, patent, thesis, FPGA, MiSTer, Commodore, AtariAge, SNESdev, anycpu, EEVblog, Reddit, Stack Exchange; Japanese, Chinese, Russian, French, German | New: items 1, 2, 8 |
| 6502.org threads opened | t=3601, 5305, 2112 (all 4 pages; 3 and 4 by keyword only), 2695, 1366, 785, 1419, 1663, 6227, 6232, p=36769 | Items 1, 3, statements |
| comp.sys.apple2, comp.arch | 2 threads opened | Items 4, 8 |
| Hacker News (Algolia API) | 65832 (4870 hits, first 60 filtered), 65C832 (27 hits) | No implementation beyond known |
| OpenAlex | 65832, W65C832 | 5 hits, none about the CPU |
| Wayback CDX | WDC and wdesignc.com (832, Terbium, T32) | PXB board files and Terbium forms only; 2 pages of 1997 had no 832 text |
| nesdev, Hackaday article comments, Kohn page, wilsonminesco links | opened | Items 1, 9. No new code |

## Not searched, or not complete
- AtariAge and misterfpga.org refused the fetch (403). I did not try another way.
- Reddit is closed to the search tool's site filter. General search showed no Reddit thread.
- hackaday.io, EEVblog, anycpu.org, SNESdev forum: web search only. No direct forum search.
- Japanese, Chinese, German, French, Russian: one query or a mixed query each. Weak cover.
- Google Patents and USPTO full text, IEEE Xplore: not searched directly.
- Old magazine scans (A2-Central, Open-Apple, inCider): not opened.
- WDC pages of 1998 to 2005: not read. The archive was offline for part of the run.
- AssassinK786 VHDL core: left to the code host agent.
- graft: not used. This task read no repo source.

## How complete
- Good for English 6502 forums and the data sheet editions.
- Fair for emulators: none found, but small private projects can be invisible.
- Weak for non-English sites, patents and old magazines.
