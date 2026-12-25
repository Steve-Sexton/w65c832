ready

Verdict: commit 5d9138e builds the same four bitstreams as the files in tangnano20k/build, and it passed every board test that I ran.

## Build (clean `git archive 5d9138e`, `python build.py`, 4 min 13 s)

| Design | Against repo .fs | sha256 (start) | Max MHz (last line) | LUT4 | DFF | BSRAM |
|---|---|---|---|---|---|---|
| system | identical | df2ea318 | 77.36 | 6149 | 855 | 5 |
| cputest | identical | 88c92944 | 66.48 | 6733 | 892 | 32 |
| sst | identical | 7c6d6c36 | 80.74 | 10414 | 3101 | 0 |
| iotest | identical | 4fab74ee | 80.49 | 6837 | 1217 | 5 |

All of these, and the ALU, LUT RAM, wide mux and multiplier counts, agree with docs/fpga-fabric.md. MHz is a nextpnr estimate.
I did not check the per-module table of that page. After 33fb1b9 no file in src/ or rtl/ changed.

## Board (Tang Nano 20K, COM9, SRAM load only)

| Test | Design | Cases | Time | Result line |
|---|---|---|---|---|
| selftest_board.py | system | 5 self tests, 3 x 3072 bytes, 254 echoes | 25 s | RESULT: ALL 5 TESTS PASSED; all PC lines PASS |
| board.py klaus | cputest | 4 suites, 2 negative | 58 s | functional, extended, decimal, interrupt PASS; negative PASS x2 |
| board.py irq | cputest | 12 mode/kind, 3585 clocks each, 1 negative | 46 s | all `0 errors`; negative: 3585 of 3585 runs are errors |
| board.py ram | cputest | 1,806,336 writes | 59 s | ram        PASS: 0 of 1806336 writes also changed the byte at the old address |
| singlestep vectors | sst | 32,493 | 43 s | 1024 opcode/mode groups, 32493 tests, 32493 passed, 0 failed, 42 s |
| singlestep sst (100/file) | sst | 50,408 | 54 s | 511 opcode/mode groups, 50408 tests, 50408 passed, 0 failed, 54 s |
| singlestep sst --count 1000 | sst | 503,947 | 560 s | 511 opcode/mode groups, 503947 tests, 503947 passed, 0 failed, 560 s |
| selftest_board.py again (restore) | system | as first | 16 s | all PASS |

## Findings (most serious first)

1. **SingleStepTests block moves are almost not tested on the board.** 394 of the 400 MVN/MVP tests are not run (more than 40 memory bytes).
   Run: 44.e 2, 44.n 3, 54.e 1, 54.n **0**. So native-mode MVN from SingleStepTests has no board case (511 groups, not 512).
   The 32 bit vectors do run MVN and MVP on the board (32 each, in 4 modes). 6502/65816-mode MVN native is simulation or proof only.
2. The sst run also does not run 6 (100/file) or 67 (1000/file) tests where the next instruction address is test data; vectors: 275.
3. (dp,X) exception: 3 tests (100/file) and 32 (1000/file) use the moved vector byte. No real chip result for this case.

## Not checked
iotest_board.py (needs a new confirmation from the user), so SD card model, SPI, speaker, LED pins and color LED test on iotest: not verified
by me. Buttons S1/S2 and the color LED by eye: not verified. Flash boot, real SD card, header pins: not verified.

## Cleanup
Deleted audit/board. No process of mine stays. Repo not changed (git status clean, HEAD 5d9138e). The board SRAM holds system.fs of 5d9138e.
