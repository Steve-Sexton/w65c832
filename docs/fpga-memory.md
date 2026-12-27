# Tang Nano 20K: memory

**Short answer:** the `system` design uses 7 of 46 block RAMs. 39 are free. The HDMI
design `monitor` uses the most: 45. Only 1 is free.
The SDRAM and the SPI flash are not used.

Units: KB = 1024 bytes. MB = 1024 KB. Kbit = 1024 bits. Mbit = 1024 Kbit.

| Design | Block RAM used | Block RAM free | Distributed RAM used | Distributed RAM free |
|---|---|---|---|---|
| `system` | 7 of 46 (15.2%) | 39 (84.8%) | 32 of 648 (4.9%) | 616 (95.1%) |
| `iotest` | 7 of 46 (15.2%) | 39 (84.8%) | 32 of 648 (4.9%) | 616 (95.1%) |
| `cputest` | 32 of 46 (69.6%) | 14 (30.4%) | 0 of 648 (0.0%) | 648 (100.0%) |
| `sst` | 0 of 46 (0.0%) | 46 (100.0%) | 84 of 648 (13.0%) | 564 (87.0%) |
| `monitor` | 45 of 46 (97.8%) | 1 (2.2%) | 56 of 648 (8.6%) | 592 (91.4%) |
| `hdmitest` | 8 of 46 (17.4%) | 38 (82.6%) | 0 of 648 (0.0%) | 648 (100.0%) |

The picture shows the first four designs.

![Used and free block RAM and distributed RAM for each design, the CPU address ranges and the memory behind each one, and the unused SDRAM and SPI flash](images/fpga-memory.svg)

See also: [FPGA fabric](fpga-fabric.md) and [pins](fpga-pins.md).

## All memories of the board

| Memory | Where | Size | Used by this project | Free |
|---|---|---|---|---|
| Block RAM (BSRAM) | In the FPGA | 46 blocks of 18 Kbit = 828 Kbit | Yes: all but `sst` | See the table above |
| Distributed RAM (SSRAM) | In the FPGA, made from LUTs | 41,472 bits (40.5 Kbit) | Yes: `sst`, `monitor`, `system` and `iotest` | 36,096 bits in `sst`, 37,888 in `monitor`, 39,424 in `system` and `iotest`, all in the others |
| SDRAM | In the GW2AR chip package | 64 Mbit (8 MB), 32 bits wide | No | All |
| SPI flash | On the board | 64 Mbit (8 MB) | No. The project does not read or write it | Not checked: its content is not known |
| microSD slot | On the board | Set by the card | `system` and `monitor`: yes. Others: no | Set by the card |

Notes:

- **Distributed RAM** uses LUTs that logic also needs. The free number is an
  upper limit. The data sheet rounds the size to 40K.
- **SPI flash:** it can hold the FPGA bitstream. This project loads designs into
  SRAM only, so the flash keeps what it had. The size is from the Sipeed wiki
  and from the schematics of board versions 3850 to 3923. The schematic of
  version 3923 also gives the part: XT25F64FWOIGT.
