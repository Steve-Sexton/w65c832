# tangnano20k/tools

PC tools of the Tang Nano 20K: load and test the board, control the monitor, make tables and test data.
The board tools need pyserial. [../../docs/testing.md](../../docs/testing.md#board-tests) shows the commands.

[Up](../README.md)

## Board tools

| File | What it is |
|---|---|
| [`board.py`](board.py) | Loads a bitstream. Runs the Klaus suites, the RAM test and the IRQ test on `cputest` |
| [`singlestep_board.py`](singlestep_board.py) | Runs single instruction vectors on the `sst` design |
| [`selftest_board.py`](selftest_board.py) | Loads `system` and checks what `asm/selftest.asm` prints. `--sd`, `--buttons` |
| [`iotest_board.py`](iotest_board.py) | Loads and checks `iotest`. Drives the header pins: read the warning in `testing.md` |
| [`card_board.py`](card_board.py) | Compares what the CPU reads from a real SD card with a copy of the card (`cardtest`) |
| [`dsptest_board.py`](dsptest_board.py) | Loads `dsptest` at 4 clocks, reads its lines and judges them. `--read` judges saved lines again |
| [`monitor.py`](monitor.py) | Controls the `monitor` design with one key for each action. Loads and runs a program |
| [`monitor_board.py`](monitor_board.py) | Tests the monitor on the board. No person is needed |

## Tables and test data

| File | What it is |
|---|---|
| [`layout.py`](layout.py) | Draws the screens of the monitor and makes the table of the painter. `build.py` runs it |
| [`disasm_table.py`](disasm_table.py) | Makes the block RAM table of the disassembler from `formal/optable.txt` |
| [`make_vectors.py`](make_vectors.py) | Makes test vectors that SingleStepTests does not have: 65832 modes, decimal, block moves |
| [`assemble.py`](assemble.py) | Writes the `.hex` and `.lst` file next to each `.asm` of the project. `--check` finds missing and old ones |
| [`klaus_images.py`](klaus_images.py) | Assembles the Klaus Dormann suites for `cputest`. `board.py` imports it |

## This folder

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
