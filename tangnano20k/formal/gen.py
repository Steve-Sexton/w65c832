"""Make optable.vh and optable_params.vh for spec65832.v from optable.txt."""
import pathlib


def load(path):
    cells = []
    for line in pathlib.Path(path).read_text().splitlines():
        if line.strip() and not line.startswith('#'):
            row = line.split()
            assert len(row) == 16, line
            cells += [tuple(c.split(':')) for c in row]
    assert len(cells) == 256
    return cells


def write(table, out):
    mns = sorted({m for m, _ in table})
    ams = sorted({a for _, a in table})
    assert len(mns) == 92, len(mns)          # the 92 mnemonics of the 65816
    p = [f'localparam MN_{m} = 8\'d{i + 1};' for i, m in enumerate(mns)]
    p += [f'localparam AM_{a} = 6\'d{i + 1};' for i, a in enumerate(ams)]
    f = ['function [12:0] op_info(input [7:0] op);', '  case (op)']
    for op, (m, a) in enumerate(table):
        f.append(f"    8'h{op:02x}: op_info = {{ MN_{m}[6:0], AM_{a} }};")
    f += ['  endcase', 'endfunction']
    pathlib.Path(out, 'optable_params.vh').write_text('\n'.join(p + f) + '\n')
