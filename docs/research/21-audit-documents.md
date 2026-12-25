ready

Verdict: The documents agree with the source at 5d9138e for almost all statements, but one statement about `make tang_nano` is wrong and two example programs do not work.

# Wrong, old or missing statements

| # | Where | It says | What the source does | Evidence |
|---|---|---|---|---|
| 1 | README.md:66-69 | The `tang_nano` target connects the buttons wrongly, so the buttons do not work | The target does not build at all. tangnano20k.cst has no sd_card pins | Makefile:32 recipe run: nextpnr 0.11.1-120 `ERROR: Unconstrained IO:sd_card_di_OBUF_O` |
| 2 | README.md:38 (missing) | `test` = assembly programs for the ROM | No document says that no tool or test runs them, or that 2 do not work | grep of tangnano20k/ finds no test/*.asm |
| 3 | README.md and docs (missing) | - | BRK no longer stops the CPU. Old programs end in `brk`; it now reads a vector from the SD card. With no card the CPU waits | w65c832.v begin_interrupt; README vectors text gives only the new rule |
| 4 | README.md:40 (small) | `tools` = Python helper scripts | Also holds tools/naken_asm patches | ls tools |
| 5 | docs/naken-asm.md:65 (not confirmed) | 17 programs use xfe/mvn/mvp as `.db` | I count 18 (.db or registers.inc macro) without lcd.asm | grep count |

# Programs

Assemble = documented command (Makefile recipe run by hand: `make` is not installed; build.py / tool path for the others).
Sim = my bench (real core and memory_bus, SD card model, SPI counters set to 0) unless noted.

| Program | Assembles | Run by the project | State in my simulation |
|---|---|---|---|
| test/blink.asm | yes, 47 B | never | works: LED 1, 0, 1 |
| test/jml_blink.asm | yes, 50 B | never | works |
| test/jsr_abs_blink.asm | yes, 80 B | never | works |
| test/uart.asm | yes, 61 B | never | works: sends MIKE, echoes 0x5A |
| test/bootloader.asm | yes, 219 B | never | works: "Ready.", 1 XMODEM packet, runs the loaded code |
| test/extra_modes.asm | yes, 303 B | never | works: SPI1 "|-A: 00000032" (correct byte), blinks |
| test/multiple_move.asm | yes, 190 B | never | works: "A: 00000050", blinks |
| test/sd_test.asm | yes, 192 B | never | works: "|-4P129 00000003", blinks |
| test/serlcd.asm | yes, 166 B | never | works: "A: 1234ABCD", blinks |
| test/serlcd_tang_nano.asm | yes, 214 B | never | **broken**: prints "T" only. `sep #0x30` in spi_send_data (line 109) clears the high bytes of X, the string pointer (line 35) |
| test/simple.asm | yes, 88 B | never | stops at the first `brk` (line 25). Lines 26-82, with the fixed mvn (line 42), never run. With line 25 removed, mvn copies correctly |
| test/read_winbond.asm | yes, 14 B | never | reads 0xC000, ends at `brk` |
| test/lcd.asm | only with naken_asm include/ (`../naken_asm/include`) | never | starts: reaches its button wait loop and toggles the LED |
| test/winbond_lcd.asm | yes, 16448 B | never | **broken** (run from the SD model at 0xC000): label `delay` is 2 bytes low, `jsr 0xc2a8` but code is at 0xc2aa; ends in BRK at 0x76c1. Made for the flash reader, which no design uses |
| test/winbond_data.asm | yes, 16 MB | never | data only, no code |
| qa/test_1.asm | yes | simulation (run_cpu_tests) | pass, 7 checks |
| qa/test_move.asm | yes | simulation (run_cpu_tests) | pass, 45 checks |
| tangnano20k/asm/selftest.asm | yes, 1439 B | board (selftest_board) | not simulated |
| tangnano20k/asm/iotest.asm | (build.py, not rebuilt) | simulation and board | not run by me |
| tangnano20k/asm/irqtest.asm | (not rebuilt) | simulation and board | not run by me |
| tangnano20k/asm/ramtest.asm | (not rebuilt) | simulation and board | not run by me |

None of test/ or qa/ runs on the board. A board test is possible for them (load as system ROM).

# Topics (all documented)
IRQ, NMI, BRK, COP, vectors per mode; color LED registers; FPGA use, memory, free pins; test setup and graphics; new mode, stack, pointer and write order rules (write order: docs/architecture.md and research index, not README); assembler changes and patches.

# Checked and correct
README registers, flags, modes, addressing, opcodes, mvn/mvp, vectors, memory map, registers; architecture.md; tangnano20k/README pins, LED, limits; fpga-pins (24 used, 10 free); fpga numbers of `system` (rebuild: 77.36 MHz, LUT4 6149, DFF 855, ALU 1472, BSRAM 5, same as doc); SVG texts; tool options (--help); counts 47 mutations, 111 defects, 20, 13, 16, 6, 18; naken mvn bytes; both patches apply to ab593fc; example LED program assembles; research index says the other reports are a dated study.

# Not checked
3852 tasks, 98 properties, suite results, module table, sst/cputest/iotest FPGA numbers (sst build was stopped by my time limit), iceFUN place-and-route (yosys passed; nextpnr not done in 170 s), board commands, --help of 4 board tools (pyserial not in this shell's Python), external links, image layout (text only).
