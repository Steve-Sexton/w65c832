#!/usr/bin/env python3
"""Run the 65C816 CPU tests of gilyon/snes-tests (MIT) on src/w65c832.v (Verilator).

  gh release download v1.4 -R gilyon/snes-tests        get snes-tests.zip
  python run.py --zip snes-tests.zip                   run all tests of cputest-full.sfc
  python run.py --zip snes-tests.zip --list            also print each passed test
  python run.py --zip snes-tests.zip --selftest        break COPIES of the core and
                                                       of the ROM; each must be caught

"rule" = the test fails, but only because of a documented rule of this core: XFE
(only V differs) or STACK (S stays in page 1).
"disputed" = this ROM and SingleStepTests want different results and the core
agrees with SingleStepTests: (dp,X) in emulation mode, D low byte not 0, pointer
at $xxFF. See snes_main.cpp for both.
Exit 0 when no test is "fail" or "hang" and every test ran.

Output: tests that did not pass and totals on the screen, all in build/results/.
build/ is deleted after a pass. Nothing in src/ is changed and the ROM is not
written to disk. Tools and core copy are those of ../singlestep/run.py.
"""
import argparse, collections, concurrent.futures as cf, glob, hashlib, importlib.util
import os, re, shutil, subprocess, sys, threading, time, zipfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
SST = os.path.join(HERE, '..', 'singlestep')
BUILD = os.path.join(HERE, 'build')
_spec = importlib.util.spec_from_file_location('sst_run', os.path.join(SST, 'run.py'))
sst = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(sst)

# NO_INTERRUPT_PINS (a define of the core): irq and nmi are tied to 0. sst_top.v
# leaves the pins open, and an open pin reads as a random value here.
VFLAGS = ['snes_top' if f == 'sst_top' else f for f in sst.VFLAGS] + ['-DNO_INTERRUPT_PINS']
SLOTS = threading.Semaphore(6)       # tool processes at the same time

# Self test: (name, old text, new text, instruction of a test that must catch it)
_SST = {m[0]: m[1:3] for m in sst.MUTATIONS}
MUTATIONS = [
    ('ADC ignores carry in', *_SST['ADC ignores carry in'], 'adc'),
    ('dp,X does not wrap in emulation mode', "ea <= { 8'h00, dr[15:8], ea[7:0] + offset[7:0] };",
     "ea <= { 8'h00, dr + { 8'h00, ea[7:0] } + { 8'h00, offset[7:0] } };", ',x'),
    ('stack leaves page 1 on push', "wire [15:0] sp_dec = is_emulation_8 ? { 8'h01, sp[7:0] - 8'd1 } : sp - 16'd1;",
     "wire [15:0] sp_dec = sp - 16'd1;", 'ph'),
    ('BVC/BVS never branch', "2'b01: do_branch <= flag_v == aaa[0];", "2'b01: do_branch <= 0;", 'bv'),
    ('MVN steps X only', *_SST['MVN steps X only'], 'mvn'),
    ('decimal ADC adjusts a digit by 5', "(dec_adj ? dec_t[3:0] + 4'd6 : dec_t[3:0]);", "(dec_adj ? dec_t[3:0] + 4'd5 : dec_t[3:0]);", 'adc'),
    ('XCE does not set C', 'flags[FLAG_C]  <= flag_e8;', 'flags[FLAG_C]  <= flag_c;', 'xce'),
]
# Faults that "rule" and "disputed" must not hide: (name, old text, new text, test, its status
# with the real core). The broken copy must give "fail" for that test.
RULE_MUTATIONS = [
    ('BIT sets V in emulation mode', 'begin flags[FLAG_N] <= source[7];  flags[FLAG_V] <= source[6];  end',
     'begin flags[FLAG_N] <= source[7];  flags[FLAG_V] <= is_emulation_8 | source[6];  end', 0x00dc, 'pass'),
    ('PHD pushes a wrong byte', 'OP_PHD: begin state <= STATE_PUSH_0; result <= dr; end',
     "OP_PHD: begin state <= STATE_PUSH_0; result <= dr ^ 16'h0001; end", 0x03ed, 'rule'),
    ('PLB sets a wrong DBR', 'OP_PLB: dbr <= source;', "OP_PLB: dbr <= source ^ 8'h01;", 0x03d9, 'rule'),
    ('LDA (dp,X) reads a wrong low byte', "mem_address <= { 8'h00, ea_indirect };",
     "mem_address <= { 8'h00, ea_indirect ^ { 15'd0, is_emulation_8 && instruction == 8'ha1 && indirect_count == 0 } };",
     0x02cc, 'disputed'),
    ('CMP carry inverted', *_SST['CMP carry inverted'], 0x015f, 'disputed'),
]

