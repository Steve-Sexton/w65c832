# 1. What the W65C832 data sheet requires, and how the core compares

Source: W65C832 data sheet, March 1990, "PRELIMINARY" (cover stamp, PDF 3), 61 PDF pages. All pages were read as images.
Page numbers are PDF pages. Printed page = PDF page - 7.
Core: `src/w65c832.v` (D1). "line" = line in that file. rm = `src/reg_mode.v`, am = `src/addressing_mode.v`.

**Type:** E = explicit, I = implied, C = contradictory inside the data sheet, G = gap (missing).
**Core:** meets / MISS / choice (differs, and the repo documents it) / partly / n/a.
**Proof:** the verdicts come from reading the code. [S] = I also ran a small Icarus simulation of the core.

## 1. Short answer

- The core meets most explicit CPU rules: register sizes, addressing, flags, vectors, stack contents, transfers.
- It misses 8 explicit rules that a program can see: R20, R21, R22 (opcode FB), R40 (MVN/MVP length with 8 bit X/Y),
  R8 (reset vector), R27 (stack in emulation), R56 (DBR after an interrupt in emulation), R47 (write order of read-modify-write).
- It also has no ABORT input (R61), its own cycle counts (R70) and no chip pins (R72).
- The FB rule is the most serious one. It breaks an explicit table row and the promise of 65816 compatibility.
- The data sheet has no opcode for XFE. No design can agree with every sentence about XFE.

## 2. Compatibility promises (P2)

| # | Quote | Page | Type | Core |
|---|---|---|---|---|
| R1 | "total software compatibility with their 8-bit NMOS and 8-bit and 16-bit CMOS 6500-series predecessors" | 8 | E | MISS for 65816 because of FB (R21). 6502/65C02 mode: meets, except R27 |
| R2 | "Emulation mode allows complete hardware and software compatibility with W65C816 designs" | 8 | E | MISS (R21); hardware n/a |
| R3 | "In the Emulation mode, the W65C832 offers many advantages, including full software compatibility with 6502, W65C02 or W65C816 coding" | 9 | E | MISS (R21) |
| R4 | "A software switch determines whether the processor is in the 8-bit or 16-bit "emulation" mode, or in the native mode" | 8 | E | meets: all 3 mode groups can be reached |
| R5 | "all opcodes function in all modes of operation" (8.9.1) | 59 | E | partly: no opcode hangs, but XFE does not exist in 6502 emulation (line 1135) |

The promise has limits in the data sheet itself. Table 8-1 (PDF 56, 57) lists differences between 65816, 65C02 and NMOS 6502: decimal
flags, D after an interrupt, cycle counts, unused opcodes. So "total" does not include undocumented NMOS opcodes. My conclusion:
a documented 65816 instruction, such as XCE, must do the same thing in W65C816 emulation.

## 3. Requirements

### Reset
| # | Quote | Page | Type | Core |
|---|---|---|---|---|
| R6 | "D = 0000, DBR = 00, PBR = 00, SH = 01, XH = 00, YH = 00" (2.13) | 21 | E | meets, lines 652-658 |
| R7 | P: M = 1, X = 1, D = 0, I = 1, E16 = 1, E8 = 1; N, V, Z, C "not initialized" (2.13) | 21 | E | meets, lines 635-646 |
| R8 | "The Reset vector address is 00FFFC,D" (2.13); also Table 6-2 | 21, 39 | E | choice: starts at $4000 or $C000, lines 670-674; docs/architecture.md:24. An unchanged ROM does not start by itself |
| R9 | "STP and WAI instructions are cleared" (2.13) | 21 | E | meets, lines 625-630 |

### Modes and register sizes
| # | Quote | Page | Type | Core |
|---|---|---|---|---|
| R10 | Table 1-1: E16 = 0, E8 = 0: A 16/8, X,Y 32/8 | 17 | E | meets, rm:49-53 |
| R11 | Table 1-1: E16 = 0, E8 = 1: A 32/8, X,Y 32/8 | 17 | E | meets, rm:47-48, 53. (Native mode has no 16 bit X/Y) |
| R12 | Table 1-1: E16 = 1, E8 = 0: A 16/8, X,Y 16/8 "W65C816 Emulation" | 17 | E | meets, rm:43-44 |
| R13 | Table 1-1: E16 = 1, E8 = 1, M = 1, X = BRK: 8, 8 "W65C02 Emulation" | 17 | E | meets, rm:39-41 |
| R14 | "If the Index Select Bit (X) equals one, both registers will be 8 bits wide, and the high bytes if forced to zero" (1.8) | 10 | E | meets, lines 703-706 (bits 31:8) |
| R15 | "The M and X flags are always equal to one in the 8-bit Emulation mode" (1.9) | 10 | E | meets, lines 1147-1148, 1802, 1884, 1981 |
| R16 | "The REP and SEP instructions cannot modify the M and X bits when in the Emulation mode" (8.9.3.1) | 59 | E | meets, line 1802. "Emulation" = 6502 emulation only, see C7 |
| R17 | PLP, RTI, REP, SEP change N V M X D I Z C (Table 6-4) | 42 | E | meets, lines 1802-1803, 1884, 1981 |

