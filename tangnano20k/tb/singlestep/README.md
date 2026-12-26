# tangnano20k/tb/singlestep

Runs the SingleStepTests 65816 vectors on `src/w65c832.v` in Verilator, one instruction at a time.
Run `python tb/singlestep/run.py --vectors <folder>` from `tangnano20k`. One known exception: `(dp,X)`, see
[testing.md](../../../docs/testing.md#what-the-results-mean).

[Up](../README.md)

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
| [`run.py`](run.py) | Builds and runs all 512 files. `-n`, `--files`, `--selftest` |
| [`sst_main.cpp`](sst_main.cpp) | Loads the JSON files, compares registers, memory and writes |
| [`sst_top.v`](sst_top.v) | Test wrapper: memory model and register load. Does not change the CPU source |
| [`.gitignore`](.gitignore) | Ignores `build/` |
