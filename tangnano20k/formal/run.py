#!/usr/bin/env python3
"""Formal proof of the W65C832 core. The text SCOPE below says what is proven.

  python run.py                    everything: proofs, mutations, check of the specification
  python run.py --only "ADC"       only tasks whose "group: name" matches
  python run.py --no-mutants --no-spec
  python run.py --no-proof         only the mutations and the check of the specification

After a run where everything passed, build/ is deleted. It is kept after a
failure (it has the traces) and with --keep.

Exit code 0 = all proofs pass, all mutations caught, specification checked.
"""
import argparse, collections, concurrent.futures, functools, hashlib, os, pathlib, re, shutil, subprocess, sys, time

import btor
import gen
import mutants
import vcd
sys.path.append(str(pathlib.Path(__file__).resolve().parent.parent / 'tb'))
from slots import Pool  # noqa: E402

HERE = pathlib.Path(__file__).resolve().parent
SRC = HERE.parent.parent / 'src'
BUILD = HERE / 'build'
OSS = pathlib.Path(os.environ.get('OSS_CAD_SUITE', r'C:\oss-cad-suite'))
ENV = dict(os.environ, PATH=os.pathsep.join([str(OSS / 'bin'), str(OSS / 'lib'), os.environ['PATH']]))
TIMEOUT = 1800                                      # seconds for one solver run
TABLE = gen.load(HERE / 'optable.txt')

# The 13 legal modes: name -> (E16, E8, M, X). Emulation has M = X = 1.
MODES = {'E': (1, 1, 1, 1)}
for m in (0, 1):
    for x in (0, 1):
        MODES[f'816-m{m}x{x}'] = (1, 0, m, x)
        MODES[f'832n-m{m}x{x}'] = (0, 0, m, x)      # E8 = 0: 16-bit A
        MODES[f'832w-m{m}x{x}'] = (0, 1, m, x)      # E8 = 1: 32-bit A


def widths(mode):
    e16, e8, m, x = MODES[mode]
    wm = 1 if m else 4 if e8 and not e16 else 2
    wx = 1 if x else 2 if e16 else 4
    return wm, wx


# CPU steps from one STATE_FETCH_OP_0 to the next. The proof fails when the
# core needs one step more or one step less.
EA = dict(im=0, ix=0, d=3, dx=3, dy=3, s=3, a=4, ax=5, ay=5, al=6, alx=7,
          di=6, dix=6, diy=7, siy=7, dl=8, dly=9)


def steps(kind, op, mode, dec):
    wm, wx = widths(mode)
    emu = mode == 'E'
    mn, am = TABLE[op]
    if kind:
        return 1 + 1 + 2 * (3 if emu else 4) + 4 + 1
    if mn in ('ORA', 'AND', 'EOR', 'ADC', 'LDA', 'CMP', 'SBC', 'BIT'):
        return 3 + EA[am] + 2 * wm + 3 + (2 * wm if dec else 0)
    if mn in ('LDX', 'LDY', 'CPX', 'CPY'):
        return 3 + EA[am] + 2 * wx + 3
    if mn == 'STA':
        return 3 + EA[am] + 1 + 2 + 2 * wm
    if mn in ('STX', 'STY'):
        return 3 + EA[am] + 1 + 2 + 2 * wx
    if mn == 'STZ':
        return 3 + EA[am] + 1 + 1 + 2 * wm
    if mn in ('TSB', 'TRB'):
        return 3 + EA[am] + 2 * wm + 1 + 2 * wm
    if mn in ('ASL', 'ROL', 'LSR', 'ROR', 'INC', 'DEC'):
        if am == 'acc':
            return 4 if mn in ('INC', 'DEC') else 6
        return 3 + EA[am] + 2 * wm + 3 + 2 * wm
    if mn in ('BRK', 'COP'):
        return 3 + 1 + 2 * (3 if emu else 4) + 4 + 1
    if mn in ('PHA', 'PHX', 'PHY', 'PHP', 'PHB', 'PHK', 'PHD'):
        return 3 + 1 + 2 * {'PHA': wm, 'PHX': wx, 'PHY': wx, 'PHD': 2}.get(mn, 1)
    if mn in ('PLA', 'PLX', 'PLY', 'PLP', 'PLB', 'PLD', 'RTS', 'RTL'):
        return 3 + 2 * {'PLA': wm, 'PLX': wx, 'PLY': wx, 'PLD': 2, 'RTS': 2, 'RTL': 3}.get(mn, 1) + 1
    if mn == 'RTI':
        return 3 + 2 * (3 if emu else 4)
    if mn in ('PEA', 'PER'):
        return 3 + 4 + 1 + 1 + 4
    if mn == 'PEI':
        return 3 + 2 + 4 + 1 + 1 + 4
    if am == 'r8' or mn in ('REP', 'SEP'):
        return 5
    if mn == 'BRL':
        return 7
    if mn in ('JMP', 'JML', 'JSR', 'JSL'):
        n = {'a': 4 + 1, 'al': 6 + 1, 'ai': 4 + 4, 'ail': 4 + 6, 'aix': 4 + 4}[am]
        return 3 + n + {'JSR': 1 + 4, 'JSL': 1 + 6}.get(mn, 0)
    if mn in ('INX', 'INY', 'DEX', 'DEY', 'TAX', 'TAY', 'TXA', 'TYA', 'TSX', 'TXY', 'TYX'):
        return 4
    if mn == 'WDM':
        return 4                # the second byte is read: 42 FB is XFE
    if mn == 'WAI':
        return 6                # up to 3 steps of waiting; any time: lemmas 14 and 15
    if mn == 'STP':
        return 12               # still stopped 9 steps later; any time: lemma 16
    return 3