### XCE, XFE and mode switches
| # | Quote | Page | Type | Core |
|---|---|---|---|---|
| R18 | "XCE Exchange Carry and Emulation E8" (Table 6-1) | 38 | E | meets for C and E8, lines 1131-1132 |
| R19 | "XFE Exchange Carry and Emulation E8 and Exchange Overflow and Emulation E16" (Table 6-1); Figure 1-5 draws E16 over V and E8 over C | 38, 17 | E | meets for the exchange, lines 1131-1138 |
| R20 | FB = "XCE i", 1 byte, 2 cycles (Table 6-3); XCE is in Table 6-4 as FB | 41, 42 | E | MISS: outside 6502 emulation, FB is not XCE |
| R21 | Table 6-4, row XCE: operation "C <-> E"; the only flag that changes is C ("E"). V has a dot = no change | 42 | E | MISS [S]: V and E16 also change when E8 and E16 are not both 1, lines 1135-1138 |
| R22 | "The Emulation (E8) mode select flag is selected by the Exchange Carry and Emulation Bits (XCE) instruction. The XFE instruction exchanges the Emulation (E8 and E16) mode select flags" (1.9): two different instructions | 10 | E | MISS: one opcode, the mode decides. No XFE in 6502 emulation, no XCE elsewhere |
| R23 | Opcode of XFE | - | G | choice: FB, README.md:155-157 |
| R24 | "When switching from the Native mode to the Emulation mode, the X and M bits of the Status Register are set high (logic 1), the high byte of the Stack is set to 01, and the high bytes of the X and Y Index Registers are set to 00" (8.11) | 59 | E | meets, lines 1146-1152 |
| R25 | "the low byte of the S, X and Y Registers and the low and high byte of the Accumulator (A and B) are not affected by a mode change" (8.11) | 59 | E | meets, lines 1140-1152. A[31:16]: gap G3, the core keeps it |

Facts from the simulation of FB in the core [S]:
- `clc, xce, clc, xce` from reset ends in E16 = 0, E8 = 0 (65832 native). A 65816 stays in 65816 native mode.
  So `clc, xce` is safe only as the first switch from 6502 emulation. The common brief lists only the `sec, xce` case.
- `clc, xce, sec, xce` ends in E16 = 0, E8 = 1 (65832, 32 bit A when M = 0). A 65816 goes back to 6502 emulation.
- FB in 65816 mode always leaves V = 1 (the old E16).

### Direct page and stack
| # | Quote | Page | Type | Core |
|---|---|---|---|---|
| R26 | "The effective address generated by Direct, Direct,X and Direct,Y addressing modes is always in Bank 0" (3.3); same 3.5.4, 3.5.10, 3.5.11 | 23, 24, 26 | E | meets, lines 1332, 1350-1354, 589-595 |
| R27 | "In the Emulation mode, the Stack address range is 000100 to 0001FF. The following opcodes and addressing modes will increment or decrement beyond this range ...: JSL; JSR(a,x); PEA, PEI, PER, PHD, PLD, RTL; d, s; (d,s), y" (8.1) | 57 | E | choice for the opcodes: PEA with S = $0100 writes $0100 and $01FF, WDC $0100 and $00FF [S], lines 230-231; docs/testing.md:97. d,s and (d,s),y: meets, lines 1218, 1339 |
| R28 | "During the Emulation mode, the Stack Pointer high-order byte (SH) is always equal to one" (1.12) | 11 | E | meets, lines 230-231, 985, 1093 |
| R29 | "The Stack may use memory from 000000 to 00FFFF. The effective address of Stack and Stack Relative addressing modes will be always be within this range" (3.2) | 23 | E | meets, lines 1218, 1339, 1818, 1850 |
| R30 | "When in the Emulation mode, the direct addressing range is 000000 to 0000FF, except for [Direct] and [Direct],Y addressing modes and the PEI instruction which will increment from 0000FE or 0000FF into the Stack area" (8.2.1); DH not 0: 00DH00 to 00DHFF (8.2.2) | 57, 58 | E | meets, lines 1210, 1239-1243, 1349, 1961 |
| R31 | "When in the Emulation mode and DL in not equal to zero, the direct addressing range is 000000 to 00FFFF" (8.2.3) | 58 | E | meets, no page wrap. This supports the core in the 13 "disputed" tests (docs/testing.md:100) |

