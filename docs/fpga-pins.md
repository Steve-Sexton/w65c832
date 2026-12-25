# Tang Nano 20K pins

Which header pins can you use? This page answers that for the **system design**
(`tangnano20k/tang20k.cst` and `tangnano20k/rtl/tang20k_top.v`).

The header has 40 pins: 34 FPGA pins, 3 ground, 2 × 3.3 V, 1 × 5 V.
The system design uses 24 of the FPGA pins. 10 are free.

The file `tangnano20k.cst` in the root folder is for an old build target.
This page does not describe it.

The designs `monitor` and `hdmitest` use other pins. See
[Pins of the HDMI designs](#pins-of-the-hdmi-designs).

## Your board version

This page is for versions 3920, 3921, 3922 and **3923**. The header is the same.
The connection to the debugger chip (BL616) is different:

| Pin | Version 3923 | Versions 3920 to 3922 |
|---|---|---|
| 75 | Input of the chip. No resistor | Input of the chip (its boot pin). 10 kΩ to ground |
| 76 | **Output of the chip** | Input and output of the chip |
| 86 | Input and output of the chip | Input and output of the chip |

**Do not use pin 76 as an output of your design.** On all these versions, the
chip can drive it too.

Version 3850 has a different header. There, pin 71 is not on the header, and
pins 71 to 74 go to the debugger chip.

## Free pins

### Free, nothing else on the board uses it

| Pin | Header | Bank |
|---|---|---|
| **71** | right | 1 |

This is the only one.

### Free in this project, but shared with a part on the board

If you do not use that part, you can usually use the pin. Read the note.

| Pin | Header | Board part on the pin | Note |
|---|---|---|---|
| 29 | left | LCD connector (blue) | |
| 30 | left | LCD connector (blue) | |
| 31 | left | LCD connector (blue) | |
| 48 | right | LCD connector (data enable) | |
| 25 | left | LCD connector (HSYNC), HDMI CEC | HDMI CEC has a 27 kΩ pull-up, through 100 Ω |
| 26 | left | LCD connector (VSYNC), HDMI hot plug detect | 5.1 kΩ to ground |
| 52 | right | HDMI DDC data | 2.2 kΩ pull-up. The FPGA also names this pin SCLK (configuration) |
| 51 | right | Audio amplifier enable | |
| 76 | right | Debugger chip (BL616) | **This chip can drive the pin**, on all versions (see [Your board version](#your-board-version)). The same chip does USB serial and programming |

## Picture

![Top view of the board with both headers. Each pin shows its FPGA number, its signal, the board part on it and the word USED, FREE, SHARED, POWER or GND. Only pin 71 is FREE.](images/fpga-pins.svg)

## All header pins

- Order: from the USB end to the HDMI end.
- **State:** USED = the system design uses it. FREE = free, no board part.
  SHARED = free in the design, but a board part is on the pin.
- Direction is seen from the FPGA.
- All banks run at 3.3 V.

### Left header

| Pin | State | Signal | Direction | Board function | Bank | Voltage |
|---|---|---|---|---|---|---|
| 73 | USED | `ioport[0]` | out | none | 1 | 3.3 V |
| 74 | USED | `ioport[1]` | out | none | 1 | 3.3 V |
| 75 | USED | `ioport[2]` | out | Debugger chip (BL616). Versions 3920 to 3922: 10 kΩ to ground | 1 | 3.3 V |
| 85 | USED | `ioport[3]` | out | SD card DAT1, 10 kΩ pull-up | 0 | 3.3 V |
| 77 | USED | `ioport[4]` | out | LCD clock | 1 | 3.3 V |
| 15 | USED | `led_n[0]` | out | LED 0 | 6 | 3.3 V |
| 16 | USED | `led_n[1]` | out | LED 1 | 6 | 3.3 V |
| 27 | USED | `irq_n` | in | LCD blue | 5 | 3.3 V |
| 28 | USED | `nmi_n` | in | LCD blue | 5 | 3.3 V |
| 25 | SHARED | not used | | LCD HSYNC, HDMI CEC | 5 | 3.3 V |
| 26 | SHARED | not used | | LCD VSYNC, HDMI hot plug detect | 5 | 3.3 V |
| 29 | SHARED | not used | | LCD blue | 5 | 3.3 V |
| 30 | SHARED | not used | | LCD blue | 5 | 3.3 V |
| 31 | SHARED | not used | | LCD blue | 5 | 3.3 V |
| 17 | USED | `led_n[2]` | out | LED 2, LCD touch | 6 | 3.3 V |
| 20 | USED | `led_n[5]` | out | LED 5, LCD touch | 6 | 3.3 V |
| 19 | USED | `led_n[4]` | out | LED 4, LCD touch | 6 | 3.3 V |
| 18 | USED | `led_n[3]` | out | LED 3, LCD touch | 6 | 3.3 V |
| 3V3 | POWER | | | 3.3 V | | 3.3 V |
| GND | GND | | | ground | | |

### Right header

| Pin | State | Signal | Direction | Board function | Bank | Voltage |
|---|---|---|---|---|---|---|
| 5V | POWER | | | USB 5 V, through fuse | | 5 V |
| GND | GND | | | ground | | |
| 76 | SHARED | not used | | Debugger chip (BL616) | 1 | 3.3 V |
| 80 | USED | `spi_clk_0` | out | SD card DAT2, 10 kΩ pull-up | 0 | 3.3 V |
| 42 | USED | `spi_mosi_0` | out | LCD red | 4 | 3.3 V |
| 41 | USED | `spi_miso_0` | in | LCD red | 4 | 3.3 V |
| 56 | USED | `speaker_p` | out | Audio amplifier, bit clock input | 3 | 3.3 V |
| 54 | USED | `speaker_m` | out | Audio amplifier, data input | 3 | 3.3 V |
| 51 | SHARED | not used | | Audio amplifier enable | 3 | 3.3 V |
| 48 | SHARED | not used | | LCD data enable | 3 | 3.3 V |
| 55 | USED | `spi_cs_1` | out | Audio amplifier, left/right clock input | 3 | 3.3 V |
| 49 | USED | `spi_mosi_1` | out | LCD backlight enable, 27 kΩ pull-up through 100 Ω | 3 | 3.3 V |
| 86 | USED | `spi_miso_1` | in | Debugger chip (BL616) | 0 | 3.3 V |
| 79 | USED | `rgb_led` | out | Color LED (WS2812) data, 5.1 kΩ to ground | 0 | 3.3 V |
| GND | GND | | | ground | | |
| 3V3 | POWER | | | 3.3 V | | 3.3 V |
| 72 | USED | `spi_clk_1` | out | none | 1 | 3.3 V |
| 71 | FREE | not used | | none | 1 | 3.3 V |
| 53 | USED | `program_select` | in | HDMI DDC clock, 2.2 kΩ pull-up | 3 | 3.3 V |
| 52 | SHARED | not used | | HDMI DDC data, 2.2 kΩ pull-up | 3 | 3.3 V |

## Pins of the HDMI designs

`monitor` and `hdmitest` use no header pin for a signal of their own: only the LEDs and
the color LED are also on the header.

| Pin | Signal | Part | Design |
|---|---|---|---|
| 33, 34 | `tmds_clk_p`, `tmds_clk_n` | HDMI clock, 64.8 MHz | Both |
| 35, 36 | `tmds_d_p[0]`, `tmds_d_n[0]` | HDMI blue and sync | Both |
| 37, 38 | `tmds_d_p[1]`, `tmds_d_n[1]` | HDMI green | Both |
| 39, 40 | `tmds_d_p[2]`, `tmds_d_n[2]` | HDMI red | Both |
| 4 | `clk` | 27 MHz oscillator | Both |
| 15 to 20 | `led_n[0]` to `led_n[5]` | LEDs | Both |
| 87 | `s2` | Button S2 | Both |
| 88 | `s1` | Button S1 | `monitor` |
| 69, 70 | `uart_tx`, `uart_rx` | USB serial | `monitor` |
| 81 to 84 | `sd_dat3`, `sd_cmd`, `sd_clk`, `sd_dat0` | SD card slot | `monitor` |
| 79 | `rgb_led` | Color LED | `monitor` |

- Pins 33 to 40 are not on the header. The connector for an RGB LCD has the same pins: do
  not use both at the same time.
- Pins 25, 26, 52 and 53 also go to the HDMI connector. These designs do not use them.
- `iotest` drives pin 53. **Unplug the HDMI cable before `iotest_board.py`.** `system` reads
  pin 53 at reset: a screen that pulls it low starts the SD card program.

## Pins that are used and are not on the header

| Pin | Signal | Direction | Part |
|---|---|---|---|
| 4 | `clk` | in | 27 MHz oscillator. A PLL makes the 67.5 MHz of the design from it |
| 88 | `s1` | in | Button S1, high when pressed |
| 87 | `s2` | in | Button S2, high when pressed |
| 69 | `uart_tx` | out | USB serial, to the debugger chip |
| 70 | `uart_rx` | in | USB serial, from the debugger chip |
| 83 | `sd_clk` | out | SD card clock |
| 82 | `sd_cmd` | out | SD card CMD (data to the card) |
| 84 | `sd_dat0` | in | SD card DAT0 (data from the card) |
| 81 | `sd_dat3` | out | SD card DAT3 (card select) |

The LEDs (15 to 20) and the color LED (79) are also used. They are on the
header, so they are in the tables above.

The SD card slot also connects to header pins 85 (DAT1) and 80 (DAT2). The
design uses the card in SPI mode, which does not use DAT1 and DAT2. It drives
pins 85 and 80 with other signals.

## The other designs

| Design | Constraints file | Pins it uses |
|---|---|---|
| system | `tang20k.cst` | All pins above |
| cputest | `cputest.cst` | 4, 15 to 20, 69, 70, 79 |
| sst | `cputest.cst` | 4, 15 to 20, 69, 70, 79 |
| iotest | `tang20k.cst` | The same pins as system |

cputest and sst do not assign the other pins.

> **Warning: iotest drives pins that are inputs in the system design.**
> Before you load it, **disconnect everything from the header and remove the
> SD card.**

| Pin | Signal | In system | In iotest |
|---|---|---|---|
| 27 | `irq_n` | input | the FPGA drives it |
| 28 | `nmi_n` | input | the FPGA drives it |
| 41 | `spi_miso_0` | input | the FPGA drives it |
| 86 | `spi_miso_1` | input | the FPGA drives it |
| 53 | `program_select` | input | the FPGA drives it |
| 84 | `sd_dat0` | input | the FPGA drives it |

iotest also drives all the system outputs. It only reads S1, S2 and `uart_rx`.

## Electrical notes

**Levels**

- All I/O banks run at 3.3 V.
- Do not connect a 5 V signal to an I/O pin.

**Pull-ups and pull-downs set in `tang20k.cst`**

| Setting | Signals (pin) |
|---|---|
| Pull-up | `uart_tx` (69), `uart_rx` (70), `sd_dat0` (84), `sd_dat3` (81), `program_select` (53), `spi_miso_0` (41), `spi_miso_1` (86), `irq_n` (27), `nmi_n` (28) |
| Pull-down | `s1` (88), `s2` (87) |
| None | all other signals |

`cputest.cst` sets a pull-up on pins 69 and 70 only.

Resistors on the board (in the table of header pins) stay active with every
design.

**LEDs:** an LED is on when its pin is low. Each has a 510 Ω resistor to 3.3 V.

**Power pins**

- **5V:** the USB 5 V after fuse FU1. The schematic marks the fuse 6 V, 2 A.
  The whole board uses this supply too. There is no diode between the pin and
  the fuse, so a supply that you connect here also reaches the USB connector.
- **3V3:** the output of the 3.3 V regulator on the board.

This page gives no current limit for the 3V3 pins or the I/O pins. We did not
confirm one.

## How to add a signal

Example: show the synchronized IRQ request on pin 71.

1. In `tangnano20k/tang20k.cst`, add:

   ```
   IO_LOC "irq_out" 71;
   IO_PORT "irq_out" IO_TYPE=LVCMOS33 PULL_MODE=NONE;
   ```

2. In `tangnano20k/rtl/tang20k_top.v`, add the port. Put a comma after the
   port before it.

   ```verilog
     output       rgb_led,
     output       irq_out
   );
   ```

3. In the same file, connect it. Put a comma after the connection before it.

   ```verilog
     .rgb_led        (rgb_led),
     .irq_out        (irq_out)
   );
   ```

4. In `tangnano20k/rtl/tang20k_system.v`, add the same port. Before `endmodule`, drive it:

   ```verilog
   assign irq_out = irq_sync[1];
   ```

Then check these points:

- **iotest** uses the same `.cst` file. To test the new pin there, add the
  port to `tangnano20k/rtl/iotest_top.v` too.
- **An input** from outside is not in step with `clk`. Send it through two
  flip-flops, as `irq_sync` does.
- **A shared pin:** disconnect the board part first (LCD, HDMI cable, SD card).
- Update the tables and the picture on this page.

## Sources

- The `.cst` and `.v` files in `tangnano20k/`.
- [Sipeed wiki: Tang Nano 20K](https://wiki.sipeed.com/hardware/en/tang/tang-nano-20k/nano-20k.html)
  and its [pin map](https://wiki.sipeed.com/hardware/zh/tang/tang-nano-20k/assets/nano_20k/tang_nano_20k_pinlabel.png)
  (header order). It shows pins 41 and 42 in bank 5. The schematics and the
  tool data say bank 4.
- [Sipeed schematics](https://dl.sipeed.com/shareURL/TANG/Nano_20K/2_Schematic),
  versions 3850, 3920, 3921 (also for 3922) and 3923 (board parts, resistors,
  fuse, banks).
- [Sipeed examples](https://github.com/sipeed/TangNano-20K-example) (`.cst` files).

See also: [FPGA fabric](fpga-fabric.md) and [FPGA memory](fpga-memory.md).