GROUPS = collections.OrderedDict([
    ('ORA AND EOR', 'ORA AND EOR'), ('LDA LDX LDY', 'LDA LDX LDY'),
    ('STA STX STY STZ', 'STA STX STY STZ'), ('CMP CPX CPY', 'CMP CPX CPY'),
    ('ADC', 'ADC'), ('SBC', 'SBC'), ('BIT TSB TRB', 'BIT TSB TRB'),
    ('ASL ROL LSR ROR', 'ASL ROL LSR ROR'), ('INC DEC', 'INC DEC'),
    ('INX INY DEX DEY', 'INX INY DEX DEY'),
    ('transfers', 'TAX TAY TXA TYA TXY TYX TSX TXS TCS TSC TCD TDC XBA'),
    ('push', 'PHA PHX PHY PHP PHB PHK PHD PEA PEI PER'),
    ('pull', 'PLA PLX PLY PLP PLB PLD'),
    ('flags', 'CLC SEC CLI SEI CLD SED CLV REP SEP XCE'),
    ('branches', 'BPL BMI BVC BVS BCC BCS BNE BEQ BRA BRL'),
    ('jumps', 'JMP JML JSR JSL'), ('returns', 'RTS RTL RTI'),
    ('BRK COP', 'BRK COP'), ('NOP WDM', 'NOP WDM'), ('WAI STP', 'WAI STP'),
    ('MVN MVP', 'MVN MVP'), ('IRQ', ''), ('NMI', ''),
])
GROUP_OF = {m: g for g, ms in GROUPS.items() for m in ms.split()}
assert sorted(GROUP_OF) == sorted({m for m, _ in TABLE})

Task = collections.namedtuple('Task', 'group name design mode depth consts starts')


def insn_tasks():
    """One task for each opcode and mode; decimal ADC and SBC apart from binary."""
    out = []
    todo = [(0, op, d) for op, (mn, _) in enumerate(TABLE) if mn not in ('MVN', 'MVP')
            for d in ((0, 1) if mn in ('ADC', 'SBC') else ('x',))]
    for kind, op, d in todo + [(1, 0, 'x'), (2, 0, 'x')]:
        mn, am = TABLE[op]
        group = GROUP_OF[mn] + (' decimal' if d == 1 else '')
        name = f'{op:02x} {mn} {am}' + (' D=1' if d == 1 else ' D=0' if d == 0 else '')
        if kind:
            group = name = ('IRQ', 'NMI')[kind - 1]
        for mode, (e16, e8, m, x) in MODES.items():
            depth = steps(kind, op, mode, d == 1)
            consts = {'f_kind': kind, 'f_e16': e16, 'f_e8': e8, 'f_m': m, 'f_x': x, 'f_depth': depth,
                      'dut.memory_bus_0.f_op': op, 'dut.memory_bus_0.f_fixed': int(kind == 0)}
            # Start values that the assumptions of fv_insn.v ask for in any case;
            # only D of ADC and SBC narrows a task, and both values have a task.
            starts = {'dut.state': '000010', 'dut.nmi_pending': str(int(kind == 2)),
                      'dut.flags': f'x{e16}{e8}xx{m}{x}{d}xxx'}
            if kind == 1:
                starts['dut.irq_masked'] = '0'
            out.append(Task(group, f'{name} {mode}', 'fv_insn', mode, depth, consts, starts))
    return out


