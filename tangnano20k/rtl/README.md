# tangnano20k/rtl

Verilog of the Tang Nano 20K designs: top modules and board parts. The CPU and its parts are in [../../src](../../src/README.md).
[../build.py](../build.py) has the file list of each design. Subfolder: [video](video/README.md) (HDMI output).

[Up](../README.md)

## `system`, `cardtest` and `iotest`

| File | What it is |
|---|---|
| [`tang20k_top.v`](tang20k_top.v) | Top module of `system`: pins, clock and `tang20k_system.v` |
| [`tang20k_system.v`](tang20k_system.v) | The core and the board parts around it, on one clock |
| [`cpu_clock.v`](cpu_clock.v) | PLL from 27 MHz to the CPU clock, and reset until the PLL is ready |
| [`ws2812.v`](ws2812.v) | Driver of the color LED |
| [`iotest_top.v`](iotest_top.v) | `system` with test devices inside the FPGA: SD card model, SPI loops, meters |

## `cputest` and `sst`

| File | What it is |
|---|---|
| [`cputest_top.v`](cputest_top.v) | Top module: the CPU with a memory that the PC controls |
| [`cputest_memory_bus.v`](cputest_memory_bus.v) | Takes the place of `memory_bus.v`: 64 KB of RAM and a serial link (`cputest`) |
| [`sst_memory_bus.v`](sst_memory_bus.v) | Takes the place of `memory_bus.v`: runs one instruction from any state (`sst`) |
| [`serial.v`](serial.v) | Serial port 8N1. Also used by `monitor` |

## `dsptest`

Test of the multiplier blocks and of one port block RAM for the math unit. No CPU. See
[testing.md](../../docs/testing.md#multiplier-blocks-and-block-ram-dsptest).

| File | What it is |
|---|---|
| [`dsptest_top.v`](dsptest_top.v) | Top module: the 6 cases, the lines for the PC, LEDs. Uses `cpu_clock.v` and `ws2812.v` |
| [`dsptest_multiply.v`](dsptest_multiply.v) | Operands, a multiplier made of LUTs with one product in each clock, 12 blocks `MULT36X36`, comparison |
| [`dsptest_ram.v`](dsptest_ram.v) | 4 block RAMs `SP` with their content, the access order of the math unit, comparison |

## `monitor` and `hdmitest`

| File | What it is |
|---|---|
| [`monitor_top.v`](monitor_top.v) | Top module of `monitor` |
| [`monitor_system.v`](monitor_system.v) | The monitor without video: CPU, memory, run control, values, painter |
| [`monitor_memory_bus.v`](monitor_memory_bus.v) | Takes the place of `memory_bus.v`, with a second memory port for the monitor |
| [`monitor_control.v`](monitor_control.v) | Run, stop, step, speeds and breakpoints |
| [`monitor_values.v`](monitor_values.v) | Copy of registers, counters and state for the screen |
| [`monitor_paint.v`](monitor_paint.v) | Painter: writes the live fields of a page to the text memory |
| [`monitor_lines.v`](monitor_lines.v) | Second part of the painter: the lines NEXT and HISTORY |
| [`monitor_copy.v`](monitor_copy.v) | Last part of the painter: program text and text LCD to the screen |
| [`monitor_disasm.v`](monitor_disasm.v) | Disassembler: one instruction to length, bytes and text |
| [`monitor_history.v`](monitor_history.v) | The last 8 instructions and interrupt entries |
| [`monitor_link.v`](monitor_link.v) | Serial link to the PC, 1,000,000 baud: commands and program text |
| [`monitor_text.v`](monitor_text.v) | Text area: the last 9 lines that the program sent |
| [`monitor_window.v`](monitor_window.v) | Puts the color LCD picture into page 2 |
| [`screen_place.v`](screen_place.v) | Memory place of each character of the 2 pages |
| [`lcd_ssd1331.v`](lcd_ssd1331.v) | Model in hardware of a 96 x 64 color LCD on SPI port 0. Has a mode with two pictures, without tearing |
| [`lcd_text.v`](lcd_text.v) | Model in hardware of a 20 x 4 text LCD on SPI port 1 |
| [`buttons.v`](buttons.v) | Buttons S1 and S2: IRQ, NMI, reset, also from the PC |
| [`hdmi_test_top.v`](hdmi_test_top.v) | HDMI test picture, no CPU (`hdmitest`) |

## This folder

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
