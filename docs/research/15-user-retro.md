# 15. View of the retro and software end users

Status: ready. Date 2026-12-24. Role view, not a survey. No customer was asked.
Marks: [F] fact with source. [M] measured by me. [J] judgement from the role. [K] general knowledge, not checked today.
Forum quotes and shop pages were read through a page-reading tool that shortens text. Check the wording before you quote it again.

## 1. Choice

| Place | Choice | Reason |
|---|---|---|
| First, to buy today | **WDC W65C816S (or W65C02S)** | Real, 5 V, DIP-40 and PLCC-44, 14 MHz, about $12, all tools know it |
| First, as the 65832 design | **D2 + the 65816 stack rule**, as an **FPGA module**, not silicon | Old 65816 programs run. A core error can be repaired after the sale |
| Second | D6 with rules 4 and 5, when it is built and proven | The same user promise, with fewer known differences. Today it is paper |
| Rejected | D1, D4, FT832, FT833 as a CPU for old software | They break normal 65816 programs |
| Rejected | New 65832 silicon as the first product | Few users, no 32 bit software, no socket pinout in the core, errors are permanent |

I wrote this choice before I read report 12. The only later change: D6 rule 4 has better evidence than I thought (section 9).

## 2. Each user type

| User | Would buy now | Which 65832, and in what form | Why |
|---|---|---|---|
| **A. Builder of an own 6502 / 65816 computer** | W65C816S or W65C02S | D2 + stack rule, on an FPGA board or a DIP-40 module at about $80 | Wants a bus to connect to, a data sheet and a chip that is easy to buy. The 32 bit modes are a fun extra |
| **B. Apple IIgs owner** | A 65816 accelerator that is on sale (AppleSqueezer) | D2 + stack rule or D6, only inside an accelerator with a cycle-exact slow mode. D1: never | GS/OS, ProDOS 8 and GNO/ME must run. ProDOS 8 and GNO/ME have the risky `xce` code [F, report 2] |
| **C. SNES owner** | Nothing | None | The SNES CPU is a Ricoh 5A22: a 65816 core with DMA and other parts in one soldered chip [K]. A 65832 cannot replace it |
| **D. C64 owner** | An FPGA C64, or a turbo board | None as a chip. Perhaps a core in an FPGA C64 | The 6510 has an I/O port at 0 and 1, and games use NMOS illegal opcodes [K]. A 65816 or 65832 has neither |
| **E. Commander X16, Foenix and similar** | W65C816S | D2 + stack rule, as an optional FPGA core | The X16 KERNAL changes the mode in interrupts. D1 fails there when V = 0 [F, report 5] |
| **F. Assembler or compiler author** | A cheap FPGA board and a simulator | **D3 rule set** first (MVN always 3 bytes), D2 second | Fixed instruction length. But D3 goes against the WDC text for MVN. This user accepts D2 if one written document fixes the rules |
| **G. OS author** | An FPGA board | **D2 or D6** | One simple interrupt handler works from each mode: 156 of 156. The same handler on D1 crashes from 6502 mode: 12 of 156 [F, report 5] |
| **H. Game or demo author** | Nothing for the CPU | None | Writes for the machine that many people own. Nobody owns a 65832 machine |
| **I. Collector: "I want the chip that never was"** | - | Real silicon, and would accept D1 | Wants the object. Small group. Would pay more, one time |

The types disagree: F wants D3, I wants silicon, C, D and H want nothing. **Nobody needs D1.** Its one gain is for programs of Mike Kohn's core.

**Role summary [J]:** buy the W65C816S for work, and a cheap FPGA module with D2 + stack rule for fun. Do not pay for silicon now.

## 3. What matters most, in order of weight