def yosys(script, log):
    # Two runs that start in the same second can use the same file in TEMP: each has its own folder.
    p = subprocess.run(['yosys', '-q', '-l', str(log), '-p', script], env=dict(ENV, TEMP=str(log.parent), TMP=str(log.parent)), cwd=log.parent,
                       capture_output=True, text=True, shell=False, executable=str(OSS / 'bin' / 'yosys.exe'))
    if p.returncode:
        sys.exit(f'yosys failed, see {log}\n{p.stdout}{p.stderr}')


def q(path):
    return '"' + str(path).replace('\\', '/') + '"'


def build_spec():
    """The specification as RTLIL (one minute), used by every design."""
    il = BUILD / 'spec.il'
    deps = [HERE / 'spec65832.v', HERE / 'optable.txt', HERE / 'gen.py']
    if not il.exists() or any(f.stat().st_mtime > il.stat().st_mtime for f in deps):
        gen.write(TABLE, BUILD)
        yosys(f'read_verilog -sv -formal -I{q(BUILD)} {q(HERE / "spec65832.v")}; proc -norom; opt_clean; '
              f'write_rtlil {q(il)}', BUILD / 'spec.ylog')
    return il


CORE = ('w65c832.v', 'addressing_mode.v', 'reg_mode.v', 'addressing_mode.vinc', 'reg_mode.vinc')
# With the bus model of these proofs all addresses are fast: cpu_enable is 1 by itself. In the proof of the
# block moves with dbg_stop, the core must not be held before the first instruction.
CUT_DEBUG = ('assign cpu_enable = (!mem_bus_enable || waited || mem_bus_fast) && !dbg_hold;', "assign cpu_enable = 1'b1;")
BOOT_CHECK = ('memory_bus #(', '''always @* a_result: assert (state == STATE_RESET && !mem_bus_enable &&
  !mem_write_enable && mem_bus_reset && !nmi_pending && irq_masked);

memory_bus #(''')
DEBUG = {'fv_hold': 'fv_hold', 'fv_move_stop': 'fv_move'}  # designs with DEBUG_PORT -> harness
NOT_MAIN = {'leds_value', 'column_value', 'count', 'waited', 'nmi_last', 'nmi_pending'}


COPIES = {'fv_wait': ('a', 'b')}            # harness with two copies of the core -> their names


def write_regs(rtl, out, copies):
    """regs.vh: every register of the main state machine, found in the source. They are the
    wire "main" for one core (dut), and main_a and main_b for two copies."""
    regs = [(m[2], int(m[1] or 0) + 1) for m in re.finditer(r'^reg +(?:\[(\d+):0\])? *(\w+)', rtl, re.M)]
    # X_next is the input of the register X, not a register.
    regs = [r for r in regs if r[0] not in NOT_MAIN and not r[0].endswith('_next')]
    lines = [f'localparam MAIN_BITS = {sum(w for _, w in regs)};']
    for c in copies:
        lines += [f'(* hierconn *) wire [{w - 1}:0] \\{c}.{n} ;' for n, w in regs]
        lines.append(f'wire [MAIN_BITS-1:0] main{"" if c == "dut" else "_" + c} = {{ '
                     + ', '.join(f'\\{c}.{n} ' for n, _ in regs) + '};')
    (out / 'regs.vh').write_text('\n'.join(lines) + '\n')
    return {n for n, _ in regs}


