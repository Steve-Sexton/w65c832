# HDMI monitor for the CPU

A new board design for the Tang Nano 20K. The CPU runs a program, and an HDMI
screen shows its registers, flags, counters, stack and memory. You can run the
program, run it slowly, step it, or stop it at a breakpoint. The two buttons make
interrupts.

Pages 1 and 2 below are drawings with example values. `tangnano20k/tools/layout.py`
makes them.

## Stages

| Stage | State | What it adds |
|---|---|---|
| 1. Test picture | Done. Seen on a real screen on 2026-12-24 | Design `hdmitest`: page 1 as a fixed picture, and color bars |
| 2. Live registers | Done. An early build was seen on a real screen on 2026-12-24 | Design `monitor`: the CPU runs a demo slowly. Registers, flags, mode, counters, stack and memory are live |
| 3. Run control | Planned | Run, stop, step, speed, breakpoints, next instruction, history, load a program. PC tool `tools/monitor.py` |
| 4. Buttons | Planned | S1 = IRQ, S2 = NMI, both for 1 s = reset |
| 5. Text and LCD | Planned | Page 2: program output, text LCD, color LCD |
| 6. LCD programs | Planned | Repair `test/serlcd_tang_nano.asm` and `test/winbond_lcd.asm` |

## Stage 1: the test picture

Run these commands in `tangnano20k`:

    python tb/run_monitor_tb.py                     # simulation, about 1 minute
    python build.py hdmitest
    python tools/board.py load build/hdmitest.fs

| Part | What you must see |
|---|---|
| Screen | Page 1, 80 x 30 characters. Nothing on it moves |
| Hold S2 | 8 color bars: black, blue, green, cyan, red, magenta, yellow, white |
| LED 1 | On: the PLL is locked |
| LED 2 | Blinks about one time each second: the pixel clock runs |
| Color LED | Can keep the color of the design before. This design does not drive it |

If the screen stays black:

| LEDs | Do this |
|---|---|
| LED 1 off | The PLL does not run. Load the design again |
| LED 1 on, LED 2 does not blink | The pixel clock does not run. This is a fault of the design |
| LED 1 on, LED 2 blinks | Select the correct input on the screen. Push the plug in again. Try a different cable, then a different screen or TV. Do not use an adapter |

Some screens do not accept 640 x 480 or a DVI signal on HDMI. Then the next thing
to try is 720 x 480 with a 27 MHz pixel clock.

The simulation reads the 8 HDMI pins as a screen does, and compares each character
and each pixel. It does not check the voltage levels, the cable or a real screen.

On 2026-12-24 a user saw page 1 on a real screen, and color bars with S2 down. The text was
a little fuzzy on this screen. It has 1680 x 1050 pixels and must stretch the picture.

## Stage 2: live registers

Run these commands in `tangnano20k`:

    python tb/run_monitor_tb.py                     # simulation, a few minutes
    python build.py monitor                         # needs naken_asm
    python tools/board.py load build/monitor.fs

| Part | What you must see |
|---|---|
| State box | `SLOW` in green. The demo runs at 5 instructions each second |
| Registers, flags, mode, counters | They change with each instruction. A register or flag that changed is yellow |
| Stack and memory | The bytes. A byte that the last instruction wrote is yellow |
| `--` | This part comes in a later stage: NEXT, DATA, HISTORY, BREAKPOINTS, BUTTONS, OUTPUT |
| LEDs 1 to 4 | Count the passes of the demo. One pass takes about 24 seconds |
| Color LED | Red, green, blue, off: a new one for each pass |
| USB serial port | One digit for each pass, 115,200 baud |

The buttons do nothing yet. The program is `asm/monitor_demo.asm`. It goes through 6502
emulation, 65816 mode and 65832 mode with E8 = 1 and E8 = 0. In each mode it shows math,
flags, the stack or a block move.

On 2026-12-24 a user saw an early build on a real screen: the numbers move, changes are
yellow, and the speed is good. The state box BUS WAIT was seen too. No person compared the
values with the right ones. The simulation does this for each character.

