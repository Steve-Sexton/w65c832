# Buses and board connections

**Short answer:**

| Bus | Width | Note |
|---|---|---|
| Address bus of the CPU | **24 bits** | 16 MB of addresses |
| Data bus of the CPU | **8 bits** | Two buses, one for each direction: write data and read data |
| Registers A, X, Y and the ALU | 32 bits | Inside of the CPU only |
| One 32 bit value | 4 accesses | One access for each byte |
| Each signal on the board | 1 bit | The wide buses do not leave the FPGA |

There are two main designs for the Tang Nano 20K. They have the same CPU and the same bus widths.

| Design | What is in the FPGA | Picture |
|---|---|---|
| `system` | CPU, memory, peripherals | [Board connections of `system`](#design-system-from-the-bus-to-the-board) |
| `monitor` | CPU, memory, peripherals, **and the W65C832 Monitor around them** | [Board connections of `monitor`](#design-monitor-the-w65c832-monitor-around-the-cpu) |

**The W65C832 Monitor is not a part of the CPU.** It is a separate part next to it. The CPU also works
without it: the design `system` has no monitor.

See also: [architecture](architecture.md) (how the bus works), [pins](fpga-pins.md) (all header pins)
and [HDMI monitor](hdmi-monitor.md) (how to use it).

## Bus widths

This picture is for `system`. A thicker line has more bits.

![The CPU has a 24 bit address bus and 8 bit data buses to memory_bus. RAM and ROM get 12 address bits, the peripherals 6, the SD card reader 24. Below: a 32 bit value needs 4 accesses.](images/bus-widths.svg)

In the Verilog files, the module `w65c832` also contains `memory_bus`. The pictures show the two apart,
because they do different work.

### What each part gets

"No" = the part has no such bus. All widths are in bits.

| Part | Address | Write data | Read data | In `system` | In `monitor` |
|---|---|---|---|---|---|
| `memory_bus` | 24 | 8 | 8 | Yes | Yes, with a second port |
| RAM | 12 (`system`), 11 for each block (`monitor`) | 8 | 8 | 4 KB | 8 KB |
| ROM or program memory | 12 (`system`), 11 for each block (`monitor`) | No (`system`), only from the PC (`monitor`) | 8 | 4 KB | 32 KB |
| Peripherals | 6 | 8 | 8 | Yes | Yes |
| SD card reader | 24 | No | 8 | From 0x00C000 | From 0x010000 |

- RAM and ROM use the **early** address: the same 24 bit value, one clock before. See
  [timing](architecture.md#timing).
- The bus also has 5 control lines of 1 bit each. Their names are in
  [signals](architecture.md#signals).
- The memory of `monitor` has 20 blocks of 2 KB. The upper address bits select the block.

### Inside of the peripherals

The CPU reads and writes one byte at a time. The parts behind the registers have these widths:

| Part | Address | Data | Output or input of the part |
|---|---|---|---|
| Serial port | One register for each direction | 8 bits to send, 8 bits received | 1 line out, 1 line in |
| SPI port 0 | One register for each direction | 8 bits to send, 8 bits received | Clock, data out, data in |
| SPI port 1 | One register for each direction | 8 bits to send, 8 bits received | Clock, data out, data in, chip select |
| Ports | 2 registers | 1 bit and 4 bits in use | 5 lines out |
| Tone | 1 register | 8 bits | 2 lines out |
| Color LED | 3 registers | 8 bits each | 24 bits to `ws2812`. It sends them on 1 line |
| Button | 1 register | 1 bit in use | 1 line in |
| Multiplier, only in `system` | 4 bits | 8 bits | None. 32 x 32 bits give 64 bits |
| [Math unit](math-unit.md), in `monitor`, `system`, `cardtest` and `iotest` | 4 bits | 8 bits | 1 line: interrupt request `math_irq`. Inside, it multiplies 32 x 32 bits, and its program memory gives 16 bits in each clock |
| Load count of the SD card | 1 register | 8 bits, read only | None |

## Design `system`: from the bus to the board

Read each row from the left to the right: bus, part in the FPGA, signal, FPGA pin, part on the board.
The arrow shows the direction of the signal.

![Four columns: memory_bus, the part in the FPGA, the FPGA pin and the part on the board, for each signal of the design system. At the bottom: SDRAM, SPI flash, audio amplifier, HDMI plug, RGB LCD connector and clock chip are not used.](images/bus-system-board.svg)

| Part on the board | Address for the CPU | Lines | FPGA pins |
|---|---|---|---|
| Chip BL616, then USB to the PC | 0x800B to 0x800D | 1 out, 1 in | 69 out, 70 in |
| microSD slot, SPI mode | 0x00C000 to 0xFFFFFF | Clock, 1 data out, 1 data in, select | 83, 82, 84, 81 |
| Header: SPI port 0 | 0x8001 to 0x8005 | Clock, 1 data out, 1 data in | 80, 42, 41 |
| Header: SPI port 1 | 0x800E to 0x8012 | Clock, 1 data out, 1 data in, select | 72, 49, 86, 55 |
| Header: `ioport[0]` to `ioport[4]` | 0x8008 (bit 0), 0x800A (bits 0 to 3) | 5 out | 73, 74, 75, 85, 77 |
| LED 0 to LED 4 | The same bits. 1 = on | 5 out | 15, 16, 17, 18, 19 |
| LED 5 | None. On while the SD card is selected | 1 out | 20 |
| Header: speaker | 0x8009 | 2 out | 56, 54 |
| Color LED | 0x8014 to 0x8016 | 1 out | 79 |
| Button S2 | 0x8000 | 1 in | 87 |
| Button S1 | None. Reset of the CPU | 1 in | 88 |
| Header: IRQ, NMI | None. Direct to the CPU | 2 in | 27, 28 |
| Header: `program_select` | None. Direct to the CPU | 1 in | 53 |
| 27 MHz oscillator | None. Goes to the PLL | 1 in | 4 |

RAM, ROM and the multiplier have no pin. They are only in the FPGA.

## Design `monitor`: the W65C832 Monitor around the CPU

Three zones:

1. **Left:** the CPU, and below it the memory and the peripherals.
2. **Middle, pink:** the W65C832 Monitor. It looks at the CPU and controls it.
3. **Right:** the parts on the board, outside of the FPGA.

![Left: CPU, memory_bus, block RAM, peripherals and SD card reader. Middle: the W65C832 Monitor as a separate part with buttons, run control, values, screen, memory access, PC link and two LCD models. Right: oscillator, buttons, HDMI plug, USB chip, LEDs, color LED and microSD slot with their pins.](images/bus-monitor-board.svg)

### Between the CPU and the monitor

The first 7 rows are the debug port of the CPU. It exists only with the define `DEBUG_PORT`, and only
`monitor` sets it.

| Signal | Bits | Direction | What it does | Part of the monitor |
|---|---|---|---|---|
| `dbg` | 230 | CPU to monitor | All registers, flags and bus signals | Run control, values, history, PC link |
| `dbg_stop` | 1 | Monitor to CPU | Holds the CPU before the next instruction | Run control, PC link |
| `dbg_mem_address` | 24 | Monitor to memory | Address of the second memory port. The monitor uses 16 bits, the upper 8 are 0 | Memory access |
| `dbg_mem_data_in` | 8 | Monitor to memory | Write data | PC link |
| `dbg_mem_write` | 1 | Monitor to memory | The access is a write | PC link |
| `dbg_mem_data_out` | 8 | Memory to monitor | Read data | Memory access |
| `dbg_mem_busy` | 1 | CPU to monitor | The CPU writes on this clock edge: read again | Memory access |
| `irq`, `nmi`, reset | 1 each | Monitor to CPU | From the buttons or from the PC. `irq` comes from the math unit too | Buttons |
| `program_select` | 1 | Monitor to CPU | Start address: 0x4000 or 0xC000 | PC link |

### Between the peripherals and the monitor

These signals go to header pins, S2 or USB in `system`. Here they stay in the FPGA.

| Signal | Bits | Goes to or comes from |
|---|---|---|
| Serial port of the program | 1 out, 1 in | PC link. It puts the text and the commands on one USB line |
| `math_irq` | 1 out | `monitor_system.v` joins it with the interrupt of S1. The result is `irq` of the CPU |
| Button input, 0x8000 bit 0 | 1 in | 1 = S1 or key 1 was waiting when the interrupt handler started. Only while the buttons are interrupts |
| SPI port 0: clock, data out | 2 | Color LCD |
| SPI port 0: data in | 1 in | Color LCD. 0 = a complete picture waits for the screen, see [pictures without tearing](hdmi-monitor.md#pictures-without-tearing) |
| `ioport[1]`, `ioport[2]`, `ioport[3]` | 3 | Color LCD: reset, data or command, select. Also LEDs 1 to 3 |
| SPI port 1: clock, data out, select | 3 | Text LCD |
| `button_0` | 1 in | Buttons. Only after key U: S2 is then the button of the program |

- **The two LCDs are not real parts.** They are models in the FPGA. You see them on page 2 of the HDMI
  screen.
- The data input of SPI port 0 has only the wait signal of the color LCD. The data input of SPI port 1 is
  always 1.
- The tone has no pin in this design.

### From the monitor and the CPU to the board

| Part on the board | Connected to | Lines | FPGA pins |
|---|---|---|---|
| HDMI plug | Monitor | 3 data pairs and 1 clock pair = 8 lines | Data 35 to 40, clock 33 and 34 |
| Chip BL616, then USB to the PC | Monitor (PC link) | 1 out, 1 in, 1,000,000 baud | 69 out, 70 in |
| Buttons S1, S2 | Monitor | 2 in | 88, 87 |
| LED 0 to LED 4 | Ports of the CPU, 0x8008 and 0x800A | 5 out | 15 to 19 |
| LED 5 | SD card reader: on while the card is selected | 1 out | 20 |
| Color LED | 0x8014 to 0x8016 | 1 out | 79 |
| microSD slot, SPI mode | SD card reader, 0x010000 to 0xFFFFFF | Clock, 1 data out, 1 data in, select | 83, 82, 84, 81 |
| 27 MHz oscillator | CPU, monitor and the PLL of the picture | 1 in | 4 |

### Inside of the monitor

![The 230 bits of the debug port with their fields. The way from the CPU through values, painter, screen memory, text picture, window, encoders and serializers to the HDMI plug. The second memory port with its four users.](images/bus-monitor-inside.svg)

**The 230 bits of `dbg`:**

| Bits | Field | Width |
|---|---|---|
| 31:0 | A | 32 |
| 63:32 | X | 32 |
| 95:64 | Y | 32 |
| 111:96 | S (stack pointer) | 16 |
| 127:112 | D (direct register) | 16 |
| 143:128 | PC | 16 |
| 151:144 | PBR | 8 |
| 159:152 | DBR | 8 |
| 169:160 | Flags: E16, E8, N, V, M, X, D, I, Z, C | 10 |
| 193:170 | Address on the bus | 24 |
| 201:194 | Write data on the bus | 8 |
| 209:202 | Read data on the bus | 8 |
| 217:210 | Opcode | 8 |
| 223:218 | State of the state machine | 6 |
| 224 | I flag, as the IRQ check sees it | 1 |
| 225 | An NMI waits | 1 |
| 226 | The CPU makes a step | 1 |
| 227 | `bus_enable` | 1 |
| 228 | `write_enable` | 1 |
| 229 | `bus_halt` | 1 |

**The way to the screen:** the painter also writes the text of the program and of the text LCD. These
are 8 bits for each character. Each file is explained in [HDMI monitor](hdmi-monitor.md#files).

## Parts on the board that the CPU does not use

| Part | What it is | Connection | Source |
|---|---|---|---|
| SDRAM | 64 Mbit (8 MB), data bus of **32 bits**, in the package of the FPGA | None. The project has no controller for it | [Memory](fpga-memory.md#all-memories-of-the-board), Sipeed wiki |
| SPI flash | 64 Mbit (8 MB). It can hold the FPGA design | None | [Memory](fpga-memory.md#all-memories-of-the-board), Sipeed wiki |
| Audio amplifier MAX98357A | Digital sound input | Shares pins 54, 55 and 56 with the header. `system` puts the tone and an SPI signal there, not sound data for this chip. `monitor` does not use these pins | [Pins](fpga-pins.md#right-header), Sipeed wiki |
| RGB LCD connector, 40 pins | For a screen that you connect | Shares pins with the header and HDMI. No design sends a picture to it | [Pins](fpga-pins.md#pins-of-the-hdmi-designs), Sipeed wiki |
| Clock chip MS5351 | Can make 3 more clocks for the FPGA | None. The designs use only the 27 MHz on pin 4 | Sipeed wiki |
| HDMI plug | Picture | Used by `monitor`. In `system` there is no picture, but pin 53 (`program_select`) is also a wire of the plug | [Pins](fpga-pins.md#right-header) |

**Not confirmed:** if the audio amplifier makes a noise from the signals of `system`. No design drives its
enable pin (51). The pins of the clock chip are also not confirmed, so they are not in this document.

## Sources

| Fact | File |
|---|---|
| Widths at the CPU, debug port | `src/w65c832.v` |
| Widths at RAM, ROM, peripherals, SD card | `src/memory_bus.v`, `tangnano20k/rtl/monitor_memory_bus.v`, `src/peripherals.v` |
| Signals of the designs | `tangnano20k/rtl/tang20k_top.v`, `tang20k_system.v`, `monitor_top.v`, `monitor_system.v` |
| Pins | `tangnano20k/tang20k.cst`, `tangnano20k/monitor.cst` |
| Which parts are in a design | `tangnano20k/build.py` |
| Parts on the board | [Sipeed wiki: Tang Nano 20K](https://wiki.sipeed.com/hardware/en/tang/tang-nano-20k/nano-20k.html), read on 2026-12-26 |
