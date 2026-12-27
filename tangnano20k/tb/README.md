# tangnano20k/tb

Simulation tests of the core and of the board designs. Run the runners from `tangnano20k`.
[../../docs/testing.md](../../docs/testing.md) says which runner to use and what each shows.
`python tb/run_all.py` runs all of them. A bench (`tb_*.v`) is started by its runner, not by hand.
Subfolders: [bench](bench/README.md) (speed), [compare](compare/README.md) (old CPU against new CPU),
[singlestep](singlestep/README.md) (instruction vectors), [snescpu](snescpu/README.md) (SNES test ROM).

[Up](../README.md)

## Runners

| File | What it is |
|---|---|
| [`run_all.py`](run_all.py) | All tests and proofs that need no board, side by side |
| [`run_cpu_tests.py`](run_cpu_tests.py) | CPU and modules of `src`: unit benches, random 65832 tests, Klaus suites, `qa`, mutants |
| [`run_board_tb.py`](run_board_tb.py) | The board test designs, driven the way the PC drives them |
| [`run_monitor_tb.py`](run_monitor_tb.py) | The HDMI designs `monitor` and `hdmitest` |
| [`run_link_tb.py`](run_link_tb.py) | Serial link of the monitor and its PC tools |
| [`run_math_board_tb.py`](run_math_board_tb.py) | `tools/math_board.py` on the simulated monitor: real CPU, bus, math unit, interrupt. Also with 4 planted defects |
| [`run_system_tb.py`](run_system_tb.py) | The math test of `tools/selftest_board.py` on the simulated `system`: real CPU, bus, math unit, multiplier. Also with planted defects |
| [`run_lcd_tb.py`](run_lcd_tb.py) | Page 2 of the monitor, LCD models, two pictures without tearing, and the 4 LCD programs |
| [`run_dsptest_tb.py`](run_dsptest_tb.py) | The test design `dsptest` with delays, wrong models, planted defects and the PC program. `--netlist` also runs the netlist |
| [`run_control_tb.py`](run_control_tb.py) | Run control and buttons |
| [`run_disasm_tb.py`](run_disasm_tb.py) | Disassembler and history |
| [`check_debug_port.py`](check_debug_port.py) | Proof: while it is not used, the debug port does not change the CPU |
| [`check_buttons_top.py`](check_buttons_top.py), [`tb_buttons_top.v`](tb_buttons_top.v) | The top module of the iceFUN build: registers behind the reset and halt buttons, all other pins go to the core |
| [`check_netlist.py`](check_netlist.py) | Checks of block RAM, multiplier blocks and clocks in the netlist of a design with HDMI or the math unit. `build.py` runs it |
| [`check_dsptest.py`](check_dsptest.py) | Netlist checks of `dsptest`: only flip-flops around the multiplier blocks, form of the block RAM. `build.py` runs it |
| [`test_netlist.py`](test_netlist.py) | The block RAM and multiplier checks of `check_netlist.py`, also with planted defects |
| [`test_led.py`](test_led.py) | Color LED logic of the board tools, with a fake link |
| [`test_monitor.py`](test_monitor.py) | `tools/monitor.py` with a fake link |
| [`test_math.py`](test_math.py) | Assembler, library and reference model of the math unit, with planted defects |
| [`run_math_tb.py`](run_math_tb.py) | `src/math_unit.v` alone: random programs, the bus port at each clock, the netlist, planted defects |

## Helpers and models