### Other addressing
| # | Quote | Page | Type | Core |
|---|---|---|---|---|
| R32 | "The Data Address space is contiguous throughout the 16 MByte address space. Words, arrays, records, or any data structures may span 64 KByte bank boundaries" (3.5) | 23 | E | meets, lines 589-595, 1196, 1306, 1357-1361 |
| R33 | "In native mode this creates 32-bit effective addresses" for a,x; a,y; al,x; (d),y; [d],y; (d,s),y, "although only 24 bits (16MBytes) of address space are available on the standard product" (3, 3.5.x) | 23, 25, 26, 28 | E | meets with 24 bits, lines 1273, 1360 (32 bit index is added) |
| R34 | (d,x), d,x and d,y: sum with X or Y, 16 bit address in bank 0 (3.5.9 - 3.5.11) | 25, 26 | E | meets, lines 1210-1216, 1354 |
| R35 | JMP (a), JML (a): "pointer in Bank 0"; JMP (a,x), JSR (a,x) "use the Program Bank" (3.5.17, 8.10) | 27, 59 | E, C4 | meets, line 2194 |
| R36 | "The Program Bank register is not affected by ... incrementing the Program Counter from FFFF" (3.4) | 23 | E | meets, 16 bit pc, lines 148-155, 589-595 |
| R37 | Branch and BRL/PER offsets are signed 8 and 16 bit, from the next instruction (3.5.15, 3.5.16) | 27 | E | meets, lines 1779, 1786, 1947 |

### Instruction length, MVN and MVP
| # | Quote | Page | Type | Core |
|---|---|---|---|---|
| R38 | Immediate: "the second byte in 8-bit mode, second and third bytes when in the 16-bit mode, or 2nd thru 5th bytes in 32-bit mode" (3.5.1) | 24 | E | meets, lines 881-893, 911, 1031 |
| R39 | "In W65C832 native mode this X Index Register contains the entire source address and the X Index Register contains the entire destination address; therefore, the instruction is shorter by two bytes and two cycles per byte moved" (3.5.24) | 29 | E, C3 | meets with 32 bit X/Y, line 2003 (Y = destination) |
| R40 | Same rule, no condition on X: "For W65C832 native mode, subtract 2 cycles and 2 bytes" (Table 3-2 note 6); "Subtract 2 bytes and 2 cycles when in W65C832 Native mode for MVN and MVP" (Table 6-5 note 18) | 31, 51 | E | MISS with 8 bit X/Y in native mode: 3 bytes [S], lines 2003-2010, README.md:463 |
| R41 | 3 bytes: opcode, dstbnk, srcbnk; "The second byte of the block move instructions is also loaded into the Data Bank Register" (3.5.24, 8.19) | 29, 61 | E | meets for the 3 byte form, lines 2020-2031. 1 byte form: DBR stays (G4) |
| R42 | "The Accumulator contains one less than the number of bytes to move. When the Accumulator is zero it will move one byte" (3.5.24) | 29 | E | meets, lines 2105-2125 |
| R43 | MVN "x,y Increment", MVP "x,y Decrement" (Table 6-5) | 50, 51 | E | meets, lines 2073-2098 |
| R44 | Emulation: MVP and MVN "can only move data within the memory range 0000 (Source Bank) to 00FF (Destination Bank)" (8.9.3.2) | 59 | E | meets, lines 2001, 2041, 2057, 2074-2081 |
| R45 | PEA 3, PEI 2, PER 3 bytes, always push 2 bytes; PHD, PLD 2; PHB, PHK, PLB, PHP, PLP 1 (Tables 6-3, 6-4, 6-5) | 41, 42, 49, 50 | E | meets, lines 801-814, 946-953, 1085, 767 |

