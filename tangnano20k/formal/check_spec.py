#!/usr/bin/env python3
"""Check the specification itself (spec65832.v) against SingleStepTests 65816:
vectors that come from outside this project. The core takes no part in this.

  python check_spec.py [tests per file]      (default 200 of 10000, 508 files)
"""
import collections, json, pathlib, subprocess, sys

import run

VEC = run.HERE.parents[2] / 'SingleStepTests' / '65816' / 'v1'
REG = ('pc', 's', 'p', 'a', 'x', 'y', 'dbr', 'd', 'pbr')
BITS = 'read write PC S P A X Y DBR D PBR mem'.split()


def same_page(t, op, e):
    """The only exception. (dp,X) in 6502 emulation, DL not 0, pointer low byte at
    $xxFF: the vectors read the high byte from the next page. Two test suites for real
    chips want it from the same page (docs/research/12-judge2.md, check 2). Moves that
    byte in the vector; all the rest must be equal. Returns True for such a vector."""
    i, f = t['initial'], t['final']
    if not e or op & 0x1f != 0x01 or i['d'] & 0xff == 0:
        return False
    low = i['d'] + dict(map(tuple, i['ram']))[i['pbr'] << 16 | i['pc'] + 1 & 0xffff] + (i['x'] & 0xff) & 0xffff
    if low & 0xff != 0xff:
        return False
    old, new = low + 1 & 0xffff, low & 0xff00
    for ram in (i['ram'], f['ram']):
        assert [r[0] for r in ram].count(old) == 1 and new not in [r[0] for r in ram]
        ram[[r[0] for r in ram].index(old)][0] = new
    return True


def line(t, op, e):
    i, f = t['initial'], t['final']
    if op == 0x42:
        # The vectors give no value (null) for the second byte of WDM: a 65816
        # does not use it. Here 42 FB is XFE, so give a byte that is not FB.
        at, value = t['cycles'][1][:2]
        assert at == (i['pbr'] << 16 | i['pc'] + 1 & 0xffff) and value is None
        i['ram'].append([at, 0xea])
    if e:   # most .e vectors list S before the chip forces its high byte to 01
        i['s'] = 0x100 | i['s'] & 255
    out = [op, e] + [i[r] for r in REG] + [len(i['ram'])] + [v for r in i['ram'] for v in r]
    out += [f[r] for r in REG] + [len(f['ram'])] + [v for r in f['ram'] for v in r]
    return ' '.join('%x' % v for v in out)


def main(count):
    run.BUILD.mkdir(exist_ok=True)
    run.build_spec()
    iv = str(run.OSS / 'bin' / 'iverilog.exe')
    vvp = run.BUILD / 'spec_tb.vvp'
    subprocess.run([iv, '-g2012', '-I', str(run.BUILD), '-o', str(vvp), str(run.HERE / 'spec65832.v'),
                    str(run.HERE / 'spec_tb.v')], env=run.ENV, check=True)
    lines = []
    moved = 0
    for op in range(256):
        if op in (0x44, 0x54):
            continue
        for e in (0, 1):
            with open(VEC / f'{op:02x}.{"ne"[e]}.json', encoding='utf-8') as f:
                for _, text in zip(range(count), f):
                    text = text.strip().lstrip('[').rstrip(']').rstrip(',').strip()
                    if text:
                        t = json.loads(text)
                        moved += same_page(t, op, e)
                        lines.append(line(t, op, e))
    src = run.BUILD / 'spec_vectors.txt'
    src.write_text('\n'.join(lines) + '\n')
    p = subprocess.run([str(run.OSS / 'bin' / 'vvp.exe'), str(vvp), f'+in={src.as_posix()}'], env=run.ENV,
                       capture_output=True, text=True)
    n = good = 0
    diff = collections.Counter()
    for r in p.stdout.splitlines():
        w = r.split()
        if len(w) != 3 or len(w[0]) != 2:
            continue
        n += 1
        op, e, bad = int(w[0], 16), int(w[1]), int(w[2], 16)
        if not bad:
            good += 1
        else:
            diff[(f'{op:02x}.{"ne"[e]}', ' '.join(run.TABLE[op]), ' '.join(b for i, b in enumerate(BITS) if bad >> i & 1))] += 1
    print(f'specification against SingleStepTests: {len(lines)} vectors, {n} run, {good} equal')
    print(f'  {moved} of them with the exception (dp,X): pointer high byte from the same page')
    for k, v in sorted(diff.items()):
        print(f'  DIFFERENT {v:5} {k}')
    return n == len(lines) and not diff


if __name__ == '__main__':
    sys.exit(0 if main(int(sys.argv[1]) if len(sys.argv) > 1 else 200) else 1)
