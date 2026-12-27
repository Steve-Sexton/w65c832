# docs

Documents and graphics of the project. [testing.md](testing.md) says which test to run for each source file.
Subfolders: [images](images/README.md) (graphics) and [research](research/README.md) (study of W65C832 designs).

[Up](../README.md)

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
| [`architecture.md`](architecture.md) | CPU, data bus, memory map and modules, from the code in `src/`. Goes with 2 graphics |
| [`buses.md`](buses.md) | Width of each data bus and address bus. For `system` and `monitor`: the way from the bus to the FPGA pin and the part on the board, the W65C832 Monitor next to the CPU, and the fields of the 230 bit debug port. Goes with 4 graphics |
| [`cpu-speed.md`](cpu-speed.md) | How much faster the CPU is, with numbers for each change, and the next steps |
| [`w65c832-rules.md`](w65c832-rules.md) | What each instruction does, mainly in the 65832 modes. Rules R1 to R25, with the source of each. Choices of this project |
| [`testing.md`](testing.md) | All tests and proofs, setup, results, known limits, which test to run after a change |
| [`hdmi-monitor.md`](hdmi-monitor.md) | How to use and how to build up the `monitor` design: screen pages, LCD programs, pictures without tearing, serial link, video, size |
| [`math-unit.md`](math-unit.md) | The math unit of `monitor` at 0x8030: speed, registers, first program, interrupt, library with its limits, how to write programs for it |
| [`fpga-fabric.md`](fpga-fabric.md) | Tang Nano 20K: LUT4, flip-flops and clock speed, used and free for each design |
| [`fpga-memory.md`](fpga-memory.md) | Tang Nano 20K: block RAM, other memories, rules for safe block RAM |
| [`fpga-pins.md`](fpga-pins.md) | Tang Nano 20K: all header pins, free pins, board version. For the `system` design |
| [`naken-asm.md`](naken-asm.md) | Which naken_asm you need, what to write for xfe, mvn and mvp, and 2 optional patches |
