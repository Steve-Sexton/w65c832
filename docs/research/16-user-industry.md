# 16. End users who put a CPU in a product: which design, and why

Status: ready. Date 2026-12-24. Repo at 533c2ed, not changed. This is a role, not a survey. No real customer was asked.
Marks: [F] fact with source, [M] measured by me, [J] judgement from the role. All designs D1 to D6, FT832 and FT833 are FPGA cores, software or paper. None is a chip.

## 1. Answer

- **From this point of view: do not buy a 65832 for a product today. Buy WDC silicon (W65C02S or W65C816S) for old code.** [J]
- Second: a 65xx core in an FPGA with a long supply date, when you need more in one chip or a plan for the end of the WDC chip. [J]
- New product with no old code: a small Arm or RISC-V microcontroller. A 65832 never wins there. [J]
- If a 65832 must be made: **D2, frozen, with the changes of section 7.** Reject D1, D4, FT832 and FT833 for old 65816 code. [J]
- The user community that needs a 65832 is small: people with a lot of 65816 code who need 32 bit registers and cannot rewrite. [J]

I wrote this choice down before I read report 12.

## 2. Answer of each user type

| User | Selects | Would a 65832 win? | Main reason |
|---|---|---|---|
| Industrial controller maker, 65C02 code | W65C02S chip. Later: 65C02 core in an FPGA | Never. No use for 32 bits, and all designs D1 to D5 are equal for 6502 code (report 2) | Same bytes, same cycles, -40 to +85 C chip on the market |
| Industrial controller maker, 65816 code | W65C816S chip | Only as D2 in an FPGA, if the 65816 is too small and a rewrite costs too much | Old code must run with no change |
| Medical and other certified device maker | The chip that is already in the approved file. Buy a stock of it | Never as a first user | Each CPU change opens the risk file again. Nobody pays to be first |
| Embedded engineer | New work: STM32 or RP2040 class. Old work: W65C816S | Likes D2 for a trial board | Debugger, C compiler, examples. 65832 has no JTAG and no debug port in this repo [F] |
| Quality department | None of D1 to D6. "Not released" | No, until section 6 is closed | No fixed data sheet, no errata list, no qualified part |
| Purchase department | WDC chip, with a last-buy plan. MCU for new work | No | One hobby project is not a supplier. No supply date, no contract, no warranty |
| School that teaches 65xx | W65C02S in a DIP package and a WDC board | As a lab subject: yes, D1 or D2 in an FPGA. Not as the first CPU | A DIP chip on a breadboard teaches the bus. The core has no address or data pins (brief3) |

They do not agree on one point. The engineer and the school see value in an open core with proofs. Quality and purchase do not, because no company stands behind it.

## 3. What matters most, in order [J]

| # | Need | W65C816S / W65C02S | D1 | D2 | D3 |
|---|---|---|---|---|---|
| 1 | Certified code runs with no change | Yes (also the cycle counts, if the old part was a WDC one) | **No** for 65816: `sec, xce` with V = 0 leaves 65816 mode (reports 2, 7, 8). Yes for 6502/65C02 opcodes, not for timing loops | Yes for opcodes, with rare stack cases. Not for timing loops | Yes for opcodes. A pointer at $FF in page 0 is read wrong in emulation (report 12) |
| 2 | Fixed, complete data sheet | Yes: 2024 edition [F1] | README. No pin or timing data | none | README |
| 3 | Errata list | Table 7-1 "Caveats" in the data sheet [F1] | "Known limits" in docs/testing.md. No version number, no git tag [M] | none | Open test fails are named (report 3) |
| 4 | Interrupt behaviour and time | Table of cycles, IRQ 7 or 8 cycles [F1] | Behaviour proved. Time differs, see section 4. No ABORT | As D1 | Has ABORT |
| 5 | Supply 10 years or more | No written promise found | The FPGA maker decides | as D1 | as D1 |
| 6 | Second source | None for the chip | The source is open: you are your own second source | same | same |
| 7 | Temperature | -40 to +85 C [F1] | That of the FPGA. The board tests ran at room conditions; no temperature test is named | same | same |
| 8 | Tools, debugger | WDC tools, ca65 and others | Assembler yes. Debugger no | Same. `.db $42,$fb` for XFE | same |
| 9 | Price | 6 to 12 USD | An FPGA of 13 to 40 USD, or a chip project | same | same |
| 10 | Rights, licence | WDC owns it | MIT: free, but "as is", no patent text, no warranty [F]. The name W65C832 is an open question | same | CERN-OHL-S: you must give out your changes to the core. Lawyers ask questions |

