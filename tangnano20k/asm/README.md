# tangnano20k/asm

Programs for the designs of the Tang Nano 20K. naken_asm assembles them.
[../build.py](../build.py) or a board tool puts each one into its design.

[Up](../README.md)

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
| [`selftest.asm`](selftest.asm) | Self test in the ROM of `system`: 5 tests with 32 bit registers, then echo of serial bytes. Checked by `tools/selftest_board.py` |
| [`cardtest.asm`](cardtest.asm) | Reads a real SD card, for `python build.py cardtest`. Writes nothing. Checked by `tools/card_board.py` |
| [`iotest.asm`](iotest.asm) | Test of the parts around the CPU (`iotest` design). The tool fills in names such as `#FIRST_NOTE` |
| [`irqtest.asm`](irqtest.asm) | IRQ and NMI at each clock, in 4 CPU modes (`tools/board.py irq`) |
| [`irqcase.asm`](irqcase.asm) | One short code case next to the interrupt lines (`tools/board.py irq`) |
| [`ramtest.asm`](ramtest.asm) | Block RAM test of bank 0 (`tools/board.py ram`) |
| [`monitor_demo.asm`](monitor_demo.asm) | Demo of the `monitor` design: all CPU modes in an endless loop |
| [`monitor_busy.asm`](monitor_busy.asm) | Busy loop with no I/O, to look for faults in the HDMI picture |
| `<name>.hex`, `<name>.lst` | For each `.asm` here: the output of naken_asm. The machine code (Intel HEX), and the listing with the address and the bytes of each instruction. Made by [`assemble.py`](../tools/assemble.py) |