- **microSD:** the CPU reads card bytes 0x00C000 to 0xFFFFFF, read only. SDHC and
  SDXC cards do not work (see [limits](../tangnano20k/README.md#other-limits)).
  For `iotest`, take the card out. That design has a card model in the FPGA.

## Block RAM in each design

A block holds 18 Kbit. With 8 bit data it holds 2 KB (16 Kbit). The other 2 Kbit
are a 9th bit for each byte. A block that is only partly filled is still used.

| Design | What uses the blocks | Blocks | Size of these blocks | Data in them |
|---|---|---|---|---|
| `system`, `iotest` | RAM, 4 KB | 2 | 36 Kbit | 32 Kbit |
| | ROM, 4 KB | 2 | 36 Kbit | 32 Kbit |
| | SD card buffer, 4 pages of 512 bytes | 1 | 18 Kbit | 16 Kbit |
| | Send buffer of the serial port, 2 KB | 1 | 18 Kbit | 16 Kbit |
| | Programs of the [math unit](math-unit.md), 512 words of 32 bits | 1 | 18 Kbit | 16 Kbit |
| | **Total** | **7** | **126 Kbit** | **112 Kbit** |
| `cputest` | RAM, 64 KB (32 parts of 2 KB) | 32 | 576 Kbit | 512 Kbit |
| `sst` | Nothing | 0 | 0 | 0 |
| `monitor` | RAM, 8 KB | 4 | 72 Kbit | 64 Kbit |
| | Program, 32 KB (2 parts of 16 KB) | 16 | 288 Kbit | 256 Kbit |
| | Text and colors of the screen, 2 pages | 4 | 72 Kbit | 63 Kbit |
| | Font, 256 characters of 12 x 24 dots, with empty places | 8 | 144 Kbit | 128 Kbit |
| | Picture of the color LCD, 96 x 64 x 16 bit, or [two pictures](hdmi-monitor.md#pictures-without-tearing) of 8 bit | 6 | 108 Kbit | 96 Kbit |
| | Tables of the painter and the disassembler | 3 | 54 Kbit | 48 Kbit |
| | Text of the program, for the screen and for the PC | 2 | 36 Kbit | 32 Kbit |
| | SD card page buffer, 512 bytes | 1 | 18 Kbit | 4 Kbit |
| | Programs of the [math unit](math-unit.md), 512 words of 32 bits | 1 | 18 Kbit | 16 Kbit |
| | **Total** | **45** | **810 Kbit** | **707 Kbit** |
| `hdmitest` | Text and colors of 1 page, and half of the font: the page has no other characters | 8 | 144 Kbit | 102 Kbit |

In `system` and `iotest`, the 32 registers of the math unit are 32 distributed RAM units.

Small memories in `sst`:

| Table | Size | Made from |
|---|---|---|
| Receive buffer (`fifo`) | 512 bytes | 64 distributed RAM units |
| `setup` | 128 bytes | 16 distributed RAM units |
| `log` | 32 bytes | 4 distributed RAM units |
| 40 test addresses and 40 test bytes | 1,280 bits | Flip-flops, because all are compared at the same time |

## CPU addresses and real memory

The CPU has 24 address bits, so it can address 16 MB (16,384 KB).

`system` and `iotest`:

| Address | What answers | Real memory |
|---|---|---|
| 0x000000 to 0x003FFF | RAM | 4 KB of block RAM, repeated 4 times |
| 0x004000 to 0x007FFF | ROM | 4 KB of block RAM, repeated 4 times |
| 0x008000 to 0x00BFFF | Peripheral registers | No memory block. The registers repeat every 64 bytes |
| 0x00C000 to 0xFFFFFF | SD card only, read only | 16,336 KB on the card, through a buffer of 4 x 512 bytes |

- No card: a read from the SD range waits and does not end.
- In `iotest`, the card model computes each byte. It does not store them.

`monitor`: the same addresses, with other memory. RAM is 8 KB, repeated 2 times. 0x004000 to
0x007FFF and 0x00C000 to 0x00FFFF are program memory, 16 KB each, that the PC loads. The SD
card answers from 0x010000. See [hdmi-monitor.md](hdmi-monitor.md#memory-of-the-monitor-design).

The other two designs with a CPU:

- `cputest`: 64 KB of RAM answers in every bank. Address bits 23 to 16 are not
  used for data. No SD card.
- `sst`: there is no memory map. A test gives 40 bytes, each with its own 24 bit
  address. No SD card.

More details: [architecture](architecture.md#memory-map).

## Rule: no 1 bit wide block RAM

- On this board, some writes to 1 bit wide blocks also changed a second byte.
  8 bit wide blocks do not do this.
- So `cputest` splits its 64 KB into 32 memories of 2 KB, each one byte wide.
- `python tools/board.py ram` checks every address.

Details: [tangnano20k/README.md](../tangnano20k/README.md#block-ram-do-not-use-1-bit-wide-blocks).

## Rule: write mode 2 for dual port block RAM

**Short answer:** in the HDMI designs and in the designs with the math unit, each dual port block RAM must have write mode 2 (read before
write). `build.py` sets it. `tb/check_netlist.py` stops the build if a port that writes has another mode.

**Use an OSS CAD Suite from after 2026-10-20** (tested: 2026-11-20). An older `gowin_pack` can ignore the
write mode ([apicula 558](https://github.com/YosysHQ/apicula/pull/558)). The check does not see this, because it
reads the netlist and not the bitstream. The board test `neighbors` can find it.

**The fault (2026-12-26):** in `monitor`, one byte of the RAM changed and no program wrote it. The byte
0x0E24 was 08 and had to be 09. The CPU writes only the 4 bytes after it, with one 32 bit STA. The
program ran in RAM, so it crashed.

**What the board showed.** The first three rows are the same placement and wires. Only the write mode of
the 4 RAM blocks is different.

| Write mode of the RAM | Second port after a read of 0x0020 to 0x0023 | No requests of the PC |
|---|---|---|
| 0, normal: yosys chose it | fault in 6 of 6 runs, each time 0x0E24 | 0 of 6 |
| 1, write-through | 0 of 3 | 0 of 3 |
| 2, read before write | 0 of 3 | 0 of 3 |

- With mode 0 and reads at 0x0040, 0x0100 or 0x1000: 0 of 2 runs each. So the address where the
  second port stays is important. After the read at 0x0020 it stays at 0x0024.
- With mode 0, 26 runs with the second port at different places: 6 of 26 failed. 0x0E24 failed at each of the 4
  places with the same low 9 address bits. One time 0x0F1C changed. With mode 2: 0 of 26.
- With the second LCD picture (another placement), mode 0 also failed with no requests, 4 of 4. There the
  wrong byte was 0x0664. With mode 2: 0 of 6 runs.
- Two small designs without a CPU found no fault in any mode. The second one repeats the 4 writes
  of the CPU (mode 0 only). So we cannot make the fault without the complete design.

**What we know, and what we do not know**

- Known: the write mode makes the difference in this design.
- Not known: what happens inside of the block. A simulation does not show it.
- Other users measured faults on the same board: a dual port that reads one address and then
  writes another one changes bits at the first address. Mode 0 was the worst, mode 1 was better, and mode 2 had no
  fault. The bitstreams of the Gowin tool had it too ([yosys issue 6365](https://github.com/YosysHQ/yosys/issues/6365),
  [apicula 558](https://github.com/YosysHQ/apicula/pull/558)).
- **Risk:** the Gowin guide UG285 says that dual port blocks of this chip do not support mode 2. The
  tests above and the tests of these users are the only proof that it works.
- The old fault with 1 bit wide blocks looks alike: the wrong byte was at the address of the access before.
  But those were single port blocks. Nobody tested if the cause is the same.

**Which blocks**

| Design | Blocks | Ports | Write mode |
|---|---|---|---|
| `monitor` | 4 RAM | Both ports read and write | 2, was 0 |
| | 16 program | One port reads and writes (the PC), one reads | 2, was 0 |
| | 4 text and colors | One port reads and writes, one reads | 2, was 0 |
| | 6 LCD, 2 text of the program, 1 SD card | One port writes, one reads | 2, was 1 |
| | 1 math unit | Single port, 16 bits wide. The CPU writes only complete words | 2, from the start |
| `hdmitest` | 8 for text, colors and font | Single port, nobody writes | 2, not changed |
| `system`, `iotest`, `cardtest` | 1 send buffer, 1 SD card | One port writes, one reads | 2, was 1. `system` and `iotest` passed on the board, `cardtest` was not on it |
| | 1 math unit | Single port, 16 bits wide. The CPU writes only complete words | 2, from the start |
| `prime` | 1 send buffer, 1 SD card | One port writes, one reads | 1, not changed |
| | RAM, 4 KB | Single port, 4 bits wide | 0, not changed |
| `cputest` | RAM, 64 KB | Single port, 8 bits wide | 0, not changed |
| `sst` | None | | |

No fault is known in the blocks that were not changed.

**In a write clock** the output of the port is the old byte (mode 0 keeps the byte of the last read). The
simulation has mode 0. So logic must not use the output of a port in the clock after its write.

**Tests:** `python tools/monitor_board.py neighbors` on the board. `python tb/test_netlist.py` for the check of the netlist.

## What the free memory allows

Count 2 KB of data for each free block. This is a count only. A new design must
still build and meet the timing: 67.5 MHz for `system` and `iotest`, 27 MHz for the others.

| Design | Free blocks | More block RAM that fits |
|---|---|---|
| `system`, `iotest` | 39 | 78 KB |
| `cputest` | 14 | 28 KB (92 KB in total, so 128 KB does not fit) |
| `sst` | 46 | 92 KB |
| `monitor` | 1 | 2 KB |

- In `system`, RAM and ROM can each grow from 4 KB to 16 KB and stay in their
  address windows. This needs 12 more blocks (19 used, 27 free). It also needs
  changes in `ram.v`, `rom.v`, `memory_bus.v` and `build.py` (ROM size limit).
- The SDRAM (8 MB) is much larger. It needs a controller. This project does not
  have one.

## How to get these numbers again

Run these in Git Bash, in `tangnano20k`.

1. Build all designs. Each output line shows the BSRAM count.

       python build.py
       python build.py monitor hdmitest

2. Read the block RAM and distributed RAM counts from the nextpnr reports.

       grep -E "BSRAM:|RAM16SDP4:" build/*.nlog

3. See which memory became block RAM (example: `system`). Needs OSS CAD Suite on
   the PATH, and one build of `system` first (for `build/rom.txt`).

       SRC=$(printf '../src/%s.v ' memory_bus peripherals ram rom sd_card spi uart w65c832 addressing_mode reg_mode)
       yosys -p "read_verilog -defer -DTANG_NANO -DRGB_LED -DRAW_CLK_HZ=67500000 -I../src rtl/tang20k_*.v rtl/cpu_clock.v rtl/ws2812.v $SRC; synth_gowin -top tang20k_top -family gw2a" | grep "mapping memory"

One `RAM16SDP4` is one distributed RAM unit (16 x 4 = 64 bits).

## Sources

- [Gowin UG285, BSRAM and SSRAM user guide](https://cdn.gowinsemi.com.cn/UG285E.pdf)
  (version 1.5E), chapter 3: write modes of dual port blocks.
- [Gowin DS226, GW2AR data sheet](https://cdn.gowinsemi.com.cn/DS226E.pdf)
  (version 2.7.1E): block RAM, distributed RAM, SDRAM.
- [Sipeed wiki, Tang Nano 20K](https://wiki.sipeed.com/hardware/en/tang/tang-nano-20k/nano-20k.html):
  block RAM, distributed RAM, SDRAM, SPI flash, card slot.
- [Sipeed schematics](https://dl.sipeed.com/shareURL/TANG/Nano_20K/2_Schematic):
  SPI flash.
- Used counts: nextpnr reports of the builds of 2026-12-24 and 2026-12-25, for `system` and `iotest` of 2026-12-27.
