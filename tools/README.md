# tools

Python helper scripts. The tools for the Tang Nano 20K are in [../tangnano20k/tools](../tangnano20k/tools/README.md).
Subfolder: [naken_asm](naken_asm/README.md) (optional assembler patches).

[Up](../README.md)

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
| [`bin2txt.py`](bin2txt.py) | Binary file to one hex byte on each line, for `rom.txt`. Used by the `Makefile` |
| [`make_sd.py`](make_sd.py) | Writes `sd_card.bin`, a test image for an SD card. Used by `run_cpu_tests.py` |
| [`divide_constant.py`](divide_constant.py) | Gives the constant and shift for the macros of `test/divide.inc`, and explains why they are right |
| [`dec2fixed.py`](dec2fixed.py) | Decimal number to fixed point. No test, no caller |
| [`fixed2dec.py`](fixed2dec.py) | 16 bit fixed point to decimal. No test, no caller |
| [`multiply.py`](multiply.py) | Multiplies 2 signed 16 bit fixed point numbers (10 fraction bits, hex), to check results by hand. No test, no caller |