| File | What it is |
|---|---|
| [`fast_build.py`](fast_build.py) | Compiles Verilator models fast, for the planted defects |
| [`fast_klaus.cpp`](fast_klaus.cpp) | Clock of `tb_klaus.v` in Verilator |
| [`fast_main.cpp`](fast_main.cpp) | PC and screen of the monitor design in Verilator |
| [`fast_main.vlt`](fast_main.vlt) | Verilator settings for `fast_main.cpp` |
| [`fast_math.cpp`](fast_math.cpp) | Clock of `tb_math_unit.v` in Verilator |
| [`fast_random.h`](fast_random.h) | Gives Verilator the `$random` numbers of Icarus Verilog |
| [`fast_stubs.v`](fast_stubs.v) | Stand-ins for the HDMI signal parts in Verilator |
| [`sim_link.py`](sim_link.py) | The simulated monitor design as the serial port of the PC tools |
| [`lcd_models.py`](lcd_models.py) | Python models of the 2 LCDs and the text area |
| [`math_model.py`](math_model.py) | Reference model of the math unit in Python. Has the table of its exact rules and the clocks |
| [`math_port.py`](math_port.py) | Reference model of the bus port of the math unit: each byte, wait and interrupt with its clock |
| [`math_sp.v`](math_sp.v) | Simulation model of the block RAM SP, for `run_math_tb.py` |
| [`slots.py`](slots.py) | Shared job count of the runners |
| [`cpu_memory.v`](cpu_memory.v) | 64 KB flat memory in place of `memory_bus.v`, for `tb_disasm_core.v` |
| [`flat_memory_bus.v`](flat_memory_bus.v) | 64 KB flat memory in place of `memory_bus.v`, for Klaus, IRQ and opcode benches. With `+slow=1` each second byte is slow, as an I/O register |
| [`dsptest_prims_sim.v`](dsptest_prims_sim.v) | Simulation models of `MULT36X36` (with a delay) and `SP`, also with faults. For `dsptest` |
| [`gowin_prims_sim.v`](gowin_prims_sim.v) | Simulation models of the Gowin PLL, clock divider and serializer |
| [`hdmi_screen.v`](hdmi_screen.v) | A screen on the HDMI pins: decodes and keeps one frame |
| [`monitor_log.v`](monitor_log.v) | Logs what the monitor CPU does and what goes to the screen |
| [`monitor_run.v`](monitor_run.v) | Run control without commands, to compare with `monitor_control.v` |
| [`sd_card_model.v`](sd_card_model.v) | SPI SD card model |
| [`opcodes.txt`](opcodes.txt) | One naken_asm line for each opcode, for `run_disasm_tb.py` |

## Benches of the CPU

| File | What it is |
|---|---|
| [`tb_65832.v`](tb_65832.v) | Random tests of the 65832 modes against a reference model |
| [`tb_opcodes.v`](tb_opcodes.v) | Small opcode programs |
| [`tb_irq.v`](tb_irq.v) | IRQ, NMI, WAI, RTI and cut block moves in all modes |
| [`tb_klaus.v`](tb_klaus.v) | Klaus 6502/65C02 suites and the decimal test |
| [`tb_qa.v`](tb_qa.v) | Runs one program of `qa/` |
| [`tb_decoders.v`](tb_decoders.v) | `reg_mode.v` and `addressing_mode.v` against the README tables |

## Benches of the parts in `src`

| File | What it is |
|---|---|
| [`tb_memory_bus.v`](tb_memory_bus.v) | `memory_bus.v` with `sd_card.v` and the card model |
| [`tb_sd_cache.v`](tb_sd_cache.v) | `memory_bus.v` with `sd_cache.v` (define `SD_SECTORS`) |
| [`tb_sd_miss.v`](tb_sd_miss.v) | The real CPU waits for a new SD sector, and only for the SD card |
| [`tb_reset_bus.v`](tb_reset_bus.v) | Reset in the middle of a bus cycle |
| [`tb_rom_ram.v`](tb_rom_ram.v) | `rom.v` and `ram.v`, all addresses |
| [`tb_peripherals.v`](tb_peripherals.v) | Each register of `peripherals.v` |
| [`tb_spi.v`](tb_spi.v) | `spi.v` at each divisor |
| [`tb_uart.v`](tb_uart.v) | `uart.v` with timed bits |
| [`tb_uart_buffer.v`](tb_uart_buffer.v) | Send buffer (define `UART_BUFFER`) |
| [`tb_multiplier.v`](tb_multiplier.v) | Multiplier (define `MULTIPLIER`), both versions. With `MULTIPLIER_BLOCK` also: 2 clocks for the path before each read |
| [`tb_math_unit.v`](tb_math_unit.v) | `math_unit.v`: runs programs and timed accesses from the file of `run_math_tb.py` |

## Benches of the board designs

