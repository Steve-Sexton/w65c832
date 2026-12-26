# tools/naken_asm

Optional patches for naken_asm. The project builds without them. Apply patch 1 first.
[../../docs/naken-asm.md](../../docs/naken-asm.md) says what they do and how to apply them.

[Up](../README.md)

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
| [`1_bare_mvn_mvp.patch`](1_bare_mvn_mvp.patch) | `mvn` and `mvp` with no operands write 1 byte (32 bit X/Y) |
| [`2_xfe.patch`](2_xfe.patch) | Adds the name `xfe` for `42 FB`. Only for this core |
