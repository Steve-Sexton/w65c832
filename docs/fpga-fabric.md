# FPGA fabric: used and free

Chip: Gowin **GW2AR-LV18QN88C8/I7** on the Tang Nano 20K.

## Short answer

- Three designs use one third of the LUT4 places or less.
- `system` uses 30% of LUT4 and 5% of flip-flops.
- `sst` is the largest: 50.2% of LUT4, a little more than half.
- `cputest` uses the most block RAM: 32 of 46 blocks.
- No design uses a PLL. Only `iotest` uses multipliers: 2 small ones (9 x 9 bit).
- All four designs pass at 27 MHz (tool estimate).

![Bars for the used and free part of LUT4, flip-flops, ALU cells, block RAM and LUT RAM in the four designs. The same numbers are in the tables below.](images/fpga-fabric.svg)

## The chip

| Resource | Total | What it is |
|---|---|---|
| LUT4 | 20,736 | 4-input look-up table (logic) |
| Flip-flops (FF) | 15,552 | 1 bit of storage |
| ALU (carry) | 15,552 | A LUT4 place in add, subtract or compare mode |
| LUT RAM cells (RAM16SDP4) | 648 | LUT places used as 16 x 4 bit RAM |
| Wide muxes: LUT5 / LUT6 / LUT7 / LUT8 | 10,368 / 5,184 / 2,592 / 2,592 | Join LUT4s into a larger function |
| Multipliers (18 x 18) | 48 | Hardware multiply |
| PLLs | 2 | Make other clock frequencies |
| Clock buffers (BUFG) | 24 | Global clock routes, as the tool counts them |
| Block RAM (BSRAM) | 46 blocks | See [fpga-memory.md](fpga-memory.md) |

Where the totals come from:

