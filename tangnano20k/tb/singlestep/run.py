#!/usr/bin/env python3
"""Run the SingleStepTests 65816 vectors on src/w65c832.v (Verilator).

  python run.py                 build, then run all 512 files (all tests)
  python run.py -n 100          first 100 tests of each file
  python run.py --files 6?.n    only files that match (glob, no .json)
  python run.py --selftest      break COPIES of the core; each must be caught

"except" = the only exception, (dp,X) in 6502 emulation with DL not 0 and the pointer
at $xxFF: the core must take the pointer high byte from the same page, the vectors
take it from the next page (see same_page in sst_main.cpp). All else must be equal.
Exit 0 when nothing is in the "fail" column and every test ran.

Output: per-opcode table and totals on the screen, details in build/results/.
Nothing in src/ is changed. See the header of sst_main.cpp for what is compared.
"""
import argparse, collections, concurrent.futures as cf, fnmatch, glob, hashlib
import os, re, shutil, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.normpath(os.path.join(HERE, '..', '..', '..', 'src'))
BUILD = os.path.join(HERE, 'build')
VECTORS = os.path.normpath(os.path.join(SRC, '..', '..', 'SingleStepTests', '65816', 'v1'))
OSS = os.environ.get('OSS_CAD_SUITE', r'C:\oss-cad-suite')
GXX = os.environ.get('SST_GXX',
    r'C:\altera_lite\25.1std\questa_fse\gcc-7.4.0-mingw64vc16\bin\g++.exe')
CORE = ['w65c832.v', 'addressing_mode.v', 'reg_mode.v', 'addressing_mode.vinc', 'reg_mode.vinc']
CXXFLAGS = ['-O3', '-std=gnu++17', '-DVERILATOR=1', '-DVM_COVERAGE=0', '-DVM_SC=0', '-DVM_TRACE=0', '-w']

# Verilator reads all files as one unit and stops on names that are declared
# twice. These changes are made in the build copy only; none changes the logic.
# Each old text must occur exactly once.
COMPAT = [
    ('addressing_mode.v', '`include "addressing_mode.vinc"\n', ''),  # w65c832.v includes it
    ('reg_mode.v', '`include "reg_mode.vinc"\n', ''),
    # MODE_NONE is declared as 0 and again as 7. No opcode depends on the value
    # (checked: --mode-none 0 and 7 give the same results).
    ('addressing_mode.vinc', 'parameter MODE_NONE       = 0;\n', ''),
    ('w65c832.v', '  .ioport_0       (ioport_0),\n  .ioport_0       (ioport_0),\n', '  .ioport_0       (ioport_0),\n'),
]

# Self test: (name, old text, new text, files that must catch it)
MUTATIONS = [
    ('ADC ignores carry in', 'result <= temp + source + flag_c;', 'result <= temp + source;', ['69.n', '65.e']),
    ('CMP carry inverted', "if (wb == 1) reg_a[7:0] <= result[7:0];\n                if (affects_c) flags[FLAG_C] <= result[8] ^ is_sub;", "if (wb == 1) reg_a[7:0] <= result[7:0];\n                if (affects_c) flags[FLAG_C] <= result[8];", ['c9.e', 'c5.n']),
    ('direct page does not wrap in bank 0', 'ea_wrap <= extra_bytes == 1;', 'ea_wrap <= 0;', ['64.n', 'c4.n']),  # one vector in each file
    ('PEI ignores D', "ea <= { 8'h00, dr + { 8'h00, mem_read } };", "ea <= { 16'h0000, mem_read };", ['d4.n']),
    ('MVN steps X only', "reg_y[15:0] <= reg_y[15:0] + 1;", "reg_y[15:0] <= reg_y[15:0];", ['54.n']),
    ('the 65816 stack instructions stay in page 1', "wire stack_16 = instruction == 8'h22 ||", "wire stack_16 = 0;\nwire broken = instruction == 8'h22 ||",
     ['0b.e', '22.e', '2b.e', '62.e', '6b.e', 'ab.e', 'd4.e', 'f4.e', 'fc.e']),
    ('(dp,X) pointer crosses the page with DL not 0', "(addressing_mode == MODE_INDIRECT_X || dr[7:0] == 0)", "(dr[7:0] == 0)",
     ['01.e', '21.e', '41.e', '61.e', '81.e', 'a1.e', 'c1.e', 'e1.e']),
    ('INC writes the low byte first', 'is_store ? wb_count : size_imm - wb_count - 3\'d1', 'wb_count', ['ee.n', '0c.n', '06.n']),
    ('STP is a NOP', 'state <= STATE_HALTED; // was', 'state <= STATE_FETCH_OP_0; // was', ['db.n']),
    ('XBA keeps the N flag', 'flags[FLAG_N] <= reg_a[15];\n                          state', 'flags[FLAG_N] <= flags[FLAG_N];\n                          state', ['eb.e']),
    ('FB also swaps V and E16', 'OP_XCE: exchange(0);', 'OP_XCE: exchange(1);', ['fb.n', 'fb.e']),
    ('42 with any byte is XFE', "if (mem_read == 8'hfb) exchange(1);", 'exchange(1);', ['42.n', '42.e']),
    ('STA abs writes one byte too many', "if (wb_count == size_imm)\n            state <= STATE_FETCH_OP_0;", "if (wb_count == size_imm + 1)\n            state <= STATE_FETCH_OP_0;", ['8d.n']),
]


