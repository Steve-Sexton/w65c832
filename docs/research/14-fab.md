# 14. The fab view: foundry, packaging and test
Status: ready. Date 2026-12-24. Repo at 533c2ed, not changed.
Marks: [F] fact with source. [M] measured by me. [J] judgement from the role. "Est." = my estimate, not a quote. No fab was contacted.

## 1. Answer
- **A fab does not choose opcodes.** The mask price is the same for D1, D2, D5 and D6. We print what you send. [J]
- **We can accept none of the designs today.** None has a layout. D1 is nearest: it runs, and it has tests that can become test vectors. [J]
- **First choice: the D1 code base, remade as a chip** (section 3). The customer freezes the FB rule before layout.
- **Second: the same base with the D2 rule.** About 1 % more logic. The proofs must run again.
- **D6: yes, but later.** To us it is the same chip as D1. Today it has no source and no test results, so there is nothing to print.
- **Route: a shared GF180MCU run first.** It has 5 V pins, open tools, and 1,000 dies for $3,000 to $8,000. Do not start with a full mask set.
- **Business warning:** WDC sells the W65C816S for about $6 to $7 at 1,000 pieces [F, old snapshots, s10]. At 1,000 pieces this chip costs more than that to make.

## 2. What we need before we accept a design
| Needed | D1 now | D2, D5 | D6 | D3 | D4 | FT832, FT833 |
|---|---|---|---|---|---|---|
| Source that builds | yes | small patch | **no** | yes | **no** (software) | FT832 yes. FT833 as published does not compile (report 12) |
| CPU pins (address, data, control) | **no** | **no** | **no** | not checked | no | not checked |
| Layout file (GDS) | no | no | no | no | no | no |
| Rule and layout checks (DRC, LVS, antenna, density) | no | no | no | no | no | no |
| Timing sign-off at the slow corner | no | no | no | no | no | no |
| Memory blocks of the process | no | no | no | not checked | no | no, and it needs many |
| Scan or other test access | **none** [M] | none | none | not checked | none | not checked |
| Test vectors | good start: proofs and suites | must run again | none | good start (report 3) | none | none that check results |
| Right to make and sell | MIT: simple | MIT | MIT | CERN-OHL-S: lawyer first | MIT | LGPL-3: lawyer first. BSD-3: simple |

- The wafer.space entry check is: one top cell, exact slot size, density, antenna, and DRC with two tools [F, s4]. It does **not** test if the chip works. That is your risk.
- The process kit (PDK) is open for GF180MCU, SKY130 and SG13G2. X-FAB, UMC and TSMC need a contract and an NDA. [F/J]
- Rights: the seller must own or license all of the design, and must promise this to us. The name "W65C832" is WDC's. We print no name with an open claim on it. A lawyer must answer that. [J]

## 3. What I measured on D1
yosys + ABC with the real cell libraries. Power-up values removed. No wires, no clock tree, no scan. [M]

| Library | CPU only, cell area |
|---|---|
| GF180MCU 7-track | **0.18 mm2** (467 flip-flops) |
| GF180MCU 9-track | 0.22 mm2 |
| SKY130 hd | 0.056 mm2 |
| IHP SG13G2 | 0.105 mm2 |

| GF180 7-track, longest path before layout [M] | Delay | Clock if one cycle |
|---|---|---|
| 5.0 V, typical, 25 C | 12.1 ns | 83 MHz |
| 4.5 V, slow, 125 C | 20.0 ns | 50 MHz |
| 3.3 V, typical, 25 C | 17.9 ns | 56 MHz |
| 3.0 V, slow, 125 C | 27.2 ns | 37 MHz |

After layout expect about 25 to 35 MHz at the slow corner (est.). The CPU steps on every second clock, so this can improve with a correct constraint.

**Things in the D1 source that stop a tapeout:**

| Point | Evidence | Effect |
|---|---|---|
| The clock divider has no reset (`w65c832.v:103, 469-472`) | I removed all power-up values and simulated. All CPU registers stay unknown after reset [M]. When I set only the divider, the CPU starts and runs [M] | In real silicon it will probably start. But a gate simulation and a tester cannot use it. A small fix |
| I/O ports, SPI and UART have no reset (`peripherals.v`, `spi.v`, `uart.v`) | Port pins are unknown until a program writes them [M]. The SPI clock is unknown even with the power-up values [M] | Pins can start high or low. Not acceptable for a product |
| The 512 byte SD card buffer has no memory block (`sd_card.v:52`) | Full D1 without RAM and ROM: **0.71 mm2** and 4,886 flip-flops, against 0.18 mm2 for the CPU [M] | The buffer is larger than the CPU. Use a RAM block or remove it |
| RAM 4 KB is an FPGA block. ROM 4 KB is a file | `ram.v`, `rom.v` | RAM: use the RAM blocks of the process. ROM: fixed in the masks, or outside |
| `ioport_0` is connected two times. A constant is declared two times (`addressing_mode.vinc:4, 14`) | Icarus stops with an error [M]. yosys accepts it | Commercial tools can also stop. A small fix |

