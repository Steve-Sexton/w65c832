# test

Assembly programs for the CPU, and 2 include files. They are examples more than tests.
[../README.md](../README.md#programs) says how to run one. The `Makefile` has a target for each program below, but not for
`lcd_multiplier.asm` and `print_decimal.asm`. All start at 0x4000 (ROM), but for `winbond_lcd.asm` and
`winbond_data.asm` (0xc000).
`run_lcd_tb.py` is [../tangnano20k/tb/run_lcd_tb.py](../tangnano20k/tb/run_lcd_tb.py),
`bench/run.py` is [../tangnano20k/tb/bench/run.py](../tangnano20k/tb/bench/run.py).

[Up](../README.md)

## Include files

| File | What it is |
|---|---|
| [`registers.inc`](registers.inc) | Names of the peripheral registers. Used by programs here and in `qa` |
| [`divide.inc`](divide.inc) | Macros to divide by a fixed number with the multiplier (define `MULTIPLIER`). Used by `print_decimal.asm` and `bench/run.py` |

## LCD programs

| File | What it is |
|---|---|
| [`lcd.asm`](lcd.asm) | Mandelbrot on a color LCD on SPI port 0. Needs `lcd/ssd1331.inc` of naken_asm. Tested by `run_lcd_tb.py` |
| [`lcd_multiplier.asm`](lcd_multiplier.asm) | `lcd.asm` with the multiplier (define `MULTIPLIER`). Same picture. Tested by `bench/run.py` |
| [`winbond_lcd.asm`](winbond_lcd.asm) | `lcd.asm` at 0xc000, for the program memory of the monitor design. Tested by `run_lcd_tb.py` |
| [`serlcd.asm`](serlcd.asm) | Text on a serial LCD on SPI. Tested by `run_lcd_tb.py` |
| [`serlcd_tang_nano.asm`](serlcd_tang_nano.asm) | `serlcd.asm` that prints a fixed text in place of its test output. Tested by `run_lcd_tb.py` |

## Other programs

| File | What it is |
|---|---|
| [`blink.asm`](blink.asm) | Blinks the LED. The example of the iceFUN build (`make blink`). No test |
| [`jml_blink.asm`](jml_blink.asm) | Blink with `jml` (long jump). No test |
| [`jsr_abs_blink.asm`](jsr_abs_blink.asm) | Blink with `jsr (abs,x)`. No test |
| [`uart.asm`](uart.asm) | Sends 4 bytes on the serial port, then echoes what comes in. No test |
| [`print_decimal.asm`](print_decimal.asm) | Prints 32 bit numbers in decimal on the serial port (define `MULTIPLIER`). Tested by `bench/run.py` |
| [`extra_modes.asm`](extra_modes.asm) | Tries the 65816 long and stack relative addressing modes. No test |
| [`multiple_move.asm`](multiple_move.asm) | Block move (`mvn`, `mvp`) program. The switch to a 65832 mode is commented out. No test |
| [`sd_test.asm`](sd_test.asm) | Reads 2 pages of the SD card and shows the page load count on a serial LCD. No test |
| [`bootloader.asm`](bootloader.asm) | XMODEM loader over the serial port, by Joe Davisson. No test |
| [`simple.asm`](simple.asm) | Short instruction trial. Stops at the `brk` in line 25. No test |
| [`read_winbond.asm`](read_winbond.asm) | Reads address 0xc000, then ends at a `brk`. No test |
| [`winbond_data.asm`](winbond_data.asm) | Only data at 0xc000 and up, no code. No test |
| `<name>.hex`, `<name>.lst` | For each `.asm` here: the output of naken_asm. The machine code (Intel HEX), and the listing with the address and the bytes of each instruction. Made by [`assemble.py`](../tangnano20k/tools/assemble.py) |

## This folder

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