def read(path):
    with open(path, encoding='utf-8', newline='') as f:
        return f.read().replace('\r\n', '\n')


def build(name, mutate=None, mode_none=7):
    """Verilate a copy of the core and compile it. Returns the exe path."""
    out = os.path.join(BUILD, name)
    text = {f: read(os.path.join(SRC, f)) for f in CORE}
    src_sha = hashlib.sha256(text['w65c832.v'].encode()).hexdigest()[:16]
    for f, old, new in COMPAT:
        if text[f].count(old) != 1:
            sys.exit(f'{f}: text for the Verilator copy found {text[f].count(old)} times (need 1): {old!r}')
        text[f] = text[f].replace(old, new)
    if mode_none != 7:
        text['addressing_mode.vinc'] = text['addressing_mode.vinc'].replace('MODE_NONE       = 7', f'MODE_NONE       = {mode_none}')
    if mutate:
        old, new = mutate
        if text['w65c832.v'].count(old) != 1:
            sys.exit(f'self test text found {text["w65c832.v"].count(old)} times (need 1): {old!r}')
        text['w65c832.v'] = text['w65c832.v'].replace(old, new)
    text['sst_top.v'] = read(os.path.join(HERE, 'sst_top.v'))
    text['sst_main.cpp'] = read(os.path.join(HERE, 'sst_main.cpp'))
    key = hashlib.sha256(repr((sorted(text.items()), CXXFLAGS, GXX, VFLAGS)).encode()).hexdigest()
    exe, keyfile = os.path.join(out, 'sst.exe'), os.path.join(out, 'key.txt')
    if os.path.exists(exe) and os.path.exists(keyfile) and read(keyfile) == key:
        return exe
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(out)
    text['src_sha.txt'] = src_sha
    for f, t in text.items():
        with open(os.path.join(out, f), 'w', encoding='utf-8', newline='\n') as h:
            h.write(t)
    env = dict(os.environ)
    vroot = os.path.join(OSS, 'share', 'verilator')
    env['VERILATOR_ROOT'] = vroot.replace('\\', '/')
    env['PATH'] = os.pathsep.join([os.path.dirname(GXX), os.path.join(OSS, 'bin'), os.path.join(OSS, 'lib'), env['PATH']])

    def tool(cmd, what):
        r = subprocess.run(cmd, cwd=out, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors='replace')
        with open(os.path.join(out, 'build.log'), 'a', encoding='utf-8') as h:
            h.write(' '.join(cmd) + '\n' + r.stdout + '\n')
        if r.returncode:
            print(r.stdout[-6000:])
            sys.exit(f'BUILD FAILED ({name}: {what}), log {out}\\build.log')
    tool([os.path.join(OSS, 'bin', 'verilator_bin.exe')] + VFLAGS +
         ['sst_top.v', 'w65c832.v', 'addressing_mode.v', 'reg_mode.v'], 'verilator')
    inc = os.path.join(vroot, 'include')
    srcs = ['sst_main.cpp'] + sorted(glob.glob(os.path.join(out, 'obj', '*.cpp'))) + \
           [os.path.join(inc, f) for f in ('verilated.cpp', 'verilated_dpi.cpp', 'verilated_threads.cpp')]
    objs = [os.path.basename(s)[:-4] + '.o' for s in srcs]
    with cf.ThreadPoolExecutor(6) as ex:
        list(ex.map(lambda so: tool([GXX] + CXXFLAGS + ['-Iobj', '-I' + inc, '-I' + os.path.join(inc, 'vltstd'), '-c', so[0], '-o', so[1]], so[0]), zip(srcs, objs)))
    tool([GXX, '-static', '-o', 'sst.exe'] + objs + ['-lpthread', '-lpsapi', '-lbcrypt'], 'link')
    with open(keyfile, 'w') as h:
        h.write(key)
    return exe


