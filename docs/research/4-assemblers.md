# 4. Assemblers and debuggers (P5)

Status: ready.
Date checked: 2026-12-24. Research only. Source read at: naken_asm `ab593fc` (upstream) and `247c237` (local copy),
jdswain/65Tools `da92472`, dragon-fly-65 `a8db894`, w65c832-ts `0c480d0`, Verilog65C816 `75b6b2d`, 65C832-emu
`b220afd`, dev65 `8d498b8`, cc65 `568b49d`, wla-dx `a8880e7`, asar `5fd539c`, merlin32 `1913598`, bass `c3962ec`.

## Answer

- For tools, **D3 is best** (XFE = `42 FB`, MVN/MVP always 3 bytes). `65Tools` already builds and runs exactly this.
- **D2** is second. **D1 and D5** are workable. Their problem is the MVN length, not FB. **D4** is worst.
- D3 changes the user's decision of 2026-12-04 (FB = XFE). I studied tools only, not WDC conformance.
- I found no better design (D6) for tools. A rule where the length never depends on CPU state is the best a tool can get.

## A. Assemblers with W65C832 support (facts)

| Tool | 32 bit immediate | How the size is set | XFE | MVN/MVP | Disassembler / debugger |
|---|---|---|---|---|---|
| naken_asm `.65832` | `.l` only | suffix `.b .w .l`; no tracking | none | 3 bytes; bare gives `54 00 00` | listing, naken_util, weak simulator (B) |
| 65Tools `as` (Linux, needs the `oc` compiler) | `.l`, or `longa=32` | `longa` / `longi` = off, on, 32 | `42 FB` (`as/src/ASC.Mod:480`) | operands required, 3 bytes (`ASG.Mod:502`) | `em16 -c832` emulator, `-t` trace; decodes `42 FB` (`EmCore.Mod:415`) |
| dev65 As65 (Java) | yes | `.LONGA/.LONGI` 8/16, `.WIDEA/.WIDEI` 8/32 (`As65.java:336-450`) | none | 3 bytes, written `mvn dst,src` | none found (assembler and linker) |
| dragon-fly-65 `.65832` | yes | `.a8 .a16 .a32 .i8 .i16 .i32`; tracks REP/SEP | **not in the assembler table**; emulator has `EB` = XFE | `mvn src,dst`, 3 bytes | emulator; monitor `A`/`D` covers a subset, not XFE |
| w65c832-ts, 65C832-emu | no assembler | - | ts: `EB`; emu: none (XBA, XCE) | - | emulators only |

Notes:
- dev65: `.WIDEI ?` sets the A width, not the index width (`As65.java`, WIDEI block). Looks like a bug.
- dragon-fly: REP sets 32 bit in `.65832` also when the CPU is in a 16 bit mode (`assembler.ts:930-936`).
- dragon-fly `docs/milestones.md:264` says XFE can be assembled; `docs/opcode-matrix.md:59` says it cannot. The source agrees with the matrix.
- benjcooley/m65832 is a different CPU, not the W65C832.

## B. naken_asm gaps for the W65C832

Tests run with `TangNano9K/w65c832/tools/bin/naken_asm.exe`, source `.65832`, `.org 0x1000`.

| # | Test | Result | Gap |
|---|---|---|---|
| 1 | `lda #0x12` | `a9 12 00` | Always 16 bit. No `.a8`, `.longa`, `.i16`, `mx` (all "Unknown directive"). |
| 2 | `lda #0x12345678` | error "16-bit constant out of range" | Needs `.l`. |
| 3 | `rep.l #0x30` | `c2 30 00 00 00` | No error. Fixed 8 bit opcodes accept `.l`. |
| 4 | `lda.l #0x100000000` | `a9 00 00 00 00` | Silent cut to 32 bits. |
| 5 | `lda.l #0x12345678` listing | `a9 78 56 34 12  lda #0x5678` | Listing text is wrong for 32 bit. |
| 6 | `lda.b #0x12` listing | `a9 12  lda #0x0012` | Disassembler reads 2 bytes for every `A9`. |
| 7 | `mvn` | `54 00 00`, no error | Wrong for the 1 byte form. |
| 8 | `mvn 1` | `54 01 00`, no error | Missing operand not reported. |
| 9 | `xfe` | unknown instruction | No name. |
| 10 | `wdm 0xfb`, `wdm #0xfb` | error, also in `.65816` | **Only bare `wdm`.** `42 FB` needs `.db 0x42, 0xfb`. |
| 11 | `brk #5`, `cop 5`, `pea #0x1234` | errors | 65816 forms missing (`cop #5` works). |
| 12 | `jsr L` with L at 0x12000 | error, asks for `jml/jsl` or `.l` | Correct. `lda.l L` works. |
| 13 | `.db .dw .dc32 .dd .dq .dl`, `.equ`, `lda.l #label` | correct bytes | No gap. |
| 14 | `lda.w`, `lda.l`, `<`, `!`, `>`, `[dp],y`, `(sr,s),y`, `jmp [a]`, `jsl` | correct bytes | No gap. |