Test = collections.namedtuple('Test', 'num name input expected start bra pimm addrs')


def offset(addr):
    """File offset of a LoROM address."""
    return (addr >> 16 & 0x7f) * 0x8000 + (addr & 0x7fff)


def load(path):
    """Read the ROM and its test list. Returns (rom, fail, success, first, tests)."""
    with zipfile.ZipFile(path) as z:
        rom = z.read('cputest/cputest-full.sfc')
        maps = z.read('cputest/tests-full.map').decode()
        text = z.read('cputest/tests-full.txt').decode().replace('\r\n', '\n')

    def need(ok, what):
        if not ok:
            sys.exit(f'{path}: {what}')
    export = maps.split('Exports list by name:')[1].split('Exports list by value:')[0]
    start = {int(n, 16): int(a, 16) for n, a in re.findall(r'\btest([0-9a-f]{4})\s+([0-9A-F]{6})\b', export)}
    count = len(start)
    need(count and sorted(start) == list(range(count)), 'the map does not list test0000.. without gaps')
    info = re.findall(r'^Test ([0-9a-f]{4}): (.*)\n +Input: (.*)\n +Expected output: (.*)$', text, re.M)
    need([int(i[0], 16) for i in info] == list(range(count)), f'tests-full.txt does not describe the {count} tests of the map')

    # tests_table in the ROM: the address of every test, then "success".
    table = b''.join(start[i].to_bytes(3, 'little') for i in range(count))
    need(rom.count(table) == 1, 'tests_table not found in the ROM')
    at = rom.find(table) + len(table)
    success = int.from_bytes(rom[at:at + 3], 'little')

    # Each test ends with: bra +4, jml fail.
    ends = re.findall(rb'\x80\x04\x5c(...)', rom[offset(start[1]):offset(start[2])], re.S)
    need(ends, 'end of test 1 not found')
    fail = int.from_bytes(ends[-1], 'little')
    tail = b'\x80\x04\x5c' + ends[-1]

    tests = []
    for num, (_, name, inp, exp) in enumerate(info):
        lo = offset(start[num])
        hi = (lo | 0x7fff) + 1
        if num + 1 < count and lo < offset(start[num + 1]) < hi:
            hi = offset(start[num + 1])
        body = rom[lo:hi]
        need(body.count(tail) == 1, f'test {num:04x}: end not found')
        end = body.find(tail)
        # ldx result_p; cpx #expected
        p = [m.start() for m in re.finditer(rb'\xa6\x18\xe0', body[:end])]
        need(len(p) == 1, f'test {num:04x}: compare of P not found')
        want = (int(re.search(r'\bP=\$([0-9a-f]{2})', exp)[1], 16), int(re.search(r'\bE=([01])', exp)[1]))
        need(tuple(body[p[0] + 3:p[0] + 5]) == want, f'test {num:04x}: P in the ROM and in tests-full.txt differ')
        bank = start[num] & 0xff0000
        tests.append(Test(num, name, inp, exp, start[num], start[num] + end, bank + (start[num] & 0xffff) + p[0] + 3,
                          [int(a, 16) for a in re.findall(r'\(\$([0-9a-f]{6})\)', exp)]))
    return rom, fail, success, start[0], tests


