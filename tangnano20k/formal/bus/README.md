# tangnano20k/formal/bus

Formal proof of the modules around the CPU: a proof, a random simulation and planted defects.
Run `python formal/bus/run.py` from `tangnano20k`. The `fv_*.vh` files hold the properties.
`run.py` puts each one into a copy of its module.

[Up](../README.md)

## Runner and shared files

| File | What it is |
|---|---|
| [`run.py`](run.py) | Runner of the 3 parts. `--only`, `--no-defects` |
| [`defects.py`](defects.py) | Planted defects and the properties that each must break |
| [`fv.vh`](fv.vh) | Macros of the property files (`PROVE`, `LINK`, `ASSUME`, `COVER`) |
| [`bus_rules.v`](bus_rules.v) | Rules of the memory bus and of its early signals: properties of the CPU, input rules of the modules |
| [`models.v`](models.v) | Models of the 4 targets, for the proof of `memory_bus` alone |
| [`sim.v`](sim.v) | Random stimulus for the property files (Icarus Verilog) |
| [`spi_port.v`](spi_port.v) | One SPI port as a program sees it |

## Properties

| File | What it is |
|---|---|
| [`fv_w65c832.vh`](fv_w65c832.vh) | The CPU obeys the bus rules |
| [`fv_memory_bus.vh`](fv_memory_bus.vh) | Memory map for all 2^24 addresses |
| [`fv_bus_ram.vh`](fv_bus_ram.vh) | `memory_bus` with the real `ram.v`: a read gives the right byte in the first clock, a write is done one time |
| [`fv_ram.vh`](fv_ram.vh) | `ram.v` |
| [`fv_rom.vh`](fv_rom.vh) | `rom.v` |
| [`fv_peripherals.vh`](fv_peripherals.vh) | Each peripheral register, with the real SPI and UART |
| [`fv_spi.vh`](fv_spi.vh) | `spi.v` on the pins |
| [`fv_uart.vh`](fv_uart.vh) | `uart.v`: line format and timing |
| [`fv_uart_buffer.vh`](fv_uart_buffer.vh) | `uart_buffer.v`: each byte comes out one time, in order |
| [`fv_multiplier.vh`](fv_multiplier.vh) | `multiplier.v`: operands and product |
| [`fv_times_8.vh`](fv_times_8.vh) | The function `times_8` of the multiplier |
| [`fv_sd_card.vh`](fv_sd_card.vh) | `sd_card.v` with a card on the pins |
| [`fv_sd_cache.vh`](fv_sd_cache.vh) | `sd_cache.v` with a card on the pins |

## This folder

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
