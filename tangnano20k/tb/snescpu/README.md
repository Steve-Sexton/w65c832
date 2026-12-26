# tangnano20k/tb/snescpu

Runs the CPU tests of the SNES ROM of gilyon/snes-tests (not in this repo) on the core, in Verilator.
Run `python tb/snescpu/run.py --zip <snes-tests.zip>` from `tangnano20k`.

[Up](../README.md)

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
| [`run.py`](run.py) | Builds and runs the tests. `--list`, `--selftest` |
| [`snes_main.cpp`](snes_main.cpp) | Small model of the SNES memory, one line of result for each test |
| [`snes_top.v`](snes_top.v) | The wrapper of `singlestep/sst_top.v` with its own module name |
| [`.gitignore`](.gitignore) | Ignores `build/` |
