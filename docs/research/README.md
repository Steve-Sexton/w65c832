# Study: which W65C832 design is the most correct?

Made on 2026-12-24. The core was at commit `533c2ed`. In these reports that core is called **D1**.
WDC never made the W65C832, and its data sheet gives no opcode for XFE. So each core had to choose.

**Result:** design **D6** is the most correct. The rules are in [12-judge2.md](12-judge2.md), section 6.

## What is in the core now

All rules of D6 are in the core since 2026-12-24. They passed all tests and the board tests ([testing.md](../testing.md)).

| Change | Data sheet | Other proof | Strength | Commit |
|---|---|---|---|---|
| FB is always XCE | Table 6-4: FB swaps only C and E. V does not change. Section 1.9 names XCE and XFE as two instructions | snes-tests: 374 of 1,610 pass with the old rule, 1,588 with the new rule | Very strong | `67b36cb` |
| 42 FB is XFE | No opcode for XFE. 42 is reserved for future processors | jdswain's core uses the same bytes | A choice | `67b36cb` |
| Bits 31:16 of X and Y are 0 in 65816 mode | Silent | A 65816 has only 16 bits there | Our reasoning | `c3a2819` |
| 9 stack instructions can leave page 1 | Section 8.1 lists 8 of them, not PLB | snes-tests and SingleStepTests show all 9 | Very strong | `e2e66be` |
| (dp,X) stays in one page | Silent | snes-tests and Acid800 agree. SingleStepTests does not | Medium | `03df57e` |
| Read-modify-write writes the high byte first | Table 6-5: "Bytes 3-1", then "Byte 0" | SingleStepTests has the same order for 16 bits | Strong | `4b7f1ce` |

Michael Kohn's original core (`cff6303`) does not have these changes.

The study also led to two assembler patches: [naken-asm.md](../naken-asm.md). Reports 4 and 8 describe an older patch where
xfe was `FB`. The patches in this project write `42 FB`.

## Read first

| Question | Report |
|---|---|
| What are the final scores and rules? | [12-judge2.md](12-judge2.md) |
| How sure is each rule? What breaks? | [8-judge.md](8-judge.md) |
| What do D1 to D5 and P1 to P8 mean? | [parameters.md](parameters.md) |
| Can this become a real chip? | [13-designer.md](13-designer.md), [14-fab.md](14-fab.md) |
| Who would buy it? | [15-user-retro.md](15-user-retro.md), [16-user-industry.md](16-user-industry.md) |

## All reports

| Report | About |
|---|---|
| [1-wdc.md](1-wdc.md) | What the WDC data sheet says |
| [2-compat.md](2-compat.md) | 6502, 65C02 and 65816 programs |
| [3-implementations.md](3-implementations.md) | Other W65C832 projects |
| [4-assemblers.md](4-assemblers.md) | Assemblers and debuggers |
| [5-compilers.md](5-compilers.md) | Compilers and operating systems |
| [6-logic.md](6-logic.md) | Modes and interrupts |
| [7-experiments.md](7-experiments.md) | Simulation and size of D1, D2, D3, D5 |
| [8-judge.md](8-judge.md) | First judge |
| [9-codehosts.md](9-codehosts.md) | Search of GitHub and other code hosts |
| [10-forums.md](10-forums.md) | Search of forums and archives |
| [11-references.md](11-references.md) | Trusted 65816 cores, and FT832 |
| [12-judge2.md](12-judge2.md) | Second judge, final scores |
| [13-designer.md](13-designer.md) | View of chip designers |
| [14-fab.md](14-fab.md) | View of a chip factory |
| [15-user-retro.md](15-user-retro.md) | View of retro and software users |
| [16-user-industry.md](16-user-industry.md) | View of product and industry users |

## Check of the finished project

Five agents checked commit `5d9138e` on the same day. They looked for gaps, not for praise.

| Report | About |
|---|---|
| [17-audit-goals.md](17-audit-goals.md) | Is each request complete? |
| [18-audit-board.md](18-audit-board.md) | Fresh build and tests on the Tang Nano 20K |
| [19-audit-coverage.md](19-audit-coverage.md) | What the board tests show, and what they miss |
| [20-audit-proofs.md](20-audit-proofs.md) | What "proved" means here, and the choices in the specification |
| [21-audit-documents.md](21-audit-documents.md) | Faults in the guides and the example programs |

## Limits

- AI agents wrote these reports. Each report lists what it did not confirm.
- Reports 13 to 16 are played roles. No customer, designer or chip factory was asked.
- Prices are from web searches on 2026-12-24. Some are old.
- Where two reports disagree, report 12 is right. Example: report 3 is wrong about the bytes that FT832 pushes.
- We found no test of `(dp,X)` with a published trace from a real W65C816S.
- The work folders of the agents are deleted, so some file names in the reports do not exist any more.

## Other files in this folder

[Up](../README.md)

| File | What it is |
|---|---|
| [`parameters.md`](parameters.md) | The brief that the agents got: parameters P1 to P8, designs D1 to D5 and known facts |
| [`README.md`](README.md) | This summary and index |