### Data, flags and transfers
| # | Quote | Page | Type | Core |
|---|---|---|---|---|
| R46 | N, V, Z, C per Table 6-4. BIT: "Bit immediate N and V flags not affected. When M = 0, M15 -> N and M14 -> V" | 42 | E | meets, lines 1405-1410, 1485-1489, 1606-1698, 1922-1926. 32 bit BIT: gap G7 |
| R47 | Read-modify-write writes "Bytes 3-1", then "Byte 0" (Table 6-5, 2b, 4b, 10b, 12b): the high byte first | 44, 45, 46, 47 | E | MISS [S]: low byte first, lines 1727-1753. RAM result is the same, only I/O can see it. Not in README or docs. `formal/spec65832.v:419` has the same order, so the proof cannot find it |
| R48 | "The destination register size will determine the number of bits actually stored in the destination register and the values stored in the processor Status Register" (8.21) | 61 | E | meets, lines 961-962, 771-775, 993, 1123-1125 with 1606-1698 |
| R49 | "The following are always 16-bit transfers, regardless of the accumulator size: TAS;TSA;TAD;TDA" (8.21) | 61 | E | meets, lines 1092-1121. Upper 16 bits with 32 bit A: G5 |
| R50 | "When in the W65C02 Emulation mode, a 01 is forced into the high byte of the 16-bit stack pointer. When in the Native mode or W65C816 Emulation mode, the A Accumulator is transferred to the 16-bit stack pointer" (8.22) | 61 | E | meets, lines 984-989, 1093 |
| R51 | "N,V, and Z flags valid in decimal mode. D=0 after reset/interrupt" (Table 8-1, 5) | 56 | E | meets, lines 538, 642, 1522-1539, 1635-1639 |
| R52 | WDM: "NO OPERATION (RESERVED)" (Table 6-4), 2 bytes (Table 6-3); "will be used on future microprocessors" (8.17) | 42, 41, 60 | E | meets, line 945 |

### Interrupts, WAI, STP
| # | Quote | Page | Type | Core |
|---|---|---|---|---|
| R53 | Table 6-2: 8 bit FFFE, FFFA, FFF4; 16 bit FFEE, FFEA, FFE6, FFE4; native FFDE, FFDA, FFD6, FFD4 | 39 | E, C5 | meets, lines 523-533, 718-720, 745, 935 |
| R54 | "When an interrupt is executed, D=0 and I=1 in Status Register P" (Table 6-2 text, 8.13) | 39, 60 | E | meets, lines 536-538 |
| R55 | "In the Native mode, previous PBR contents is automatically saved on Stack"; order PBR, PCH, PCL, P (8.12.1, Table 6-5 21a, b) | 60, 48, 49 | E | meets, lines 526-533, 1814-1830 |
| R56 | "In the Emulation mode, the PBR and DBR registers are cleared to 00 when a hardware interrupt, BRK or COP is executed" (8.12.2); also 8.4.1.3 | 60, 58 | E | MISS [S]: only PBR is cleared, line 539. See C6: I recommend no change |
| R57 | "BRK bit 4 equals "0" in Emulation mode" for hardware interrupts (Table 6-5 note 11); native: X on the stack always (Table 8-1, 7) | 51, 56 | E | meets, lines 526-531 |
| R58 | BRK and COP have 2 bytes (signature) (Table 6-5 21b) | 49 | E | meets, lines 527, 531, 535 |
| R59 | RTI pulls PBR only outside 6502 emulation (Table 8-1, 8); "should always be executed from the same "mode" which originally generated the interrupt" (8.12.3) | 56, 60 | E | meets, lines 756, 1973-1993 |
| R60 | IRQ is a level, NMI is an edge (2.6, 2.9); priority RES, ABORT, NMI, IRQ (8.20) | 20, 61 | E | meets, lines 607-616, 717-720 (inputs are active high). iceFUN build: inputs tied to 0, line 73 |
| R61 | ABORT input, vectors FFF8, FFE8, FFD8; the aborted opcode is the return address (2.1, Table 6-2) | 19, 39 | E | choice: no input, line 522, README.md:512 |
| R62 | A block move fetches the opcode again for each byte (Table 6-5, 24a, b) | 50, 51 | I | meets: an interrupt is taken between bytes, then RTI continues, lines 2109-2112, 2119-2121 |
| R63 | "When the Status Register I flag is set (IRQ- disabled), the IRQ- interrupt will cause the next instruction ... to be executed without going to the IRQ- interrupt handler" (8.14) | 60 | E | meets, lines 1065-1068 |
| R64 | After STP "the RES- signal is the only input which can restart the processor" (8.15) | 60 | E | meets, lines 1126-1128, 1157, 2235-2246 |

