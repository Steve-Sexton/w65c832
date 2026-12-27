# HDMI monitor for the CPU

A new board design for the Tang Nano 20K. The CPU runs a program, and an HDMI
screen shows its registers, flags, counters, stack and memory. You can run the
program, run it slowly, step it, or stop it at a breakpoint. The two buttons make
interrupts. Page 2 shows the text of the program and two LCDs.

Pages 1 and 2 below are drawings with example values. `tangnano20k/tools/layout.py`
makes them.

## Stages

The picture has 1280 x 720 dots. Before 2026-12-25 it had 640 x 480. The board results in this
table are from the **640 x 480** version. How the new size was found, and what it showed on the
board: [board results](#board-results-sizes-and-bit-rates).

| Stage | State | What it adds |
|---|---|---|
| 1. Test picture | Done. Seen on a real screen on 2026-12-24, the new size on 2026-12-25 | Design `hdmitest`: page 1 as a fixed picture with a white frame and 3 test fields, and color bars |
| 2. Live registers | Done. An early build was seen on a real screen on 2026-12-24 | Design `monitor`: the CPU runs a demo slowly. Registers, flags, mode, counters, stack and memory are live |
| 3. Run control | Done. Tested on the board on 2026-12-25 | Run, stop, step, speed, breakpoints, next instruction, history, load a program. PC tool `tools/monitor.py` |
| 4. Buttons | Done. S1, S2 and the reset with both buttons tested on the board on 2026-12-25 | S1 = IRQ, S2 = NMI, both for 1 s = reset |
| 5. Text and LCD | Done. Program output, text LCD and color LCD tested on the board on 2026-12-25 | Page 2: program output, text LCD, color LCD. Key P |
| 6. LCD programs | Done. `serlcd_tang_nano.asm` and `winbond_lcd.asm` seen on the board on 2026-12-25. `lcd.asm`: only in simulation | Repaired `test/serlcd_tang_nano.asm`, `test/lcd.asm` and `test/winbond_lcd.asm` |

## Stage 1: the test picture

Run these commands in `tangnano20k`:

    python tb/run_monitor_tb.py tb_hdmi_test        # simulation
    python build.py hdmitest
    python tools/board.py load build/hdmitest.fs

| Part | What you must see |
|---|---|
| Screen | Page 1, 80 x 30 characters. Nothing on it moves |
| Edge | One white line, 1 dot wide, on all four sides. On the left side only its upper half. If another part is missing, the screen cuts the picture: use its automatic adjustment |
| Left edge, lower half, and the letters | No colored dots that move. If they do, one color comes at another time than the others: a fault of the design |
| Lower right corner | 3 test fields of black and white, each 1 dot: columns, lines, a chess board. Gray stripes or spots in them = the screen changes the size of the picture |
| Hold S2 | 8 color bars: black, blue, green, cyan, red, magenta, yellow, white |
| LED 1 | On: the PLL is locked. Later it stays on, also if the PLL loses its lock |
| LED 2 | Blinks about one time each second: the pixel clock runs |
| Color LED | Can keep the color of the design before. This design does not drive it |

If the screen stays black:

| LEDs | Do this |
|---|---|
| LED 1 off | The PLL does not run. Load the design again |
| LED 1 on, LED 2 does not blink | The pixel clock does not run. This is a fault of the design |
| LED 1 on, LED 2 blinks | Select the correct input on the screen. Push the plug in again. Try a different cable, then a different screen or TV. Do not use an adapter |

The simulation reads the 8 HDMI pins as a screen does, and compares each dot. It does not
check the voltage levels, the cable or a real screen.

Other screens can refuse 1280 x 720 with a short blank, or a DVI signal on HDMI.

## Board results: sizes and bit rates

The screen is an Acer AL2216W with 1680 x 1050 dots. All sizes were right in the simulation.
"Bit rate" is for each of the 3 color pairs. All results are from 2026-12-24 and 2026-12-25.

**A fixed picture, no CPU in the design:**

| Size | Pixel clock | Bit rate | Result |
|---|---|---|---|
| 640 x 480 | 25.2 MHz | 252 Mbit/s | Picture. The font was a little fuzzy, because the screen must stretch it much |
| 1280 x 720 | 74.25 MHz | 743 Mbit/s | Picture, sharper |
| **1280 x 720, final `hdmitest`** | **64.8 MHz** | **648 Mbit/s** | **Good: white lines, no moving dots, 8 color bars** |
| 1440 x 900, short blank | 89.1 MHz | 891 Mbit/s | Picture, steady, white line on all four sides. Later, `hdmitest` in this size: no moving dots |
| 1440 x 900, normal blank | 106.2 MHz | 1,062 Mbit/s | No picture |
| 1680 x 1050 | 118.8 MHz | 1,188 Mbit/s | No picture |

**The monitor:**

| Size | Bit rate | Phase detector | Start of the serializers | CPU stopped | Busy CPU |
|---|---|---|---|---|---|
| 640 x 480 | 252 Mbit/s | 9 MHz | Old | Not asked | Clean |
| 1440 x 900 | 891 Mbit/s | 13.5 MHz | Old | Moving green dots, shimmer at the letters | Not tested |
| 1440 x 900 | 891 Mbit/s | 13.5 MHz | New | Clean | Picture, then black, again and again |
| 1440 x 900, other route of the serial clock | 891 Mbit/s | 13.5 MHz | New | Clean | Very bad |
| 1440 x 900 | 864 Mbit/s | 27 MHz | New | Not asked | Clean, 1 minute |
| 1280 x 720, trial with a counter on the LEDs | 648 Mbit/s | 27 MHz | New | Not asked | Clean, 1 minute |
| **1280 x 720, final build, in use** | **648 Mbit/s** | **27 MHz** | **New** | Not asked | **Clean, also page 2** |

A person looked at each size for about 1 minute or less. The final build was seen on 2026-12-25. Its `monitor.fs` has the sha256 `bca1773c1ea7...`. The
busy CPU was `asm/monitor_busy.asm` at full speed.

After that, the CPU changed (one step for each clock), and the build got a new placement. This build
(`2e2ca0956f71...`) was seen on 2026-12-25 too, with the busy CPU: clean, also page 2.
The build of `0ca8d28`, the CPU in its new form (`52c322651107...`), was seen on 2026-12-26 with the busy CPU: clean.
The build of `df61fea`, the CPU with the early address (`38fcb87429a1...`), was seen on the same day, also with the busy CPU: clean.
The build with write mode 2 and two pictures (`8a34056476e2...`) was seen on the same day too, with the busy CPU: clean.
The build with the [math unit](math-unit.md) (`536d57e23b5c...`) was seen on the same day too: clean. The CPU ran the ring of [`demos/cube`](../demos/cube/README.md) at that time, not `asm/monitor_busy.asm`.

So 1280 x 720 has a reserve: the same clock parts were also clean with a 33% higher bit rate.
The two sizes without a picture had the old start and a phase detector of 9 MHz and 27 MHz. So
these two results do not prove a speed limit.

### Two faults, and what we know of their causes

**1. The start of the serializers. Proven.** See
[below](#start-of-the-serializers).

**2. A busy CPU disturbed the picture. Strong evidence, not a full proof.** The PLL makes the
serial clock from 27 MHz. It compares the two at its phase detector. At 891 Mbit/s it divided the
27 MHz by 2 first, so it compared only 13.5 million times each second. Then a busy CPU could move
the clock edges too much. With 27 MHz at the phase detector the picture was clean, also at 864
Mbit/s.

- It is not a full proof, because more than one thing changed. The bit rate was also 3% lower, the
  parts had other places in the FPGA, and a short drop of the PLL signal LOCK no longer stops the
  picture. But LOCK never dropped in the two trials with a counter: the LEDs showed the count. The
  counter is not in the final build: the LEDs show the program again.
- The 640 x 480 version had only 9 MHz, and it was clean. Its bits are 3.5 times longer.
- The way of the disturbance is not known: the 27 MHz input of the PLL uses the same clock wires
  as the CPU, and both use the same 1.0 V supply. The PLL cannot get its clock direct from pin 4:
  this package has only the two PLLs at the bottom, and pin 4 belongs to another one.

`check_netlist.py` stops a build if the phase detector does not run at 27 MHz.

### A busy CPU

Do this after each change of the clocks, the video parts or the CPU. No test in the PC can see it.

    python tools/board.py load build/monitor.fs
    python tools/monitor.py asm/monitor_busy.asm

Press **+** until the tool says `full speed`. Then **look at the screen for 1 minute.**

| What you see | What it means |
|---|---|
| A clean picture | Good |
| Dots that move, a shimmer at the letters, or a black screen for a moment | The HDMI signal has no reserve. Do not use this build |

## Use the monitor

Run these commands in `tangnano20k`:

    python build.py monitor                         # needs naken_asm
    python tools/board.py load build/monitor.fs
    python tools/monitor.py                         # keys on the PC, needs pyserial
    python tools/monitor.py my_program.asm          # the same, and it loads this program

`python -m pip install pyserial` installs pyserial. The monitor also works without a PC: the
demo runs at 5 instructions each second, and the buttons work.

| Button | What it does | What you must see |
|---|---|---|
| S1 | IRQ. One press = one interrupt. It waits while the flag I is 1 | Counter IRQ goes up. HISTORY shows `-- IRQ --`. The demo makes the color LED blue for about 1 second |
| S2 | NMI. One press = one interrupt | Counter NMI goes up. HISTORY shows `-- NMI --`. The demo makes the color LED red for about 1 second |
| S1 and S2 for 1 second | Reset of the CPU. Breakpoints and speed stay | All counters start at 0 again |

| Key in `monitor.py` | What it does | What you must see on the HDMI screen |
|---|---|---|
| SPACE | Run or stop | State box: `STEP` in brown with `key`, or `SLOW` or `RUN` in green |
| S | One instruction | The instruction of NEXT goes to the top of HISTORY. Changes are yellow |
| N | Many steps: type a number, then Enter | It runs, then stops with `STEP` and `step done` |
| + and - | Faster and slower: 1, 2, 5, 10, 50 each second, full speed | `speed` in the first line. At full speed the state box is `RUN`, with no yellow |
| B | Breakpoints, see below | The list BREAKPOINTS changes. At a break: `BREAK` in red, with the reason |
| M | Address of the memory window. Only Enter = follow D | MEMORY shows this address |
| 1 and 2 | IRQ and NMI | The same as S1 and S2 |
| R | Reset | All counters start at 0 again |
| L | Load an `.asm` file and run it | PC starts at 4000 (or C000). MEMORY and NEXT show your program. With a breakpoint on the first instruction it stops there |
| P | The other page | Page 1 or page 2. At full speed it can take a quarter of a second |
| T | Type to the serial port of the program. Esc ends this | The PC window and page 2 show the text of the program |
| U | Use of S1 and S2: as interrupts, or as in `system` (S1 = reset, S2 = button of the program) | The PC window shows the new use. The last line of the screen does not change |
| ? | Show the keys | In the PC window |
| Q | End of the tool | The CPU goes on |

If a breakpoint stopped the CPU just before you press SPACE, S or N, the tool shows this stop
first. Press the key again to go on.

| Colors of the state box | |
|---|---|
| Green | `RUN`, `SLOW`: the CPU runs |
| Brown | `STEP`: you stopped it. `WAIT`, `BUS WAIT`, `RESET`: it waits |
| Red | `BREAK`: a breakpoint. `STOPPED` (STP), `ERROR`: only a reset helps |

**Is it stopped, or does it wait?** Look at the two counters:

| Instructions | Clocks | The CPU |
|---|---|---|
| Moves | Moves in small steps | Runs slowly |
| Stands still | Runs fast | Waits for something: `BUS WAIT` = the SD card (a read or a write) or the [math unit](math-unit.md), `WAIT` = an interrupt (WAI) |
| Stands still | Stands still | The monitor stopped it |

**Breakpoints.** Press B, then one key:

| Key | Stop |
|---|---|
| 1 to 4 | At an address. Type it (hex, for example `4012` or `01:2000`) and Enter. Then C = code: before the instruction there. W = write: after the instruction that wrote there. 0 = clear |
| O | Before each instruction with this opcode. Only Enter = off |
| B, I, N | On or off: at the first instruction of the handler of BRK and COP, of IRQ, of NMI |

**Your own program** must start at 0x4000 or 0xC000. It can use 0x0000 to 0x1FFF (RAM),
0x4000 to 0x7FFF and 0xC000 to 0xFFFF. If it uses IRQ, NMI or BRK, it must also have the
vectors, as in the demo.

The demo is `asm/monitor_demo.asm`. It goes through 6502 emulation, 65816 mode and 65832
mode with E8 = 1 and E8 = 0. In each mode it shows math, flags, the stack or a block move.
One pass takes about 24 seconds at 5 instructions each second. LEDs 1 to 4 count the passes.
In a short part of each pass the flag I is 1: an IRQ then waits, and BUTTONS shows it.

`python tools/monitor_board.py` tests the monitor on the board, without a person. It cannot
see the color LCD.

Seen on a real board on 2026-12-24, with an early build of stage 2: the numbers move, changes
are yellow, and the speed is good. `BUS WAIT` was seen too: Instructions stood still, and
Clocks went on. No person compared the values with the right ones. The simulation does this
for each character.

The complete monitor ran on a real board on 2026-12-25, with the 640 x 480 picture (commit
`6a2378f`). `monitor_board.py` passed 14 of 14 tests. A person saw all of this work as described
here:

- S2, single steps and breakpoints. The IRQ counter counted S1.
- S1 and S2 for 1 second: a reset, and the counters went back to 0.
- `serlcd_tang_nano.asm`: its 3 lines on the text LCD.
- `winbond_lcd.asm`: the Mandelbrot picture on the color LCD.

`lcd.asm` ran only in simulation. With the 1280 x 720 picture, all 14 tests of
`monitor_board.py` passed on the board on 2026-12-25. The list above is not yet repeated.

## Programs with an LCD

Page 2 shows two LCDs. They are not real parts: the design makes them, and they listen to
the SPI ports of the CPU. So you need no wires.

| LCD | Where | What it understands |
|---|---|---|
| Text, 20 x 4 | SPI port 1 | Characters. The bytes 0x7C 0x2D (a bar and `-`) clear it. Other commands (0x7C or 0xFE and one more byte) do nothing |
| Color, 96 x 64 | SPI port 0. PORT1 bit 0 = reset, bit 1 = D/C, bit 2 = CS | SSD1331: column and row window, remap, pixels with 8 or 16 bits. The commands that draw lines, copy and scroll do nothing. One more mode: [two pictures](#pictures-without-tearing) |

Run these commands in `tangnano20k`. The design `monitor` must be on the board. After the
first command, press these keys in the PC window: **+ three times** (until it says `full
speed`), then **P** (page 2). The board keeps the speed and the page for the next program. Q
ends the tool.

| Command | What to do | What you must see on page 2 |
|---|---|---|
| `python tools/monitor.py ../test/serlcd.asm` | | TEXT LCD: `A: 1234ABCD` |
| `python tools/monitor.py ../test/serlcd_tang_nano.asm` | | TEXT LCD, 3 lines: `Tang Nano running`, `w65c832 (32bit 6502)`, `code` |
| `python tools/monitor.py ../test/winbond_lcd.asm` | Wait until the window is all green. Then press **U**, and hold **S2** for 1 second | COLOR LCD: green. After S2 a Mandelbrot picture, line by line from the top. The whole picture takes less than 10 seconds |
| `python tools/monitor.py --include FOLDER ../test/lcd.asm` | The same | The same picture |

- `lcd.asm` needs the file `lcd/ssd1331.inc`. It is in the folder `include` of
  [naken_asm](https://github.com/mikeakohn/naken_asm), not in this project (it has the GPL-3
  license). Give the path of this folder in place of `FOLDER`, or set the variable
  `NAKEN_INCLUDE`. Without the file, the tool says what is missing.
- `winbond_lcd.asm` is the same program and does not need this file. It runs from 0xC000.
- After U, S1 is the reset. Press U again to get IRQ and NMI back.
- The color picture stays after a reset. The text LCD and the text of the program are cleared.

### Pictures without tearing

**The fault:** a program that moves the whole picture needs about 35 ms to send it. The screen
reads the picture each 16.5 ms. So the screen shows a part of the new picture and a part of the
old one.

**The new mode:** the LCD has two pictures. One is on the screen. The pixels go to the other one.
When it is complete, the two change places in the vertical blank.

**Seen on the board on 2026-12-26:** a rotozoomer that moves all pixels tore with one picture. With two
pictures it did not.

| Bits 7:6 of the remap value (command A0) | Mode |
|---|---|
| 00, for example 0x32 | One picture, one byte for each pixel (RRRGGGBB) |
| 01 and 10, for example 0x72 | One picture, two bytes for each pixel |
| **11, for example 0xF2** | **Two pictures**, one byte for each pixel. The real SSD1331 does not have this mode |

What a program must do:

1. Send A0 and 0xF2 one time, at the start.
2. Send **all** pixels of the picture. The last pixel of the window (last column and last row)
   completes it.
3. Wait until bit 0 of 0x8003 is 0. **Do not leave this out.** If CS goes to 1 before that, the
   last pixel is lost. Then the picture is never complete, and the screen can stay black.
4. Set CS to 1. Now the LCD takes no bytes.
5. Send a byte (its value has no effect), wait until bit 0 of 0x8003 is 0, and then read the receive
   register 0x8004. Do this again until it is 0xFF. Then the new picture is on the screen. If you read
   too early, you get the 0xFF of the byte before, and the wait has no effect.
6. If you send window commands (15 and 75) for each picture, send them now: CS = 0 and D/C = 0.
   Do not send A0 again.
7. Set CS to 0 and D/C to 1, and send the next picture.

Before each change of D/C or CS, the last byte must be complete: bit 0 of 0x8003 is 0.

This code does steps 4 and 5. It is from `tb/tb_two_pictures.asm`, a complete small program. A
has 8 bits. `send` sends A on SPI port 0 and waits for the end of the byte. So step 3 is already
done here. A program that sends its last pixel without this wait must do step 3 itself.

```
show:
  lda.b #LCD_RES | LCD_CS
  sta PORT1              ; 0x800a. CS = 1: the LCD does not take the next bytes
show_wait:
  lda.b #0
  jsr send
  lda SPI_RX             ; 0x8004
  cmp.b #0xff
  bne show_wait          ; a bit is 0: the picture still waits
  rts
```

| Case | What happens |
|---|---|
| The program draws only parts of the picture | Do not use this mode: the parts flicker, because each of the two pictures gets only some of them. Use 0x32 or 0x72 |
| The program does not wait | Nothing hangs. While a picture waits, new pixels move the pointer, but they are lost. So the next picture can have old lines |
| Reset, LCD reset, or a new A0 command | A picture that waits is lost. The picture on the screen stays |
| This mode after another one | The old picture has wrong colors until the first new picture is complete. If this matters, clear the picture to black before A0 0xF2 |
| Another mode after this one | From its first pixel on, places without a new pixel have wrong colors. Clear the whole picture first |
| Red and blue exchanged (bit 2) | Red gets only the 2 bits of blue, and blue the upper 2 bits of red |
| `COLOR_BITS` = 8 in `lcd_ssd1331.v` | There is only one picture: 11 is the same as 00 |

**Speed:** each picture stays for a whole number of screens of 16.5 ms. A program that needs 35 ms
for a picture then shows one each 49 ms: about 20 each second, not 28.

## Files

| File in `rtl/` | What it does |
|---|---|
| `monitor_top.v` | Pins, video, color LED |
| `monitor_system.v` | Joins the CPU and the parts below. Shares the second memory port |
| `monitor_control.v` | Run, stop, step, speed, breakpoints. Says when to copy the values and paint |
| `buttons.v` | S1 and S2: IRQ, NMI, reset |
| `monitor_link.v` | Serial link to the PC. Its first lines have the protocol |
| `monitor_values.v` | Copy of the registers, what changed, the last data access, counters |
| `monitor_paint.v` | Writes the values to the text memory |
| `monitor_lines.v` | Writes NEXT and HISTORY |
| `monitor_disasm.v` | Makes the text of an instruction |
| `monitor_history.v` | The last 8 instructions and interrupts |
| `monitor_text.v` | The last 9 lines that the program sent |
| `lcd_text.v` | The text LCD |
| `lcd_ssd1331.v` | The color LCD, with one or two pictures |
| `monitor_copy.v` | Writes the text of the program and of the text LCD to the text memory |
| `monitor_window.v` | Puts the color LCD into the picture |
| `screen_place.v` | The place of each character of the two pages in one memory |
| `monitor_memory_bus.v` | Memory with a second port for the monitor |

`tools/layout.py` has the place, the label and the source of each field. It makes the
table of the painter. `tools/disasm_table.py` makes the table of the disassembler. The
painter writes only to text memory (row and column), so it does not depend on the video
mode. The timing, the size of a character (16 x 24) and the font are only in `rtl/video`, and
the place of the color LCD in `monitor_window.v`. If the timing changes, look at the time for
the painter again.

## Tests

Run these commands in `tangnano20k`. They need no board. Together they take about 45 minutes.

| Command | What it tests | Time |
|---|---|---|
| `python tb/run_monitor_tb.py` | The whole screen: each character after each instruction, each dot on the HDMI pins, and stops at each instruction | 15 minutes |
| `python tb/run_link_tb.py` | The link, the PC tool with each key, `monitor_board.py`, the buttons and the demo, all on the simulated design. The most important ones also with the real times of the board | 13 minutes |
| `python tb/run_lcd_tb.py` | Page 2: text, both LCDs, the change of the page, two pictures without tearing, and the 4 programs with an LCD | 15 minutes |
| `python tb/run_control_tb.py` | Run control and buttons: breakpoints, steps, interrupts at each clock | 3 minutes |
| `python tb/run_disasm_tb.py` | Disassembler and history: all opcodes in all modes, against naken_asm and the CPU | 1 minute |

They can run side by side, but do not start the same one two times. Each command also has planted
defects. Each of them must be found.

## Page 1

```
 W65C832 MONITOR    BREAK     breakpoint 1         speed 10 per s      PAGE 1/2

 REGISTERS                FLAGS  P = 05           MODE
 A    00005678  16 bit    N 0  negative           65832       E16 0   E8 0
 X    00000210  32 bit    V 0  overflow
 Y    00002000  32 bit    M 0  A is 8 bit         COUNTERS
 S        01FB            X 0  X, Y are 8 bit     Instructions          1234
 D        0200            D 0  decimal            Clocks               56789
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

 BREAKPOINTS                     hits     1       BUTTONS
 1 code  00:4012 3 off           opcode off       S1 up   IRQ waits: I flag is 1
 2 write 00:0300 4 off           BRK IRQ NMI      S2 up   NMI none
 OUTPUT count 0042
 S1 IRQ S2 NMI both 1 s: reset  SPACE run/stop  S step  +- speed  P page  ? keys
```

## Page 2

```
 W65C832 MONITOR    BREAK     breakpoint 1         speed 10 per s      PAGE 2/2

 PROGRAM OUTPUT  serial port, newest at the bottom




 W65C832 demo
 mode 6502: ok
 mode 65816: ok
 mode 65832: ok
 count 0042
 TEXT LCD  SPI port 1, 20 x 4  COLOR LCD  SPI port 0, 96 x 64, shown 6 x larger
 ┌────────────────────┐
 │Tang Nano running   │
 │w65c832 (32bit 6502)│
 │code                │
 │                    │
 └────────────────────┘

 REGISTERS                                      96 x 64 pixels
 A    00005678
 X    00000210
 Y    00002000
 PC    00:4012
 P    nvmxdIzC

 INSTRUCTIONS        1234

 S1 IRQ S2 NMI both 1 s: reset  SPACE run/stop  S step  +- speed  P page  ? keys
```

The place for the color LCD has 768 x 384 dots. The picture in its middle has 576 x 384:
96 x 64 pixels, each 6 x 6 dots. That is the largest whole number that fits.

## What the fields mean

| Color | Meaning |
|---|---|
| Gray | Label |
| White | Value |
| Yellow | Changed by the last instruction. For memory: written by it. Also after a stop from full speed |
| Cyan | Heading |
| Dark gray | Not in use: the upper digits of a short register, a flag that is 0 |
| Red | The program stopped here |
| Green | Text of the LCD |

| Field | Rule |
|---|---|
| State box | RUN, SLOW, STEP, BREAK, WAIT (WAI), STOPPED (STP), ERROR, BUS WAIT (no SD card, or the math unit still works), RESET |
| Text right of it | Why it stopped: a breakpoint, `BRK`, `IRQ`, `NMI` or a key |
| NEXT | The instruction at PBR:PC. It runs at the next step |
| DATA | The last data access: address, read or write, value, bytes |
| HISTORY | The last 8 instructions. An interrupt has its own line: `-- IRQ --`. The names come from memory when the screen is written: code that changes itself shows its new instruction |
| STACK | 8 bytes from S + 1 |
| MEMORY | 64 bytes from D, or from an address that you give |
| OUTPUT | The last line that the program sent, 71 characters. Page 2 has 9 lines of 78 characters |
| `--` in place of a byte | I/O (0x8000 to 0xBFFF), or an address from 0x010000 |
| A, X, Y | With 8 bit X and Y, the upper digits of X and Y are 0. The upper digits of A keep their value |
| Instructions | A block move counts as one, plus one after each interrupt in it |
| Clocks | 27 MHz clocks that the CPU used: 1 for each CPU step, and 1 more for each byte of an I/O register or the SD card. The time to load from the SD card counts too |
| BUTTONS | S1 and S2 up or down. IRQ: `none`, `waits`, or `waits: I flag is 1`. NMI: `none` or `waits`. An IRQ of the math unit also counts as `waits` here, but not in the tool on the PC |

The screen changes after each step or stop. In full speed it changes 4 times each
second, with no yellow. When the CPU stops, yellow shows what the last instruction changed,
not all changes since the stop before.

## Values out of the core

- `src/w65c832.v` has a debug port with the define `DEBUG_PORT`. The define is off
  in all other designs.
- The port shows the registers, flags, state and bus signals. It has one input that
  holds the CPU.
- Proof that the port does not change the CPU: while `dbg_stop` is 0, the core with
  the port and the core without it are equal, for each register at each clock.
  `python tb/check_debug_port.py` proves this. (Before the CPU rewrite it compared the
  text of the file with the text from before the port.)
- The `.fs` files can still change, because yosys makes names from line numbers. So
  the board tests of the other designs ran again on 2026-12-25, before the CPU rewrite. All passed, see
  [testing.md](testing.md#board-tests).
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

## Serial link

The USB serial port runs at 1,000,000 baud. It carries the commands and the UART of
the program. The program still sees 115,200 baud.

## Memory of the `monitor` design

| Address | Content |
|---|---|
| 0x0000 to 0x3FFF | RAM, 8 KB, repeated 2 times |
| 0x4000 to 0x7FFF | Program, 16 KB. The CPU cannot write it. The PC can |
| 0x8000 to 0xBFFF | Peripherals, as in `system`. In place of the multiplier it has the [math unit](math-unit.md) at 0x8030 to 0x803F |
| 0xC000 to 0xFFFF | Program and vectors, 16 KB. The CPU cannot write it. The PC can |
| From 0x010000 | SD card, as in `system`. Without a card, an access waits for ever |

The monitor reads memory through the second port of the block RAM. This port has no
wire to the peripherals or the SD card, so a look at memory does not change them.

**Two sources of the IRQ:** button S1 (or key 1) and the math unit. While the buttons are interrupts, bit 0 of 0x8000 tells
the handler if it was S1. The bit is set when the CPU enters the handler. The interrupt of the math unit is off after a reset, so a
program that does not use it needs no change. Example: [math-unit.md](math-unit.md#with-a-handler).

## Video

| Clock | From | Used by |
|---|---|---|
| 27 MHz | Pin 4 | CPU, memory, run control |
| 324 MHz | PLL, 27 x 12 | Serializers: 648 Mbit/s for each color |
| 64.8 MHz | 324 / 5 | Picture |

- The picture is 1280 x 720 at 60 Hz, sent as DVI. It has a short blank (VESA CVT with reduced
  blanking): 1440 x 741 dots in total.

| | Picture | Before the sync | Sync | After the sync | Level of the sync |
|---|---|---|---|---|---|
| Dots of a line | 1280 | 48 | 32 | 80 | High |
| Lines | 720 | 3 | 5 | 13 | Low |

- A character has 16 x 24 dots. The glyph of the font has 12 x 24.
- The TMDS clock comes from a serializer, as the data. So all 4 pairs have the same delay.
- The HDMI pins are 33 to 40: clock 33 34, blue 35 36, green 37 38, red 39 40.
  Pins 25, 26, 52 and 53 of the connector stay unassigned.
- The RGB LCD connector has the same pins. Do not use both at the same time.
- `iotest` drives pin 53, the DDC clock of HDMI. **Disconnect the HDMI cable before
  `iotest_board.py`.** `system` reads pin 53 at reset. A screen that pulls it low
  starts the SD card program.
- The video code is from the TangNano9K project (MIT). The font is Terminus Bold 12 x 24 (SIL
  Open Font License 1.1). The notes are in `tangnano20k/rtl/video`.

### Start of the serializers

Each serializer (OSER10) takes its 10 bits at the pixel clock, and moves them into the serial
clock one time in 5 serial clocks. **The release of its reset sets this moment**: it is close to
the release. The bits change at the rising edge of the pixel clock. So the reset is released at
the falling edge, about half a dot away. Then a normal wire delay (tested to 3 ns) cannot bring
the two together.

| | |
|---|---|
| The fault | The first 1440 x 900 monitor (commit `ce40f37`) released the reset at the rising edge. The screen showed moving green dots at the left edge, and a shimmer at all letters |
| The cause | The wire delays decided which bits the green lane took: the old ones, the new ones or a mix. The placement of the design changes these delays, so `hdmitest` did not show it |
| The proof | On 2026-12-25, on the board: the same bitstream with one bit changed, the clock edge of this reset. The picture was clean |

The tools do not check these times. `tb_hdmi_phy` tests the start with many wire delays, and
`check_netlist.py` checks the reset in each build. Two lanes can still start one serial clock
apart. This is 2 bits, and it does not change while the design runs.

**No torn picture:** in the vertical blank, the monitor copies all values in one clock,
between two instructions. Then it writes the text memory. This takes at most
5,800 clocks (0.21 ms). No instruction starts in this time. An instruction that does not end (WAI, STP,
no SD card) is copied after 512 clocks, so then the painter is ready after at most 6,300 clocks.

The painter must be ready when the blank ends. The blank has 21 lines, that is 12,600 clocks
of 27 MHz (0.47 ms). The tests fail above 10,000 clocks. They also fail if a write comes while
the picture is on. On the HDMI pins, the last write came at most 5,731 clocks after the start of the
blank, and the picture 12,598 clocks after it. In the blank, the picture reads only a place of
the text memory that nobody writes.

**Two pages:** one memory of 4096 characters has both pages. The cells behind the color LCD
have no place in it. After key P, the painter first writes all of the new page. Then the
picture changes to it at the next vertical blank. So a page never shows old values, and it
never changes in the middle of a picture.

**Two clocks:** the CPU part runs at 27 MHz, the picture at 64.8 MHz. Three signals go from
one to the other through two flip-flops: the vertical blank, the number of the page, and which
picture of the color LCD is shown (2 bits). The
text, the colors and the LCD picture go through block RAM with two clocks. `tb/check_netlist.py` finds each other path between the
clocks. `build.py` runs it and stops if there is one.

**Block RAM:** some forms of block RAM have faults with these tools or on this board. The
same script checks that the HDMI designs do not have them.

| Fault | How the HDMI designs avoid it |
|---|---|
| 1 bit wide blocks: a write also changes a second byte ([README](../tangnano20k/README.md#block-ram-do-not-use-1-bit-wide-blocks)) | All memories that are written are made of 2048 x 8 parts. yosys makes 4 bit wide blocks from a 4096 x 8 memory, so text and colors are split too |
| Write mode 0 of a dual port block: a write also changed a bit at another address ([fpga-memory.md](fpga-memory.md#rule-write-mode-2-for-dual-port-block-ram)) | `build.py` sets write mode 2 for all of them |
| Byte enables, and the output register of narrow blocks ([647](https://github.com/YosysHQ/apicula/issues/647)) | Not used. A 16 bit wide block that is written needs them, so the LCD picture is made of 8 bit wide blocks |
| The output does not keep its value while the enable is 0. Word 0 of a 32 bit wide ROM is wrong ([649](https://github.com/YosysHQ/apicula/issues/649)) | All enables are 1. The data is taken in the next clock. The painter table is two ROMs of 16 bits, and the font is 8. The page buffer of the SD card has an enable, as in `system` |
| nextpnr stops at narrow two-port blocks with output registers ([650](https://github.com/YosysHQ/apicula/issues/650)) | No output registers |

A memory with two write ports needs `(* no_rw_check *)`. Without it, yosys builds it from
flip-flops. So the painter reads a byte again if the CPU wrote memory in the same clock.

yosys looks for two write ports that never write at the same time, and joins them. Then it
makes two blocks from one, with an enable. The rule for the writes of the link in
`monitor_system.v` prevents this. `tb/check_netlist.py` finds it.

## Size

| Design | LUT4 | FF | Block RAM | Max CPU clock | Max pixel clock |
|---|---|---|---|---|---|
| `hdmitest`, 1280 x 720 | 567 of 20,736 | 383 | 8 of 46 | No CPU | 190 MHz (needs 64.8) |
| **`monitor`, 1280 x 720, with the math unit** | **15,070 of 20,736** | **4,586** | **45 of 46** | **62 MHz (needs 27)** | **167 MHz (needs 64.8)** |
| Before: `monitor`, 1280 x 720, without the math unit | 13,046 of 20,736 | 3,979 | 44 of 46 | 61 MHz (needs 27) | 153 MHz (needs 64.8) |
| Before: `monitor`, stage 2, 640 x 480 | 7,677 of 20,736 | 1,754 | 15 of 46 | 77 MHz (needs 27) | 145 MHz (needs 25.2) |
| Before: `monitor`, stages 3 to 6, 640 x 480 | 12,298 of 20,736 | 3,702 | 38 of 46 | 64 MHz (needs 27) | 84 MHz (needs 25.2) |

The maximum pixel clock is only the result inside of the picture part. nextpnr gives no
result for the serial clock of 324 MHz, and it does not check any pin of the serializers
(data, reset, pixel clock against serial clock). See [the start of the serializers](#start-of-the-serializers).

Only 1 block is free. The font uses 8, the math unit 1. The LCD picture has 16 bits for each pixel (6 blocks). The
mode with two pictures uses the same 6 blocks: 8 bits for each picture. With
`COLOR_BITS` = 8 in `lcd_ssd1331.v` it needs 3 blocks less, but then there is only one picture.