Good news: the reset pin sets all the CPU registers that a program can see. The main power-up risk is not in the CPU itself.

## 4. Area: pads or logic?
GF180 pad cell: 75 x 350 um [F, s6]. RAM block of 512 bytes: 432 x 485 um = 0.21 mm2, works at 5 V and 3.3 V [F, s5].
Assumptions: 60 % fill, +10 % for the clock tree, scan flip-flops.

| | Value |
|---|---|
| Placed CPU, GF180 | about 0.35 mm2 (est. from [M]) |
| Smallest die with 44 / 48 pads in one ring | 2.5 / 2.8 mm2, with 0.7 / 0.8 mm2 inside (est.) |

- **The CPU alone is limited by its pads.** The logic fills half of the inside. So 1 % more logic (D2, D6) costs nothing.
- **With 4 KB or more RAM it is limited by the RAM.** 4 KB needs about 2.1 mm2 placed, six times the CPU.
- 40 or 44 pins are enough for the 65816 style bus (8 data lines, shared with the bank address).

| wafer.space slot | Inside [F, s4] | RAM, foundry blocks (5 V) | RAM, community blocks (3.3 V, only partly proven) |
|---|---|---|---|
| 0.5 x 0.5 (4.9 mm2) | 1.7 mm2 | about 2.5 KB | about 7 KB |
| 0.5 x 1 or 1 x 0.5 (9.9 mm2) | 4.5 to 5.0 mm2 | about 8 KB | about 21 to 24 KB |
| 1 x 1 (20 mm2) | 12.9 mm2 | about 24 KB | about 64 KB |

RAM columns: est., CPU included, 80 % of the free area used. **Advice: CPU with an outside bus, no large RAM, smallest slot.**

## 5. Ways to silicon that exist today (checked 2026-12-24)
| Route | Price | You get | Next date | 5 V pins | Sale |
|---|---|---|---|---|---|
| **wafer.space, GF180MCU** [s1, s2] | Run 3: $3,000 (4.9 mm2), $5,000 (9.9), $8,000 (20). Board mount: $1,500 + $1.50 each | 1,000 bare dies | Run 3 closed 2026-12-09. Run 4 "coming soon", no date | **yes** | Closed designs allowed. "Open-source designs can be commercial too" [s3]. No resale terms found |
| **ChipFoundry, SKY130** [s7] | $14,950, 15 mm2, 38 I/O | 100 QFN parts | Commit 2027-03-20, tapeout 05-19, parts 2027-11-03. The page also names a February run | yes, pads 3.3 to 5 V [s8]. Logic is 1.8 V | You keep the rights. A production offer exists |
| **Tiny Tapeout** [s9] | EUR 70 per tile (SKY page). About 6 to 8 tiles for the CPU (est.) + board, about EUR 300 (calculator) | 1 chip on a board | IHP 27a: 2027-03-08. GF: 04-2027. SKY: 05-2027 | no: demo board is 3.3 V | Design must have an Apache-2.0 compatible licence. No ban on resale found. Only 24 signal pins: no full bus |
| **IHP SG13G2** [s11] | EUR 7,300 per mm2. Open-source run: EUR 2,800 (unit not clear) | 40 dies | Tape-in 2027-01-10. Open runs 03-14, 04-18 | no, 3.3 V [J] | Prototypes. Open run has its own conditions |
| **X-FAB XH018, Europractice** [s12] | EUR 6,600 for 2.3 mm2. Or EUR 1,194 per mm2, minimum 10 mm2 | 50 dies | Several in 2027, months not readable | yes, with options [J] | Yes, by contract |
| **UMC 180, Europractice** [s12] | EUR 4,670 for 2.3 mm2. Or EUR 18,650 for 25 mm2 | not stated | 2027 | 3.3 V in this list | Yes, by contract |
| **TSMC 180, broker (Muse)** [s13] | About $1,250 per mm2, 5 mm2 minimum. **Old: 2018 to 2021** | 40 to 100 dies | not confirmed | option [J] | Yes, by contract |
| **SkyWater direct, or with Cadence** [s14] | not confirmed | not confirmed | Last known date: 2026-04-01 | as SKY130 | Yes, by contract |
| **Full mask set, 180 nm** [s15] | Masks: about $100,000. Published guesses go from $15,000 to $500,000. Wafer $800 to $6,000 | about 9,800 dies of 2.6 mm2 on each 200 mm wafer (est.) | your own date | yes | **Yes** |