| # | Point | What this role sees |
|---|---|---|
| 1 | **Old programs run with no change** | A design that fails here is not looked at again. D1, D4 and the FT cores fail |
| 2 | **It fits a socket** | The W65C816S has DIP-40, PLCC-44 and QFP-44, and works from 1.8 to 5 V [F, [W65C816S sheet, 2024-03-13](https://www.westerndesigncenter.com/wdc/documentation/w65c816s.pdf)]. **No design here has address or data pins today** [F, brief]. All need a bus unit and 5 V parts |
| 3 | **Speed** | Today's core is slower than a $12 chip (section 4) |
| 4 | **Tools** | ca65, 64tass, WDC and other 65816 tools: no 32 bit sizes. naken_asm: `.l`, but no `xfe`. Calypsi and vbcc do not name the 65832. llvm-mos makes 6502-family code. All need macros or work [F, reports 4 and 5] |
| 5 | **Trust** | Public test results count more than a data sheet. D1 has many. D2 has a large part. D6 has none yet |
| 6 | **Price** | Near $12 as a chip, near $80 as a module, near 325 EUR as a complete accelerator (section 7) |
| 7 | **Documents** | The WDC sheet gives no opcode for XFE. A buyer needs one clear new document |
| 8 | **Open source** | A real plus for A, F and G. MIT is best for them. It does not repair points 1 to 3 |

## 4. Speed against a 14 MHz W65C816S

[M] I ran short code on D1 (commit 533c2ed) in Icarus, with memory that has no wait. "Clocks" are `raw_clk`. D2 has the same path for these opcodes.
The W65C816S cycles come from its data sheet timing, for DL = 0 and no page crossing.

| Work | Core clocks | 65816 cycles | Core at 27 MHz | Core at 80 MHz (tool estimate) | W65C816S at 14 MHz |
|---|---|---|---|---|---|
| Copy loop, 8 bit, one byte | 86 | 16 | 3.19 us | 1.07 us | 1.14 us |
| 8 bit add, dp | 72 | 11 | 2.67 us | 0.90 us | 0.79 us |
| JSR + RTS | 42 | 12 | 1.56 us | 0.53 us | 0.86 us |
| 32 bit add with 16 bit registers | 162 | 26 | 6.00 us | 2.02 us | 1.86 us |
| **32 bit add in 65832 mode** | **108** | 26 (as above) | 4.00 us | 1.35 us | 1.86 us |
| MVN, one byte (mean of 6) | 10.3 | 7 | 0.38 us | 0.13 us | 0.50 us |

- **At 27 MHz the core acts like a 65816 of about 4 to 5 MHz.** Only the block move is faster than the real chip.
- At 80 MHz it is about equal to the $12 chip. The 32 bit add then wins by 1.4 times.
- The 32 bit mode is 1.5 times faster than 16 bit code on the same core. **A better state machine would give more than the 32 bit registers.**
- Comparison: the AppleSqueezer GS Turbo has an own 65C816 FPGA core at 48 MHz [F]. There the same 32 bit add takes 0.54 us (calculated): 2.5 times faster than this
  core in 32 bit mode at 80 MHz.
- Cycle counts do not agree with a real chip [F, docs/testing.md]. Disk code and video tricks on an Apple II or C64 depend on them.

## 5. What each design does to real old software

Test case: `clc, xce` ... work ... `sec, xce` = back to 6502 mode.

| Design | 6502 programs | 65816 programs that stay native | Go back with `sec, xce` | What the user sees |
|---|---|---|---|---|
| D1 | OK | OK, if `clc, xce` is not used again | **Depends on old V.** V = 0: stays in a 32 bit mode | Crash now, or a wrong vector at the next interrupt. "Sometimes it works" |
| D2 | OK | OK | OK | Nothing |
| D3 rule set | OK | OK | OK | Nothing. But the published core reads `($FF),y` wrong in 6502 mode [F, report 12] |
| D4 | OK for this question | **Fails**: XBA is gone | Not reached | Almost every program fails: 59 repos of the sample use XBA |
| D5, locked | OK | OK | OK | Nothing, until something opens the lock |
| D6 | OK (paper) | OK (paper) | OK (paper) | Nothing |
| FT832, FT833 | **Some fail**: `dp,X` does not wrap | **Fail at the first `clc, xce`** with V = 0 | Not reached | Does not start |

Facts behind the table [F, reports 2, 5, 7, 11, 12]:
- `sec, xce` is in 37 of 69 public repos with `xce`. Without SNES: 35 of 51. It is a sample made by hand.
- SNES test ROM with no help: **D1 passes 374 of 1610. D2, D3 and D5 pass 1588**, and none hangs or fails. Do not read 374 as "1236 wrong opcodes": one wrong mode breaks the rest of a test.
- The strong 65816 cores in report 11 all have FB as a pure XCE. A user who comes from an emulator or MiSTer expects this.
- 42 FB for XFE: 0 of 69 repos use it. On a real 65816 it does nothing, so a program can test for a 65832 safely.
- The stack fault (JSL, PEA and others stay in page 1) is rare. The fix belongs in the first version, because "exactly like a 65816" is the promise.
- 65C02 programs with RMB, SMB, BBR or BBS fail on each 65816 and each design here. The X16GS page says the same: "65C02 specific opcodes will be lost" ([FAQ](https://x16community.github.io/faq/gs-faq.html), from a 2025-03-16 stream).

## 6. Would they use the 32 bit modes?

| They get | Is it enough to buy? [J] |
|---|---|
| 32 bit A: one ADC where a 65816 needs two | Small. 1.5 times on the same core |
| 32 bit X/Y: a pointer to all 16 MB with no bank work | **The best part.** It makes C and Forth much easier |
| MVN with full addresses and 32 bit count | Good. Copies cross banks with no code in RAM |
| Not there: MUL, DIV, more registers, more than 16 MB outside, stack outside bank 0 | These are what people ask for (section 8) |

- **Most would not use them.** I found no compiler, no OS and no old program for them [F, reports 5 and 9]. Use would be demos, a Forth, a small C back end.
- A W65C816S does not give these modes. An FPGA board gives them now, with no new chip. So **silicon gives this user nothing that an FPGA board does not give**, except lower
  power, a lower price in volume, 5 V pins without extra parts, and the feeling of a real chip.

### Silicon or FPGA module?

| | Silicon | FPGA module, DIP-40 |
|---|---|---|
| Error in the core | Stays for ever | Update by USB |
| FB or 42 FB, open legal and data sheet questions | Must be final before the order | Can change |
| 5 V | Needs a 5 V process or level shifters | Needs level shifters |
| Speed in an old socket | Bus speed only | The same, if it has no own RAM. With RAM on the module: faster |
| Feeling of "the real thing" | Yes | Partly |

**The module is better now [J].** It must do this: W65C816S pinout with the bank byte on the data bus, VDA, VPA, VPB, RDY, ABORTB and BE; 5 V safe; a cycle-exact slow mode; a jumper
"65816 only" that makes 42 FB a no-operation; firmware update; the test results on the web page. This is much work that D1 and D2 do not have today.

## 7. Prices

| Product | Price | Source and date |
|---|---|---|
| W65C816S6PG-14, DIP-40 | $12.10 for 1, $9.83 for 10 | [Mouser](https://www.mouser.com/ProductDetail/Western-Design-Center-WDC/W65C816S6PG-14/?qs=sGAEpiMZZMvu0Nwh4cA1wSNu7hWmGrIdZi/n4yhgYes%3D), seen in a search result 2026-12-24. **The copy has no date.** The live page did not answer |
| W65C816S6PLG-14, PLCC-44 | $12.10 for 1 | [Mouser list](https://www.mouser.com/c/?q=W65C816S), same limit |
| W65C02S6TPG-14, DIP-40 | $11.04 for 1 / $8.95 | [Octopart](https://octopart.com/part/western-design-center/W65C02S6TPG-14) (Mouser price) / [Jameco](https://www.jameco.com/z/W65C02S6TPG-14-Western-Design-Center-MPU-8-Bit-14MHz-65KB-Memory-40-Pin-PDIP_2143638.html), search result 2026-12-24, no date on the copies |
| **pico6502**, DIP-40 plug-in for a 6502, with RP2350B (a microcontroller, **not an FPGA**) | $78 (a reader there called it "eye-watering") | [CNX Software, 2026-11-30](https://www.cnx-software.com/2026/11/30/pico6502-board-replaces-mos-6502-dip-processor-with-rp2350b-mcu-adds-virtual-storage-and-networking-via-esp32-s3/) |
| 65F02, DIP-40 FPGA, 65C02 at 100 MHz | **Not for sale**: "a hobby project, and I have no plans at the moment to take it commercial" | [e-basteln.de](https://www.e-basteln.de/computing/65f02/65f02/), update of 2024-07 |
| **AppleSqueezer GS Turbo**, IIgs, own 65C816 FPGA core, 48 MHz, RAM | **325 EUR** | [Maker, 21 Oct, page footer 2026](https://www.applesqueezer.com/post/applesqueezer-gs-turbo) |
| AppleSqueezer GS v2, real 65C816 at 14 MHz | 250 EUR, while stock lasts | The same page |
| TransWarp GS, used | $265 to $599 asked | eBay in a search result 2026-12-24. Asked, not sold |
| Wildbits/K2 computer: **a real WDC 65C816 at 12.6 MHz plus a 6809 in the FPGA** | $595 | [The Oasis BBS, 2026-11-30](https://theoasisbbs.com/wildbits-k2-brings-the-foenix-f256k2-back-to-market/) |
| 65xx CPU switcher for X16, no CPU | $45 | [Tindie](https://www.tindie.com/products/wavicle/65xx-cpu-switcher-for-otterx-and-x16), read 2026-12-24 |
| Tang Nano 20K board | $24 to $90 | Shops in a search result 2026-12-24, very different sets |

I found **no FPGA module with a 65816 in DIP-40 form for sale**. That is a gap, and also a warning: nobody has shown that it sells.

What this role would pay [J, my estimate]: a 65832 chip: up to $20 to $25, about twice a W65C816S. A module: $60 to $100. An accelerator with RAM: 250 to 350 EUR.
A small run of new silicon cannot easily reach the first price. For a Z80 clone the quote was $9,750 for 100 chips = $97.50 each, then $20 each for 1,000 more
([Tom's Hardware, 2024](https://www.tomshardware.com/pc-components/cpus/dev-hopes-to-save-legendary-z80-chip-with-open-source-clone-resurrects-iconic-zilog-chip-with-drop-in-z80-replacement)). The fab view (another report) must judge this.

The Z80 case is different: Zilog stopped the DIP Z80 in 2024, so a clone fills a hole. **WDC still sells the W65C816S. There is no hole.**

## 8. What people wrote in public

A few posts, chosen by search. Not the market. Hackaday commenters are not proven buyers.

| For | Against |
|---|---|
| "Hopefully it finds it way into real hardware eventually (say, an ASIC)." Joshua, 2025-08-24, [Hackaday](https://hackaday.com/2025/08/24/the-32-bit-6502-you-never-had) | "The NRE is expensive." Kevin Harrelson, 2025-08-24, same page |
| "The Apple IIGS could use it." John Heritage, 2025-08-24, same page | "you don't need a 32 bit CPU for that." RetepV, 2025-08-24, same page |
| "I do like that there's an open source version out." handyandy, 2025-11-03, [Applefritter](https://www.applefritter.com/node/39486) | "I do not believe this would have been a successful product." rpiguy2, 2018-09-27, [6502.org](https://6502.org/forum/viewtopic.php?f=1&t=5305) |
| "Why is a 32 bit 6502 implemented on a FPGA not a HW chip?" Reg, 2025-08-24, Hackaday | "Why not skip the 65832 and just go with ARM32?" David Schmenk, 2017-09-02, [comp.sys.apple2](https://groups.google.com/g/comp.sys.apple2/c/8eqjERpS7P0) |
| | "I don't like that it's program counter is 16-bit, only allows for 24-bit addressing." Anthony Ortiz, 2017-09-01, same thread |
| | "The 65832 would provide a 32 bit accumulator operations but doesn't really support a 32 bit address space very well." Rob Finch, 2015-10-29, [6502.org](https://6502.org/forum/viewtopic.php?f=4&t=2695) |

On FB: BigEd, 2013-09-28: "Would it be too backward-incompatible to reuse XCE when in 16 bit mode?" (same 6502.org thread). Rob Finch, 2015: "support for backwards compatibility, which is very important."
Nobody in these threads names a price that they would pay for a 65832.

What people **do** buy is clearer. IIgs owners bought a real 65816 board, and the maker now sells an FPGA core that is faster ("quite some demand", maker, 2022-04-01,
[Applefritter](https://www.applefritter.com/content/applesqueezer-gs-new-iigs-accelerator-memory-expansion)). So FPGA is accepted when it is faster and runs the old software.
But the Wildbits/K2 has an FPGA and still uses a real 65C816.

## 9. Against report 12

| Point | Report 12 | This role |
|---|---|---|
| D1, D4, FT832, FT833 | Not correct | **Agree.** For a buyer they are not products |
| D6 | Most correct, on paper | Agree on the goal. **Sell D2 + rule 2 first**, then rules 4 and 5 as an update when the tests pass. Tested is worth more than paper |
| D6 rule 3 (upper X/Y = 0) | should | No opinion as a user. It must be in the document |
| D3 | Not correct for P1 | Softer. Tool authors would choose its MVN rule. The WDC text matters less to them, because no 65832 program exists that needs 1 byte |
| D5 | Not correct while open | The same, plus: a hidden lock is hard to support on a forum |
| Cycle counts | leave | **Differ.** For machine owners this is near the top. Speed also |
| Missing in the ranking | - | No pins, no socket, no 5 V, slower than the $12 chip. This decides the sale more than D2 against D6 |

## 10. Must be true before money is spent
1. FB is a pure XCE, and the full tests and proofs have run on that version.
2. A bus unit with W65C816S pinout works in a real IIgs and in one home-built computer.
3. Real programs run without change: ProDOS 8, GS/OS, GNO/ME, the X16 ROM. **I found no such run on any design.**
4. It is clearly faster than a 14 MHz W65C816S, or it has a slow mode that is cycle-exact. Best: both.
5. One assembler and one C compiler support it, free, on the first day.
6. The name and the use of the WDC data sheet are cleared. "W65C832" is WDC's name.
7. People pay in advance for modules. I would want 200 paid orders before silicon is discussed [my estimate].

## 11. Strongest argument against this choice
**The FPGA module with D2 may have no buyers.** Old software does not use 32 bits. A 48 MHz 65816 core gives IIgs owners more speed today, and builders have a real chip for $12.
The people who care about a 65832 can load D1 on a board for the price of the board. The one thing that they cannot have today is **the chip**. So silicon for collectors could be the
only 65832 that sells, and for them D1 or D2 is not important. I still say no: such a chip sells one time, and an error in it stays.

## 12. Not confirmed
- WDC part prices: undated shop copies. The live Mouser pages did not answer. Octopart and Jameco refused (403). I did not go around it.
- Speed: short code, D1 only, no wait states, no real program. 80 MHz is a tool estimate, not a board run.
- [K] items: SNES CPU, C64 6510, illegal opcodes. The year 2026 of the AppleSqueezer post comes from the page footer only.
- lemon64, AtariAge, Reddit and 68kMLA were not read (closed, 403 or no result). No C64 or SNES forum voice is in section 8.
- Not checked: demand numbers of any kind. All "would pay" numbers are my estimate.
- Work folder eval/s7 deleted at the end. No repo change, no post, no process left.
