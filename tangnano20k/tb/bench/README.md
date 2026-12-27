# tangnano20k/tb/bench

Speed benchmark: clocks of fixed programs on the real core and the real `memory_bus`, in Verilator.
Run `python tb/bench/run.py` from `tangnano20k`. See [testing.md](../../../docs/testing.md#benchmark-how-fast-do-programs-run).

[Up](../README.md)

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
| [`run.py`](run.py) | Runner. `--only`, `--profile`, `--json`, `--compare`, `--define` |
| [`bench_top.v`](bench_top.v) | CPU core with memory bus and the 2 probe lines into the CPU |
| [`bench_main.cpp`](bench_main.cpp) | Clock, SD card, pins and counters |
| [`bench_ram.v`](bench_ram.v) | 16 KB RAM with the program inside, for the Klaus test |
| [`bench.inc`](bench.inc) | Macros and marker addresses of the programs |
| [`divide.asm`](divide.asm) | Division with the multiplier, with shift and subtract, or none |
| [`move.asm`](move.asm) | Block moves |
| [`serial.asm`](serial.asm) | CRC-16 and serial output |
| [`sd_read.asm`](sd_read.asm) | Reads 8 KB from the SD card |
| [`sd_write.asm`](sd_write.asm) | Writes to the card area (they change nothing) |
| [`sd_calls.asm`](sd_calls.asm) | Code on the card in 3 sectors |
| [`sd_near.asm`](sd_near.asm) | Code on the card that reads a table. `run.py` also makes `sd_far` from it |
| `<name>.hex`, `<name>.lst` | For each `.asm` here: the output of naken_asm. The machine code (Intel HEX), and the listing with the address and the bytes of each instruction. Made by [`assemble.py`](../../tools/assemble.py) |
