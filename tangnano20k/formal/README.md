# tangnano20k/formal

Formal proof of the CPU core against a specification. Run `python formal/run.py` from `tangnano20k`.
[../../docs/testing.md](../../docs/testing.md#formal-proof) says what is proven and what is not.
Subfolder: [bus](bus/README.md) (proof of the memory bus and the parts on it).

[Up](../README.md)

## Scripts

| File | What it is |
|---|---|
| [`run.py`](run.py) | Runner: proofs, planted mutations and the check of the specification |
| [`check_spec.py`](check_spec.py) | Runs `spec65832.v` on SingleStepTests. Needs them next to the repo folder |
| [`gen.py`](gen.py) | Makes Verilog tables from `optable.txt` |
| [`mutants.py`](mutants.py) | List of planted changes of the core. Each must make a task fail |
| [`btor.py`](btor.py) | Sets constants and start values in a BTOR2 file of Yosys |
| [`vcd.py`](vcd.py) | Small VCD reader for counterexamples |

## Specification

| File | What it is |
|---|---|
| [`spec65832.v`](spec65832.v) | What one instruction, IRQ or NMI must do. Written from the rules, not from the core |
| [`optable.txt`](optable.txt) | The 65816 opcode map: name and operand form. Input of `spec65832.v` and `tools/disasm_table.py` |
| [`spec_tb.v`](spec_tb.v) | Simulation bench of the specification, for `check_spec.py` |

## Proof harnesses

| File | What it is |
|---|---|
| [`fv_insn.v`](fv_insn.v) | One instruction, or one interrupt entry, from any legal state |
| [`fv_step.v`](fv_step.v) | The rest of the core for runs of any length, also with bus stalls |
| [`fv_wait.v`](fv_wait.v) | Two copies of the core: a step after a wait clock or a bus halt is the same as without it |
| [`fv_move.v`](fv_move.v) | MVN and MVP for each count, by induction |
| [`fv_irq.v`](fv_irq.v) | What the I flag does to a waiting IRQ, on the specification |
| [`fv_bcd.v`](fv_bcd.v) | Decimal rules of the specification against plain arithmetic |
| [`fv_boot.v`](fv_boot.v) | The core starts in reset after power-up |
| [`fv_hold.v`](fv_hold.v) | The debug port of the core (`DEBUG_PORT`): a stop of any length |
| [`fv_memory_bus.v`](fv_memory_bus.v) | Model of `memory_bus` for the CPU proof. A read gives any value |

## This folder

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
| [`.gitignore`](.gitignore) | Ignores `build/` and `__pycache__/` |