VFLAGS = ['--cc', '-O3', '--threads', '1', '--x-assign', 'fast', '--x-initial', 'unique', '-DTANG_NANO',
          '-Wno-fatal', '-Wno-lint', '-Wno-style', '-Wno-MULTIDRIVEN', '-I.', '--top-module', 'sst_top',
          '--Mdir', 'obj']


def run(exe, files, limit, jobs, nex=1):
    """Run the files in separate processes; returns (stats, groups, examples, errors)."""
    stats, groups, examples, errors = {}, collections.OrderedDict(), {}, []

    def one(path):
        cmd = [exe, '-ex', str(nex)] + (['-n', str(limit)] if limit else []) + [path]
        r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        return path, r
    with cf.ThreadPoolExecutor(jobs) as ex:
        for path, r in ex.map(one, files):
            base = os.path.basename(path)[:-5]
            for line in r.stdout.splitlines():
                t = line.split('\t')
                if t[0] == 'F':
                    stats[base] = dict(zip(('tests', 'names', 'pass', 'except', 'fail', 'snorm', 'target', 'beyond'), map(int, t[2:])))
                elif t[0] == 'G':
                    groups[(base, t[2])] = int(t[3])
                elif t[0] == 'X':
                    examples.setdefault((base, t[2]), []).append(t[3].replace('\\n', '\n'))
                elif t[0] == 'E':
                    errors.append(f'{base}: {t[2]}')
            if base not in stats:
                errors.append(f'{base}: no result, exit {r.returncode} {r.stderr.strip()}')
            elif r.returncode and not any(e.startswith(base + ':') for e in errors):
                errors.append(f'{base}: exit {r.returncode} {r.stderr.strip()}')
    return stats, groups, examples, errors



MNEM = ('BRK ORA COP ORA TSB ORA ASL ORA PHP ORA ASL PHD TSB ORA ASL ORA BPL ORA ORA ORA TRB ORA ASL ORA CLC ORA INC TCS TRB ORA ASL ORA '
        'JSR AND JSL AND BIT AND ROL AND PLP AND ROL PLD BIT AND ROL AND BMI AND AND AND BIT AND ROL AND SEC AND DEC TSC BIT AND ROL AND '
        'RTI EOR WDM EOR MVP EOR LSR EOR PHA EOR LSR PHK JMP EOR LSR EOR BVC EOR EOR EOR MVN EOR LSR EOR CLI EOR PHY TCD JML EOR LSR EOR '
        'RTS ADC PER ADC STZ ADC ROR ADC PLA ADC ROR RTL JMP ADC ROR ADC BVS ADC ADC ADC STZ ADC ROR ADC SEI ADC PLY TDC JMP ADC ROR ADC '
        'BRA STA BRL STA STY STA STX STA DEY BIT TXA PHB STY STA STX STA BCC STA STA STA STY STA STX STA TYA STA TXS TXY STZ STA STZ STA '
        'LDY LDA LDX LDA LDY LDA LDX LDA TAY LDA TAX PLB LDY LDA LDX LDA BCS LDA LDA LDA LDY LDA LDX LDA CLV LDA TSX TYX LDY LDA LDX LDA '
        'CPY CMP REP CMP CPY CMP DEC CMP INY CMP DEX WAI CPY CMP DEC CMP BNE CMP CMP CMP PEI CMP DEC CMP CLD CMP PHX STP JML CMP DEC CMP '
        'CPX SBC SEP SBC CPX SBC INC SBC INX SBC NOP XBA CPX SBC INC SBC BEQ SBC SBC SBC PEA SBC INC SBC SED SBC PLX XCE JSR SBC INC SBC').split()
assert len(MNEM) == 256


