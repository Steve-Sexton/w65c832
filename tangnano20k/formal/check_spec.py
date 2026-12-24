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


def documented(op, e):
    """The documented difference from a real 65816 (README, task text)."""
    if e and run.TABLE[op][0] in ('PEA', 'PEI', 'PER', 'PHD', 'PLD', 'JSL', 'RTL', 'PLB', 'PHB', 'PHK') or \
            e and run.TABLE[op] == ('JSR', 'aix'):
        return 'stack stays in page 1'


def main(count):
    run.BUILD.mkdir(exist_ok=True)
    run.build_spec()
    iv = str(run.OSS / 'bin' / 'iverilog.exe')
    vvp = run.BUILD / 'spec_tb.vvp'
    subprocess.run([iv, '-g2012', '-I', str(run.BUILD), '-o', str(vvp), str(run.HERE / 'spec65832.v'),
                    str(run.HERE / 'spec_tb.v')], env=run.ENV, check=True)
    lines = []
    for op in range(256):
        if op in (0x44, 0x54):
            continue
        for e in (0, 1):
            with open(VEC / f'{op:02x}.{"ne"[e]}.json', encoding='utf-8') as f:
                for _, text in zip(range(count), f):
                    text = text.strip().lstrip('[').rstrip(']').rstrip(',').strip()
                    if text:
                        lines.append(line(json.loads(text), op, e))
    src = run.BUILD / 'spec_vectors.txt'
    src.write_text('\n'.join(lines) + '\n')
    p = subprocess.run([str(run.OSS / 'bin' / 'vvp.exe'), str(vvp), f'+in={src.as_posix()}'], env=run.ENV,
                       capture_output=True, text=True)
    n = good = 0
    diff, rule = collections.Counter(), collections.Counter()
    for r in p.stdout.splitlines():
        w = r.split()
        if len(w) != 3 or len(w[0]) != 2:
            continue
        n += 1
        op, e, bad = int(w[0], 16), int(w[1]), int(w[2], 16)
        if not bad:
            good += 1
        elif documented(op, e):
            rule[documented(op, e)] += 1
        else:
            diff[(f'{op:02x}.{"ne"[e]}', ' '.join(run.TABLE[op]), ' '.join(b for i, b in enumerate(BITS) if bad >> i & 1))] += 1
    print(f'specification against SingleStepTests: {len(lines)} vectors, {n} run, {good} equal')
    for k, v in rule.items():
        print(f'  {v} differ by a documented rule: {k}')
    for k, v in sorted(diff.items()):
        print(f'  DIFFERENT {v:5} {k}')
    return n == len(lines) and not diff


if __name__ == '__main__':
    sys.exit(0 if main(int(sys.argv[1]) if len(sys.argv) > 1 else 200) else 1)