Changes in the market:
- Efabless closed in 2025. ChipFoundry has its assets [F, search result].
- IonQ bought SkyWater on 2026-07-31. It says that foundry customers stay [F, s14].
- **Shared runs are late.** wafer.space Run 2: layouts due 2026-07-14, first batch only 100 to 200 dies each, rest in 2027 [F, s16]. An open, not approved, change says mid-March 2027.
- ChipFoundry: a project memo says that two shuttles took 193 and 249 days, not 168 [secondhand].

## 6. Cost for each good, packaged and tested chip
All numbers are estimates. No design work, no IP lawyer, no tax. Die about 2.6 to 4.9 mm2, GF180.

| Pieces | Route | Range each | Main cost |
|---|---|---|---|
| 100 | One small slot (1,000 dies). Board mount, or small-lot package | **$45 to $140** | slot and package setup |
| 100 | ChipFoundry | about $150 in QFN | the $14,950 |
| 1,000 | One or two small slots | **$11 to $50** | package setup and test program |
| 10,000 | About 11 small slots (if sold), or own masks | **$6 to $38** | masks, or slots |
| 100,000 | Own masks, 12 to 25 wafers | **$1.50 to $6** | package, then masks |

| Assumption | Low | High |
|---|---|---|
| Package setup | $3,000 | $30,000 |
| Package, each: 100 / 1,000 / 10,000 / 100,000 | $1.50 / 1.50 / 0.30 / 0.20 | $30 / 5 / 1.50 / 1.20 |
| Test program and hardware | $3,000 (own socket board) | $80,000 |
| Test, each | $0.03 | $0.50 |
| Qualification (life, ESD, heat) | none for hobby use | $50,000 to $80,000 |
| Masks / wafer | $80,000 / $1,500 | $200,000 / $3,000 |

- Own masks beat $3 shuttle dies only above about **45,000 pieces** ($100,000 masks + 25 wafers at $1,500, divided by $3).
- ChipFoundry offers shared production: 10,000 to 100,000 pieces a year, "sub-$5.00" each, about 25 % of the tool cost, untested dies [F, s7].
- Design work (layout, bus, checks) is extra. It can cost more than the silicon at 1,000 pieces. [J]

## 7. Package, test, yield, minimum order
| Point | View from the role |
|---|---|
| Bare board (COB) | First run. Cheapest. For test and for early users |
| **QFP-44 or QFN** | Cheapest standard package in volume. Our choice for industry |
| **PLCC-44** | Fits a socket. Fewer suppliers each year. Ask early |
| **DIP-40** | Retro users want it. Large, expensive, and long bond wires with a 1.6 mm die. It needs its own bond plan. For small numbers: sell a QFP on a DIP-40 adapter |
| Test time | About 0.3 to 1 s with scan and RAM test. At $100 per tester hour, 1 s = $0.028 [F, s17]. Scan costs about 5 % more CPU area (+31 % for each flip-flop [M]) |
| Without scan | Faults in the CPU can pass. The cost comes back as returned chips |
| Yield | 97 to 99 % of dies at 0.5 defects per cm2 (est.). Shuttle dies are not tested: plan for 90 % |
| Minimum order | Shuttle: one slot. Own masks: often one lot of 25 wafers = about 240,000 small dies. That is far more than a retro market needs |

## 8. Which design differences does a fab see?
| Property | D1 | D2, D5 | D6 | D3 | FT832, FT833 | Changes our answer? |
|---|---|---|---|---|---|---|
| Opcode of XFE, MVN length, stack rule | - | - | - | - | - | **No** |
| Logic size | 1 | about +1 % | about the same (est.) | not measured | LUTs: 2.3 to 5 times or more (report 12), plus many small RAMs | Only for FT |
| Memories | RAM, ROM, SD buffer | same | same | not checked | task memory, must be RAM blocks | Yes |
| Power-up values | section 3 | same | same | not checked | not checked | Yes |
| Test vectors | **best** | must run again | none yet | good suite, no proof | none | **Yes, most of all** |
| Licence | MIT | MIT | MIT | CERN-OHL-S: may ask for source of all parts. Difficult with a closed PDK [J] | LGPL-3 was not written for chips / BSD-3 | Yes |

**A useful trick:** make the FB rule a bond option. One extra pad selects "FB = XCE" or the D1 rule. One mask set then serves both groups.
Cost: one pad, a few gates, and two sets of tests. Choose at packaging. It is not free: each mode needs its own proof.

