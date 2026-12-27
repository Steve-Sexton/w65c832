# Architecture

This text goes with two graphics. All facts come from the code in `src/`.
What each instruction must do: [CPU rules](w65c832-rules.md).

## CPU

![CPU layout: decoders, flags, registers, ALU, state machine and bus port](images/cpu-layout.svg)

### Clock

- The CPU uses `raw_clk` with an enable, `cpu_enable`.
- One CPU step takes 1 `raw_clk` cycle.
- An access to RAM or ROM needs no more cycles. The bus gives these parts the address one edge early.
- An access to an I/O register or to the SD card takes 1 `raw_clk` cycle more. The CPU waits in it (`waited` = 0),
  because these parts put their data out one clock after the address.
- On the Tang Nano 20K, `system` and `iotest` run at 67.5 MHz from a PLL. The other designs
  run at 27 MHz. See [the board guide](../tangnano20k/README.md#clock).
- While the reset button is down, `waited` and `cpu_enable` stay 1.

### Reset

1. The core sets E16, E8, M, X and I to 1. It sets SP to 0x01FF.
2. It waits about 12000 CPU steps. In this time:
   - It holds the SD card reader in reset. This also sets the load count at 0x8013 to 0.
   - It stops the tone.
   - It sets the color LED registers to 0 (LED off).
   - The other peripheral registers and the RAM keep their values. Bytes in the send buffer of the
     serial port still go out.
3. It starts at 0x4000 (ROM). If `button_program_select` is low, it starts at 0xC000 (SD card).

The core does not read a reset vector.

### How one instruction runs

| Step | States | Work |
|---|---|---|
| 1. Fetch | `FETCH_OP_0`, `FETCH_OP_1` | Take an interrupt, or read the opcode at {PBR, PC} |
| 2. Decode | `DECODE` | Select the path from `aaa`, `bbb`, `cc` |
| 3. Address | `FETCH_ABSOLUTE_*`, `FETCH_INDIRECT_*`, `FETCH_DIRECT_PAGE`, `FETCH_STACK_INDEXED`, `FETCH_INDEXED` | Build the effective address `ea` |
| 4. Operand | `FETCH_IMMEDIATE_*` | Read 1 to 4 bytes into `source`. A store does not read its target |
| 5. Execute | `EXECUTE_00_*`, `EXECUTE_01_*`, `EXECUTE_10_*` | ALU work |
| 6. Write back | `WRITEBACK_A`, `_X`, `_Y`, `_MEM_*` | Write the register or memory, set the flags |

Not every instruction uses every step. Some have their own states:

- `BRANCH_*` for branches.
- `PUSH_*` and `POP_*` for the stack.
- `JMP_ABS_*` and `JUMP_LONG` for jumps.
- `MOVE_BLOCK_*` for MVN and MVP.
- `SET_FLAGS_*` for REP and SEP, `RTI_*` for RTI, `STZ` for STZ.
- `TEST_BITS` for TSB and TRB, `CALC_PER` and `CALC_PEI_*` for PER, PEA and PEI.
- `WDM` for the second byte of opcode 0x42. The byte 0xFB runs XFE.
- `DECIMAL` for decimal ADC and SBC. It runs once for each BCD digit.
- `HALTED` for STP and for the halt input. Only reset starts the CPU again.
- `ERROR` for a decode that has no path. Only reset leaves it.

### The two blocks of the state machine

The state machine has two blocks in `src/w65c832.v`:

1. The first block (`always @*`) calculates the next value of each register. It stores nothing.
2. The second block (`always @(posedge raw_clk) if (cpu_enable)`) stores all next values at the same time.
   This is one CPU step.

The next value of a register `X` has the name `X_next`. If a state gives no new value to a register, the
register keeps its value.

`next_state` is a register of its own: the state after an operand fetch. It is not the next value of `state`.
That is `state_next`.

`waited` and `nmi_pending` are not in these two blocks. They can change on each `raw_clk`, also when the CPU
makes no step.

### Interrupts

- The core takes an interrupt between two instructions, in `FETCH_OP_0`. NMI comes first.
- MVN and MVP can also stop for an interrupt between two bytes.
- BRK, COP, IRQ and NMI use one push sequence. Then they read a vector.
- See [Vectors](../README.md#vectors).

## Data bus

![Data bus: CPU, memory_bus, the modules behind it, outside pins and the memory map](images/system-bus.svg)

How wide each bus is, and which pin and board part each peripheral uses: [buses](buses.md).

### Signals

The names are the ports of `memory_bus`. The CPU wire names start with `mem_`.

| Signal | Width | Direction | Meaning |
|---|---|---|---|
| `address` | 24 | CPU to bus | Byte address |
| `data_in` | 8 | CPU to bus | Write data (`mem_write`) |
| `data_out` | 8 | bus to CPU | Read data (`mem_read`) |
| `bus_enable` | 1 | CPU to bus | An access is active |
| `write_enable` | 1 | CPU to bus | The access is a write |
| `bus_halt` | 1 | bus to CPU | Wait |
| `early_address` | 24 | CPU to bus | The value that `address` will have after this clock edge |
| `early_data_in` | 8 | CPU to bus | The same for `data_in` |
| `early_write` | 1 | CPU to bus | 1 only in the clock whose edge starts a write access |
| `bus_fast` | 1 | bus to CPU | `address` belongs to RAM or ROM: do not wait |

### Timing

The block RAM of the FPGA takes its address on a clock edge. If it gets `address`, which is a register,
the data comes one clock late. So RAM and ROM get `early_address`, the value that goes into this register.

RAM and ROM:

1. In one CPU step, the CPU sets the address and `bus_enable`. RAM or ROM takes the early address on the same
   edge. A write is done on this edge.
2. In the next clock the data is there. The CPU makes its next step: it reads the data and sets `bus_enable` to 0.

I/O registers and SD card:

1. In one CPU step, the CPU sets the address and `bus_enable`.
2. The part sees the access and answers on the next `raw_clk` edge. The CPU makes no step on this edge.
3. On the edge after that, the CPU makes a step. It reads the data and sets `bus_enable` to 0.

So `bus_enable` is 1 for 1 cycle (RAM, ROM) or for 2 cycles (all others). Then it is 0 for 1 cycle or more.

Rules for a `memory_bus`:

- The memory map is in `memory_bus`, not in the CPU. The designs `system`, `cputest`, `sst` and `monitor`
  have different maps. `bus_fast` says which addresses are fast.
- `bus_fast` and the choice of `data_out` must use `address`. The data belongs to it. With the early signals
  there would be a logic loop.
- Only RAM and ROM take the early signals. An I/O register must not: the CPU gives an early address also
  in clocks without an access.
- If the CPU makes no step, `early_address` is `address`. So RAM keeps its data.
- Each write has one clock with `early_write` = 1. This is also so when `bus_halt` or a button comes in the access.

A value of 2, 3 or 4 bytes uses one access for each byte.

| Access | Order |
|---|---|
| Reads and stores | Low byte first |
| Read-modify-write (the write) | High byte first |
| Pushes | High byte first |

### What the peripherals need from the bus

The CPU gives each access to the peripherals 2 clocks, and one clock without an access after it.
The peripherals do not need so much: an access can also last one clock, and the next one can follow at once.

- While `write_enable` is 1, the address and the data are right. This is also so in the first clock.
- `data_out` has the register one clock after the address.
- **Send buffer:** one write is a row of clocks with `write_enable` = 1 at 0x800B. The first of them stores
  the byte. So between two writes to 0x800B there must be one clock without such a write. The fetch
  of the next instruction gives this clock.
- **Multiplier:** the product is right from the third clock after the first clock of a write on. So between
  the first clock of the write and the first clock of a read of the product there must be 2 clocks.
  With an access of two clocks and a pause this is always so. A CPU that makes an access in each clock
  gives these 2 clocks with the opcode and one address byte of the read. It must take care of a pull
  or a block move from the product, and of a read that begins before the instruction before it has ended.

### bus_halt

Only the SD card reader uses `bus_halt`.

1. The CPU reads or writes an address in bank 3 or higher.
2. If the 512 byte page is not in the buffer, `bus_halt` goes to 1.
3. The state machine stops. The bus signals do not change. The CPU looks at `bus_halt` on each 2nd `raw_clk` edge.
4. The reader loads the page. Then `bus_halt` goes to 0 and the CPU goes on.

With the define `SD_SECTORS`, `memory_bus` uses `src/sd_cache.v` in place of `src/sd_card.v`:

- The buffer holds `SD_SECTORS` pages. The oldest one goes first.
- `bus_halt` goes to 0 when the byte of the CPU is there. The other bytes of the page come while
  the CPU runs. If the CPU needs another new page in this time, it waits for the end of the load.
- A write does not use the reader, so it does not halt.
- After the last data byte the card gets its 2 CRC bytes, then 8 more clocks with chip select high.
  The SD specification wants this (part 1, 7.3.3.2 and 4.4). The CPU does not wait for it, if it
  needs no other new page. `sd_card.v` leaves this out.

The first load also starts the card. Without a card, the CPU waits and does not go on.

## Memory map

`memory_bus` uses `address[15:14]` as the bank. If `address[23:16]` is not 0, the SD card gets the access.

| Address | Device | Notes |
|---|---|---|
| 0x000000 to 0x003FFF | RAM | 4096 bytes, repeated 4 times |
| 0x004000 to 0x007FFF | ROM | 4096 bytes, repeated 4 times. A write does nothing |
| 0x008000 to 0x00BFFF | Peripherals | Uses `address[5:0]`, so the registers repeat every 64 bytes |
| 0x00C000 to 0xFFFFFF | SD card | Read only. The card byte address is the CPU address |

See the [register table](../README.md#peripheral-registers).

Some registers need a define. Without it, the part does not exist and the design is the same as before the
part was made.

| Define | Part | Address |
|---|---|---|
| `RGB_LED` | Color LED | 0x8014 to 0x8016 |
| `UART_BUFFER=2048` | Send buffer of the serial port, 2048 bytes. The number is a power of 2 | Bits 0 and 2 of 0x800D |
| `MULTIPLIER` | Multiplier, 32 x 32 bits. With `MULTIPLIER_BLOCK` too, it is a multiplier block of the Gowin FPGA in place of LUTs | 0x8020 to 0x802F |
| `MATH_UNIT` | [Math unit](math-unit.md) with its own programs. The CPU waits if it uses the unit while a program runs | 0x8030 to 0x803F |

`system`, `iotest` and `cardtest` have all of them. `prime` has the first three, with the multiplier made of LUTs. `monitor` has the color LED and the math unit.

With the define `RGB_LED`, the color LED registers (0x8014 to 0x8016) leave the core as `rgb[23:0]`.
With the define `MATH_UNIT`, the interrupt request of the math unit leaves the core as `math_irq`. The CPU does not use this
signal itself. `monitor_system.v` joins it with button S1, `tang20k_system.v` joins it with the pin `irq_n`. Both send the result to `irq`.

## Modules

| Module | File | Work |
|---|---|---|
| `w65c832` | `src/w65c832.v` | CPU. It contains `memory_bus` |
| `w65c832_buttons` | `src/w65c832_buttons.v` | Top level of the iceFUN build: the CPU, with two registers behind the reset button and the halt button. The CPU gives RAM and ROM an early address, so these buttons must change only at the clock edge |
| `addressing_mode` | `src/addressing_mode.v` | Opcode bits to addressing mode and operand length |
| `reg_mode` | `src/reg_mode.v` | E16, E8, M, X to the sizes of A, X and Y |
| `memory_bus` | `src/memory_bus.v` | Selects the device for each address |
| `ram` | `src/ram.v` | 4096 bytes of RAM |
| `rom` | `src/rom.v` | 4096 bytes of ROM, from `rom.txt` |
| `peripherals` | `src/peripherals.v` | Registers, tone generator, ports, button, color LED registers (`RGB_LED`) |
| `uart` | `src/uart.v` | Serial port |
| `uart_buffer` | `src/uart_buffer.v` | Bytes that wait for the serial port (`UART_BUFFER`) |
| `multiplier` | `src/multiplier.v` | 32 x 32 bit multiplier (`MULTIPLIER`). Made of LUTs, or of one multiplier block (`MULTIPLIER_BLOCK`). nextpnr does not check the time of the block: a proof shows that it always has 2 clocks |
| `math_unit` | `src/math_unit.v` | Fixed point calculator with 32 registers and its own programs (`MATH_UNIT`). In `monitor`, `system`, `cardtest` and `iotest` |
| `spi` | `src/spi.v` | SPI controller, used 2 times |
| `sd_card` | `src/sd_card.v` | SD card reader with a 512 byte page |
| `sd_cache` | `src/sd_cache.v` | SD card reader with 2, 4, 8 ... pages. In place of `sd_card` with the define `SD_SECTORS` |
| `ws2812` | `tangnano20k/rtl/ws2812.v` | Sends `rgb` to the color LED of the board. Not part of the core |
| `cpu_clock` | `tangnano20k/rtl/cpu_clock.v` | PLL and reset of `system` and `iotest`. Not part of the core |

Constants are in `src/addressing_mode.vinc` and `src/reg_mode.vinc`.

The Tang Nano 20K test builds `cputest` and `sst` replace `memory_bus` with a module in `tangnano20k/rtl/`. See [testing](testing.md).

### Files that no design uses

| File | What it is |
|---|---|
| `src/flash_rom.v` | Winbond flash reader. The SD card reader replaced it |
| `src/eeprom.v` | AT93C86A EEPROM reader |
| `src/sd_card_sdhc.v` | A second SD card reader, for SDHC |
