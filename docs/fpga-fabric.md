# FPGA fabric: used and free

Chip: Gowin **GW2AR-LV18QN88C8/I7** on the Tang Nano 20K.

## Short answer

- The four designs of `python build.py` are `system`, `cputest`, `sst` and `iotest`. The [HDMI
  designs](#hdmi-designs) have their own section.
- Three of the four use one third of the LUT4 places or less.
- `system` uses 30% of LUT4 and 6% of flip-flops.
- `sst` is the largest of the four: 51% of LUT4.
- `cputest` uses the most block RAM of the four: 32 of 46 blocks.
- `system` and `iotest` use one PLL each. `cputest` and `sst` use none. Only `iotest` uses multipliers: 2 small ones (9 x 9 bit).
- `monitor` is the largest design of all: 64% of LUT4, 44 of 46 blocks and one PLL.
- `system` and `iotest` run at 67.5 MHz, the CPU of all other designs at 27 MHz. All pass (tool estimate).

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
| `ALU` | Carry cells. They are already in the `LUT4` line. It includes extra cells at the ends of carry chains (139 in `system` at commit `4448525`) |
| `DFF` | Flip-flops, **plus** 6 blocked places for each LUT RAM cell |
| `RAM16SDP4` | LUT RAM cells. Their LUT places are already in the `LUT4` line |

So:

- **Do not add** the LUT4, ALU and LUT RAM lines.
- Free ALU cells and free LUT4 places are not two separate spaces. An ALU cell needs a free LUT4 place.
- The tool counts before placement ends. It can add a few LUTs later ([nextpnr Gowin source](https://github.com/YosysHQ/nextpnr/tree/master/himbaechel/uarch/gowin)).

What is inside the LUT4 line:

| Design | Logic LUTs | ALU | LUT RAM (8 each) | LUT4 line |
|---|---|---|---|---|
| system | 4,718 | 1,480 | 0 | 6,198 |
| cputest | 5,225 | 1,524 | 0 | 6,749 |
| sst | 8,061 | 1,740 | 672 | 10,473 |
| iotest | 4,986 | 1,884 | 0 | 6,870 |

At commit `33fb1b9`, the logic LUT number of all four designs agreed with a separate yosys count.

## Used and free for each design

Percent values are rounded to the nearest whole number. The tool report rounds down, so it can show 1% less.

### LUT4 places (total 20,736)

| Design | Used | Used % | Free | Free % |
|---|---|---|---|---|
| system | 6,198 | 30% | 14,538 | 70% |
| cputest | 6,749 | 33% | 13,987 | 67% |
| sst | 10,473 | 51% | 10,263 | 49% |
| iotest | 6,870 | 33% | 13,866 | 67% |

### Flip-flops (total 15,552)

| Design | Used | Used % | Free | Free % |
|---|---|---|---|---|
| system | 881 | 6% | 14,671 | 94% |
| cputest | 892 | 6% | 14,660 | 94% |
| sst | 3,101 | 20% | 12,451 | 80% |
| iotest | 1,264 | 8% | 14,288 | 92% |

In `sst`, 504 of the 3,101 are places that LUT RAM blocks.

### ALU cells (total 15,552)

| Design | Used | Used % | Free | Free % |
|---|---|---|---|---|
| system | 1,480 | 10% | 14,072 | 90% |
| cputest | 1,524 | 10% | 14,028 | 90% |
| sst | 1,740 | 11% | 13,812 | 89% |
| iotest | 1,884 | 12% | 13,668 | 88% |

In `sst`, only 10,263 LUT4 places are free. So fewer than 13,812 ALU cells are usable.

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
| system | 677 (7%) | 71 (1%) | 26 (1%) | 5 (under 1%) |
| cputest | 864 (8%) | 183 (4%) | 78 (3%) | 25 (1%) |
| sst | 1,002 (10%) | 111 (2%) | 18 (1%) | 4 (under 1%) |
| iotest | 642 (6%) | 56 (1%) | 22 (1%) | 2 (under 1%) |

### Multipliers

- `system`, `cputest` and `sst`: 0 used. All 48 (18 x 18) are free.
- `iotest`: 2 multipliers of 9 x 9 bit, in its SD card model. The tool counts 96 of this size.
- Both sizes use the same hardware. One 18 x 18 place can hold two 9 x 9 multipliers. So `iotest` has 46 or 47 of the 48 free.

### Clock parts

| Resource | `system`, `iotest` | `cputest`, `sst` |
|---|---|---|
| PLLs | 1 used, 1 free | 0 used, 2 free |
| Clock buffers | 1 used, 23 free | 1 used, 23 free |

## HDMI designs

`python build.py monitor hdmitest` builds them. They are not in the picture above. What they do:
[hdmi-monitor.md](hdmi-monitor.md).

| Resource | Total | `monitor` | `hdmitest` |
|---|---|---|---|
| LUT4 | 20,736 | 13,367 (64%) | 567 (3%) |
| Flip-flops | 15,552 | 3,966 (26%) | 383 (2%) |
| ALU | 15,552 | 2,978 (19%) | 264 (2%) |
| LUT RAM cells | 648 | 24 (4%) | 0 |
| Block RAM | 46 | 44 (96%) | 8 (17%) |
| Multipliers | 48 | 0 | 0 |
| PLLs | 2 | 1 | 1 |
| Clock dividers | 8 | 1 | 1 |

| Clock | Needs | `monitor` | `hdmitest` |
|---|---|---|---|
| CPU | 27 MHz | 67.23 MHz | No CPU |
| Picture | 64.8 MHz | 159.31 MHz | 189.90 MHz |

nextpnr gives no result for the serial clock (324 MHz), and it checks no pin of the HDMI
serializers.

The CPU in `monitor` also has a debug port. The CPU in the other designs does not have it.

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

This table is from the 27 MHz version (commit `4448525`), before the PLL and before the change to one CPU step for each clock.

**The sum is not equal to the finished design** (6,056 LUT4, 1,472 ALU, 855 FF at that commit). This table comes from yosys with the modules kept apart. The real build joins the modules and removes logic that is not necessary. The real build also adds ALU cells at the ends of carry chains. Use the table to compare modules, not as an exact cost.

## Clock speed

Crystal: **27 MHz**. A PLL makes **67.5 MHz** for `system` and `iotest`.

| Design | Needs | Maximum (nextpnr estimate) | Margin |
|---|---|---|---|
| system | 67.5 MHz | 80.80 MHz | 20% |
| iotest | 67.5 MHz | 82.38 MHz | 22% |
| cputest | 27 MHz | 66.92 MHz | 148% |
| sst | 27 MHz | 76.84 MHz | 185% |

Why 67.5 MHz: the maximum changes with the placement. So each design was placed 6 times: without a seed, and with seeds 1 to 5.

| Design | Lowest | Highest | Lowest margin |
|---|---|---|---|
| system | 80.80 MHz | 84.25 MHz | 20% |
| iotest | 80.33 MHz | 84.67 MHz | 19% |

- 67.5 MHz leaves a margin of more than 10% in all of them. A faster clock would use up this reserve.
- nextpnr does not find the clock behind the PLL. `tang20k.sdc` gives it. `build.py` stops when the report does not
  say `at 67.50 MHz`.
- `cputest` and `sst` stay at 27 MHz. `cputest` does not reach 67.5 MHz. Their serial link and their PC
  tools are made for 27 MHz.

- These are **estimates** from the nextpnr timing model after routing. They are not measurements on the board.
- For another clock, see [the board guide](../tangnano20k/README.md#clock). Then test the board again.

## What fits in the free part

These statements come only from the numbers above.

- `system` has 14,538 free LUT4 places. That is 2.3 times what it uses now.
- `system` has 14,671 free flip-flops. That is 17 times what it uses now.
- `system` has 41 free block RAM blocks. `cputest` has only 14.
- One PLL is free in `system` and `iotest`. Both are free in `cputest` and `sst`. All 48 multipliers are free, except in `iotest` (see [Multipliers](#multipliers)).
- `sst` has the least free logic of the four: 10,263 LUT4 places. `monitor` has 7,369.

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

Do the same for `cputest`, `sst` and `iotest`. For the HDMI designs, build them by name first. Use the **last** "Max frequency" line. The first one is from before routing.

**3. Count each module of `system`** (run step 1 first, because the ROM file must exist)

```bash
export PATH="/c/oss-cad-suite/bin:/c/oss-cad-suite/lib:$PATH"
S=../src
yosys -p "read_verilog -defer -DTANG_NANO -DRGB_LED -DRAW_CLK_HZ=67500000 -I$S rtl/tang20k_top.v rtl/tang20k_system.v rtl/cpu_clock.v rtl/ws2812.v \
 $S/memory_bus.v $S/peripherals.v $S/ram.v $S/rom.v $S/sd_card.v $S/spi.v $S/uart.v \
 $S/w65c832.v $S/addressing_mode.v $S/reg_mode.v; \
 synth_gowin -top tang20k_top -family gw2a -noflatten; stat"
```

Logic LUTs in the module table = `LUT1` + `LUT2` + `LUT3` + `LUT4`. FF = all `DFF*` lines.

The numbers of `cputest` and `sst` are from builds of commit `4448525`, the others from builds of 2026-12-25, all with yosys 0.71+59 and nextpnr 0.11.1-120. Other tool versions or other sources give other numbers.
