# naken_asm: what this project needs, and two optional patches

[naken_asm](https://github.com/mikeakohn/naken_asm) is the assembler for all programs in this project.

## Short answer

- **You do not need a patch.** All programs here build with the official naken_asm, commit `ab593fc` (2026-12-18) or newer.
- Two W65C832 instructions have no good support yet. Write their bytes with `.db`.
- Two patches in [tools/naken_asm](../tools/naken_asm) add them. They are **not** in the official naken_asm.

## What to write

| Instruction | With the official naken_asm | With both patches |
|---|---|---|
| xfe | `.db 0x42, 0xfb` | `xfe` |
| mvn, 32 bit X/Y | `.db 0x54` | `mvn` |
| mvp, 32 bit X/Y | `.db 0x44` | `mvp` |
| mvn, 8 or 16 bit X/Y | `mvn 0x01, 0x02` | `mvn 0x01, 0x02` |
| mvp, 8 or 16 bit X/Y | `mvp 0x01, 0x02` | `mvp 0x01, 0x02` |

**Warning:** the official naken_asm accepts `mvn` with no operands, but it writes `54 00 00`. With 32 bit X/Y the CPU
then runs the two zeros as `brk`. There is no error message.

## The patches

### 1. `1_bare_mvn_mvp.patch`

| Line | Official | With the patch |
|---|---|---|
| `mvn` after `.65832` | `54 00 00` | `54` |
| `mvn` after `.65816` | `54 00 00` | Error: wrong number of operands |
| `mvn 0x12` | `54 12 00` | Error: wrong number of operands |
| `mvn 0x12, 0x34` | `54 34 12` | `54 34 12` |

- `mvp` works the same way, with `44`.
- The assembler does not know the width of X/Y. You must choose the right form.
- The listing shows `mvn` and `mvp` with no banks.
- It is also right for Michael Kohn's original core.

### 2. `2_xfe.patch` (apply patch 1 first)

- `xfe` after `.65832` writes `42 FB`. The listing shows `xfe`.
- After `.65816`, `xfe` is still an unknown instruction.
- **Only for this core.** The original core uses `FB` for xfe, and `42 FB` does nothing there.

## How to apply

```
git clone https://github.com/mikeakohn/naken_asm
cd naken_asm
git checkout ab593fc
git apply <this repo>/tools/naken_asm/1_bare_mvn_mvp.patch
git apply <this repo>/tools/naken_asm/2_xfe.patch
```

Then build naken_asm as its own README says.

## Tests on 2026-12-24

| Test | Result |
|---|---|
| naken_asm `tests/comparison/65816.txt` | 258 of 258 lines pass, with and without the patches |
| New `tests/comparison/65832.txt` | 4 of 4 lines pass with patch 1, 6 of 6 with both |
| 20 programs of this project | Same bytes with and without the patches |
| 17 of these programs, with the names `xfe`, `mvn` and `mvp` in place of `.db` | Same bytes, with both patches |

Not tested:

- The complete test suite of naken_asm. The build was a small Windows build with only the msp430 and 65816/65832 parts.
- `test/lcd.asm`, with the patches. The 20 and the 17 programs in the table do not include it.

`test/lcd.asm` needs `lcd/ssd1331.inc`. This file is in the `include` folder of naken_asm, not in this project. With that
folder, the program assembles with the official naken_asm:

```
naken_asm -l -type bin -o rom.bin -I<naken_asm folder>/include test/lcd.asm
```

## Licence

naken_asm has the GPL-3.0 licence. The two patch files contain parts of its source, so they have that licence too. The rest of this project keeps its own licence.
