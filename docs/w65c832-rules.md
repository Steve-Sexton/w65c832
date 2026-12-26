# The CPU rules of this core

This page says what each instruction must do, mainly in the 65832 modes. The proof specification
([spec65832.v](../tangnano20k/formal/spec65832.v)) and the test benches use the rule numbers R1 to R25.

WDC never made the W65C832. The only source is the data sheet: WDC, *W65C832 data sheet*, March 1990, "PRELIMINARY"
([PDF](https://downloads.reactivemicro.com/Electronics/CPU/W65C832%20CPU%20Datasheet%20v2.0.pdf)). It does not answer
all questions. So each rule has a kind:

| Kind | Meaning |
|---|---|
| **Data sheet** | The data sheet says it. The section or table is given |
| **Project rule** | The data sheet does not say it. This project made a choice |
| **Data sheet says something else** | The core does not follow the data sheet here, on purpose |

All project choices are in one table: [Choices of this project](#choices-of-this-project).

The report [1-wdc.md](research/1-wdc.md) has its own numbers R1 to R72. They are not the numbers of this page.

## Words

| Word | Meaning |
|---|---|
| 6502 emulation | E16 = 1 and E8 = 1 |
| 65816 mode | E16 = 1 and E8 = 0 |
| 65832 mode | E16 = 0. The data sheet calls it "native mode" |
| A, X, Y | The 32 bit registers. A[15:0] is the "C" of the 65816, A[15:8] is "B" |
| S, D, PC | Stack pointer, direct register, program counter: 16 bits each |
| DBR, PBR | Data bank and program bank: 8 bits each |
| DL | The low byte of D |
| P | The flags N V M X D I Z C, bit 7 to bit 0 |

The bus has 24 address bits. Each address is a value modulo 2^24.

## Modes and register sizes

### R1 Register sizes

**Data sheet:** Table 1-1, 1.5, 1.8.

| E16 | E8 | M | X | A | X, Y | Mode |
|---|---|---|---|---|---|---|
| 0 | 1 | 0 | 0 | 32 | 32 | 65832 |
| 0 | 1 | 0 | 1 | 32 | 8 | 65832 |
| 0 | 1 | 1 | 0 | 8 | 32 | 65832 |
| 0 | 1 | 1 | 1 | 8 | 8 | 65832 |
| 0 | 0 | 0 | 0 | 16 | 32 | 65832 |
| 0 | 0 | 0 | 1 | 16 | 8 | 65832 |
| 0 | 0 | 1 | 0 | 8 | 32 | 65832 |
| 0 | 0 | 1 | 1 | 8 | 8 | 65832 |
| 1 | 0 | 0 or 1 | 0 or 1 | 16 or 8 | 16 or 8 | 65816 |
| 1 | 1 | 1 | 1 | 8 | 8 | 6502 emulation |

- A 65832 mode has no 16 bit X and Y.
- A 32 bit A needs E16 = 0, E8 = 1 and M = 0.

### R2 8 bit X and Y have high bytes of 0

**Data sheet:** 1.8. When X = 1, both registers are 8 bits wide and the high bytes are 0.

- **Project rule:** in this core this means bits 31:8.
- It is true for each way to set X = 1: SEP, PLP, RTI, XCE and XFE.

### R3 A short write to A keeps the bits above it

**Project rule.** The data sheet says it only for B at a mode change (8.11).

- An 8 bit write changes A[7:0]. A[31:8] stays.
- A 16 bit write changes A[15:0]. A[31:16] stays.
- TSC and TDC have their own rule (R17). XBA too (R19).

### R4 Writes to X and Y

**Project rule** for bits 31:16. It follows from R2 and R25.

| Size | Write | Bits above |
|---|---|---|
| 32 bits | 31:0 | None |
| 16 bits (65816 mode) | 15:0 | 0 (R25) |
| 8 bits | 7:0 | 0 (R2) |

## Operands and flags

### R5 Size, length and byte order of an operand

**Data sheet:** Table 1-1, 3.5.1, Table 3-2 note 3, Table 6-5.

| Instructions | Operand size |
|---|---|
| ORA AND EOR ADC STA LDA CMP SBC BIT TSB TRB STZ ASL ROL LSR ROR INC DEC | Size of A |
| LDX LDY STX STY CPX CPY | Size of X and Y |
| REP SEP, the second byte of WDM, BRK and COP | 1 byte |
| PEA PER BRL | 2 bytes |

- An immediate operand has 1, 2 or 4 bytes. So `lda #` has 5 bytes with a 32 bit A.
- An operand of 4 bytes is at EA, EA+1, EA+2 and EA+3. The low byte is at EA.

| Access | Order | Source |
|---|---|---|
| Reads and stores | Low byte first | Data sheet: "Byte 0", then "Bytes 1-3" |
| Read-modify-write, the write | High byte first | Data sheet: Table 6-5 rows 2b, 4b, 10b, 12b: "Bytes 3-1", then "Byte 0" |

**Project rule:** the 32 bit read-modify-write order is 3, 2, 1, 0. The table has one line for bytes 3 to 1.

### R6 Flags at the operand size

**Project rule** for 32 bits, decided by the project owner on 2026-12-04. It extends the 65816 rule. The data sheet says
only that the flags change with the ALU operation (1.3).

- N is the top bit of the result: bit 7, 15 or 31.
- Z is 1 when all bits of that size are 0.
- C is the carry out of the top bit. After CMP, CPX, CPY and SBC, C = 1 means no borrow.
- V is the signed overflow at that size.
- INX DEX INY DEY CPX CPY LDX LDY PLX PLY TAX TAY TXY TYX TSX use the size of X and Y.

### R7 Decimal mode

**Project rule** for 32 bits, decided by the project owner on 2026-12-04. The data sheet does not speak about 32 bit BCD.

- With D = 1, ADC and SBC use 2, 4 or 8 BCD digits. The rules are those of the 65816.
- C is the decimal carry.
- ADC takes V from the top digit before its decimal correction. SBC takes V from the binary subtraction.
- N and Z come from the result.
- An operand that is not valid BCD goes through the same steps, digit by digit.

### R8 BIT

**Data sheet:** Table 6-4 note 1, for 8 and 16 bits. **Project rule** for 32 bits, decided by the project owner on 2026-12-04.

- Z comes from A AND the operand.
- N and V are the top two bits of the operand: 7 and 6, 15 and 14, or 31 and 30.
- `bit #` changes only Z.

### R9 REP, SEP, PLP and RTI

**Data sheet:** Table 6-4, 8.9.3.1.

- They change only P. They never change E8 or E16.
- In 6502 emulation, M and X stay 1.
- A new M or X is active from the next instruction.
- For the I flag, see [R27](#r27-interrupt-requests).

## Addresses

### R10 Index in the address

**Data sheet:** 3.5, 3.5.7, 3.5.8, 3.5.12 to 3.5.14, 3.5.23.

| Mode | Address |
|---|---|
| a,X and a,Y | DBR:a + index |
| al,X | al + X |
| (d),Y | DBR:pointer + Y |
| [d],Y | 24 bit pointer + Y |
| (sr,S),Y | DBR:pointer + Y |

- The sum is a 24 bit value. It can go into the next bank.
- The index is used at its full size: 8, 16 or 32 bits. Bits 31:24 do not reach the bus.

### R11 Direct page and stack addresses stay in bank 0

**Data sheet:** 3.2, 3.3, 3.5.4, 3.5.10, 3.5.11, 3.5.22, 8.1, 8.2.

- d is D + d. d,X and d,Y are D + d + index. sr,S is S + sr. Each sum has 16 bits, so only index bits 15:0 count.
- Each byte of an operand is in bank 0. After 0x00FFFF comes 0x000000.
- The same is true for pointers in the direct page or on the stack, for PEI, and for pushes and pulls.
- 65832 and 65816 mode have no wrap inside a page.
- 6502 emulation with DL = 0: d,X, d,Y and (d,X) stay in the page of D. The 2 byte pointers of (d), (d),Y and (d,X) stay in it
  too. The pointers of [d], [d],Y and PEI can go into the next page.
- For (d,X) with DL not 0, see [R14](#r14-pointers).

### R12 Data addresses go into the next bank

**Data sheet:** 3.5 ("may span 64 KByte bank boundaries"), 8.3.

- For a, al, the modes of R10 and the target of a pointer: after DBR:0xFFFF comes (DBR + 1):0x0000.
- Section 8.3 has one sentence that says the opposite for the "W65C832". The next sentence agrees with this rule. We follow
  3.5 and the 65816.

### R13 The program bank does not change by itself

**Data sheet:** 3.4.

- PC has 16 bits and wraps inside the program bank. The operand bytes of an instruction wrap too.
- PBR changes only with JML, JSL, `jmp al`, RTL, RTI (not in 6502 emulation), BRK, COP, IRQ, NMI and reset.

### R14 Pointers

| Pointer | Read from | Kind |
|---|---|---|
| JMP (a), JML [a] | Bank 0 | Data sheet: 3.5.17, 8.10 |
| JMP (a,X), JSR (a,X) | PBR:(a + X), a 16 bit sum | Data sheet: 8.10, Table 6-5 rows 20a and 20b |
| (d,X) in 6502 emulation, DL not 0 | Bank 0. The high byte comes from the page of the low byte | Project rule |

- **Project rule**, decided by the project owner on 2026-12-04: with a 32 bit X, (a,X) uses X[15:0].
- The text of 3.5.20 says "Bank 0" for JMP (a,X). Its drawing, Table 6-5 and 8.10 say PBR.
- (d,X), example: D = 0x0001, d = 0xFE, X = 0. The low byte is at 0x00FF, the high byte is at 0x0000.
  Decided by the project owner on 2026-12-24, after two test suites for real chips
  ([report](research/12-judge2.md), check 2). SingleStepTests has a different result.

## Stack and transfers

### R15 Stack

**Data sheet:** 1.12, 3.5.21, 8.1, 8.12, Table 6-5 rows 21a to 21h.

- S has 16 bits. The stack is in bank 0.
- A push writes the high byte first. A pull reads the low byte first.

| Instruction | Bytes |
|---|---|
| PHA PLA | Size of A: 1, 2 or 4 |
| PHX PHY PLX PLY | Size of X and Y: 1, 2 or 4 |
| PHP PLP PHB PLB PHK | 1 |
| PHD PLD PEA PEI PER, JSR RTS | 2 |
| JSL RTL | 3 |
| BRK COP IRQ NMI RTI | 4, or 3 in 6502 emulation |

- PLA PLX PLY PLB PLD set N and Z at the size of the pull.
- **6502 emulation:** at the end of each instruction, S[15:8] = 0x01.
  - JSL, JSR (a,X), PEA, PEI, PER, PHD, PLD and RTL count S in 16 bits. They can use bytes outside page 1 (data sheet 8.1).
  - PLB does this too. **Project rule**, decided by the project owner on 2026-12-24: PLB is not in the list of 8.1, but
    snes-tests and SingleStepTests show it.
  - All other stack instructions and the interrupts stay in page 1.

### R16 Transfers between registers of different sizes

**Data sheet:** 8.21. The source gives all 32 bits. The size of the destination decides how many bits are stored, and sets
N and Z.

- TAX and TAY with a 32 bit X and Y copy A[31:0], also when A has 8 or 16 bits.
- TXA and TYA store at the size of A. With 8 bit X and Y, the bits above bit 7 come as 0 (R2).
- For X and Y in 65816 mode, see [R25](#r25-into-65816-mode).

### R17 TCS, TSC, TCD and TDC move 16 bits

**Data sheet:** 8.21, 8.22. The data sheet also calls them TAS, TSA, TAD and TDA.

- TCS and TCD take A[15:0]. In 6502 emulation, TCS sets S to 0x01:A[7:0].
- TCD, TSC and TDC set N and Z from the 16 bit value. TCS sets no flags.
- **Project rule**, decided by the project owner on 2026-12-03: with a 32 bit A, TSC and TDC set A[31:16] to 0. With an
  8 or 16 bit A, they write A[15:0] and keep A[31:16].

### R18 TXS and TSX

| Instruction | Case | Result | Kind |
|---|---|---|---|
| TSX | 16 or 32 bit X | X = S, with 0 above | Data sheet 8.21 |
| TSX | 8 bit X | X = S[7:0] | Data sheet 8.21 |
| TXS | 16 or 32 bit X | S = X[15:0] | Data sheet 1.12, 8.21 |
| TXS | 8 bit X, not 6502 emulation | S = 0x00:X[7:0] | 65816 rule, follows from R2 |
| TXS | 6502 emulation | S = 0x01:X[7:0] | Data sheet 1.12 |

TSX sets N and Z at the size of X. TXS sets no flags.

### R19 XBA

**Project rule** for 32 bits, decided by the project owner on 2026-12-04. Table 6-1 says only that B and A change places.

- A[7:0] and A[15:8] change places. A[31:16] stays.
- N and Z come from the new A[7:0], for each size of A.

## Block move

### R20 MVN and MVP

| Form | When | Bytes | Kind |
|---|---|---|---|
| Short | 32 bit X and Y (E16 = 0, X = 0) | 1: opcode | Data sheet: 3.5.24, Table 3-2 note 6, Table 6-5 note 18 |
| Long | 16 bit X and Y | 3: opcode, destination bank, source bank | Data sheet: 3.5.24 |
| Long | 8 bit X and Y in 65816 mode or 6502 emulation | 3 | Data sheet: 3.5.24, 8.9.3.2 |
| Long | 8 bit X and Y in a 65832 mode | 3 | **Data sheet says something else:** 1 byte in each native mode |

Why the last line differs: an 8 bit index cannot hold a full address. With 1 byte, a move could reach only 256 bytes in
bank 0. The project owner kept this rule on 2026-12-24.

| Item | Short form | Long form |
|---|---|---|
| Source | X[23:0] | source bank:X[15:0] |
| Destination | Y[23:0] | destination bank:Y[15:0] |
| Step of X and Y | All 32 bits, so a move can go into the next bank | 16 or 8 bits. The bank does not change |
| DBR | Does not change (project rule: there is no bank byte) | Becomes the destination bank (data sheet 8.19) |

- MVN adds 1 to X and Y for each byte. MVP subtracts 1. In 3.5.24 one "X" is a misprint for Y.
- The count is the number of bytes minus 1.
- **Project rule:** the count is A[31:0] only when A and X, Y all have 32 bits. In all other cases it is A[15:0], for each
  value of M, and A[31:16] stays.
- At the end the counter is 0xFFFF or 0xFFFFFFFF, as on the 65816. The drawing in 3.5.24 says "Decrement C (if greater than
  zero)", which gives 0.
- No flags change.
- An interrupt can come between two bytes. PC then points to the opcode, and the move goes on after RTI.

## Interrupts and jumps

### R21 BRK, COP, IRQ and NMI

**Data sheet:** Table 6-2, 8.12, 8.13.

| Mode | COP | BRK | NMI | IRQ |
|---|---|---|---|---|
| 65832 (E16 = 0, E8 = 0 or 1) | 0xFFD4 | 0xFFD6 | 0xFFDA | 0xFFDE |
| 65816 | 0xFFE4 | 0xFFE6 | 0xFFEA | 0xFFEE |
| 6502 emulation | 0xFFF4 | 0xFFFE | 0xFFFA | 0xFFFE |

1. Push PBR (not in 6502 emulation), then PC, then P. For BRK and COP, PC is the address of the opcode + 2. For IRQ and NMI,
   it is the address of the next instruction.
2. Set I = 1, D = 0 and PBR = 0.
3. Load PC from the vector in bank 0.

- In 6502 emulation, bit 4 of the pushed P is 1 for BRK and COP, and 0 for IRQ and NMI. Bit 5 is 1.
- RTI pulls P, PC and then PBR (not in 6502 emulation).
- **Project rule:** E8 and E16 are not saved. The data sheet has no place for them. RTI must run in the mode of the
  interrupt (8.12.3).
- **Data sheet says something else:** DBR does not change in any mode. Section 8.12.2 sets it to 0 in 6502 emulation.
- **Data sheet says something else:** there is no ABORT input. The ABORT vectors are not used.

### R22 Jumps and branches do not depend on the register sizes

**Data sheet:** 1.11, 3.5.15, 3.5.16, Table 6-5.

- A branch has an 8 bit signed offset. BRL and PER have 16 bits. They count from the next instruction and wrap inside the
  program bank.
- JSR and JSL push the address of their last byte. RTS and RTL add 1.

## Mode switches

### R23 XCE and XFE

| Bytes | Name | Action | Kind |
|---|---|---|---|
| `FB` | XCE | C and E8 change places. V and E16 do not change | Data sheet: 1.9, Tables 6-1, 6-3 and 6-4 |
| `42 FB` | XFE | C and E8 change places. V and E16 change places | Action: data sheet, Table 6-1 and Figure 1-5. Bytes: project rule |
| `42 xx` | WDM | No operation, 2 bytes | Data sheet: Tables 6-3 and 6-4 |

- All three work in all modes.
- The data sheet gives no opcode for XFE. Only opcode 42 is free: WDC keeps it for future processors (8.17).
- **Project rule**, decided by the project owner on 2026-12-24: XFE is `42 FB`, and `FB` is XCE in all modes.
- Section 1.9 names the XFE flags in a different order ("E8 and E16" with "Overflow and Carry"). We follow Table 6-1 and
  Figure 1-5.

The new mode comes from the flags before the instruction:

| C | V | After `42 FB` | After `FB`, E16 = 1 | After `FB`, E16 = 0 |
|---|---|---|---|---|
| 0 | 0 | 65832, E8 = 0 (A: 16 or 8 bits) | 65816 | 65832, E8 = 0 |
| 1 | 0 | 65832, E8 = 1 (A: 32 or 8 bits) | 6502 emulation | 65832, E8 = 1 |
| 0 | 1 | 65816 | 65816 | 65832, E8 = 0 |
| 1 | 1 | 6502 emulation | 6502 emulation | 65832, E8 = 1 |

Example, from 6502 emulation to a 65832 mode with 32 bit registers:

```
  sec
  clv
  .db 0x42, 0xfb    ; xfe: E8 = 1, E16 = 0
  rep #0x30         ; M = 0, X = 0
```

### R24 Into 6502 emulation

**Data sheet:** 8.11. When XCE or XFE gives E16 = E8 = 1:

- M = 1, X = 1, S[15:8] = 0x01 and the high bytes of X and Y = 0. In this core these are bits 31:8 (project rule, decided by
  the project owner on 2026-12-03).
- A[15:0], S[7:0], X[7:0] and Y[7:0] do not change.
- **Project rule**, decided by the project owner on 2026-12-04: A[31:16] does not change.
- D, DBR and PBR do not change.

### R25 Into 65816 mode

**Project rule**, decided by the project owner on 2026-12-24. When XCE or XFE gives E16 = 1 and E8 = 0:

- X[31:16] = 0 and Y[31:16] = 0. They stay 0 all the time in this mode.
- M, X, S, D, DBR, PBR and all of A do not change.
- With X = 0, bits 15:0 of X and Y do not change. With X = 1, bits 31:8 are 0 (R2).

Why: a 65816 has only 16 bits here. An interrupt handler for the 65816 saves only 16 bits.

## Reset, interrupt requests and the bus

The specification comments do not use these three numbers.

### R26 Reset

| Item | Value | Kind |
|---|---|---|
| E16, E8, M, X, I | 1 | Data sheet 2.13 |
| Flag D, register D, DBR, PBR | 0 | Data sheet 2.13 |
| S high byte, X and Y high bytes | 0x01, 0 | Data sheet 2.13 |
| S low byte | 0xFF | Project rule |
| A, X, Y, N, V, Z, C | 0 | Project rule |
| Start address | 0x4000, or 0xC000 when `button_program_select` is low | **Data sheet says something else:** the vector at 0xFFFC |

The core waits about 12000 CPU steps before it starts (project rule).

### R27 Interrupt requests

- IRQ is a level. NMI is an edge. NMI comes first (data sheet 2.6, 2.9, 8.20).
- **Project rule:** a change of I by CLI, SEI, PLP, REP or SEP counts one instruction later for IRQ. RTI, BRK, COP and an
  interrupt entry change it at once. This is the 6502 behavior.
- WAI waits for IRQ or NMI. If I = 1, an IRQ ends the wait and the next instruction runs (data sheet 8.14).
- After STP, only reset starts the CPU again (data sheet 8.15).

### R28 Bus accesses

**Data sheet says something else** for all lines of this table. The register results are the same.

| Item | Data sheet | This core |
|---|---|---|
| JSL | Pushes PBR before it reads the last operand byte (Table 6-5 row 3c) | Reads all operand bytes, then pushes |
| JSR (a,X) | Pushes before it reads the last operand byte and the pointer (row 20b) | Reads the operand and the pointer, then pushes |
| BRK, COP | Read the signature byte (row 21b) | Skip it, no read |
| Time | Own cycle table (Tables 3-2 and 6-5). `lda #` with 8 bits: 2 cycles | Own steps: 1 clock each, and 1 more for each byte of an I/O register or the SD card. `lda #` with 8 bits: 8 steps, 8 clocks from RAM or ROM |

A program sees the first two lines only if the stack is on top of the code or of the pointer.

## Choices of this project

"Silent" means: the data sheet does not say it. "Other" means: it says something else.

| # | Choice | Rule | Data sheet | Reason | Support |
|---|---|---|---|---|---|
| 1 | XFE is `42 FB`. `42` with another byte does nothing | R23 | Silent | 42 is the only free opcode. All 65816 opcodes stay | jdswain's core uses the same bytes. Empson proposed them in 2002 |
| 2 | XFE pairs C with E8 and V with E16 | R23 | Two readings | XCE already pairs C with E8 | Table 6-1 and Figure 1-5 against the word order in 1.9 |
| 3 | (d,X) pointer stays in its page in 6502 emulation, also when DL is not 0 | R14 | Silent | Two test suites for real chips want it | snes-tests and Acid800. SingleStepTests says no |
| 4 | PLB can leave page 1 in 6502 emulation | R15 | Not in the list of 8.1 | PLB is new on the 65816, as the others in the list | snes-tests and SingleStepTests |
| 5 | X, Y[31:16] = 0 in 65816 mode | R25 | Silent | A 65816 handler cannot save these bits | Our reasoning only |
| 6 | MVN, MVP: 3 bytes with 8 bit X, Y in a 65832 mode | R20 | **Other** | An 8 bit index cannot hold an address | None |
| 7 | MVN, MVP: 32 bit count only when A and X, Y have 32 bits | R20 | Silent | The 65816 uses A[15:0] for each value of M | None |
| 8 | 1 byte MVN, MVP keeps DBR | R20 | Silent | There is no bank byte to load | Follows from the length |
| 9 | An interrupt keeps DBR in 6502 emulation | R21 | **Other** (8.12.2) | The data sheet also promises 65816 compatibility. Table 8-1 item 14 names only PBR | SingleStepTests, for BRK and COP |
| 10 | Reset starts at 0x4000 or 0xC000 | R26 | **Other** (2.13) | The memory map has ROM at 0x4000. The vectors are on the SD card | Choice of the board design |
| 11 | S low = 0xFF; A, X, Y, N, V, Z, C = 0; a wait after reset | R26 | Silent | A program starts in a known state | None |
| 12 | TSC, TDC clear A[31:16] with a 32 bit A, else keep it | R17 | Silent | The destination has 32 bits, S and D have 16 | jdswain's core keeps the bits |
| 13 | A[31:16] is kept in all modes. TAX, TAY with 32 bit X, Y copy all of A | R3, R16, R24 | Silent for the keep. 8.21 agrees with the copy | B works this way on the 65816 | Section 8.21: "full 32-bit output from the source register" |
| 14 | BIT, XBA, decimal and its V at 32 bits; operands that are not BCD | R7, R8, R19 | Silent | The 16 bit rule, made longer | SingleStepTests has the 8 and 16 bit rules |
| 15 | 32 bit read-modify-write writes 3, 2, 1, 0 | R5 | "Bytes 3-1", then "Byte 0" | The table writes "3-1" for these writes and "1-3" for reads | SingleStepTests has the 16 bit order |
| 16 | 32 bit push 3, 2, 1, 0 and pull 0, 1, 2, 3. E8 and E16 are not saved | R15, R21 | Push and pull: Table 6-5 rows 21f and 21g. Not saved: silent | P has only 8 bits | The 16 bit push order is in SingleStepTests |
| 17 | CLI, SEI, PLP, REP, SEP change the IRQ mask one instruction later, RTI at once | R27 | Silent | 6502 behavior | No outside test |
| 18 | Operand bytes before the push; no signature read; own steps; no ABORT | R21, R28 | **Other** | The core is a state machine of its own | None. Only the bus shows the difference |

## How the rules are checked

- The proof shows that the core is equal to `spec65832.v` (MVN and MVP: `fv_move.v`). The bench `tb_65832` has a second model of the rules.
- Both were written from these rules. If a rule here is wrong, the proof and the bench do not find it.
- For 6502 emulation and 65816 mode, outside tests check the core too. For the 65832 modes there is no outside test.
- See [What "proved" and "tested" mean](testing.md#what-proved-and-tested-mean).
- SingleStepTests and snes-tests: see [Test data](testing.md#test-data). Acid800 was only read, not run
  ([report](research/12-judge2.md), check 2).
- jdswain's core and Empson's text: see the [report on other cores](research/3-implementations.md).
- The study behind the rules: [research/README.md](research/README.md).