### Cycles and pins
| # | Quote | Page | Type | Core |
|---|---|---|---|---|
| R70 | Cycle counts (Tables 3-2, 6-3, 6-5), for example LDA # = 2 cycles | 31, 41, 44-51 | E | choice: own state machine, 8 CPU steps for an 8 bit LDA # (counted in the code); docs/testing.md:140 |
| R71 | JSL and JSR (a,x) push before they fetch the last operand byte (Table 6-5 3c, 20b) | 45, 48 | E | MISS: fetches all bytes first, lines 936-943, 1934, 2215-2219. Visible only if the stack lies over the code |
| R72 | Pins E8/E16, M/X, ML, VP, VDA, VPA, RDY, BE (section 2) | 19-22 | E | n/a for a system on one FPGA. There are no such outputs |

## 4. Contradictions, and the best reading

| # | Contradiction | Best reading and reason |
|---|---|---|
| C1 | XFE pairs. 1.9 (PDF 10) says "(E8 and E16) ... with the Overflow and Carry Flags": in this order E8 goes with V. Table 6-1 (PDF 38) and Figure 1-5 (PDF 17): C with E8, V with E16 | C with E8, V with E16. Two exact sources against a loose word order. XCE already uses C with E8 |
| C2 | XFE is in Table 6-1 but not in Tables 6-3, 6-4, 6-5. "91 instructions using 255 opcodes" (PDF 8). I counted 90 names in Table 6-1; SEC, SED and SEI are not in it. 93 names - WDM - XFE = 91. So XFE was not counted, and the 256th opcode is WDM | WDC had not chosen an opcode. The only opcode that is not used is 42. The data sheet does not say that XFE is 42. That is a conclusion |
| C3 | 3.5.24 calls X the source and also the destination | Typing error. Y is the destination (Table 6-5 "y=Destination") |
| C4 | JMP (a,x): the text of 3.5.20 (PDF 28) says "pointer in Bank 0". Its drawing, Table 6-5 20a (PDF 48) and 8.10 (PDF 59) say PBR | PBR: three against one, and 65816 rule |
| C5 | IRQ and ABORT "(Native mode)" = 00FFEE, 00FFE8 (2.6, 2.1). Table 6-2: FFDE, FFD8 | Table 6-2. 2.9 (NMI) has all 3 modes and agrees with the table. 2.1 and 2.6 are old 65816 text |
| C6 | 8.12.2 and 8.4.1.3 clear DBR in emulation. Table 8-1 item 14 says only "PBR=00 after reset or interrupts". R1 and R2 want 65816 behavior | Keep DBR. The core agrees with SingleStepTests, which compare DBR (`sst_main.cpp`, 0 fail). Not confirmed on a real chip |
| C7 | "Emulation mode" sometimes means both emulation modes, sometimes only the 8 bit one (8.1, 8.2, 8.9.3, 8.11) | Only 6502 emulation (E16 = E8 = 1), unless 65816 is named. Table 1-1 has M = 0 and X = 0 in W65C816 emulation, so REP must work there |
| C8 | 8.3 (PDF 58): the W65C832 wraps at FFFF, and the next sentence says it carries to ZZ+1. 3.5.12 calls the sum "the low-order 16-bits" | Carry into the next bank. 3.5 "contiguous" and 32 bit addresses need it. The first "W65C832" was probably "W65C802" |
| C9 | 3.5.8: the text says a 24 bit pointer, the drawing also adds DBR | No DBR. Table 6-5 item 8 (PDF 46) uses AAB |
| C10 | 3.4: only RTI, RTL, JML, JSL and JMP al change PBR. 8.12 clears it for interrupts | Both. 3.4 forgets the interrupts |
| C11 | MVN/MVP: "Decrement C (if greater than zero)" (PDF 29) gives C = 0 at the end. The 65816 ends with FFFF | FFFF, as on the 65816 (R1). The core does this [S] |
| C12 | Cycles: BRL 3 (Tables 3-2, 6-3), 4 (Table 6-5). JSR (a,x) 6 and 8. JSL 8 and "7 cycles". 32 bit RMW: Table 3-2 notes 3 + 5 give 15, Table 6-5 gives 12 | Table 6-5: it lists each cycle. Exact cycles are not a fair test for a core |
| C13 | 8.19 has no exception for DBR, but the 1 byte MVN has no bank byte | The rule cannot apply, so DBR stays |