def build_design(top, out, mutate=None):
    """Core (a copy of src/, with an optional mutation) + bus model + harness -> smt2."""
    out.mkdir(parents=True, exist_ok=True)
    for f in CORE:
        text = (SRC / f).read_text()
        if mutate and mutate[0] == f:
            assert text.count(mutate[1]) == 1, (mutate, text.count(mutate[1]))
            text = text.replace(mutate[1], mutate[2])
        if f == 'w65c832.v':
            main = write_regs(text, out, COPIES.get(top, ('dut',)))
            if top == 'fv_move_stop':
                assert text.count(CUT_DEBUG[0]) == 1
                text = text.replace(*CUT_DEBUG)
            if top == 'fv_boot':
                assert text.count(BOOT_CHECK[0]) == 1
                text = text.replace(*BOOT_CHECK)
        (out / f).write_text(text)
    spec = f'read_rtlil {q(build_spec())}; ' if top in ('fv_insn', 'fv_bcd', 'fv_irq') else ''
    stall = {'fv_step': ' -DFV_STALL', 'fv_hold': ' -DFV_STALL', 'fv_wait': ' -DFV_STALL', 'fv_insn': ' -DFV_OPCODE'}.get(top, '')
    stall += ' -DDEBUG_PORT' if top in DEBUG else ''
    harness = DEBUG.get(top, top)
    core = ' '.join(q(out / f) for f in ('w65c832.v', 'addressing_mode.v', 'reg_mode.v'))
    smt2 = out / (top + '.smt2')
    # The core starts in any state, not in its power-up state (but for fv_boot).
    noinit = '' if top in ('fv_boot', 'fv_bcd', 'fv_irq') else 'setattr -unset init w65c832/w:*; select -assert-none w65c832/a:init; '
    yosys(f'read_verilog -sv -formal -DTANG_NANO{stall} -I{q(out)} {core} {q(HERE / "fv_memory_bus.v")}; {spec}'
          f'read_verilog -sv -formal{" -DDEBUG_PORT" if top in DEBUG else ""} -I{q(out)} {q(HERE / (harness + ".v"))}; '
          f'hierarchy -check -top {harness}; proc -norom; '
          f'{noinit}flatten; opt -keepdc -fast; opt -keepdc -full; async2sync; dffunmap; chformal -lower; '
          f'opt_clean; check -assert; write_smt2 -wires {q(smt2)}; write_btor {q(out / (top + ".btor"))}', out / (top + '.ylog'))
    if top == 'fv_step':
        # Lemmas 0 and 2 are only as good as the list of registers: compare it with the netlist.
        found = set(re.findall(r'yosys-smt2-register dut\.(\w+) ', smt2.read_text()))
        assert len(found) > 30 and found <= main | NOT_MAIN, found - main
    return smt2


LEMMAS = [
    ('clock and stall', 'registers hold between CPU steps'), ('clock and stall', 'a step on each clock, a slow access waits one'),
    ('clock and stall', 'registers hold while the bus stalls'),
    ('reset', 'button_reset leads to RESET'), ('reset', 'RESET sets the registers'),
    ('reset', 'DELAY counts down'), ('reset', 'DELAY ends at 4000 or C000'),
    ('NMI edge', 'an edge on any clock is kept'), ('NMI edge', 'it waits until it is taken'),
    ('NMI edge', 'taken at the next boundary, first'), ('NMI edge', 'no NMI without an edge'),
    ('NMI edge', 'taken once'), ('NMI edge', 'reset drops it'),
    ('IRQ level', 'taken if not masked and no NMI'),
    ('WAI wait', 'waits with no request'), ('WAI wait', 'ends on irq or NMI'),
    ('STP and halt', 'only reset ends it'), ('STP and halt', 'halt button leads to HALTED'),
    ('reset', 'reset ends the wait clock'),
    ('clock and stall', 'a slow part gets the address one clock before the step'),
    ('clock and stall', 'RAM and ROM get the address and the data on the edge that starts the access'),
    ('clock and stall', 'RAM gets each write one time'),
    ('reset', 'reset and the halt button start no write'),
]


HOLD_RULES = [
    'no register of the CPU changes', 'no CPU step', 'the bus stays idle',
    'an NMI edge is kept', 'a waiting NMI is kept', 'the CPU goes on at once after it', 'reset works',
    'no hold anywhere else', 'dbg shows the registers', 'RAM gets no new access', 'dbg_mem_busy shows a write',
]


