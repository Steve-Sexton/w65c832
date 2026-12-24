# Study: which W65C832 design is the most correct?

Made on 2026-12-24. The core was at commit `533c2ed`. In these reports that core is called **D1**.
WDC never made the W65C832, and its data sheet gives no opcode for XFE. So each core had to choose.

**Result:** design **D6** is the most correct. The rules are in [12-judge2.md](12-judge2.md), section 6.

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

## Limits

- AI agents wrote these reports. Each report lists what it did not confirm.
- Reports 13 to 16 are played roles. No customer, designer or chip factory was asked.
- Prices are from web searches on 2026-12-24. Some are old.
- Where two reports disagree, report 12 is right. Example: report 3 is wrong about the bytes that FT832 pushes.
- We found no test of `(dp,X)` with a published trace from a real W65C816S.
- The work folders of the agents are deleted, so some file names in the reports do not exist any more.