def selftest(vectors, limit, jobs):
    """Every broken copy must fail tests that the real core passes."""
    good = build('core')
    names = sorted({f for m in MUTATIONS for f in m[3]})
    ref = run(good, [os.path.join(vectors, f + '.json') for f in names], limit, jobs)
    bad = list(ref[3])
    for i, (name, old, new, files) in enumerate(MUTATIONS):
        exe = build(f'broken{i}', (old, new))
        st, gr, _, err = run(exe, [os.path.join(vectors, f + '.json') for f in files], limit, jobs)
        bad += err
        for f in files:
            caught = st[f]['fail'] > ref[0][f]['fail']
            what = max(((n, m) for (b, m), n in gr.items() if b == f), default=(0, '-'))[1]
            print(f"{'CAUGHT' if caught else 'MISSED'}  {name:38} {f}: real core {ref[0][f]['fail']} fail, broken copy {st[f]['fail']} of {st[f]['tests']} fail ({what})")
            if not caught:
                bad.append(f'{name} not caught by {f}')
    print('SELF TEST:', 'FAIL ' + '; '.join(bad) if bad else 'PASS')
    return 1 if bad else 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('-n', type=int, default=0, help='tests per file (0 = all)')
    ap.add_argument('-j', type=int, default=8, help='worker processes (max 8)')
    ap.add_argument('--files', nargs='*', default=['*'])
    ap.add_argument('--vectors', default=VECTORS)
    ap.add_argument('--examples', type=int, default=1, help='examples per failing group')
    ap.add_argument('--mode-none', type=int, default=7, help='value of MODE_NONE (see COMPAT)')
    ap.add_argument('--selftest', action='store_true')
    ap.add_argument('--keep', action='store_true', help='keep build/ (always kept after a failure)')
    a = ap.parse_args()
    jobs = max(1, min(8, a.j))
    if a.selftest:
        code = selftest(a.vectors, a.n, jobs)
        if not code and not a.keep:
            shutil.rmtree(BUILD, ignore_errors=True)
        return code
    t0 = time.time()
    exe = build('core' if a.mode_none == 7 else 'core_mn', mode_none=a.mode_none)
    t1 = time.time()
    want = [f'{op:02x}.{m}' for op in range(256) for m in 'ne']
    sel = [w for w in want if any(fnmatch.fnmatch(w, p) for p in a.files)]
    missing = [w for w in sel if not os.path.exists(os.path.join(a.vectors, w + '.json'))]
    files = [os.path.join(a.vectors, w + '.json') for w in sel if w not in missing]
    stats, groups, examples, errors = run(exe, files, a.n, jobs, a.examples)
    t2 = time.time()
    errors += [f'{m}: file missing' for m in missing]

    lines = [f'src/w65c832.v sha256 (LF line ends) {read(os.path.join(os.path.dirname(exe), "src_sha.txt"))}  build {t1 - t0:.1f} s, run {t2 - t1:.1f} s, {jobs} workers', '',
             'opcode   native: tests   pass except   fail   emulation: tests   pass except   fail']
    for op in range(256):
        c = [stats.get(f'{op:02x}.{m}') for m in 'ne']
        if any(c):
            f = lambda s: ' '.join(f'{s[k]:6}' if s else '     -' for k in ('tests', 'pass', 'except', 'fail'))
            word = 'FAIL' if any(s and s['fail'] for s in c) else 'pass'
            lines.append(f"{op:02X} {MNEM[op]}           {f(c[0])}              {f(c[1])}   {word}")
    lines += ['', 'groups that differ from the vectors (file, tests, fields):']
    for (b, m), n in groups.items():
        lines.append(f"  {b}  {n:6}  {m}")
    tot = {k: sum(s[k] for s in stats.values()) for k in ('tests', 'names', 'pass', 'except', 'fail', 'snorm', 'target', 'beyond')}
    notrun = tot['names'] - tot['tests']
    lines += ['', f"files {len(stats)} of {len(sel)}, tests in files {tot['names']}, run {tot['tests']}, pass {tot['pass']}, exception {tot['except']}, fail {tot['fail']}, not run {notrun}{' (-n limit)' if a.n else ''}",
              f"S set to page 1 before the run (.e vectors with S outside page 1): {tot['snorm']}"]
    lines.append(f"tests where a store also read its target address first: {tot['target']}, also read the byte after it: {tot['beyond']}")
    lines += ['ERROR ' + e for e in errors]
    ok = not errors and len(stats) == len(sel) and (notrun == 0 or a.n) and \
        tot['pass'] + tot['except'] == tot['tests'] and tot['fail'] == 0
    lines.append('RESULT: ' + ('PASS' if ok else 'FAIL'))
    res = os.path.join(BUILD, 'results')
    os.makedirs(res, exist_ok=True)
    tag = f'n{a.n}' if a.n else 'all'
    with open(os.path.join(res, f'summary_{tag}.txt'), 'w', encoding='utf-8') as h:
        h.write('\n'.join(lines) + '\n')
    with open(os.path.join(res, f'examples_{tag}.txt'), 'w', encoding='utf-8') as h:
        for (b, m), xs in examples.items():
            h.write(f'== {b}  {groups[(b, m)]} tests differ in: {m}\n' + '\n'.join(xs) + '\n\n')
    print('\n'.join(lines))
    if ok and not a.keep:
        shutil.rmtree(BUILD, ignore_errors=True)
    else:
        print(f'examples: {os.path.join(res, f"examples_{tag}.txt")}')
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