# With the number of clocks.
WAIT_RULES = [
    ('a step after the wait clock = a step with no wait', 1),
    ('waited and bus_fast change no step', 1),
    ('a step after a wait, a bus halt and a wait = a step with no wait', 4),
]


IRQ_RULES = [
    'CLI PLP REP: one more instruction, then the entry',
    'SEI SEP: a waiting IRQ is still taken, I = 1 in the pushed P',
    'RTI to I = 0: the entry comes first',
    'no second IRQ before the handler clears I',
]


def step_tasks():
    out = [Task(g, f'lemma{i:02d} {n}', 'fv_step', 'any', 2, {'f_lemma': i}, {}) for i, (g, n) in enumerate(LEMMAS)]
    out += [Task('decimal rules', f'{n} of valid BCD, {d} digits', 'fv_bcd', 'any', 0,
                 {'f_sub': sub, 'f_e16': e16, 'f_e8': e8}, {})
            for sub, n in ((0, 'ADC'), (1, 'SBC')) for d, e16, e8 in ((2, 1, 1), (4, 1, 0), (8, 0, 1))]
    out += [Task('debug hold', f'hold: {n}', 'fv_hold', 'any', 2, {'f_rule': i}, {}) for i, n in enumerate(HOLD_RULES)]
    out += [Task('wait and halt', f'wait: {n}', 'fv_wait', 'any', depth, {'f_rule': i}, {})
            for i, (n, depth) in enumerate(WAIT_RULES)]
    out += [Task('IRQ and I flag', n, 'fv_irq', 'any', 2, {'f_rule': i}, {}) for i, n in enumerate(IRQ_RULES)]
    return out + [Task('reset', 'power-up starts in RESET', 'fv_boot', 'any', 0, {}, {})]


def move_tasks():
    out = []
    for op, mn in ((0x44, 'MVP'), (0x54, 'MVN')):
        for mode in MODES:
            wx = widths(mode)[1]
            consts = dict(zip(('f_e16', 'f_e8', 'f_m', 'f_x'), MODES[mode]), f_op=op)
            for part, case, n in ((0, 0, 'entry'), (1, 0, 'next byte'), (1, 1, 'last byte'), (1, 2, 'interrupt')):
                out.append(Task('MVN MVP', f'{mn} {n} {mode}', 'fv_move', mode, 4 if part else 4 if wx == 4 else 7,
                                dict(consts, f_part=part, f_case=case), {}))
            for case, n in ((0, 'next byte'), (1, 'last byte'), (2, 'interrupt or stop')):
                out.append(Task('debug move', f'{mn} {n} with dbg_stop {mode}', 'fv_move_stop', mode, 4,
                                dict(consts, f_part=1, f_case=case), {}))
    return out


def file_name(task):
    return re.sub(r'\W+', '_', task.name)


SORT = {'f_rule': 3, 'f_kind': 2, 'f_case': 2, 'f_op': 8, 'f_depth': 6, 'f_lemma': 5}


def smtc(task):
    lines = ['initial']
    sort = dict(SORT, f_rule=4) if task.design == 'fv_hold' else SORT
    for k, v in task.consts.items():
        k = k.replace('dut.memory_bus_0.f_op', 'f_op')
        if 'f_fixed' not in k:
            lines.append(f'assume (= [{k}] ' + (f'#b{v:0{sort[k]}b})' if k in sort else 'true)' if v else 'false)'))
    return '\n'.join(lines) + '\n'


def run_smtbmc(task, core, out, extra='', vcd_file=None):
    """yosys-smtbmc with yices: the assumptions must be possible (--presat) and
    the assertion must hold at the step task.depth."""
    c = out / (file_name(task) + '.smtc')
    c.write_text(smtc(task) + extra)
    cmd = [str(OSS / 'bin' / 'yosys-smtbmc.exe'), '--presat', '--unroll', '-s', 'yices', '-t',
           f'{task.depth}:1:{task.depth + 1}', '--smtc', str(c)]
    cmd += ['--dump-vcd', str(vcd_file)] if vcd_file else ['--noinfo']
    p = subprocess.run(cmd + [str(core / (task.design + '.smt2'))], env=ENV, capture_output=True, text=True,
                       timeout=TIMEOUT)
    (out / (file_name(task) + '.log')).write_text(p.stdout + p.stderr)
    st = re.findall(r'Status: (\w+)', p.stdout)
    return {'PASSED': 'PASS', 'FAILED': 'FAIL', 'PREUNSAT': 'VACUOUS'}.get(st[-1] if st else '', 'ERROR')