| File in `rtl/` | What it does |
|---|---|
| `monitor_top.v` | Pins, video, color LED |
| `monitor_system.v` | Joins the CPU and the parts below |
| `monitor_run.v` | Speed: holds the CPU, and says when to copy the values and paint |
| `monitor_values.v` | Copy of the registers, what changed, counters |
| `monitor_paint.v` | Writes the values to the text memory |
| `monitor_memory_bus.v` | Memory with a second port for the monitor |

`tools/layout.py` has the place, the label and the source of each field. It makes the
table of the painter. The painter writes only to text memory (row and column), so it does
not depend on the video mode. The timing, the size of a character (8 x 16) and the font are
only in `rtl/video`. If the timing changes, look at the time for the painter again.

## Page 1

```
 W65C832 MONITOR    BREAK   breakpoint 1           speed 10 per s      PAGE 1/2

 REGISTERS                FLAGS  P = 05           MODE
 A    00005678  16 bit    N 0  negative           65832       E16 0   E8 0
 X    00000210  32 bit    V 0  overflow
 Y    00002000  32 bit    M 0  A is 8 bit         COUNTERS
 S        01FB            X 0  X, Y are 8 bit     Instructions          1234
 D        0000            D 0  decimal            Clocks               56789
 PC       4012            I 1  IRQ blocked        IRQ                      2
 PBR        00            Z 0  zero               NMI                      1
 DBR        00            C 1  carry              BRK, COP                 0

 NEXT  00:4012   9D 00 00         STA 0000,X
 DATA  00:0210   write  00005678  2 bytes

 HISTORY  newest first          STACK  S + 1      MEMORY  00:0200
 00:4011  INX                   01FC   12         0200  00 00 00 00 00 00 00 00
 00:400F  BNE 4020              01FD   40         0208  00 00 00 00 00 00 00 00
 00:400C  STA 0000,X            01FE   00         0210  78 56 00 00 00 00 00 00
 00:400B  INX                   01FF   34         0218  00 00 00 00 00 00 00 00
 00:4008  LDA #5678             0200   00         0220  00 00 00 00 00 00 00 00
 00:4005  LDX #00000200         0201   00         0228  00 00 00 00 00 00 00 00
 00:4003  REP #30               0202   00         0230  00 00 00 00 00 00 00 00
 00:4002  XFE                   0203   00         0238  00 00 00 00 00 00 00 00

 BREAKPOINTS                             hits 1   BUTTONS
 1 code  00:4012   3 off    opcode off   IRQ off  S1 up   IRQ waits: I flag is 1
 2 write 00:0300   4 off    BRK on       NMI off  S2 up   NMI none
 OUTPUT  count 0042
 SPACE run/stop  S step  N many  +- speed  B break  M memory  R reset  P page
```

## Page 2

```
 W65C832 MONITOR    BREAK   breakpoint 1           speed 10 per s      PAGE 2/2

 PROGRAM OUTPUT  serial port, newest at the bottom
 W65C832 demo
 mode 6502: ok
 mode 65816: ok
 mode 65832: ok
 count 0042




 TEXT LCD  SPI port 1, 20 x 4  COLOR LCD  SPI port 0, 96 x 64, shown 4 x larger
 ┌────────────────────┐
 │Tang Nano running   │
 │w65c832 (32bit 6502)│
 │code                │
 │                    │
 └────────────────────┘

 REGISTERS                                      LCD WINDOW
 A    00005678
 X    00000210
 Y    00002000
 PC    00:4012
 P    nvmxdIzC

 INSTRUCTIONS  1234

 SPACE run/stop  S step  T type to the program  +- speed  R reset  P page
```

The color LCD window is 384 x 256 pixels: 96 x 64 pixels, each 4 x 4.

## What the fields mean

| Color | Meaning |
|---|---|
| Gray | Label |
| White | Value |
| Yellow | Changed by the last step. For memory: written by the last step |
| Cyan | Heading |
| Dark gray | Not in use: the upper digits of a short register, a flag that is 0 |
| Red | The program stopped here |
| Green | Text of the LCD |