From source only (not run):
- Disassembler: `disasm/65816.cpp` ignores `flags`. Immediate length comes from the table (`A9`, `A2`, `A0`, `89` are
  always 2 operand bytes, `table/65816.cpp:257-291`). So it loses sync after an 8 bit or 32 bit immediate.
- Disassembler: `42` is 1 byte (`table/65816.cpp:182`). `42 FB` shows as `wdm` then `xce`. Sync is kept, text is wrong.
- Simulator (`simulate/65816.cpp`): it is an 8 bit 6502 simulator. No M, X, E, E8, E16 state. No REP, SEP, XCE, XBA,
  MVN, long or stack relative. An opcode with no `case` does nothing and gives no error. It is not usable for any design.
- `naken_util` accepts CPU names from the CPU list, so `-65832` probably works. Not in the help text. Not run.
- Upstream `ab593fc` has no `65832` test file under `tests/`.
- The patch `naken_65832_mvn_xfe.patch` fits D1 and D5. For D2 it must emit `42 FB` for `xfe`. For D3 it must also
  lose the 1 byte bare `mvn` part (keep only the error for a missing operand).

**Version trap (fact).** The local `naken_asm.exe` writes `mvn 0x12,0x34` as `54 34 12` (correct, destination first).
The local source next to it (`247c237`) has `num = src + (dst << 8)`, the old wrong order. Upstream fixed this in
`ab593fc` (issue #148). So the `.exe` was not built from that source. A rebuild from that folder brings the bug back.
`tangnano20k/README.md:13` already asks for `ab593fc` or newer.

## C. 65816 assemblers without 65832 support

| Tool | Size of A and X/Y immediates | Follows REP/SEP | `42 FB` | MVN operand order | Proof |
|---|---|---|---|---|---|
| ca65 | `.a8 .a16 .i8 .i16` | with `.smart` (off by default) | `wdm #$fb` | `src,dst` | `cc65/src/ca65/instr.c` PutBlockMove, PutREP |
| 64tass | `.as .al .xs .xl` | with `.autsiz` | not checked | `#src,#dst` | tass64.sourceforge.net manual |
| WDC WDC816AS | `LONGA`, `LONGI` | not found | WDM is listed | manual has both `src,dst` and `DST,SRC` | Assembler_Linker.pdf v3.49; CHIP has no 65832 |
| asar | suffix `.b .w .l`, else guessed | no | `WDM #$FB` | `dst,src` | `asar/src/asar/arch-65816.cpp:165-175`, docs |
| WLA-DX | `.ACCU`, `.INDEX`, `.B .W` | yes | `WDM $FB` | `src,dst` | `doc/asmdiv.rst`, `i65816.c:730`, `decode.c:4895` |
| Merlin 32 | `MX` | yes (REP, SEP) | `WDM #$FB` | `src,dst` | `a65816_Line.c:2062`, `a65816_Code.c:2023` |
| bass | `*08` / `*16` in the table | no | `wdm #$fb` | own form `mvn a=b`, bytes in written order | `data/architectures/wdc65816.arch` |
| vasm (6502 module, `-816`) | `a8 a16 x8 x16`, `longa/longi` | not checked | not checked | 24 bit address or `#bank` | vasm manual section 26 |
| ORCA/M | `LONGA/LONGI` (from memory) | not checked | not checked | not checked | **not confirmed**: no manual found |

- None of these has a 32 bit register size. A search for `65832` in the cc65, wla-dx, asar, merlin32 and bass source
  found nothing. 64tass and WDC list their CPUs without it.
- With macros, every design is easy to add. One macro per instruction:

| Need | D1 / D5 | D2 | D3 | D4 |
|---|---|---|---|---|
| XFE | write `xce` | `.byte $42,$FB` or `wdm` | same as D2 | write `xba` (bad name) |
| 32 bit immediate | `.byte $A9` + 4 byte data | same | same | same |
| MVN, 32 bit X/Y | `.byte $54` | `.byte $54` | normal `mvn` | design of its own |

- Macro cost for 32 bit immediates is the same in all designs: about 14 opcodes (ORA AND EOR ADC BIT LDA CMP SBC, LDX
  LDY CPX CPY, and similar). It does not separate the designs.
- **Risk in all designs:** `.smart`, `.autsiz`, WLA and Merlin tracking think REP #$20 means 16 bit. In 65832 code it
  can mean 32 bit. Switch tracking off and use macros.
- MVN operand order differs between tools (asar, As65, bass write destination first). This is true for every design.

## D. Instruction length

Assembler (all designs): it cannot know the CPU mode. The programmer states the size (suffix or directive).

| What | How an assembler decides | How a disassembler or debugger decides |
|---|---|---|
| Immediate, all designs | suffix or directive | must know M, X, E16, E8. A static tool guesses from REP/SEP. A live debugger must read E8/E16, which are not in P. |
| MVN D1, D5 | programmer writes operands (3 bytes) or none (1 byte) | must know the X width. Static guess can be wrong. |
| MVN D3 | always 3 bytes | always 3 bytes. Old tools are right. |
| XFE D1, D5 | `FB`, any name | 1 byte, always in sync. Text `xce`/`xfe` depends on the mode. |
| XFE D2, D3 | `42 FB` | 2 bytes, fixed meaning. Old 65816 tools show `wdm $FB`, in sync. naken_asm shows `wdm` + `xce`. |
| XFE D4 | `EB` | 1 byte, but every 65816 tool shows `xba`, which is a different instruction. |

- **A D1 hazard (conclusion).** The assembler cannot check the MVN form. With 32 bit X/Y, `mvn 0,0` gives 3 bytes, the
  CPU reads 1, then runs `00` = BRK. With 16 bit X/Y, a bare `mvn` makes the CPU eat the next 2 bytes. D3 removes both.
- **Is `42 FB` easier for old tools than a shared `FB`?** For sync, no: both are fine. For meaning, yes: `wdm $FB` is
  clearly XFE, and `xce` stays pure XCE. In writing, `FB` is easier, because `xce` works in every tool. `wdm $FB` does
  not work in naken_asm today (test 10). So "`wdm $FB` in every 65816 tool" is **not true**.

## E. Scores (P5 only)

| Design | Score | Reason |
|---|---|---|
| D1 | acceptable | `xce` works everywhere; MVN length depends on hidden state. |
| D2 | acceptable | XFE has one clear meaning and `65Tools` has it; MVN problem stays. |
| D3 | **good** | No mode-dependent MVN; `65Tools` `as` and `em16` support it now. |
| D4 | bad | `EB` is XBA in every tool, also in dragon-fly's own assembler. |
| D5 | acceptable | Same as D1 for tools; the enable step changes nothing for them. |
| D6 | - | Nothing better than D3 found for tools. |

For the "8 bit X/Y in 65832 native mode" rule: "1 byte" (literal WDC) and "3 bytes" (D1) both depend on state. Tools
are equal. Only "always 3 bytes" helps them.

## Not confirmed

- I did not build or run any tool except the local `naken_asm.exe`. `65Tools`, As65, dragon-fly and the 65816
  assemblers were read, not run.
- ORCA/M: nothing checked. vasm and 64tass: manual only (their source was not available to me).
- 65816 debuggers and disassemblers outside this list (SourceGen, MAME, Mesen) were not checked. One web search found
  no 65832 support in SourceGen. That is not proof.
- The order of `LONGA` tracking in WDC tools and how WDC816AS really orders MVN bytes (its manual says both).