## 5. Gaps, and the best reading

| # | Not in the data sheet | Best reading | Core |
|---|---|---|---|
| G1 | Opcode of XFE | 42 with a second byte. Table 8-1 item 13 (PDF 57): WDM "will be used in future systems. The W65C816 performs a no-operation". It breaks no used opcode. It does change "NO OPERATION (RESERVED)" | FB |
| G2 | MVN/MVP in native mode with 8 bit X/Y | 1 byte. The rule stands three times and names only the mode. X and Y are then 000000-0000FF, which is "the entire address" because the high bytes are 0 (R14). The length depends only on E16. Weak point: it is not useful. 3 bytes is useful, but it is against the text | 3 bytes |
| G3 | A[31:16], X[31:16], Y[31:16] after a change to a 16 bit size | Keep, as B is kept with M = 1. A program must not expect a value | keeps |
| G4 | DBR after a 1 byte MVN | No change (C13) | no change |
| G5 | TSC and TDC with 32 bit A: what is in A[31:16]? | 0. Figure 1-2 (PDF 14) draws D and S with 0 in the upper half. "Always 16-bit" could also mean "keep" | 0 [S] |
| G6 | Count size of MVN with 32 bit A | "Accumulator" at its size: 32 bits. The figure says "C" | 32 only if X/Y are also 32 bit, else 16 |
| G7 | BIT with 32 bit M, XBA with 32 bit A, 32 bit decimal | Bits 31, 30; exchange of A[7:0] and A[15:8]; 8 digits | as written here |
| G8 | E8 and E16 are not saved by an interrupt. P has 8 bits. The vector tells the mode group, but in native mode it does not tell E8, so a handler does not know if PHA with M = 0 pushes 2 or 4 bytes | The handler reads E8 with XCE (twice). This needs an XCE that does not touch V and E16. With FB = XFE the handler must also restore V and E16 | not solved |
| G9 | Mode after XCE in native mode | XCE only toggles E8 = 16 or 32 bit A. XFE is the only way to change E16 | FB always moves V into E16 |
| G10 | Delay of CLI/SEI, value of S low after reset | 65816 behavior; free | 1 instruction later, line 731; $FF |

## 6. Effect on the designs (rules only, no implementation was judged)

| Design | P1 WDC conformance | P2 promise of compatibility |
|---|---|---|
| D1 | bad: breaks R20, R21, R22 (explicit) and R40 | bad: `sec, xce` and a second `clc, xce` leave 65816 mode when V = 0 |
| D2 | acceptable: XCE is exact, XFE is on the reserved opcode; R40 stays broken with 8 bit X/Y | good: FB, EB and all used opcodes are as on the 65816 |
| D3 | bad: breaks R39 and R40 in all native modes | good: the MVN rule is only for native mode |
| D4 | bad: EB is XBA in 4 tables (PDF 38, 41, 42, 45). Its pairs follow 1.9 but not Table 6-1 | bad: 65816 programs with XBA fail |
| D5 | acceptable: locked = exact XCE, but no XFE; unlocked = D1. The lock is not in the data sheet | good while locked, bad when unlocked |
| D6 = D2 + MVN/MVP 1 byte in all E16 = 0 modes | good: agrees with R18-R22, R39, R40. Only "WDM = no operation" changes | good, as D2 |

Best for P1 and P2: **D6 as defined here, then D2.** Both change the user's decision of 2026-12-04 to keep FB as XFE.
R40 matters less than the FB rule: it is only for native mode with 8 bit X/Y, where a block move can reach only 256 bytes.

Other changes to consider, in order of value:
1. R47: write the high byte first in read-modify-write. It is a real WDC rule. `formal/spec65832.v` must change too.
2. R27: let the listed opcodes leave page 1 in emulation. WDC asks for it, and the "STACK" rule of the tests would go away.
3. R8: read the reset vector. The memory map makes this a board choice.
4. R56: no change (C6).

## 7. Not confirmed

- No chip exists, so no reading in sections 4 and 5 can be checked on hardware.
- That real 65816 chips keep DBR on an interrupt in emulation (C6): only the test vectors say so. I did not check that they include BRK with DBR not 0.
- That WDC planned 42 for XFE. The data sheet only calls 42 reserved.
- Cycle counts of the core were not measured. The 8 steps in R70 come from the code.
- R71 comes from the code only, not from a simulation.
