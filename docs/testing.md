# How to test the W65C832 core

This page is about the tests of the FPGA core in `src/`. The test code is in
`tangnano20k/`.

- How the core works: [architecture.md](architecture.md)
- How to build and use the board: [tangnano20k/README.md](../tangnano20k/README.md)
- What each instruction must do: [w65c832-rules.md](w65c832-rules.md)
- Why the core has its CPU rules: [research/README.md](research/README.md)

![The CPU core in the middle, tested by simulation, by formal proof and on the Tang Nano 20K board, with the runner scripts, memory bus stand-ins, tools and test sources of each](images/test-setup.svg)

**Run all commands from the `tangnano20k/` folder.**

## Which test do I run?

| You changed | Run first | Then on the board |
|---|---|---|
| CPU: `src/w65c832.v`, `addressing_mode.v`, `reg_mode.v` (and `.vinc`) | `formal/run.py`, `formal/bus/run.py`, `tb/run_cpu_tests.py`, `tb/singlestep/run.py`, `tb/snescpu/run.py`, `tb/compare/run.py` | `board.py klaus`, `irq`, `singlestep_board.py`, `selftest_board.py` |
| `asm/cardtest.asm`, `tools/card_board.py` | `tb/bench/run.py --only card_test` | [A real SD card](#a-real-sd-card) |
| Bus and parts: `src/memory_bus.v`, `ram.v`, `rom.v`, `peripherals.v`, `uart.v`, `uart_buffer.v`, `multiplier.v`, `spi.v`, `sd_card.v`, `sd_cache.v` | `formal/bus/run.py`, `tb/run_cpu_tests.py` | `selftest_board.py`, `iotest_board.py` |
| PC tools: `tools/board.py`, `singlestep_board.py`, `make_vectors.py`, `iotest_board.py` | `tb/run_board_tb.py` | The tool that you changed |
| Board top level and clock: `rtl/tang20k_top.v`, `tang20k_system.v`, `cpu_clock.v`, `iotest_top.v`, `ws2812.v`, `tang20k.sdc` | `tb/run_board_tb.py` | `selftest_board.py`, `iotest_board.py` |
| CPU test designs: `rtl/cputest_*.v`, `rtl/sst_memory_bus.v`, `rtl/serial.v` | `tb/run_board_tb.py` | `board.py`, `singlestep_board.py` |
| `asm/iotest.asm`, `irqtest.asm`, `irqcase.asm`, `ramtest.asm` | `tb/run_board_tb.py` | The board test that uses the file |
| `asm/selftest.asm` | `tb/run_system_tb.py` | `selftest_board.py`. Look at the color LED: blue, then green |
| Pin file `tang20k.cst` | (no simulation) | `selftest_board.py`, `iotest_board.py` |
| Pin file `cputest.cst` | (no simulation) | `board.py`, `singlestep_board.py` |
| `formal/spec65832.v`, `formal/optable.txt` | `formal/run.py` | |
| Top module of the iceFUN build: `src/w65c832_buttons.v`, `Makefile` | `tb/check_buttons_top.py` | An iceFUN board (not done yet) |
| HDMI monitor: `rtl/monitor_*.v`, `lcd_*.v`, `buttons.v`, `screen_place.v`, `rtl/video/`, `tools/layout.py` | The [5 runners of the monitor](#hdmi-monitor) | `monitor_board.py`. Look at the screen |
| Test design of the math unit: `rtl/dsptest_*.v`, `tools/dsptest_board.py`, `tb/check_dsptest.py` | `tb/run_dsptest_tb.py` | [`dsptest`](#multiplier-blocks-and-block-ram-dsptest) |
| `tools/monitor.py`, `monitor_board.py` | `tb/run_link_tb.py` | The tool that you changed |
| `src/math_unit.v` | `tb/run_math_tb.py`, `tb/run_system_tb.py` | `selftest_board.py`. The demo `cube` in the design `monitor`. See [math-unit.md](math-unit.md) |
| `tools/math_asm.py`, `math_library.math`, `math_user.math`, `tb/math_model.py` | `tools/math_asm.py`, then `tb/test_math.py` and `tb/run_math_tb.py` | The demo `cube` in the design `monitor` |
| `test/lcd_multiplier.asm` | `tb/bench/run.py --only mandelbrot_` | A color LCD on SPI port 0 of `system` |
| `test/print_decimal.asm`, `divide.inc`, `tools/divide_constant.py` | `tb/bench/run.py --only divide_`, then `--only print_` | Put it in the ROM of `system` and look at the serial port. The `monitor` design has no multiplier |
| `test/lcd.asm`, `winbond_lcd.asm`, `serlcd.asm`, `serlcd_tang_nano.asm` | `tb/run_lcd_tb.py` | Load it with `monitor.py`. Look at page 2 |

`src/sd_card_sdhc.v`, `src/eeprom.v` and `src/flash_rom.v` have no test. No
design uses them.

### All tests at once

```
python tb/run_all.py --zip <snes-tests.zip> --vectors <SingleStepTests/65816/v1>
```

This runs every simulation and every proof of this page side by side, also the self tests
(`--mutants`, `--selftest`). Each runner checks the same as when it runs alone.

- It prints `PASS` or `FAIL` for each runner, and the file with its full output. The files stay
  in `tb/build/logs/`.
- The exit code is 0 only if all runners passed.
- There are never more jobs than threads of the PC. Use `--slots 6` to keep some threads free.
- `--list` shows the commands. `--only link,formal` runs a part.

It does not run the board tests.

## Setup

### Tools

| Tool | Used by |
|---|---|
| Python 3 | All scripts |
| OSS CAD Suite (yosys, yosys-smtbmc, yices, btormc, Icarus Verilog, Verilator, nextpnr-himbaechel, gowin_pack) | Simulation, proofs, build |
| naken_asm | `run_cpu_tests.py`, `run_board_tb.py`, `board.py irq` and `ram`, `build.py system`, `iotest` and `monitor`, the runners and tools of the monitor |
| g++ | `tb/singlestep/run.py`, `tb/snescpu/run.py`, `tb/compare/run.py`, `tb/run_lcd_tb.py`, `tb/run_link_tb.py` |
| MSVC 2022 Build Tools | `tb/run_cpu_tests.py` (Klaus model). The runners with planted defects: with MSVC they are much faster, see [below](#planted-defects-in-verilator) |
| openFPGALoader | Board tests |
| pyserial | Board tests |

The scripts run the Windows `.exe` tools. They were run on Windows only.

### Environment variables

Set a variable when your tool or data is not in the default place.

| Variable | For | Default |
|---|---|---|
| `OSS_CAD_SUITE` | `build.py`, `formal/`, `tb/singlestep`, `tb/snescpu`, `tb/compare`, `tb/check_debug_port.py`, `tb/check_buttons_top.py` | `C:\oss-cad-suite` |
| `OSS_CAD` | `tb/run_cpu_tests.py`, `tb/run_board_tb.py`, `tools/make_vectors.py` | `C:\oss-cad-suite` |
| `NAKEN_ASM` | naken_asm | PATH. But `run_cpu_tests.py` does not look on the PATH: set this variable for it, unless naken_asm is in its default folder (see the script) |
| `SST_GXX` | g++ for the five Verilator runners | A g++ in a Questa install (see `tb/singlestep/run.py`) |
| `VCVARS64` | `vcvars64.bat` of MSVC | The BuildTools 2022 folder |
| `KLAUS_SRC` | Klaus Dormann sources | A folder next to the repo (see the script) |
| `KLAUS_IMAGES` | Klaus memory images (`.hex`) | A folder outside the repo (see the script) |

Note: there are two names for the OSS CAD Suite folder. Set both if you move it.

openFPGALoader has no variable. The script looks in the OSS CAD Suite, on the
PATH, then in `C:\msys64\ucrt64\bin`.

### Test data

| Data | How to get it | Where to put it |
|---|---|---|
| SingleStepTests 65816 | Clone `SingleStepTests/65816` | `SingleStepTests/65816/v1` next to the repo folder |
| gilyon/snes-tests (MIT) | `gh release download v1.4 -R gilyon/snes-tests` | Any place. Give the zip with `--zip` |
| Klaus Dormann suites | Clone `Klaus2m5/6502_65C02_functional_tests` | Set `KLAUS_SRC` |

`formal/check_spec.py` finds SingleStepTests only next to the repo folder. The other scripts
also accept a path. For `formal/run.py`, use `--vectors`.

`tb/run_cpu_tests.py` also needs four ready made images: `func_default.hex`,
`c02_65816.hex`, `dec_65816.hex` and `dec_6502.hex`. **No script in this repo
makes them.** Without them (or without MSVC) the full run stops at the start.
You can still run other benches, for example `--only qa`.

## What the results mean

| Word | Meaning |
|---|---|
| pass | The result is what the test wants. |
| exception | The result differs from the test vector in the one known case below. This is correct. |
| fail | Wrong result. Fix it. |
| hang, not run | No result. This also counts as a failed run. |
| VACUOUS | A proof with impossible assumptions. It proves nothing and counts as a failure. |
| MISSED | A self test broke a copy of the source and no test saw it. |

Only `tb/singlestep/run.py` has exceptions. The case is `(dp,X)` in emulation
mode, with the low byte of D not 0 and the pointer at `$xxFF`. The core reads the
pointer high byte from the same page. The SingleStepTests vectors (264 of them)
read it from the next page.

Two test sources that say they ran on real hardware want the same page:
gilyon/snes-tests (on a SNES) and Acid800. We found no published trace of a real
W65C816S for this case.

## What "proved" and "tested" mean

| Word | Meaning here |
|---|---|
| Proved | The CPU source in `src/` does exactly what the specification `formal/spec65832.v` says, for all values of registers and memory. MVN and MVP have their specification in `formal/fv_move.v`. `formal/run.py` prints the assumptions |
| Tested | The core gave the right result for the cases that ran |

- **A proof is not better than its specification.** The specification follows the [CPU rules](w65c832-rules.md). Some of
  these rules are choices of this project.
- **The FPGA bits are only tested.** Synthesis, placement and the bitstream have no proof. The board tests cover them.
- **The 65832 modes have no outside test.** SingleStepTests, snes-tests and the Klaus suites use only 6502 emulation and
  65816 mode. For the 65832 modes, the proof, `tb_65832` and the 32 bit board vectors all use the rules of this project.
- More: [research/20-audit-proofs.md](research/20-audit-proofs.md).

## Results

The proofs and simulations were measured on 2026-12-25, with one CPU step for each
clock, and with `system` and `iotest` at 67.5 MHz. The board tests passed with this
version on the same day (see below). The times are from an earlier
run (commit `533c2ed`) on a 12 thread Windows PC, with the suites side by side. So they
are approximate.

| Suite | Result | Time |
|---|---|---|
| `formal/run.py` | PASS, 3948 tasks | 12 to 19 min |
| `formal/bus/run.py` | 141 properties proven, 187 of 187 planted defects caught | 8 to 14 min |
| `tb/run_cpu_tests.py` | All benches passed | 7 to 13 min |
| `tb/run_board_tb.py` | All benches passed | 4 to 6 min |
| `tb/singlestep/run.py` | 5,080,400 tests: 5,080,136 pass, 264 exception, 0 fail | 0.5 to 1.5 min |
| `tb/snescpu/run.py` | 1,610 tests: 1,610 pass, 0 fail | 12 to 24 s |
| `tb/compare/run.py` | 1,000,000 cases with 10,689,325 instructions, 0 differences (2026-12-26, seed 11, the new CPU with the early address) | 1 to 1.5 min |
| Board tests | All automatic tests passed (see below) | About 6 min |

## Formal proof

### CPU: `formal/run.py`

```
python formal/run.py
```

**Needs:** OSS CAD Suite and SingleStepTests.

**Checks:**
- All 256 opcodes in all 13 modes, and IRQ and NMI entry: registers, flags, the
  full list of bus reads and writes, and the number of CPU steps.
- The CPU makes a step on each clock. Only an access that is not to RAM or ROM has one clock more. RAM and
  ROM get the address on the edge that starts the access, and each write one time. All other parts get the
  address one clock before the step that takes the data.
- A wait clock and a clock with `bus_halt` change no register of the CPU. The step after them gives the same
  registers as the step without them, if it reads the same byte (`fv_wait.v`, two copies of the CPU).
- Reset, block moves of any length, WAI, STP, bus stalls and decimal mode.
- 64 planted mutations of the core. Each must fail.
- The specification itself (`spec65832.v`) against SingleStepTests.

**Does not check:**
- The memory bus and the parts on it (see the next suite).
- Synthesis, timing and the bitstream.
- The cycle counts of a real 65816. This core has its own.

The proofs of the opcodes have no memory delay, as for a program in RAM or ROM. The proof of the wait clock and
the bus proof below cover the rest. The proof assumes that memory answers in the first clock (`bus_fast`), in the
second one, or raises `bus_halt`, and that
IRQ and NMI are synchronous to the clock. The script prints the full list at the
end.

Useful options: `--only "ADC"`, `--no-mutants`, `--no-spec`, `--no-proof`,
`--keep`, `--jobs N`. After a failure, `formal/build/` keeps the traces.

### Memory bus and parts: `formal/bus/run.py`

```
python formal/bus/run.py
```

**Needs:** OSS CAD Suite.

**Checks:** `memory_bus`, RAM, ROM, UART and its send buffer, multiplier, SPI, the registers, both SD card readers
and the bus side of the CPU. It has three parts:

1. A proof for runs of any length (induction).
2. A simulation of the same properties with random input.
3. The planted defects. Each must fail in the proof and in the simulation.

**Does not check:** a real SD card, analog timing, synthesis and the bitstream.

It assumes that the SD card answers. If it does not, the CPU waits for ever. The
script prints the other assumptions at the end.

Useful options: `--only uart`, `--no-defects`, `--keep`, `--jobs N`.

## Simulation

### CPU benches: `tb/run_cpu_tests.py`

```
python tb/run_cpu_tests.py
```

**Needs:** Icarus Verilog, Verilator, MSVC, naken_asm, the Klaus sources and
images.

**Checks:**
- Random tests of the 65832 modes in all 8 width settings, against a reference
  model (`tb_65832`).
- Small opcode programs, interrupts, and the decoders.
- Klaus functional, 65C02 extended, decimal and interrupt suites.
- The programs in `qa/`.
- UART, its send buffer (`tb_uart_buffer`: 3 sizes), the multiplier (`tb_multiplier`: 4,000 products from Python), SPI, registers, RAM, ROM, memory bus, both SD card readers and reset. `tb_sd_cache` compares
  each load with a model of the buffer. Its card is strict: it wants its CRC read and 8 clocks
  after each command, as the SD specification says, or it does not answer any more.
- The build stops when `SD_SECTORS` is not 2, 4, 8 and so on (`sd_sectors`).
- A new sector of the SD card halts the CPU, and a clock without an access follows each access
  (`tb_sd_miss`). An access to the card lasts 2 clocks or more, an access to RAM or ROM 1 clock.
- The memory models give a wrong byte in each clock in which the CPU may not use the data. In `tb_65832`, `tb_irq`
  and the second run of `tb_opcodes`, a part of the addresses is slow, as an I/O register.

**Does not check:** cycle counts of a real chip, synthesis or timing.

Useful options: `--only <text>`, `--keep`. After a failure, the logs are in
`tb/build/cpu/logs/`.

### Single instruction vectors: `tb/singlestep/run.py`

```
python tb/singlestep/run.py --vectors <SingleStepTests/65816/v1>
```

**Needs:** Verilator, g++, SingleStepTests.

**Checks:** 512 files, one for each opcode in native and emulation mode. It
compares all registers, the final memory and the order of the writes. It also
checks that the core makes no extra writes or reads.

**Does not check:** the 32 bit modes, interrupts, bus stalls and cycle counts.

Useful options: `-n 100` (first 100 tests of each file), `--files "6?.n"`,
`--keep`. After a failure, see `tb/singlestep/build/results/`.

### SNES CPU test ROM: `tb/snescpu/run.py`

```
python tb/snescpu/run.py --zip <snes-tests.zip>
```

**Needs:** Verilator, g++, the zip of snes-tests v1.4.

**Checks:** the CPU tests of `cputest-full.sfc`, in a small model of the SNES
memory.

**Does not check:** interrupts (the pins are tied off), the 32 bit modes and
cycle counts.

Useful options: `--list`, `--keep`. After a failure, see
`tb/snescpu/build/results/tests.txt`.

### Old CPU against new CPU: `tb/compare/run.py`

```
python tb/compare/run.py
```

**Needs:** Verilator, g++, and the commit `1239998` in the git history.

**Checks:** programs see no difference between the CPU of commit `1239998` and the CPU in `src/`. Both run the
same random programs: all 256 opcodes in all 13 modes, with IRQ, NMI, reset, SD card waits and I/O accesses. It compares
all registers and flags at the start of each instruction, and the order of all writes and I/O reads.

**Does not check:** the clocks, an error that is in both CPUs, and an interrupt in the last clocks of an
instruction. See [its README](../tangnano20k/tb/compare/README.md).

Useful options: `--repo <folder>`, `--commit <commit>` (another new CPU), `--cases`, `--seed`. After a failure it prints
the command that runs this case alone (`--case`).

### Board designs in simulation: `tb/run_board_tb.py`

```
python tb/run_board_tb.py <SingleStepTests/65816/v1>
```

**Needs:** Icarus Verilog, naken_asm (on the PATH or in `NAKEN_ASM`),
SingleStepTests. It does not need the board.

**Time:** about 19 minutes with 4 jobs at the same time. The runner starts 8.

**Checks:** the board test designs, driven the way the PC drives them.

| Bench | What it does |
|---|---|
| `tb_cputest` | Loads, runs, stops and reads back over the serial link. Sets the color LED, also while a program runs |
| `tb_ramtest` | The RAM test, also with planted errors |
| `tb_irqtest` | The interrupt test in 4 CPU modes, for a few delays. Also with a CPU that takes an IRQ inside `42 FB` |
| `tb_link` | Runs the PC tools on the simulated board, with the same tests as on the real board. Also with 15 defects in the CPU |
| `vectors` | Compares the expected values of `make_vectors.py` with SingleStepTests: block moves and valid BCD |
| `tb_sst` | Some vectors, mode switches (`FB`, `42 FB`, `42 EA`), and damaged vectors that must fail. Sets the color LED |
| `test_led` | The color LED logic of `board.py` and `singlestep_board.py`, with a fake link. Also with green and red swapped |
| `tb_ws2812` | The color LED driver at 27 and at 67.5 MHz: WS2812B times, bit order, color held in a frame. Also with 6 defects |
| `tb_times` | The full `system` design from the 27 MHz pin, with a model of the PLL. It measures on the pins: the CPU clock, the end of the reset, the baud rate, the SPI and SD card clocks, 3 notes and the color LED. The SD card and the pins have a delay. Also with 9 defects |
| `build.py` | It stops when nextpnr did not check the clock of the design, for example without the `.sdc` file |
| `tb_iotest` | The full design with test devices, at 67.5 MHz and with a delay in each pin. The send buffer has 64 bytes here, not 2048: it is full sooner. Also with 32 defects |

**Does not check:** synthesis, timing or the real board.

### HDMI monitor

```
python tb/run_monitor_tb.py
python tb/run_link_tb.py
python tb/run_lcd_tb.py
python tb/run_control_tb.py
python tb/run_disasm_tb.py
python tb/check_debug_port.py
```

**Needs:** Icarus Verilog and naken_asm. `run_lcd_tb.py` and `run_link_tb.py` also need
Verilator and g++. `check_debug_port.py` needs only yosys.

| Runner | What it shows | Time |
|---|---|---|
| `run_monitor_tb.py` | Each character of page 1 is right after each instruction, and each of its dots on the HDMI pins. The sync times. The CPU gives the same results with and without stops | 15 min |
| `run_link_tb.py` | The serial link, each key of `monitor.py`, all tests of `monitor_board.py`, the buttons and the demo work on the simulated design. Also with an SD card that does not answer | 13 min |
| `run_lcd_tb.py` | Page 2: each dot of the characters and of the color LCD on the HDMI pins. The 4 programs with an LCD in `test` show the right text or the right picture. The mode with [two pictures](hdmi-monitor.md#pictures-without-tearing): no screen has pixels of two pictures | 15 min |
| `run_control_tb.py` | Breakpoints, steps, speeds, buttons, and interrupts at each clock | 3 min |
| `run_disasm_tb.py` | The names and operands of all opcodes in all modes, against naken_asm. The lengths, against the CPU | 1 min |
| `test_netlist.py` | `check_netlist.py` finds a dual port block RAM with the wrong write mode. Needs only yosys | 10 s |
| `../tools/assemble.py --check` | The `.hex` and `.lst` file next to each `.asm` is the output of naken_asm for the present program. For `test/lcd.asm` it needs `NAKEN_INCLUDE` | 1 s |
| `check_debug_port.py` | A proof: while the debug port is not used, the core with it and the core without it are equal, for each register at each clock. Also with 4 planted defects | 1 min |

The runners can run side by side, but do not start the same one two times: each has its own
folder in `tb/build`. All 5 runners also test planted defects: 53, 30, 49, 38 and 24.

Most benches use short times, because the simulation is slow. A short time can hide a fault.
So the jobs `real` of `run_link_tb.py` run the whole design with the times of the board: 27
MHz, both baud rates, 60 pictures in a second, the 0.45 ms that the CPU needs after a reset,
the 10 ms of the buttons, and a USB delay of up to 16 ms.

The programs run complete and not changed in `run_lcd_tb.py`. The real PC tool loads them.
The bench reads the picture at the input of the HDMI encoder. The HDMI pins are tested with
another program, because that simulation is too slow for a complete picture.

**Does not check:** a real screen, the cable, the USB serial port, or a real SD card.

### Programs of the math unit: `tb/test_math.py`

```
python tools/math_asm.py
python tb/test_math.py
```

**Needs:** naken_asm and yosys. **Time:** 15 seconds.

This test checks the programs of the math unit and its reference model. The next section checks the unit:

- `tools/math_asm.py` assembles the `.math` files. Run it after each change of a `.math` file, and commit the `.hex`,
  `.lst` and `.inc` files with the source.
- `tb/math_model.py` is the reference for the Verilog of the unit. It has the table of the exact rules.

| Part | What it shows |
|---|---|
| Operations | Each operation: numbers calculated by hand, edge values against a second definition, all shift distances from 0 to 63, all 33 results of CLZ |
| Control | Jumps, loops, subroutines, wrong operations, the time limit, and each exact rule of the model |
| Library | 10,000 cases for each program, against floating point numbers. The clocks. The registers that must stay |
| Assembler | The words, 55 errors with their line, and back from the listing to the same words |
| Files | The committed files are new. naken_asm reads the `.inc` files. The block RAM gets the same words in the simulation and in the build |
| Planted defects | 52 defects in the assembler, the model and the programs. The test must find each one |

The limits: 1 unit of the last bit for a matrix, 0.000001 for sine and cosine, 0.000003 for the matrix of `rot`, 0.05
pixel for `project`.

**Does not check:** the Verilog of the unit, the bus, or the board. An error in the plan of the unit is also in the model.

### Math unit in the monitor: `tools/math_board.py`

```
python tools/math_board.py --port COM9     on the board, about 1 minute
python tb/run_math_board_tb.py             the same in a simulation, with 4 planted defects
```

**Checks:** the real CPU, the bus and the unit together. The program memory comes back right, before and after the other
tests. Matrix and places of random points are equal to `math_model.py`, also after stops, steps and resets at any time.
The interrupt, WAI, and the IRQ of the PC (as S1) at the same time: no press is lost.

**Does not check:** the button S1 itself, NMI while the CPU waits for the unit, and the bus port with a formal proof.

### Math unit in `system`: `tb/run_system_tb.py`

```
python tb/run_system_tb.py                 simulation, about 2 minutes
python tools/selftest_board.py --math 60   the same test on the board
```

**Needs:** Verilator, MSVC and naken_asm.

**Checks:** the real CPU, `src/memory_bus.v`, the unit and the multiplier at 0x8020 together. The program is `asm/selftest.asm`.

- The PC sends 3 angles and 64 points. The CPU calculates the places many times, and a chain of products at 0x8020.
- The first results must be those of `math_model.py`. All other rounds must be the same as the first.
- In one round the CPU waits for the unit. In the next round it sleeps with WAI until the interrupt.
- The user page of the program memory comes back right. The library has the right checksum.
- S1 resets the CPU in a job. Then the test passes again.
- It must find 8 planted defects.

`iotest` has the handler: the interrupt of the unit alone, together with the pin, and while the CPU waits. A reset stops the unit.

**Does not check:** the time through the multiplier blocks. Only the board shows it.

**On the board, 2026-12-27.** Both passed:

| Design | File (sha256) | Result |
|---|---|---|
| `system` | `eda66b670116fb8401526ee00b8012e9fac44d1bd6fcc2626e8234f7ccf69017` | `selftest_board.py --math 60`: 34,500 rounds with 2,208,000 points and 44,160,000 products, 0 wrong. All other checks passed |
| `iotest` | `9516e514e6de65a7e7a1b9a6dfb63f4b7dd4568d452787f2d61f02341d5c00f8` | `iotest_board.py`: 15 of 15 checks |

This is only for these two files. Another placement needs the test again. `cardtest` was not on the board.

**Not finished on 2026-12-27.** With the unit in `system` and `iotest`, these test groups did not run to their end: `board` with its 32 planted
defects, `cpu`, `cpu-mutants`, the planted defects of `bus`, `math-board` and the bench. `cardtest` was not built. The independent review is open too.

### Math unit: `tb/run_math_tb.py`

```
python tb/run_math_tb.py
```

**Needs:** Verilator, Icarus Verilog, yosys and MSVC. **Time:** 90 seconds with 3 jobs at the same time. Without MSVC,
Icarus Verilog runs all of it. That needs more than 10 minutes.

**Checks:** `src/math_unit.v` alone, against two models: `math_model.py` (what a program does) and `math_port.py` (what
the CPU sees, clock by clock).

| Part | What it shows |
|---|---|
| Random programs | 100,000 programs, half of them with loops, branches and CAL. Registers, FLAG, OVERFLOW, ERROR, RP and clocks are the same as in the model |
| Special programs | Each shift distance from 0 to 63, each result of CLZ, the limits of OVERFLOW, wrong operations, what a program leaves for the next one, the time limit on its exact clock, the library |
| Bus port | Each kind of access at each clock around the start and the end of a program. Then random accesses, STOP and reset. Each byte, the clocks of each wait, and each change of the interrupt |
| Block RAM of the chip | The same bus test with the primitive SP (`math_sp.v`) in place of the plain memory |
| Other parameters | `MUL_CLOCKS` 2 and 4, and a short time limit, so that it cuts programs at each place |
| Multiplier path | The operands do not change for `MUL_CLOCKS` clocks before the product is stored |
| Netlist | One block RAM in the safe form of [fpga-memory.md](fpga-memory.md), with the library in it. One multiplier block without registers |
| Register for halt | The bus test with `HALT_REGISTER` = 1, as in `system`. Each access needs the same clocks |
| Planted defects | 55 defects in all parts. The test must find each one |

Icarus Verilog runs the special programs and a part of the bus test too. It shows a signal that nobody set.

**Does not check:** the CPU, the time through the multiplier block, or the board.

### Top module of the iceFUN build: `tb/check_buttons_top.py`

```
python tb/check_buttons_top.py
```

**Needs:** yosys and Icarus Verilog. **Time:** less than 1 minute.

**Checks:** `src/w65c832_buttons.v`. The reset button and the halt button go through two registers before the CPU. All other pins go
directly to the CPU. In a simulation with 40 presses at random times, reset starts the program again and halt stops it. 5
planted defects must be found.

**Does not check:** a real iceFUN board.

## Benchmark: how fast do programs run?

```
python tb/bench/run.py
python tb/bench/run.py --json old.json          before your change
python tb/bench/run.py --compare old.json       after it
python tb/bench/run.py --only card --profile    where the clocks go
```

**Needs:** Verilator, g++, naken_asm and the Klaus sources.

**Time:** 1 to 3 minutes. The full Klaus test needs most of it.

**Shows:** clocks, instructions, bus accesses, clocks in a bus halt and sector loads of 21 fixed
programs: Klaus, the Mandelbrot of `test/winbond_lcd.asm`, the same with the multiplier (2 rows and
the whole picture), block moves, serial output, division by a fixed number, code and
data on the SD card, and the [test for a real card](#a-real-sd-card). It simulates the real core and the real `memory_bus` with the settings of
`system`. The numbers are simulated clocks, so they are the same on each PC.

Each program must also give the right result and the right number of instructions. The Klaus
programs check themselves. `serial`, `card_test` and the Mandelbrot programs wait for a part in
a loop. How
often it runs depends on the speed, so the check leaves the instructions of this loop out. If you
change how the CPU steps, look at the two probe lines at the end of `tb/bench/bench_top.v`.

`mandelbrot_mul` and `mandelbrot_whole` run `test/lcd_multiplier.asm`. All pixels must be equal to those of the
Python model of the program without the multiplier. They need the define `MULTIPLIER`, which `build.py` sets.

`divide_none`, `divide_soft` and `divide_mul` divide the same numbers by 10: not at all, with shift and
subtract, and with `test/divide.inc`. The difference to `divide_none` is the time of the division.
`divide_all` checks each quotient and remainder of 13 divisors against Python. `print_soft` and `print_mul`
run `test/print_decimal.asm` without and with the multiplier. `divide_all`, `divide_mul` and `print_mul`
need the define `MULTIPLIER`.

`--define UART_BUFFER=-` measures without the send buffer. `--define SD_SECTORS=-` measures the reader with one sector (`src/sd_card.v`). `--wait 400` is a
card that needs about 0.3 ms before each sector.

**Does not show:** the time of a real SD card. The card model answers at once. With `SD_SECTORS` it is
as strict as the one of `tb_sd_cache`.

## Self tests: does the test catch a broken core?

These break **copies** of the source on purpose. `src/` does not change.

### Planted defects in Verilator

Icarus Verilog (vvp) reads its program step by step. That is slow. So most planted defects run in
Verilator: `tb/fast_build.py` compiles the same testbench to a program, 5 to 20 times faster.

- **The design without a defect runs in Icarus Verilog.** Only this simulator has the values `x`
  (nobody set it) and `z` (nobody drives it). In Verilator such a signal is 0.
- Defects that need `x`, `z`, a reset or the order inside one step of the time stay in Icarus Verilog too.
- `$random` gives the same numbers in both.
- Without MSVC, all defects run in Icarus Verilog.

| Command | What must happen |
|---|---|
| `python formal/run.py` | 64 mutations fail (part of the normal run) |
| `python formal/bus/run.py` | 187 defects fail (part of the normal run) |
| `python tb/run_board_tb.py <vectors>` | 6 driver defects, 9 clock defects, 25 design defects, 16 CPU defects and the damaged vectors are found (part of the normal run) |
| `python tb/run_cpu_tests.py --mutants` | 60 broken copies are caught. Runs only the mutants |
| `python tb/singlestep/run.py --vectors <vectors> --selftest` | 15 broken copies are caught |
| `python tb/snescpu/run.py --zip <zip> --selftest` | 16 broken copies of the core, 7 broken copies of the ROM and 1 lost result are caught. About 2 min |
| `python tb/run_math_tb.py` | 53 defects of the math unit are found (part of the normal run) |
| `python tb/compare/run.py --selftest` | 32 broken copies are caught, 5 of them with early memory ports. 2 CPUs without a defect show no difference. About 2 min |

`board.py klaus` and `board.py irq` also have a test that must fail (a damaged
image, or no interrupt lines).

## Color LED during the board tests

Blue = the tests run. Green = passed. Red = failed, or an error.

For `selftest_board.py` and `iotest_board.py`, the result of the PC tool decides,
not the LED. See [the board guide](../tangnano20k/README.md#color-led) for each
tool, and for the cases where the LED can show a wrong color.

## Board tests

**Needs:** a Tang Nano 20K, openFPGALoader, pyserial, and the bitstreams from
`python build.py`. See [the board guide](../tangnano20k/README.md).

Load one design, then run its tests.

```
python tools/selftest_board.py
python tools/selftest_board.py --buttons 240
python tools/board.py load build/cputest.fs
python tools/board.py klaus <6502_65C02_functional_tests>
python tools/board.py irq
python tools/board.py ram
python tools/board.py load build/sst.fs
python tools/singlestep_board.py sst <SingleStepTests/65816/v1>
python tools/make_vectors.py build/v.txt
python tools/singlestep_board.py vectors build/v.txt
python tools/iotest_board.py
```

`selftest_board.py` and `iotest_board.py` load their own design.
`selftest_board.py --buttons` does not: run `selftest_board.py` first.
`selftest_board.py --sd` also shows the first 16 bytes that the CPU reads from an
SD card at 0x00C000. It does not check them. Without a card, press S1 after it.

If the script does not find the serial port, give it with `--port`. For
`board.py`, put it before the command: `board.py --port COM9 irq`.

These results are from 2026-12-25, with the bitstreams of commit `ce60d77`: one CPU step for each
clock, `system` and `iotest` at 67.5 MHz, `cputest` and `sst` at 27 MHz. They are the same as with
the slower CPU of `6a2378f` and `33fb1b9`. Only the test with `--buttons` was not repeated: its
result is from `33fb1b9`. There a person pressed S1 and looked at the color LED: off, blue, then
green.

On 2026-12-26, `selftest_board.py` and `iotest_board.py` passed again with the bitstreams of commit `01f05cb`. It adds
the SD card reader with 4 sectors (`src/sd_cache.v`), the send buffer and the multiplier. The files of `cputest`, `sst`
and `monitor` are the same, byte for byte, as those of `ce60d77`. So their results stay valid.

**The CPU with its new form** (the next values have their own block, commit `0ca8d28`) also ran on 2026-12-26. All tests of the
table passed again with the same numbers, and the 14 tests of `monitor_board.py`. Only `--buttons` was not repeated.

**The CPU with the early address** (RAM and ROM need no wait clock, commit `df61fea`) ran on 2026-12-26 too. All tests of the
table passed again with the same numbers, and the 14 tests of `monitor_board.py`. Only `--buttons` was not repeated.

| Test | Checks | Result |
|---|---|---|
| `selftest_board.py` | Self test lines, 3 x 3072 received bytes, 254 echoed byte values | Pass, at `01f05cb` |
| `selftest_board.py --buttons 240` | Buttons S1 and S2. A person must press them | Pass, at `33fb1b9` |
| `board.py klaus` | Klaus functional, 65C02 extended, decimal, interrupt | Pass |
| `board.py irq` | An interrupt at every clock, in 4 CPU modes, also next to `42 FB`. The write order of 9 instructions. STP and WAI in 4 modes | 0 errors |
| `board.py ram` | A write changes only its own byte, all 64 KB | 0 errors in 1,806,336 writes |
| `singlestep_board.py vectors` | Vectors from `make_vectors.py`: all opcodes in the 8 width settings of the 65832 modes, 1,024 decimal tests, 560 block moves | 66,572 of 66,572 |
| `singlestep_board.py sst` | SingleStepTests, 100 per file by default. Also 20 more for each of the 17 opcodes that can cross the edge of a page | 50,748 of 50,748 |
| `iotest_board.py` | SD card model, SPI, speaker notes, vectors, LED pins, color LED, send buffer, multiplier | 13 of 13 checks, at `01f05cb` |

`make_vectors.py` needs Icarus Verilog. It does not need the board. It makes
67,120 vectors in about 1 minute. 548 of them do not fit the board and are not
run.

Where the expected values come from:

| Vectors | Source |
|---|---|
| 65,536 random tests in the 65832 modes | The reference model in `tb_65832.v`. It follows the [CPU rules](w65c832-rules.md) of this project |
| Decimal and block moves | Python code in `make_vectors.py`. The bench `vectors` compares it with SingleStepTests for 8 and 16 bits. For 32 bit decimal there is no outside test |

> **Warning:** `iotest_board.py` drives the header pins. Take the SD card out, unplug
> the HDMI cable, and connect nothing to the pins first.

### HDMI monitor on the board

```
python tools/board.py load build/monitor.fs
python tools/monitor_board.py
```

It runs 15 tests of the link, the memory, steps, breakpoints, interrupts, speeds, both pages
(also a text LCD) and the yellow color. It cannot see the HDMI signal or the color LCD: look at the screen.
On 2026-12-25 all 14 tests passed on a real board (v3923), with the 640 x 480 picture of commit
`6a2378f`, with the final 1280 x 720 picture, with the faster CPU of `ce60d77`, and on 2026-12-26 with `0ca8d28` and `df61fea`. In simulation all 15 pass.
On 2026-12-26 all 15 passed on the board with write mode 2. The new test `neighbors` fails there with a `monitor` from before
write mode 2, as it must ([fpga-memory.md](fpga-memory.md#rule-write-mode-2-for-dual-port-block-ram)).

### Multiplier blocks and block RAM: `dsptest`

This is step 1 of the math unit. **State:** the multiplier part passed on the board. The RAM part passed too, but
with an older order of the addresses. The new order passed on the board at 27 and 67.5 MHz: see [the result](#result-on-the-board).

The design has no CPU. It answers two questions that the tools cannot answer:

1. Does a multiplier block (`MULT36X36`) give the right product after 1, 2 or 3 clocks? nextpnr does not
   check this path.
2. Does a one port block RAM (`SP`, 1024 x 16, write mode 2) keep its data in the access order of the math unit?

```
python build.py dsptest
python tools/dsptest_board.py --port COM9 --save build/dsptest_results.txt
```

The build needs about 3 minutes, the test about 3.5 minutes. The design starts alone and sends its results. The PC
only listens. It uses no pins but the serial port, the LEDs and the color LED.

`build.py` makes 4 files: 27, 40.5, 54 and 67.5 MHz. The placement and the wires are the same in all 4. Only the PLL
is different. The design counts its own clock against the crystal, and the PC checks it.

**The cases at each clock**

| Case | Multiplier blocks | RAM blocks |
|---|---|---|
| 0 | Stand still | Read the content of the bitstream, before the first write |
| 1 | 12 x 1,048,576 products, 3 clocks. One wrong bit is planted for each bit of each block: 768 | Planted wrong bytes. Both parts must find all of them |
| 2 | Stand still | 134 million accesses of each block |
| 3, 4, 5 | 12 x 268,435,456 = 3.2 x 10^9 products in each case, with 3, 2 and 1 clocks | Work at the same time, 1.6 x 10^9 accesses of each block in the 3 cases |

- **Operands:** half of them random, a quarter with the worst change (0 to 0xFFFFFFFF and back), a quarter edge values
  (0, 1, the smallest and the largest number, one bit). With and without sign.
- The 12 blocks are all multiplier blocks of the chip. They get the **same** 268,435,456 pairs of operands, one after the other.
- A multiplier made of LUTs gives the right product, one in each step. nextpnr checks its time: at least 116 MHz in both placements, needs 67.5.
  In case 1, Python calculates the same products and compares the sum.
- There are 4 RAM blocks with the same addresses and different data. Each output is compared, but not after a write clock.
- An access is one clock with an address. About 1 of 17 is a write.
- **The address one clock before a write** changes with the round. This is important, because the known RAM fault of
  this chip depends on the address before. There are 4 kinds, each in a quarter of the rounds:

  | Kind | Address in the clocks without a write |
  |---|---|
  | 0 | The half that is written next, as in the math unit with CONTROL bit 6 = 0 |
  | 1 | The same half of the library: address bit 9 changes in the clock of the write, as in the math unit with CONTROL bit 6 = 1 |
  | 2 | Any of the 1024 halves |
  | 3 | The half that is written next, with one address bit changed (in 6 of 16 clocks no bit) |

  After the writes, each round runs the read order of the math unit and then reads all 1024 halves.

**What must happen**

| Clocks for one product | 27 MHz | 40.5 MHz | 54 MHz | 67.5 MHz |
|---|---|---|---|---|
| 3 | 0 wrong | 0 wrong | 0 wrong | 0 wrong |
| 2 | 0 wrong | 0 wrong | 0 wrong | 0 wrong (29.6 ns) |
| 1 | 0 wrong | 0 wrong (24.7 ns) | Information (18.5 ns) | Information (14.8 ns) |

And 0 wrong RAM bytes at each clock. The last line is `RESULT: PASS at 27, 40.5, 54, 67.5 MHz`.

| Result | Meaning |
|---|---|
| 1 clock is wrong at 54 or 67.5 MHz | Good to know: the edge is there. It also shows that the test can fail on the real chip |
| 1 clock is wrong at 40.5 MHz | The reserve for 2 clocks at 67.5 MHz is too small. The multiplier at 0x8020 stays made of LUTs in `system` |
| 2 clocks are wrong at 67.5 MHz | The same. The math unit needs 3 clocks, or 4 |
| 3 clocks are wrong, also at 27 MHz | It is not the time. Look at the tools or at the use of the block |
| Only one block is wrong | Look at its place and its wires: `--files build/dsptest_2` has another placement (`build.py dsptest:2`) |
| The first read of the RAM is wrong | The content does not reach the RAM. The library of the math unit cannot be in the bitstream |
| A RAM byte changes later | One port is not safe either. Do not build the math unit with this RAM |

LEDs: 0 blinks, 1 = the end. A wrong product turns on LED 2 (3 clocks), 3 (2 clocks) or 4 (1 clock). LED 5 is
a RAM fault, or the planted differences were not found. Color LED: blue, then green or red. LED 4 does not make it red.

**Limits:** the result is for this placement, this chip and this temperature. The math unit gets other wires with
each build, so its own board test is still necessary.

#### Result on the board

On 2026-12-26 the bitstreams of commit `b1d9fb8` ran on a real board (v3923), with 2 placements. The numbers are
the same for both placements:

| Part | 27, 40.5, 54 and 67.5 MHz |
|---|---|
| Products with 3, 2 and 1 clocks | 0 wrong of 3,221,225,472 in each of the 12 cases |
| RAM | 0 wrong bytes in 1.74 x 10^9 accesses of each block at each clock |
| Content of the bitstream | Right |
| Planted differences | All found: 768 products and 23,168 bytes at each clock |

- **1 clock at 67.5 MHz is enough here: 14.8 ns.** So 2 clocks (29.6 ns) are two times a time that was enough. The test did
  not find the edge. No product was wrong by itself on the chip, only the planted ones.
- **The multiplier part stays valid.** Its source did not change after `b1d9fb8`.
- **The RAM part had a gap.** In that version the address stood still before each write (only kind 0). A fault that changes
  the word of the clock before was not possible to find. On the same day the new order with the kinds 1 to 3 ran
  on the board at 27 and 67.5 MHz, placement 1: 0 wrong bytes in 1.74 x 10^9 accesses of each block. Not run: 40.5 and 54 MHz, placement 2.

**In simulation:** `python tb/run_dsptest_tb.py --netlist`. It runs the design from pin to pin with the program of the
PC. The model of the multiplier block has a delay: just below and just above 1, 2 and 3 clocks. Faults in the models, the
design, the serial line and the netlist must be found. A simulation cannot show the real delay of the block, a real RAM fault,
or an error in the placement, the bitstream or the PLL. `tb/run_all.py` starts this runner without `--netlist`.
Time: about 7 minutes, and 12 more with `--netlist`.

### A real SD card

`tools/card_board.py` compares what the CPU reads with a copy of the card on the PC. It reads 64
sectors all over the first 16 MB: all bytes, and jumps from sector to sector while a sector still
loads. **Nobody ran this test yet.** The program and the comparison ran in simulation only.

**The card:** microSD, **2 GB or less** (standard capacity). SDHC and SDXC cards do not work: the CPU
waits for ever. The test needs no special content, but the first 16 MB must not be empty. A card with
files of 20 MB or more is good. The test stops on the PC when fewer than 16 of the sectors differ.

**Nothing is written to the card.** The design has only read commands. The steps on the PC read only.

1. Put the card in the card reader of the PC. If Windows asks to format it, say no. Find its number
   in PowerShell. Look at the size, so that you do not take another disk:

   ```
   Get-Disk | Format-Table Number, FriendlyName, Size
   ```

2. Copy the first 16 MB. Open the terminal as administrator. Put the number in place of `N`:

   ```
   python -c "d = open(r'\\.\PhysicalDriveN', 'rb', buffering=0); open('card.bin', 'wb').write(b''.join(d.read(65536) for _ in range(256)))"
   ```

   `card.bin` must have 16,777,216 bytes. Take the card out with "Eject". Do not write to it before
   step 4.
3. Unplug the board. Unplug all wires from the header pins. Put the card in the slot of the board.
   Plug the board in.
4. Build and run, from the `tangnano20k` folder:

   ```
   python build.py cardtest
   python tools/card_board.py card.bin
   ```

   It must print 3 lines with `PASS` and `all passes are right`.
5. To see that the card did not change, copy it again as in step 2 and compare the two files.

If the design is silent: the card is SDHC or SDXC, or it does not accept this reader. Press S1 to try
again. Write down the name and the size of the card, and the text that the tool prints.

## Known limits

- **Not tested:** a real SD card, anything wired to the header pins, and a real
  65816 or 65832 chip.
- **Not shown on the board, only by proof or simulation:** double writes, extra
  reads, the write order with other addressing modes than absolute, the reset of
  the wait clock, and block moves that overlap in one bank.
- The planted CPU defects run only in simulation, not on the real board.
- The SD card reader does not support SDHC or SDXC cards.
- No test checks the cycle counts against a real chip.
- The proofs and the simulations do not check synthesis or FPGA timing.
- The model of the PLL does not show jitter or the time to lock of a real PLL.
- nextpnr does not report the delay of the pins. `tb_times` and `tb_iotest` use 6 ns out and 4 ns in.
- **The iceFUN build** was not run on an iceFUN board. `tb/check_buttons_top.py` checks its top module in simulation.
- The full `tb/run_cpu_tests.py` needs Klaus images that the repo cannot make.
- No published trace of a real W65C816S shows the `(dp,X)` exception case.

## Clean up

The test runners delete their build files after a pass. After a failure they
keep them. To delete all build folders:

```
python build.py clean
```