## 9. From FPGA to chip, with go / no-go points
| # | Step | Go to the next step only if |
|---|---|---|
| 1 | Freeze the rules and the pins. Lawyer: name, WDC rights, licence | Rules signed. No open claim. **First stop point: no buyers, no chip** |
| 2 | Make a CPU chip: address and data pins, bus timing, resets, no FPGA parts | All suites and proofs pass again on the new source |
| 3 | FPGA board that behaves as the chip, in a real socket | Real software runs for weeks |
| 4 | Synthesis, scan, RAM blocks, pads, layout | Timing passes at the slow corner. DRC and LVS are clean |
| 5 | Gate simulation with delays, **no power-up values** | Same results as the source. Fault coverage about 95 % |
| 6 | Tiny Tapeout or a small slot | Costs $1,000 to $5,000. Shows real faults cheaply |
| 7 | Test the chips: speed, voltage, heat, ESD | Works at both voltages. Yield is known |
| 8 | Second shared run with fixes, sold in small numbers | Orders for more than about 45,000 pieces |
| 9 | Own mask set, package tools, qualification | - |

Plan for **one repeat run**. A first chip often has a fault, and a fault in a mask cannot be patched. Steps 1 to 7: about 15 to 24 months (est.).

## 10. Comparison with report 12
I wrote my choice before I read report 12. I did not change it.
- **Agree:** FT832 and FT833 are out. D4 is not a chip design. D6 is only paper today.
- **Differ:** report 12 puts D6 first and calls D1 "not correct". For us, "not correct" is a matter for the customer. "No test vectors" is a matter for us. So D1 is first today.
- **But:** a wrong rule in a mask costs a new run. So freeze the rule **before** step 4. If the customer asks us, we say: build and prove D6 now, while a change is free.
- An FPGA core can change each week. A chip cannot. This makes the correctness ranking more important for the customer, not less.

## 11. Strongest argument against my choice
"D1 has the best tests" can mean "we print a known fault perfectly". Old 65816 programs fail on D1 (report 12, P2). Such chips come back. All designs also need
the same large rework, so the lead of D1 is only its test suite, and D6 can use most of it.
A second argument: do not build a chip. An FPGA module or the W65C816S costs less at each quantity below about 10,000.

## 12. Not confirmed
- All package, test, mask and wafer prices are estimates or broker guesses. I found no price for DIP-40 or PLCC-44 assembly.
- No layout was made. Area after layout and clock speed are estimates.
- wafer.space Run 4 date and price. Resale terms of wafer.space. GF180 tile size and price at Tiny Tapeout. IHP open run: is EUR 2,800 a flat price or per mm2?
- D3, FT832 and FT833 were not synthesized by me. Legal points are not legal advice.
- Crowd Supply and Electronics-Lab refused automated access. I did not go around this.

## 13. Sources (read 2026-12-24)
- s1 https://wafer.space/price ; s2 https://wafer.space/news/run3-coming-soon (2026-07-24) ; Run 4: https://www.crowdsupply.com/wafer-space/gf180mcu-run-4 (search result only)
- s3 https://wafer.space/ws-run1/private.html ; s4 https://github.com/wafer-space/gf180mcu-project-template and /gf180mcu-precheck
- s5 https://gf180mcu-pdk.readthedocs.io (sram512x8m8wm1) ; s6 https://github.com/google/globalfoundries-pdk-libs-gf180mcu_fd_io (bi_t LEF) ; cell libraries: OpenROAD-flow-scripts
- s7 https://chipfoundry.io/ , /production , /commercial-terms ; s8 Caravel data sheet (Efabless copy, search result)
- s9 https://tinytapeout.com/chips/ , /faq/ , /terms/ , /specs/analog/ , /specs/gpio
- s10 Mouser and Findchips W65C816S6PG-14, $6.20 to $7.03 at 1,000, undated snapshots (search results)
- s11 https://www.ihp-microelectronics.com/services/research-and-prototyping-service/mpw-prototyping-service/schedule-price-list ; s12 https://europractice-ic.com/schedules-prices-2027/
- s13 Muse price list, UC Davis handout 2018 and NSF slides 2021 ; s14 https://www.skywatertechnology.com/mpw/ ; https://thequantuminsider.com/2026/07/31/ionq-completes-skywater-acquisition-quantum-manufacturing/ (search results)
- s15 https://www.tompwservice.com/pricing ; https://siliconanalysts.com/guide/foundry-engagement ; https://www.charteredsemi.com/what-a-mask-set-is-and-why-it-costs-so-much/ (2026-11, search result)
- s16 https://wafer.space/news/run2-wafer-delay (2026-09-16) ; s17 https://anysilicon.com/calculate-asic-unit-cost/