def build(name, mutate=None, keep_key=True):
    """Verilate a copy of the core and compile it. Returns the exe path."""
    out = os.path.join(BUILD, name)
    text = {f: sst.read(os.path.join(sst.SRC, f)) for f in sst.CORE}
    sha = hashlib.sha256(text['w65c832.v'].encode()).hexdigest()[:16]
    changes = list(sst.COMPAT) + ([('w65c832.v',) + mutate] if mutate else [])
    for f, old, new in changes:
        if text[f].count(old) != 1:
            sys.exit(f'{f}: text for the Verilator copy found {text[f].count(old)} times (need 1): {old!r}')
        text[f] = text[f].replace(old, new)
    for d, f in ((SST, 'sst_top.v'), (HERE, 'snes_top.v'), (HERE, 'snes_main.cpp')):
        text[f] = sst.read(os.path.join(d, f))
    key = hashlib.sha256(repr((sorted(text.items()), sst.CXXFLAGS, sst.GXX, VFLAGS)).encode()).hexdigest()
    exe, keyfile = os.path.join(out, 'snes.exe'), os.path.join(out, 'key.txt')
    if os.path.exists(exe) and os.path.exists(keyfile) and sst.read(keyfile) == key:
        return exe
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(out)
    text['src_sha.txt'] = sha
    for f, t in text.items():
        with open(os.path.join(out, f), 'w', encoding='utf-8', newline='\n') as h:
            h.write(t)
    env = dict(os.environ)
    vroot = os.path.join(sst.OSS, 'share', 'verilator')
    env['VERILATOR_ROOT'] = vroot.replace('\\', '/')
    env['PATH'] = os.pathsep.join([os.path.dirname(sst.GXX), os.path.join(sst.OSS, 'bin'), os.path.join(sst.OSS, 'lib'), env['PATH']])

    def tool(cmd, what):
        with SLOTS:
            r = subprocess.run(cmd, cwd=out, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors='replace')
        with open(os.path.join(out, 'build.log'), 'a', encoding='utf-8') as h:
            h.write(' '.join(cmd) + '\n' + r.stdout + '\n')
        if r.returncode:
            print(r.stdout[-6000:])
            sys.exit(f'BUILD FAILED ({name}: {what}), log {out}\\build.log')
    tool([os.path.join(sst.OSS, 'bin', 'verilator_bin.exe')] + VFLAGS +
         ['snes_top.v', 'sst_top.v', 'w65c832.v', 'addressing_mode.v', 'reg_mode.v'], 'verilator')
    inc = os.path.join(vroot, 'include')
    srcs = ['snes_main.cpp'] + sorted(glob.glob(os.path.join(out, 'obj', '*.cpp'))) + \
           [os.path.join(inc, f) for f in ('verilated.cpp', 'verilated_dpi.cpp', 'verilated_threads.cpp')]
    objs = [os.path.basename(s)[:-4] + '.o' for s in srcs]
    with cf.ThreadPoolExecutor(6) as ex:
        list(ex.map(lambda so: tool([sst.GXX] + sst.CXXFLAGS + ['-Iobj', '-I' + inc, '-I' + os.path.join(inc, 'vltstd'),
                                    '-c', so[0], '-o', so[1]], so[0]), zip(srcs, objs)))
    tool([sst.GXX, '-static', '-o', 'snes.exe'] + objs + ['-lpthread', '-lpsapi', '-lbcrypt'], 'link')
    with open(keyfile, 'w') as h:
        h.write(key)
    return exe