| Field | Rule |
|---|---|
| State box | RUN, SLOW, STEP, BREAK, WAIT (WAI), STOPPED (STP), ERROR, BUS WAIT (no SD card), RESET |
| Text right of it | Why it stopped: a breakpoint, `BRK`, `IRQ`, `NMI` or a key |
| NEXT | The instruction at PBR:PC. It runs at the next step |
| DATA | The last data access: address, read or write, value, bytes |
| HISTORY | The last 8 instructions. An interrupt has its own line: `-- IRQ --` |
| STACK | 8 bytes from S + 1 |
| MEMORY | 64 bytes from D, or from an address that you give |
| `--` in place of a byte | I/O (0x8000 to 0xBFFF), or an address from 0x010000 |
| A, X, Y | With 8 bit X and Y, the upper digits of X and Y are 0. The upper digits of A keep their value |
| Instructions | A block move counts as one, plus one after each interrupt in it |
| Clocks | 27 MHz clocks that the CPU used: 2 for each CPU step |
| BUTTONS | S1 and S2 up or down. IRQ: `none`, `waits`, or `waits: I flag is 1`. NMI: `none` or `waits` |

The screen changes after each step or stop. In full speed it changes 4 times each
second, with no yellow.

## Values out of the core

- `src/w65c832.v` has a debug port with the define `DEBUG_PORT`. The define is off
  in all other designs.
- The port shows the registers, flags, state and bus signals. It has one input that
  holds the CPU.
- Proof that the other designs do not change: without the `DEBUG_PORT` blocks, the
  file is equal to the old file, byte for byte. `python tb/check_debug_port.py` checks
  this.
- The `.fs` files can still change, because yosys makes names from line numbers. So
  the board tests must run one more time.
- `formal/run.py` proves the hold: while the CPU is held, no register changes, the bus is
  idle, an NMI is kept, and reset works. A block move that is cut goes on correctly.

## Run control

The CPU stops only before an instruction (`STATE_FETCH_OP_0`). At this place the bus
is idle.

| Case | What happens |
|---|---|
| An NMI while the CPU is held | It is kept. The next step enters the handler |
| An IRQ while the CPU is held | The CPU looks at it when it goes on |
| MVN and MVP | One step moves one byte. In full speed the move is not cut |
| WAI | The screen shows WAIT. The stop comes when an interrupt ends the WAI |
| STP and ERROR | Only a reset helps |
| UART, SPI, tone, color LED | They go on while the CPU is held |

| Function | Values |
|---|---|
| Speed | 1, 2, 5, 10 or 50 instructions each second, or full speed |
| Step | 1 to 9,999,999 instructions |
| Address breakpoints | 4. Each is off, a code address, or a write to an address |
| Code breakpoint | Stops before the instruction |
| Write breakpoint | Stops after the instruction that wrote |
| Opcode breakpoint | 1. Not for code on the SD card |
| BRK or COP, IRQ, NMI | Stops at the first instruction of the handler |

## Controls

| Input | Action |
|---|---|
| S1 | IRQ. One press = one interrupt. It waits while I = 1 |
| S2 | NMI. One press = one interrupt |
| S1 and S2 for 1 s | Reset. Works without a PC |
| No PC | The demo runs at 5 instructions each second. The buttons work |

Keys of the PC tool: SPACE run or stop, S step, N many steps, + and - speed, B
breakpoints, M memory address, R reset, P page, T type to the program, 1 = IRQ, 2 =
NMI, U = S1 and S2 as in `system`, L load a program, Q quit.

The USB serial port runs at 1,000,000 baud. It carries the commands and the UART of
the program. The program still sees 115,200 baud.

## Memory of the `monitor` design

| Address | Content |
|---|---|
| 0x0000 to 0x3FFF | RAM, 8 KB, repeated 2 times |
| 0x4000 to 0x7FFF | Program, 16 KB. The CPU cannot write it. The PC can (stage 3) |
| 0x8000 to 0xBFFF | Peripherals, as in `system` |
| 0xC000 to 0xFFFF | Program and vectors, 16 KB. The CPU cannot write it. The PC can (stage 3) |
| From 0x010000 | SD card, as in `system`. Without a card, an access waits for ever |

