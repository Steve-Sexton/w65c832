# qa

Assembly tests of the instructions. They run in simulation with
[../tangnano20k/tb/run_cpu_tests.py](../tangnano20k/tb/run_cpu_tests.py) (`--only qa`). The `Makefile` has the targets
`qa_1` and `qa_move`. They need `-I test` for `registers.inc`.

[Up](../README.md)

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
| [`test_1.asm`](test_1.asm) | Checks of single instructions, for example `bit`. Writes port 0 when all checks pass |
| [`test_move.asm`](test_move.asm) | Block move checks. Needs an SD card with `sd_card.bin` (made by `tools/make_sd.py`) |
| [`test_macros.inc`](test_macros.inc) | `CHECK_EQUAL`, `CHECK_NOT_EQUAL` and other check macros |