def run(exe, rom, fail, success, first, tests):
    """Run the tests, in up to 6 processes. Returns ({num: (status, why, actual)}, totals, errors)."""
    head = [rom.hex(), f'{fail:x} {success:x} {first:x}']

    def one(part):
        lines = head + [' '.join(f'{v:x}' for v in [t.num, t.start, t.bra, t.pimm, len(t.addrs)] + t.addrs) for t in part]
        with SLOTS:
            return subprocess.run([exe], input='\n'.join(lines) + '\n', stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    parts = [p for p in (tests[i::6] for i in range(6)) if p]
    with cf.ThreadPoolExecutor(6) as ex:
        done = list(ex.map(one, parts))
    res, sums, errors = {}, [], []
    for r in done:
        total = None
        for line in r.stdout.splitlines():
            t = line.split('\t')
            if t[0] == 'T':
                res[int(t[1], 16)] = tuple(t[2:5])
            elif t[0] == 'S':
                total = list(map(int, t[1:]))
            elif t[0] == 'E':
                errors.append(t[1])
        if total:
            sums.append(total)
        if r.returncode or not total:
            errors.append(f'runner exit {r.returncode} {r.stderr.strip()}')
    totals = None
    if len(sums) == len(parts) and parts:
        fb, changed, longest, unmapped = zip(*sums)
        totals = {'fb': sum(fb), 'changed': sum(changed), 'longest': max(longest), 'unmapped': sum(unmapped)}
    return res, totals, sorted(set(errors))


def verdict(tests, res, errors):
    """Counts and pass/fail of a run. A test without a result is "not run"."""
    n = collections.Counter(res[t.num][0] if t.num in res else 'notrun' for t in tests)
    ok = not errors and len(tests) > 0 and n['pass'] + n['rule'] + n['disputed'] == len(tests)
    return n, ok


def describe(t, r):
    status, why, got = r
    lines = [f'{status.upper():4} test {t.num:04x}: {t.name}   {why}']
    if status != 'pass':
        lines += [f'       input    {t.input}', f'       expected {t.expected}', f'       actual   {got}']
    return lines


def selftest(data):
    """Every broken copy of the core or the ROM must be caught."""
    rom, fail, success, first, tests = data
    jobs = [('core', None)] + [(f'broken{i}', (m[1], m[2])) for i, m in enumerate(MUTATIONS + RULE_MUTATIONS)]

    def one(job):
        return run(build(*job), rom, fail, success, first, tests)
    with cf.ThreadPoolExecutor(6) as ex:
        out = list(ex.map(one, jobs))
    good, _, bad = out[0]
    bad = list(bad)
    passed = [t for t in tests if good.get(t.num, ('',))[0] == 'pass']
    print(f'{"result":7} {"fault":38} {"caught by (real core passes it)":34} broken copy')
    for (name, _, _, ins), (res, _, err) in zip(MUTATIONS, out[1:]):
        bad += err
        new = [t for t in passed if res.get(t.num, ('',))[0] in ('fail', 'hang')]
        hit = next((t for t in new if ins in t.name), None)
        n = verdict(tests, res, err)[0]
        by = f'{hit.num:04x} {hit.name.split(";")[0].strip()}' if hit else '-'
        print(f"{'CAUGHT' if hit else 'MISSED':7} {name:38} {by:34} {n['fail']} fail, {n['hang']} hang, {n['rule']} rule, {n['disputed']} disputed")
        if not hit:
            bad.append(f'{name} not caught')

    for (name, _, _, num, real), (res, _, err) in zip(RULE_MUTATIONS, out[1 + len(MUTATIONS):]):
        bad += err
        was, got = good.get(num, ('notrun',))[0], res.get(num, ('notrun',))[0]
        ok = was == real and got == 'fail'
        print(f"{'CAUGHT' if ok else 'MISSED':7} {name:38} {f'{num:04x} {tests[num].name}':34} real core {was}, broken copy {got}")
        if not ok:
            bad.append(f'{name}: {num:04x} real core {was}, broken copy {got}')

    # Faults in the ROM copy or in the result list, on the real core.
    exe = build('core')

    def patched(label, t, at, new, want):
        r = bytearray(rom)
        r[at:at + len(new)] = new
        res, _, err = run(exe, bytes(r), fail, success, first, [t])
        got = res.get(t.num, ('notrun',))[0]
        ok = not err and got == want and not verdict([t], res, err)[1]
        print(f"{'CAUGHT' if ok else 'MISSED':7} {label:38} {f'{t.num:04x} {t.name}':34} {got}")
        if not ok:
            bad.append(f'{label}: {got}')

    def flip(label, t, pattern, mask):
        at = rom.find(pattern, offset(t.start)) + len(pattern)
        patched(label, t, at, bytes([rom[at] ^ mask]), 'fail')

    adc = next(t for t in passed if t.name.startswith('adc'))
    flip('wrong expected A', adc, b'\xa6\x12\xe0', 0x01)
    flip('wrong expected V, no XCE in the test', adc, b'\xa6\x18\xe0', 0x40)
    for kind, status, why in (('rule XFE', 'rule', 'XFE'), ('rule STACK', 'rule', 'STACK'), ('disputed', 'disputed', '')):
        other = next((t for t in tests if good.get(t.num, ('', ''))[0] == status and good[t.num][1].startswith(why)), None)
        if other:
            flip(f'wrong expected A in a "{kind}" test', other, b'\xa6\x12\xe0', 0x01)
        else:
            bad.append(f'no "{kind}" test')
    patched('test jumps past its compares', adc, offset(adc.start), b'\x5c' + (adc.bra + 6).to_bytes(3, 'little'), 'fail')
    patched('test jumps to the next test', adc, offset(adc.start), b'\x5c' + tests[adc.num + 1].start.to_bytes(3, 'little'), 'fail')
    patched('test stops the CPU', adc, offset(adc.start), b'\xdb', 'hang')
    lost = {k: v for k, v in good.items() if k != adc.num}
    n, ok = verdict(tests, lost, [])
    ok = not ok and n['notrun'] == 1
    print(f"{'CAUGHT' if ok else 'MISSED':7} {'one test has no result':38} {f'{adc.num:04x} {adc.name}':34} not run {n['notrun']}")
    if not ok:
        bad.append('a missing result was not seen')
    print('SELF TEST:', 'FAIL ' + '; '.join(bad) if bad else 'PASS')
    return 1 if bad else 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--zip', required=True, help='snes-tests.zip of release v1.4')
    ap.add_argument('--list', action='store_true', help='print every test, not only those that did not pass')
    ap.add_argument('--selftest', action='store_true')
    ap.add_argument('--keep', action='store_true', help='keep build/ (always kept after a failure)')
    a = ap.parse_args()
    data = load(a.zip)
    if a.selftest:
        code = selftest(data)
        if not code and not a.keep:
            shutil.rmtree(BUILD, ignore_errors=True)
        return code
    rom, fail, success, first, tests = data
    t0 = time.time()
    exe = build('core')
    t1 = time.time()
    res, totals, errors = run(exe, rom, fail, success, first, tests)
    t2 = time.time()
    n, ok = verdict(tests, res, errors)

    every = []
    screen = [f'src/w65c832.v sha256 (LF line ends) {sst.read(os.path.join(os.path.dirname(exe), "src_sha.txt"))}  '
              f'build {t1 - t0:.1f} s, run {t2 - t1:.1f} s']
    for t in tests:
        d = describe(t, res.get(t.num, ('notrun', '', '')))
        every += d
        if a.list or res.get(t.num, ('notrun',))[0] != 'pass':
            screen += d
    end = []
    if totals:
        end.append(f"V set by the harness before FB in 65816 mode (XFE): FB seen {totals['fb']} times, "
                   f"V changed from 0 {totals['changed']} times")
        end.append(f"longest test {totals['longest']} raw clocks, accesses outside the SNES model {totals['unmapped']}")
    end += ['ERROR ' + e for e in errors]
    end.append(f"tests {len(tests)}: pass {n['pass']}, rule {n['rule']}, disputed {n['disputed']}, fail {n['fail']}, hang {n['hang']}, not run {n['notrun']}")
    end.append('RESULT: ' + ('PASS' if ok else 'FAIL'))
    out = os.path.join(BUILD, 'results')
    os.makedirs(out, exist_ok=True)
    with open(os.path.join(out, 'tests.txt'), 'w', encoding='utf-8') as h:
        h.write('\n'.join(every + end) + '\n')
    print('\n'.join(screen + end))
    if ok and not a.keep:
        shutil.rmtree(BUILD, ignore_errors=True)
    else:
        print(f'all tests: {os.path.join(out, "tests.txt")}')
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