@functools.lru_cache(None)
def btor_model(path):
    return btor.Btor(path)


def run_btormc(task, core, out):
    """btormc on two properties at the last step. a_reach must be violated: the
    end of the instruction can be reached under the assumptions, so the proof is
    not empty. a_result must hold."""
    f = out / (file_name(task) + '.btor')
    btor_model(core / (task.design + '.btor')).write(f, task.consts, task.starts)
    p = subprocess.run([str(OSS / 'bin' / 'btormc.exe'), '-v', '1', '--stop-first=0', '--trace-gen=0',
                        '-kmin', str(task.depth), '-kmax', str(task.depth), str(f)],
                       env=ENV, capture_output=True, text=True, timeout=TIMEOUT)
    (out / (file_name(task) + '.log')).write_text(
        '\n'.join(l for l in p.stdout.splitlines() if l.startswith('[btor>mc]')) + p.stderr)
    f.unlink()
    r = dict(re.findall(rf'bad state property (\d)(?: reachable)? at bound k = {task.depth} (UN)?SATISFIABLE', p.stdout))
    if set(r) != {'0', '1'}:
        return 'ERROR'
    return 'VACUOUS' if r['0'] else 'PASS' if r['1'] else 'FAIL'


def solve(task, core, out):
    t0 = time.time()
    try:
        state = (run_btormc if task.design == 'fv_insn' else run_smtbmc)(task, core, out)
    except subprocess.TimeoutExpired:
        state = 'TIMEOUT'
    return state, time.time() - t0


WHAT = ['PBR', 'DBR', 'PC', 'D', 'S', 'Y', 'X', 'A', 'P', 'E16/E8', 'writes', 'reads', 'read/write order', 'bus or invariant', 'irq_masked']


def explain(task, core, out):
    """A counterexample as text."""
    v = out / (file_name(task) + '.vcd')
    extra = f'\nstate {task.depth}\nassume (not [ok])\n' if task.design == 'fv_insn' else ''
    run_smtbmc(task, core, out, extra, v)
    if not v.exists():
        return ['no trace']
    f = [fr for t, fr in vcd.read(v) if t % 10 == 0][task.depth]
    h = lambda n: vcd.hexv(f[n])
    if task.design != 'fv_insn':
        return [f'trace in {v}']
    bad = int(f['cmp'], 2)
    return [f'trace in {v}', 'wrong: ' + (', '.join(w for i, w in enumerate(WHAT) if bad >> i & 1) or 'number of steps'),
            f'before: A={h("q_a")} X={h("q_x")} Y={h("q_y")} S={h("q_s")} D={h("q_d")} DBR={h("q_dbr")} '
            f'PBR:PC={h("q_pbr")}:{h("q_pc")} P={h("q_p")}; bytes read (last first) {h("rd")}',
            f'spec:   A={h("s_a")} X={h("s_x")} Y={h("s_y")} S={h("s_s")} D={h("s_d")} DBR={h("s_dbr")} '
            f'PBR:PC={h("s_pbr")}:{h("s_pc")} P={h("s_p")} reads={h("s_nr")} {h("s_ra")} writes={h("s_nw")} {h("s_wa")} {h("s_wd")}',
            f'core:   A={h("dut.reg_a")} X={h("g_x")} Y={h("g_y")} S={h("dut.sp")} D={h("dut.dr")} DBR={h("dut.dbr")} '
            f'PBR:PC={h("dut.pbr")}:{h("dut.pc")} P={h("dut.flags")} reads={h("nr")} {h("ra")} writes={h("nw")} {h("wa")} {h("wd")} state={h("dut.state")}']


