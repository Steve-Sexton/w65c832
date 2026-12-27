# src

Verilog source of the W65C832 core and of the parts around it. The top module for the iceFUN is `w65c832_buttons`.
[../docs/architecture.md](../docs/architecture.md) explains the modules.
[../docs/testing.md](../docs/testing.md#which-test-do-i-run) says which test to run after a change.

[Up](../README.md)

## CPU

| File | What it is |
|---|---|
| [`w65c832.v`](w65c832.v) | The CPU core: state machine (one block calculates the next values, one stores them), registers, ALU. It contains `memory_bus`. The define `DEBUG_PORT` adds the port of the monitor |
| [`w65c832_buttons.v`](w65c832_buttons.v) | Top module of the `Makefile` builds (iceFUN): the core, with two registers behind the reset and halt buttons |
| [`addressing_mode.v`](addressing_mode.v) | Decoder: opcode bits to addressing mode and number of operand bytes |
| [`addressing_mode.vinc`](addressing_mode.vinc) | `MODE_*` constants, included by the core and the decoder |
| [`reg_mode.v`](reg_mode.v) | Decoder: E16, E8, M and X to the size of A and of X and Y |
| [`reg_mode.vinc`](reg_mode.vinc) | `SIZE_8`, `SIZE_16` and `SIZE_32` constants |

## Bus and parts

| File | What it is |
|---|---|
| [`memory_bus.v`](memory_bus.v) | Sends each access to RAM, ROM, peripherals or SD card. RAM and ROM get the address one clock early, so they need no wait clock. Halts the CPU while the card loads |
| [`ram.v`](ram.v) | 4096 bytes of RAM |
| [`rom.v`](rom.v) | 4096 bytes of ROM, loaded from `rom.txt` |
| [`peripherals.v`](peripherals.v) | Registers from 0x8000: button, ports, SPI, UART, sound, color LED (define `RGB_LED`) |
| [`spi.v`](spi.v) | SPI controller with a clock divisor |
| [`uart.v`](uart.v) | Serial port, send and receive |
| [`uart_buffer.v`](uart_buffer.v) | Bytes that wait for the serial port. Only with the define `UART_BUFFER` |
| [`multiplier.v`](multiplier.v) | 32 x 32 to 64 bit multiplier, no sign. Only with the define `MULTIPLIER`. Made of LUTs, or of a Gowin multiplier block with `MULTIPLIER_BLOCK` |
| [`math_unit.v`](math_unit.v) | Fixed point calculator with 32 registers and its own programs. Its header has the register table and the rules of the bus port. `monitor`, `system`, `cardtest` and `iotest` have it, see [math-unit.md](../docs/math-unit.md). Tests: `tb/run_math_tb.py` |
| [`sd_card.v`](sd_card.v) | SD card reader with a buffer of 1 sector. Read only, no SDHC or SDXC |
| [`sd_cache.v`](sd_cache.v) | SD card reader with more than 1 sector. Takes the place of `sd_card.v` with the define `SD_SECTORS` |

## Not used by a design, no test

| File | What it is |
|---|---|
| [`sd_card_sdhc.v`](sd_card_sdhc.v) | Another SD card reader. Reads its commands from `sd_commands.txt` |
| [`sd_commands.txt`](sd_commands.txt) | Command bytes (hex) for `sd_card_sdhc.v` |
| [`eeprom.v`](eeprom.v) | Reader for an AT93C86A EEPROM |
| [`flash_rom.v`](flash_rom.v) | ROM that pages in from a Winbond flash chip. The SD card took its place |

## This folder

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