| File | What it is |
|---|---|
| [`tb_cputest.v`](tb_cputest.v) | `cputest` through its serial link |
| [`tb_ramtest.v`](tb_ramtest.v) | `asm/ramtest.asm`, also with planted errors |
| [`tb_irqtest.v`](tb_irqtest.v) | `asm/irqtest.asm` |
| [`tb_link.v`](tb_link.v) | A test design with its link on stdin and stdout, so the PC tools run on it |
| [`tb_sst.v`](tb_sst.v) | `sst` with vectors as serial bytes |
| [`tb_iotest.v`](tb_iotest.v) | `iotest`, prints to a file |
| [`tb_system.v`](tb_system.v) | `system` with its serial port on stdin and stdout, for `run_system_tb.py` |
| [`tb_times.v`](tb_times.v) | Clock, reset, baud rate, SPI, sound and LED times of `system`, on the pins |
| [`tb_dsptest.v`](tb_dsptest.v) | `dsptest` from the 27 MHz pin to the serial pin |
| [`tb_ws2812.v`](tb_ws2812.v) | Color LED driver against the WS2812B times |

## Benches of the HDMI designs

| File | What it is |
|---|---|
| [`tb_monitor.v`](tb_monitor.v) | `monitor` without video, each screen after each instruction |
| [`tb_monitor_pins.v`](tb_monitor_pins.v) | `monitor` from the 27 MHz pin to the HDMI pins |
| [`tb_monitor_pc.v`](tb_monitor_pc.v) | `monitor` without video, with the PC tools |
| [`tb_monitor_link.v`](tb_monitor_link.v) | `monitor_link.v` alone |
| [`tb_monitor_text.v`](tb_monitor_text.v) | `monitor_text.v` |
| [`tb_lcd.v`](tb_lcd.v) | The 2 LCD models on the real SPI ports |
| [`tb_control.v`](tb_control.v) | Run control with the real CPU |
| [`tb_buttons.v`](tb_buttons.v) | `buttons.v` |
| [`tb_history.v`](tb_history.v) | History and the 9 printed lines |
| [`tb_hold.v`](tb_hold.v) | A stop does not change the program |
| [`tb_disasm.v`](tb_disasm.v) | Disassembler against a list of cases |
| [`tb_disasm_core.v`](tb_disasm_core.v) | Instruction lengths of the disassembler against the CPU |
| [`tb_hdmi_test.v`](tb_hdmi_test.v) | The whole `hdmitest` design |
| [`tb_hdmi_phy.v`](tb_hdmi_phy.v) | Serializer path of `hdmi_phy.v` |
| [`tb_tmds_encoder.v`](tb_tmds_encoder.v) | `tmds_encoder.v` against the DVI rules |
| [`tb_video_timing.v`](tb_video_timing.v) | Sync and picture times |

## Bench programs

| File | What it is |
|---|---|
| [`tb_control.asm`](tb_control.asm) | Program of `tb_control.v`: all modes, block moves, BRK, COP |
| [`tb_wait.asm`](tb_wait.asm) | WAI and SD card program of `tb_control.v` |
| [`tb_history.asm`](tb_history.asm) | Program of `tb_history.v` |
| [`tb_hold.asm`](tb_hold.asm) | Program of `tb_hold.v` |
| [`tb_monitor.asm`](tb_monitor.asm) | Program of `tb_monitor.v`: all 13 modes |
| [`tb_page2.asm`](tb_page2.asm) | Text for page 2, for `run_lcd_tb.py` |
| [`tb_stall.asm`](tb_stall.asm) | SD card accesses that stall the CPU, for `run_monitor_tb.py` |
| [`tb_times.asm`](tb_times.asm) | Program of `tb_times.v` |
| [`tb_two_pictures.asm`](tb_two_pictures.asm) | One full picture after the other on the color LCD, for `run_lcd_tb.py`. Example for the mode with two pictures |
| `<name>.hex`, `<name>.lst` | For each `.asm` here: the output of naken_asm. The machine code (Intel HEX), and the listing with the address and the bytes of each instruction. Made by [`assemble.py`](../tools/assemble.py) |

## This folder

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