- LUT4, FF, block RAM and multipliers: the [Gowin data sheet DS226](https://cdn.gowinsemi.com.cn/DS226E.pdf) (table 1-1), the [Sipeed wiki](https://wiki.sipeed.com/hardware/en/tang/tang-nano-20k/nano-20k.html) and the tool report agree.
- PLLs: DS226 says "maximum 4" for the GW2AR-18. It lists 2 for the QN88 package. The wiki and the tool also say 2.
- ALU, LUT RAM cells and wide muxes: totals from the tool (nextpnr).
- Clock buffers: the tool counts 24. DS226 says that each quadrant has 8 global clocks. These are different counts.

The pins are in [fpga-pins.md](fpga-pins.md).

## How to read the counts

The tool is nextpnr. Its names can mislead:

| Line in the report | What it really counts |
|---|---|
| `LUT4` | All LUT4 places that are taken: logic LUTs (LUT1 to LUT4), **plus** 1 for each ALU, **plus** 8 for each LUT RAM cell |
| `ALU` | Carry cells. They are already in the `LUT4` line. It includes extra cells at the ends of carry chains (139 in `system`) |
| `DFF` | Flip-flops, **plus** 6 blocked places for each LUT RAM cell |
| `RAM16SDP4` | LUT RAM cells. Their LUT places are already in the `LUT4` line |

So:

- **Do not add** the LUT4, ALU and LUT RAM lines.
- Free ALU cells and free LUT4 places are not two separate spaces. An ALU cell needs a free LUT4 place.
- The tool counts before placement ends. It can add a few LUTs later ([nextpnr Gowin source](https://github.com/YosysHQ/nextpnr/tree/master/himbaechel/uarch/gowin)).

What is inside the LUT4 line:

| Design | Logic LUTs | ALU | LUT RAM (8 each) | LUT4 line |
|---|---|---|---|---|
| system | 4,677 | 1,472 | 0 | 6,149 |
| cputest | 5,205 | 1,528 | 0 | 6,733 |
| sst | 8,002 | 1,740 | 672 | 10,414 |
| iotest | 5,009 | 1,828 | 0 | 6,837 |

For all four designs, the logic LUT number agrees with a separate yosys count.

## Used and free for each design

Percent values are rounded to the nearest whole number. The tool report rounds down, so it can show 1% less.

### LUT4 places (total 20,736)

| Design | Used | Used % | Free | Free % |
|---|---|---|---|---|
| system | 6,149 | 30% | 14,587 | 70% |
| cputest | 6,733 | 32% | 14,003 | 68% |
| sst | 10,414 | 50% | 10,322 | 50% |
| iotest | 6,837 | 33% | 13,899 | 67% |

### Flip-flops (total 15,552)

| Design | Used | Used % | Free | Free % |
|---|---|---|---|---|
| system | 855 | 5% | 14,697 | 95% |
| cputest | 892 | 6% | 14,660 | 94% |
| sst | 3,101 | 20% | 12,451 | 80% |
| iotest | 1,217 | 8% | 14,335 | 92% |

In `sst`, 504 of the 3,101 are places that LUT RAM blocks.

### ALU cells (total 15,552)

| Design | Used | Used % | Free | Free % |
|---|---|---|---|---|
| system | 1,472 | 9% | 14,080 | 91% |
| cputest | 1,528 | 10% | 14,024 | 90% |
| sst | 1,740 | 11% | 13,812 | 89% |
| iotest | 1,828 | 12% | 13,724 | 88% |

In `sst`, only 10,322 LUT4 places are free. So fewer than 13,812 ALU cells are usable.

### LUT RAM cells (total 648)

| Design | Used | Used % | Free | Free % |
|---|---|---|---|---|
| system | 0 | 0% | 648 | 100% |
| cputest | 0 | 0% | 648 | 100% |
| sst | 84 | 13% | 564 | 87% |
| iotest | 0 | 0% | 648 | 100% |

### Block RAM blocks (total 46)

| Design | Used | Used % | Free | Free % |
|---|---|---|---|---|
| system | 5 | 11% | 41 | 89% |
| cputest | 32 | 70% | 14 | 30% |
| sst | 0 | 0% | 46 | 100% |
| iotest | 5 | 11% | 41 | 89% |

### Wide muxes (used)

| Design | LUT5 of 10,368 | LUT6 of 5,184 | LUT7 of 2,592 | LUT8 of 2,592 |
|---|---|---|---|---|
| system | 650 (6%) | 66 (1%) | 28 (1%) | 10 (under 1%) |
| cputest | 900 (9%) | 195 (4%) | 80 (3%) | 20 (1%) |
| sst | 1,019 (10%) | 106 (2%) | 17 (1%) | 3 (under 1%) |
| iotest | 666 (6%) | 77 (1%) | 33 (1%) | 11 (under 1%) |

### Multipliers

- `system`, `cputest` and `sst`: 0 used. All 48 (18 x 18) are free.
- `iotest`: 2 multipliers of 9 x 9 bit, in its SD card model. The tool counts 96 of this size.
- Both sizes use the same hardware. One 18 x 18 place can hold two 9 x 9 multipliers. So `iotest` has 46 or 47 of the 48 free.

### Same in all four designs

| Resource | Used | Free |
|---|---|---|
| PLLs | 0 (0%) | 2 (100%) |
| Clock buffers | 1 (4%) | 23 (96%) |

## Which module uses how much (`system`)

**The CPU is the large part: 5,288 of 6,923 (76%).**

| Module | Logic LUTs | ALU | LUT places (sum) | Share | FF | Wide muxes | BSRAM |
|---|---|---|---|---|---|---|---|
| CPU (`w65c832`) | 4,109 | 1,179 | 5,288 | 76% | 462 | 728 | 0 |
| `peripherals` | 642 | 32 | 674 | 10% | 118 | 475 | 0 |
| SD card reader (`sd_card`) | 382 | 34 | 416 | 6% | 98 | 248 | 1 |
| `spi` (2 copies) | 152 | 22 | 174 | 3% | 64 | 86 | 0 |
| `uart` | 116 | 28 | 144 | 2% | 53 | 62 | 0 |
| LED driver (`ws2812`) | 72 | 32 | 104 | 2% | 45 | 28 | 0 |
| CPU helper `addressing_mode` | 54 | 0 | 54 | 1% | 0 | 48 | 0 |
| `memory_bus` | 54 | 0 | 54 | 1% | 0 | 32 | 0 |
| Top (`tang20k_top`) | 9 | 0 | 9 | under 1% | 10 | 0 | 0 |
| CPU helper `reg_mode` | 6 | 0 | 6 | under 1% | 0 | 0 | 0 |
| `rom` | 0 | 0 | 0 | 0% | 0 | 0 | 2 |
| `ram` | 0 | 0 | 0 | 0% | 0 | 0 | 2 |
| **Sum of modules** | **5,596** | **1,327** | **6,923** | | **850** | **1,707** | **5** |

Each row counts the module without its submodules.

**The sum is not equal to the finished design** (6,149 LUT4, 1,472 ALU, 855 FF). This table comes from yosys with the modules kept apart. The real build joins the modules and removes logic that is not necessary. The real build also adds ALU cells at the ends of carry chains. Use the table to compare modules, not as an exact cost.

## Clock speed

Input clock: **27 MHz** (period 37.0 ns).

| Design | Maximum (nextpnr estimate) | Margin above 27 MHz | Maximum / 27 |
|---|---|---|---|
| system | 77.36 MHz | 50.36 MHz | 2.87 |
| cputest | 66.48 MHz | 39.48 MHz | 2.46 |
| sst | 80.74 MHz | 53.74 MHz | 2.99 |
| iotest | 80.49 MHz | 53.49 MHz | 2.98 |

- These are **estimates** from the nextpnr timing model after routing. They are not measurements on the board.
- A higher clock needs a PLL or a different clock source, and a new test.

## What fits in the free part

These statements come only from the numbers above.

- `system` has 14,587 free LUT4 places. That is 2.4 times what it uses now.
- `system` has 14,697 free flip-flops. That is 17 times what it uses now.
- `system` has 41 free block RAM blocks. `cputest` has only 14.
- Both PLLs are free in all designs. All 48 multipliers are free, except in `iotest` (see [Multipliers](#multipliers)).
- `sst` has the least free logic: 10,322 LUT4 places.

A free count does not prove that new logic fits. Routing and timing can fail before the count reaches 100%. Only a build shows the result.

## Get the numbers again

Run these in Git Bash, from the `tangnano20k` folder. You need the OSS CAD Suite and `naken_asm` (see [What you need](../tangnano20k/README.md#what-you-need)).

**1. Build all designs**

```bash
python build.py
```

**2. Read the use and the speed**

```bash
grep -E "(LUT4|DFF|ALU|BSRAM|RAM16SDP4|MUX2_LUT.|BUFG|rPLL|MULT18X18|MULT9X9):" build/system.nlog
grep "Max frequency" build/system.nlog | tail -1
```

Do the same for `cputest`, `sst` and `iotest`. Use the **last** "Max frequency" line. The first one is from before routing.

**3. Count each module of `system`** (run step 1 first, because the ROM file must exist)

```bash
export PATH="/c/oss-cad-suite/bin:/c/oss-cad-suite/lib:$PATH"
S=../src
yosys -p "read_verilog -defer -DTANG_NANO -DRGB_LED -I$S rtl/tang20k_top.v rtl/ws2812.v \
 $S/memory_bus.v $S/peripherals.v $S/ram.v $S/rom.v $S/sd_card.v $S/spi.v $S/uart.v \
 $S/w65c832.v $S/addressing_mode.v $S/reg_mode.v; \
 synth_gowin -top tang20k_top -family gw2a -noflatten; stat"
```

Logic LUTs in the module table = `LUT1` + `LUT2` + `LUT3` + `LUT4`. FF = all `DFF*` lines.

The numbers in this page are from builds of commit `33fb1b9` on 2026-12-24 with yosys 0.71+59 and nextpnr 0.11.1-120. Other tool versions or other sources give other numbers.