def prove(tasks, jobs):
    """Build the designs, run the tasks, print the table. Returns True when all pass."""
    core = BUILD / 'core'
    shutil.rmtree(core, ignore_errors=True)
    build_spec()
    designs = sorted({t.design for t in tasks})
    with Pool(4) as ex:
        list(ex.map(lambda d: build_design(d, core / d), designs))
        for d in designs:
            (BUILD / 'run' / d).mkdir(parents=True, exist_ok=True)
    res = {}
    t0 = time.time()
    with Pool(jobs) as ex:
        fs = {ex.submit(solve, t, core / t.design, BUILD / 'run' / t.design): t for t in tasks}
        for i, f in enumerate(concurrent.futures.as_completed(fs), 1):
            t = fs[f]
            res[t.group, t.name] = (t, *f.result())
            if res[t.group, t.name][1] != 'PASS':
                print(f'  {res[t.group, t.name][1]}: {t.group}: {t.name}', flush=True)
            if i % 200 == 0:
                print(f'  {i}/{len(tasks)} tasks, {time.time() - t0:.0f} s', flush=True)
    rows = collections.OrderedDict()
    for t in tasks:
        rows.setdefault(t.group, []).append(res[t.group, t.name])
    with open(BUILD / 'results.csv', 'w') as f:
        f.write('group,task,steps,result,seconds\n')
        for t, state, dt in res.values():
            f.write(f'{t.group},{t.name},{t.depth},{state},{dt:.1f}\n')
    print(f'\n{"group":18}{"6502 mode":>10}{"65816":>9}{"65832":>9}{"any":>7}  {"steps":7}{"solver s":>9}  result')
    for g, rs in rows.items():
        cell = lambda sel: (lambda r: f'{sum(x[1] == "PASS" for x in r)}/{len(r)}' if r else '-')([x for x in rs if sel(x[0].mode)])
        ds = [r[0].depth for r in rs]
        good = all(r[1] == 'PASS' for r in rs)
        print(f'{g:18}{cell(lambda m: m == "E"):>10}{cell(lambda m: m[:3] == "816"):>9}{cell(lambda m: m[:3] == "832"):>9}'
              f'{cell(lambda m: m == "any"):>7}  {f"{min(ds)}-{max(ds)}":7}{sum(r[2] for r in rs):9.0f}  {"PASS" if good else "FAIL"}')
    bad = [r for r in res.values() if r[1] != 'PASS']
    print(f'{len(res)} tasks, {len(res) - len(bad)} pass, {len(bad)} not, {time.time() - t0:.0f} s')
    for t, state, _ in bad[:10]:
        print(f'\n{state}: {t.group}: {t.name}')
        if state == 'FAIL':
            for l in explain(t, core / t.design, BUILD / 'run' / t.design):
                print('   ', l)
    return not bad


def mutation_test(jobs):
    """Break copies of the core. The named tasks pass on the real core, and at
    least one of them must FAIL on the broken copy."""
    every = {t.name: t for t in step_tasks() + move_tasks() + insn_tasks()}
    base = BUILD / 'mutants'
    shutil.rmtree(base, ignore_errors=True)
    build_spec()

    def one(item):
        i, (area, name, file, old, new, names) = item
        out = base / f'm{i:02d}'
        tasks = [every[n] for n in names]
        for d in {t.design for t in tasks}:
            build_design(d, out / d, (file, old, new))
        r = [(t.name, solve(t, out / t.design, out / t.design)[0]) for t in tasks]
        return any(s == 'FAIL' for _, s in r), r

    items = list(enumerate(mutants.MUTANTS, 1))
    with Pool(jobs) as ex:
        rs = list(ex.map(one, items))
    print('\nmutations (each must FAIL in at least one task)')
    for (i, m), (caught, r) in zip(items, rs):
        print(f'  {"caught" if caught else "MISSED":7} {m[0]:11} {m[1]}: ' + '; '.join(f'{n} {s}' for n, s in r))
    print(f'  {sum(c for c, _ in rs)}/{len(rs)} caught')
    return all(c for c, _ in rs)


def sources():
    return {f: hashlib.sha256((SRC / f).read_bytes()).hexdigest() for f in CORE}