The monitor reads memory through the second port of the block RAM. This port has no
wire to the peripherals or the SD card, so a look at memory does not change them.

## Video

| Clock | From | Used by |
|---|---|---|
| 27 MHz | Pin 4 | CPU, memory, run control |
| 126 MHz | PLL, 27 x 14 / 3 | Serializers |
| 25.2 MHz | 126 / 5 | Picture |

- The picture is 640 x 480 at 60 Hz, sent as DVI.
- The HDMI pins are 33 to 40: clock 33 34, blue 35 36, green 37 38, red 39 40.
  Pins 25, 26, 52 and 53 of the connector stay unassigned.
- The RGB LCD connector has the same pins. Do not use both at the same time.
- `iotest` drives pin 53, the DDC clock of HDMI. **Disconnect the HDMI cable before
  `iotest_board.py`.** `system` reads pin 53 at reset. A screen that pulls it low
  starts the SD card program.
- The video code is from the TangNano9K project (MIT). The font is unscii-16 (public
  domain). The notes are in `tangnano20k/rtl/video`.

**No torn picture:** in the vertical blank, the monitor copies all values in one clock,
between two instructions. Then it writes the text memory. This takes about 3,800 clocks
(0.14 ms). No instruction starts in this time. An instruction that does not end (WAI, STP,
no SD card) is copied after 512 clocks.

The painter must be ready before line 512. From there the picture reads row 0 again. It has
27,000 clocks for this.

**Two clocks:** the CPU part runs at 27 MHz, the picture at 25.2 MHz. One signal goes from
one to the other through two flip-flops: the vertical blank. The text and the colors go
through block RAM with two clocks. `tb/check_netlist.py` finds each other path between the
clocks. `build.py` runs it and stops if there is one.

**Block RAM:** some forms of block RAM have faults with these tools or on this board. The
same script checks that the HDMI designs do not have them.

| Fault | How the HDMI designs avoid it |
|---|---|
| 1 bit wide blocks: a write also changes a second byte ([README](../tangnano20k/README.md#block-ram-do-not-use-1-bit-wide-blocks)) | All memories that are written are made of 2048 x 8 parts. yosys makes 4 bit wide blocks from a 4096 x 8 memory, so text, colors and font are split too |
| Byte enables, and the output register of narrow blocks ([647](https://github.com/YosysHQ/apicula/issues/647)) | Not used |
| The output does not keep its value while the enable is 0. Word 0 of a 32 bit wide ROM is wrong ([649](https://github.com/YosysHQ/apicula/issues/649)) | All enables are 1. The data is taken in the next clock. The painter table is two ROMs of 16 bits. The page buffer of the SD card has an enable, as in `system` |
| nextpnr stops at narrow two-port blocks with output registers ([650](https://github.com/YosysHQ/apicula/issues/650)) | No output registers |

A memory with two write ports needs `(* no_rw_check *)`. Without it, yosys builds it from
flip-flops. So the painter reads a byte again if the CPU wrote memory in the same clock.

## Size

| Design | LUT4 | FF | Block RAM | Max CPU clock | Max pixel clock |
|---|---|---|---|---|---|
| `hdmitest` | 288 of 20,736 | 142 | 5 of 46 | No CPU | 171 MHz (needs 25.2) |
| `monitor`, stage 2 | 7,677 of 20,736 | 1,754 | 15 of 46 | 77 MHz (needs 27) | 145 MHz (needs 25.2) |
| `monitor`, all stages, estimate | 10,500 to 12,000 of 20,736 | 3,500 | 39 to 41 of 46 | Above 50 MHz | Above 50 MHz |

In stage 2, yosys leaves out the blocks of program memory that are empty. From stage 3 the
PC can write them. Then the design needs 14 blocks more.

If the block RAM is not enough: 8 bit colors for the LCD window (3 blocks less), or 8 KB
at 0xC000 (4 blocks less).