[F1] https://www.westerndesigncenter.com/wdc/documentation/w65c816s.pdf , March 13, 2024: DC table "TA = -40 to +85 C", ordering code "6 = .6u", "T = TSMC Foundry", "-14 = 14 MHz".

**Hard fact for medical users:** the first page of that data sheet says "WDC products are not authorized for use as critical components in life support
devices or systems." [F1] The WDC home page says that the family works in "embedded heart defibrillation and pacing systems"
(https://www.westerndesigncenter.com/wdc/ , last updated 2021-01-05). [F] So such a maker needs a written agreement with WDC, or its own licensed core. [J]

## 4. Time: the point that others forget [M]

I ran a copy of the D1 core in Icarus with a flat RAM (emulation mode). One loop: LDA abs,X; CLC; ADC #; STA abs,X; INC dp; JSR; PHA; PLA; RTS; INX; BNE.

| | D1 | W65C816S, from its cycle table |
|---|---|---|
| One loop | 184 raw clocks | 42 cycles |
| Time | 6.8 us at 27 MHz | 3.0 us at 14 MHz |
| Ratio | **about 4.4 raw clocks for 1 cycle** of the 65816 | 1 |
| Clock that equals a 14 MHz chip | about 61 MHz | 14 MHz |
| IRQ to first fetch of the handler, 1200 start times | 26 to 51 raw clocks = 1.0 to 1.9 us at 27 MHz | 7 cycles + the rest of the instruction |

- The tool estimate is 78 to 82 MHz (brief3), so equal speed is possible on paper. Not shown on a board.
- The ratio is not the same for each instruction. So **no clock setting makes D1 cycle exact.** D2 has the same state machine.
- Old controllers often use the CPU for delays, bit-bang serial and pulse width. All that code must be measured again. For a certified device this is a new test campaign. [J]
- docs/testing.md says it openly: "No test checks the cycle counts against a real chip." [F]
- One loop only. Other code gives another ratio. The test is not in the repo and I deleted it.

## 5. Each design against the real choices

| Choice | Good for | Weak point | Verdict of the role |
|---|---|---|---|
| **W65C02S** chip | 65C02 code | One company. New RDY and VPB rules on old boards: WDC AN-002 asks for pin 1 cut or lifted, and a pull-up at RDY [F2] | **First** for 8 bit |
| **W65C816S** chip | 65816 code | The same. WDC writes that it "still has stock on wafers" from Sanyo for W65C816S, W65C134S and W65C265S [F3], but the 2024 data sheet has a TSMC part code | **First** for 65816 |
| W65C134S / W65C265S | Old designs that use them | Small stock: 456 of the W65C265S8PLG-8, 0 of the QFP type (2024-01-01) [F4]. 8 MHz | Only for old designs |
| WDC core, licensed | Volume, own ASIC, medical with contract | Price not public. Fee and royalty are negotiated [F5] | Right way for a 65xx in your own chip |
| WDC core in a MAX 10 (WDC sells it: W65C02i1M08SC, W65C816i1M16SA) | Plan B with a company behind it | WDC stock 180 and 48 pieces on 2024-01-01 [F4] | **Second** |
| Other 65C02 cores (Evatronix C65C02, M65C02 and more) | 8 bit only | Evatronix news is of 2010; if you can still buy it is not known | Ask, do not plan on it |
| Small Arm or RISC-V MCU | All new products | Old code needs a rewrite or an emulator, then all tests again | **First for new work** |
| D2 in an FPGA | 65816 code that needs 32 bit data | One small change, simulated. No proof run, no board run yet for D2 | Trial only |
| D1 | Mike Kohn's own programs and pure 6502 code | Breaks unchanged 65816 code, and the result depends on V. This is the worst kind of fault for quality: it passes the test and fails later | No |
| D3 | A maker who wants WDM as XFE and ABORT | Pointer fault at $FF, 411 open or explained test fails, share-alike licence, MVN 3 bytes | Not first |
| D4 | Nobody in this role | Emulator, no XBA, no decimal mode (report 3) | No |
| D5 | Nobody in this role | One opcode with two meanings, chosen by a hidden state. Doubles the test matrix | No |
| D6 | **The right target for old code** (it gives the real 65816 stack and write order) | Paper only | Yes, but later: see section 7 |
| FT832, FT833 | Nobody in this role | A normal 65816 start fails; no checking bench; one does not compile (report 12) | No |

[F2] https://www.westerndesigncenter.com/wdc/AN-002_W65C02S_Replacements.php . [F3] https://www.westerndesigncenter.com/wdc/Green_RoHS.php , page dated 2021-01-05.
[F4] https://wdc65xx.com/where-to-buy , stock "as of 01/01/2024". [F5] https://www.westerndesigncenter.com/wdc/cores.php (search text; page not opened).

**When a 65832 wins:** all of these are true: big 65816 code base; data or arithmetic is too large for 16 bit; a rewrite costs more than a test campaign; an FPGA is on the board already; no safety case.
**When never:** a new product, a cheap product, 8 bit code, or a device with a certificate that names the CPU.

## 6. The unclear opcode, and the evidence that quality wants

XFE has no opcode in the data sheet (1990 and 1991, reports 1 and 10). Two published cores use different bytes for it (FB, 42 FB) and one emulator uses EB. For a quality department this means: [J]
- "W65C832 compatible" cannot be tested and must not be on a purchase order. Name the exact rule set and the version instead.
- A program for one core can fail silently on another. There is no second source at the binary level, also with open source.
- It is a **specification** gap. More tests do not close it. One owner must write the rule, freeze it, and give it a number.
- 42 FB is the smaller risk: on a 65816 it is a 2 byte no-op, so an unchanged program is safe. FB as XFE changes an opcode that is in the WDC table.

| Evidence asked | The repo has it today? |
|---|---|
| Written specification with version | Partly: README, `formal/spec65832.v`. No version, no release tag |
| Conformance tests | **Strong:** 5,080,400 SingleStepTests, 0 fail, 5,544 "rule". Klaus suites, snes-tests 1,585 of 1,610 |
| Proof | **Strong and rare for this price class:** 3,851 tasks, all 256 opcodes in 13 modes, IRQ and NMI entry, planted faults are found |
| Independence of the test | Weak: the specification and the core have the same author group. Example: both had the read-modify-write order low byte first (report 1, R47), so the proof could not find it |
| Deviations explained | Yes, but a quality auditor sees "rule" and "disputed" as open deviations, not as passes |
| Compare with a real chip | **No.** docs/testing.md, Known limits, lists "a real 65816 or 65832 chip" as not tested |
| Timing, synthesis, bitstream | No proof. Board tests at one clock, on one board type |
| Source builds with standard tools | Yes with yosys. Not with Icarus: the runner first makes 4 edits on a copy (one constant is declared two times, 0 and 7) [M] |
| Test runs again elsewhere | Partly: Windows only, and four Klaus images "No script in this repo makes them" |
| Silicon test, qualification | None. Not possible for a core. A chip needs about: HTOL 125 C, 1000 h, 3 lots of 77 parts, plus ESD, latch-up and package tests (typical supplier report [F6]) |
| Errata process, change notice | None |
| Production test | None: no scan, no test program |

[F6] https://www.power.com/sites/default/files/documents/innoswitch3-aq_family_aec-q100_qualification_report.pdf (one AEC-Q100 example, from the search text). The JEDEC and AEC texts were not read.

**Verdict:** as a proof of *logic*, the repo is better than most open cores. As evidence for a *product*, it covers the first third: specification and conformance. It has nothing on silicon, supply or change control. [J]

Medical: FDA guidance of 2017-10-25 says that a change of technology or engineering must be judged by risk and then "verified and/or validated according to the QS requirements" (21 CFR 820.30(i)), and an unexpected test result opens the decision again [F7].
A CPU with other cycle counts is such a change. IEC 62304 and IEC 61508 were not read for this report.
[F7] https://www.fda.gov/media/99812/download , part B, PDF text read by me. The FDA rules can have changed after 2017: check before use.

## 7. Soft core or real chip: which one is less risk for a long life?

| Risk | WDC chip | Soft core in an FPGA | New 65832 chip |
|---|---|---|---|
| Supply | One small company. No end date and no promise found | AMD: 7 Series to 2040. Altera: MAX 10 through 2045 | One lot. If sales are low: end |
| If the part ends | You must have a stock | Move the source to another FPGA, test again | Same as a WDC chip, and no other user shares the cost |
| Fault found late | Workaround in software | New bitstream in the field | New masks |
| Radiation upset of the configuration | No configuration | Yes for SRAM types. Microchip says its flash types are immune (vendor claim) | No configuration |
| Work for quality | Lowest | Medium: tool versions, bitstream, timing | Highest |
| Price today | 6 to 12 USD | 13 to 40 USD, long lead times | High one-time cost (see the fab report) |

**Answer:** today the WDC chip is the least risk for 0 to 10 years. The soft core is the least risk **after** that, because the source stays with you. A new 65832 chip is the most risk. [J]
So: buy the chip now, and keep a tested core as the plan for the end of the chip. The Gowin part of the board is good for a lab, not for a 10 year product: no supply promise was found, and Mouser lists it as non-stocked. [J]

**Must be true before this role takes a D2 (core or chip):**
1. The rule set has an owner, a version number and a frozen data sheet. XFE = 42 FB is in it.
2. 65816 behaviour is exact: stack instructions may leave page 1, high byte first in read-modify-write, reset vector from 00FFFC. These are three points of D6 or report 1. All proofs and suites run again.
3. A side by side run against a bought W65C816S: opcodes, interrupts, the open (dp,X) case.
4. A cycle table. "Cycle exact" or a clear "not cycle exact" on page 1.
5. A bus with pins or a standard bus port, all registers set by reset, a debug port.
6. An errata list, a change notice rule, and a company that signs for 10 years.
7. A written legal opinion on the name and on WDC rights.
8. For a chip only: 2 or more real customers who pay part of the cost, and a qualification report.

## 8. Prices and supply

Single price first, then volume. Distributor pages refused or gave no answer to my direct reads. So most prices come from the search tool on 2026-12-24, and it says that many are old snapshots. **Check each one before use.**

| Part | Price | Supply | Source |
|---|---|---|---|
| W65C02S6TPG-14 | 11.04 USD (1), 8.13 (30) | Mouser stock 740 to 1,351 in different snapshots; WDC 3,443 on 2024-01-01 | https://octopart.com/part/western-design-center/W65C02S6TPG-14 (snapshot about 2026-11), wdc65xx.com |
| W65C816S6PLG-14 | 12.10 USD (1), 6.20 to 6.68 (top tier) | Mouser 47 pieces (snapshot about 2026-05); WDC 3,825 of the TPLG type on 2024-01-01 | https://octopart.com/part/western-design-center/W65C816S6PLG-14 |
| W65C265S8PLG-8 | 16.48 USD (1), 15.14 (10) | 17 in stock, factory 7 weeks | Mouser page, not dated |
| WDC core in MAX 10, W65C02i1M08SC | 15.16 USD | 180 on 2024-01-01 | https://wdc6502store.com/products/w65c02i1m08sc-fpga-microcontroller , not dated |
| WDC school boards | W65C02EDU 38.94, W65C816EDU 49.22 USD (each also needs an SXB board) | in the shop | https://wdc6502store.com , not dated |
| STM32C011F6P6 (Arm) | 1.47 (1), 0.69 (1000) | 10 year supply program, renewed each year (ST, 2023-01-12) | https://www.newark.com/stmicroelectronics/stm32c011f6p6/arm-mcu-32bit-48mhz-tssop-20-rohs/dp/65AK2326 , not dated |
| STM32G031C8T6 (Arm) | 1.30 USD (1000) | 602 in stock. **52 weeks** maker lead time on some G031 types | https://www.digikey.com/en/products/detail/stmicroelectronics/STM32G031C8T6/10300269 , not dated |
| RP2040 (Arm) | 0.70 to 0.80 USD on a reel | "at least January 2041", -40 to +85 C (page read by me) | https://www.raspberrypi.com/products/rp2040/specifications/ ; price: hackster.io |
| CH32V003F4P6 (RISC-V) | 0.14 to 0.17 USD | No supply date found | https://www.lcsc.com/product-detail/C5187096.html , not dated |
| 10M08SCE144C8G (MAX 10 FPGA) | 21.14 USD (100) | **0 in stock, 41 to 59 weeks.** Family through 2045 (Altera, 2026-04-09) | https://www.digikey.com/en/products/detail/altera/10M08SCE144C8G/5044244 ; https://www.businesswire.com/news/home/20260409783446/en/ |
| XC7S15 (Spartan-7 FPGA) | 26.72 to 33.80 USD (1) | Many types at 0, 52 weeks. 7 Series to 2040 | DigiKey pages; https://www.amd.com/en/blogs/2024/amd-supports-new-long-lifecycle-fpga-designs-thro.html |
| GW2AR-LV18QN88C8/I7 (chip of the Tang Nano 20K) | 37.82 to 77.81 USD | Mouser "Non-Stocked". Other sellers 86 to 154 | Mouser, https://www.lcsc.com/product-detail/C380550.html |

Read this as a buyer: the price of the CPU is not the point at low volume. 10 USD more on 1,000 devices is 10,000 USD. A new test campaign for one certified device costs much more (my estimate). At 100,000 devices the MCU at 0.15 to 1.30 USD wins, if a rewrite is possible. [J]

## 9. Compared with report 12 (correctness)

| Point | Report 12 | This role |
|---|---|---|
| Best 65832 | D6 | **Agree on the target.** D6 gives the real 65816 rules, and this is what old code needs. But a buyer cannot select paper. D2 is the start point; D6 rules 2 and 5 are conditions here |
| D1 | Not correct | Agree. For quality it is worse than "not correct", because the fault depends on the V flag |
| D3 | Best for tools | Not important here. The licence and the pointer fault count more |
| D6 rule 4, (dp,X) "do it now", 93 % | Do it now | **Differ:** a certificate needs a measurement, not 93 %. A W65C816S costs 12 USD. Test it first |
| Cycle counts: "leave" | Leave | **Differ:** for old controllers time is part of the function. At least publish the table |
| Reset address: "leave" | Leave | **Differ:** an unchanged ROM does not start without the vector at 00FFFC |
| None of them | Not a choice there | **First choice here** |

## 10. Strongest argument against this choice

WDC is one small company, with no written supply promise that I could find, and with old wafer stock. If it stops, every user of the chip has the same problem on the same day.
A maker who starts now with an open and proved core controls the CPU for 30 years. By this argument the "safe" chip is the risky one.
My answer: true, and this is why the core is second and not rejected. But a plain 65816 core does that job. It does not need the 32 bit part.

## 11. Not confirmed

- No live price of 2026-12-24. DigiKey, Octopart, Jameco (403), Mouser (no answer) and the WDC shop (429) did not let me read the page. I did not go around it. No supplier was contacted.
- Supply after 2024 for the W65C816S: which stock is Sanyo and which is TSMC is not known.
- The licence price of the WDC cores. That any medical device uses the family today: only WDC and Wikipedia say it.
- The AMD date (2040) and the Altera date (2045) come from the search text of the maker pages. They are plans, not contracts.
- The time ratio comes from one loop in emulation mode, in simulation. Native mode was not measured.
- Points from reports 1 to 12 were not repeated by me.
- Cleanup: work folder eval/s8 deleted, no process left, repo status clean.