SCOPE = """
Proven, for ALL values of A X Y S D DBR PBR PC P and of every byte read:
  - Each of the 256 opcodes in each of the 13 modes, and IRQ and NMI entry: all registers,
    flags, E8/E16, the full ordered list of bus reads and writes, and the exact number of
    CPU steps. No other bus access takes place. A request that comes during an instruction
    does not disturb it.
  - Every instruction starts and ends in a legal state (emulation: M = X = 1, S = 01xx;
    65816 mode: X[31:16] = Y[31:16] = 0; bus idle), and reset reaches a legal state. By induction: any program of any length.
  - MVN/MVP: any count (induction on the byte), with interrupt and restart.
  - IRQ: taken at the first boundary where it is not masked. After CLI PLP REP it waits one more
    instruction; after SEI SEP a waiting one is still taken; RTI counts at once; no second
    entry before the handler clears I. No relation of irq_masked and I is assumed.
  - WAI and STP: any waiting time. NMI: an edge on any raw_clk is kept until it is taken, once.
  - The CPU makes a step on each raw_clk. Only a step that started a bus access to a part that
    is not fast waits, for exactly one raw_clk. RAM and ROM get the address on the edge that
    starts the access, and each write one time. All other parts get one clock edge with the address
    before the step that uses mem_read. The data at that step: see bus/run.py.
  - A wait clock and a clock with bus_halt change no register of the main state machine. A wait
    can have any finite length. The step after it has the same result as the step without a wait:
    with the same registers, irq, nmi, buttons and byte read, the next value of each register
    is the same for each value of waited and bus_fast (two copies of the core). Not compared:
    waited itself, and count, which is only for debug LEDs.
  - With DEBUG_PORT: dbg_stop holds the CPU only before an instruction. Then no register
    changes, the bus is idle, an NMI edge is kept and reset works. A block move that is cut
    goes on with the rest of the same move. The other proofs are for DEBUG_PORT off.
  - Decimal ADC/SBC: all operands, also invalid BCD. The rules agree with plain arithmetic
    for valid BCD.
Assumed:
  - Memory answers in the first clock (bus_fast), in the second one, or raises bus_halt. irq and nmi are synchronous to
    raw_clk. button_halt = 1. The start values of internal registers are free.
Not proven:
  - memory_bus, RAM, ROM, UART, SPI, SD card, the I/O pins: see bus/run.py.
  - Synthesis, timing, the bitstream.
  - Cycle counts of a real 65816 (the core has its own).
  - 42 FB = XFE is a rule of this project. The data sheet gives XFE no opcode.
"""


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--only', default='', help='regular expression on "group: task"')
    ap.add_argument('--no-mutants', action='store_true')
    ap.add_argument('--no-proof', action='store_true')
    ap.add_argument('--no-spec', action='store_true', help='leave out the check of the specification')
    ap.add_argument('--keep', action='store_true', help='keep build/ after a run that passed')
    ap.add_argument('--jobs', type=int, default=8)
    ap.add_argument('--vectors', type=pathlib.Path, help='folder SingleStepTests/65816/v1, if it is not next to the repo')
    a = ap.parse_args()
    BUILD.mkdir(exist_ok=True)
    ok = True
    start = sources()
    if not a.no_proof:
        tasks = [t for t in step_tasks() + insn_tasks() + move_tasks() if re.search(a.only, f'{t.group}: {t.name}')]
        assert tasks, 'no task has such a name'
        ok &= prove(tasks, a.jobs)
    if not a.no_mutants:
        ok &= mutation_test(min(a.jobs, 6))
    if not a.no_spec:
        import check_spec
        check_spec.VEC = a.vectors or check_spec.VEC
        print()
        ok &= check_spec.main(200)
    print(SCOPE)
    for f, h in start.items():
        print(f'sha256 {h}  src/{f}')
    if sources() != start:
        print('src/ CHANGED DURING THE RUN: this result is for no single version')
        ok = False
    if ok and not a.keep:
        shutil.rmtree(BUILD, ignore_errors=True)
        shutil.rmtree(HERE / '__pycache__', ignore_errors=True)
    print('RESULT:', 'PASS' if ok else 'FAIL', '(only a part was run)' if a.only or a.no_mutants or a.no_proof or a.no_spec else '')
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
