# tangnano20k/tools

PC tools of the Tang Nano 20K: load and test the board, control the monitor, make tables and test data.
The board tools need pyserial. [../../docs/testing.md](../../docs/testing.md#board-tests) shows the commands.

[Up](../README.md)

## Board tools

| File | What it is |
|---|---|
| [`board.py`](board.py) | Loads a bitstream. Runs the Klaus suites, the RAM test and the IRQ test on `cputest` |
| [`singlestep_board.py`](singlestep_board.py) | Runs single instruction vectors on the `sst` design |
| [`selftest_board.py`](selftest_board.py) | Loads `system` and checks what `asm/selftest.asm` prints. Then 60 seconds of numbers for the math unit and the multiplier, against `tb/math_model.py` (`--math`). `--sd`, `--buttons` |
| [`iotest_board.py`](iotest_board.py) | Loads and checks `iotest`. Drives the header pins: read the warning in `testing.md` |
| [`card_board.py`](card_board.py) | Compares what the CPU reads from a real SD card with a copy of the card (`cardtest`) |
| [`dsptest_board.py`](dsptest_board.py) | Loads `dsptest` at 4 clocks, reads its lines and judges them. `--read` judges saved lines again |
| [`monitor.py`](monitor.py) | Controls the `monitor` design with one key for each action. Loads and runs a program |
| [`monitor_board.py`](monitor_board.py) | Tests the monitor on the board. No person is needed |
| [`math_board.py`](math_board.py) | Tests the math unit of the monitor on the board: program memory, numbers against the model, stops and resets, interrupt. No person is needed |

## Tables and test data

| File | What it is |
|---|---|
| [`layout.py`](layout.py) | Draws the screens of the monitor and makes the table of the painter. `build.py` runs it |
| [`disasm_table.py`](disasm_table.py) | Makes the block RAM table of the disassembler from `formal/optable.txt` |
| [`make_vectors.py`](make_vectors.py) | Makes test vectors that SingleStepTests does not have: 65832 modes, decimal, block moves |
| [`assemble.py`](assemble.py) | Writes the `.hex` and `.lst` file next to each `.asm` of the project. `--check` finds missing and old ones |
| [`klaus_images.py`](klaus_images.py) | Assembles the Klaus Dormann suites for `cputest`. `board.py` imports it |

## Programs of the math unit

The [math unit](../../docs/math-unit.md) is in the designs `monitor`, `system`, `cardtest` and `iotest`. These files are its programs, and the tool that assembles them.

| File | What it is |
|---|---|
| [`math_asm.py`](math_asm.py) | Assembler for `.math` files. Writes `.hex`, `.lst` and `.inc` next to each source. `--check` finds old files. `--init` makes the contents of the block RAM |
| [`math_library.math`](math_library.math) | Source of the library: matrix, sine, cosine, rotation, place on the screen. Says the registers and the limits of each program |
| [`math_library.hex`](math_library.hex), [`math_library.lst`](math_library.lst) | The words and the listing of the library, made by `math_asm.py` |
| [`math_library.inc`](math_library.inc) | The start addresses of the library programs, for naken_asm |
| [`math_user.math`](math_user.math) | Source of two programs that the CPU loads: 3 x 3 matrix times matrix, and Mandelbrot steps |
| [`math_user.hex`](math_user.hex), [`math_user.lst`](math_user.lst) | The words and the listing of `math_user.math` |
| [`math_user.inc`](math_user.inc) | Start addresses and bytes of `math_user.math`, for naken_asm |

## This folder

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
