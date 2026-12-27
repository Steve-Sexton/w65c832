#!/usr/bin/env python3
"""Formal proof of the modules around the CPU. The text SCOPE says what is proven.

  python -B run.py                 everything
  python -B run.py --only uart     only designs with this text in the name
  python -B run.py --no-defects    without the planted defects

Three parts:
  1 proof        yosys-smtbmc with yices, at the full size of the source.
                 Induction over one clock, from any state: no limit in time.
  2 simulation   the same properties with random input. No property and no input
                 rule may fail, and each COVER must be hit: the proof is not empty.
  3 defects      each defect must break its property in simulation from power-up,
                 and the proof must fail too. Each property has at least one.

After a pass, build/ is deleted. Exit code 0 = all as expected.
"""
import argparse, collections, hashlib, os, pathlib, re, shutil, subprocess, sys, threading, time

from defects import DEFECTS
sys.path.append(str(pathlib.Path(__file__).resolve().parents[2] / 'tb'))
from slots import Pool  # noqa: E402

HERE = pathlib.Path(__file__).resolve().parent
SRC = HERE.parent.parent.parent / 'src'
BUILD = HERE / 'build'
OSS = pathlib.Path(os.environ.get('OSS_CAD_SUITE', r'C:\oss-cad-suite'))
ENV = dict(os.environ, PATH=os.pathsep.join([str(OSS / 'bin'), str(OSS / 'lib'), os.environ['PATH']]))
TIMEOUT = 900

# src: module -> property file that goes into the copy (None: as it is).
# more: other files. cpb: UART_CLKS_PER_BIT for the proofs (sd_card: CLOCK, uart_buffer: SIZE). sim_cpb: the same for
# the simulation. clocks: length of the simulation.
Design = collections.namedtuple('Design', 'src more defines cpb sim_cpb clocks', defaults=([], [], [None], None, 200000))
D = {
    'ram': Design({'ram': 'fv_ram'}),
    'rom': Design({'rom': 'fv_rom'}),
    'spi': Design({'spi': 'fv_spi'}, clocks=600000),
    'uart': Design({'uart': 'fv_uart'}, cpb=[1250, 234, 586, 256, 15], sim_cpb=15, clocks=400000),
    'uart_buffer': Design({'uart_buffer': 'fv_uart_buffer'}, cpb=[2048, 16, 2], sim_cpb=8),
    'multiplier': Design({'multiplier': 'fv_multiplier'}),
    'multiplier_block': Design({'multiplier': 'fv_multiplier'}, defines=['SIM_multiplier', 'MULTIPLIER_BLOCK']),
    'times_8': Design({'multiplier': 'fv_times_8'}, clocks=50000),          # a function of multiplier.v
    'memory_bus': Design({'memory_bus': 'fv_memory_bus'}, ['models.v'], clocks=20000),
    # with the card reader sd_cache.v
    'memory_bus_cache': Design({'memory_bus': 'fv_memory_bus'}, ['models.v'], ['SIM_memory_bus', 'SD_SECTORS=4'], clocks=20000),
    'bus_ram': Design({'memory_bus': 'fv_bus_ram', 'ram': 'fv_ram'}, ['bus_rules.v', 'models.v'], ['SIM_BUS', 'REAL_RAM']),
    'sd_card': Design({'sd_card': 'fv_sd_card'}, ['bus_rules.v'], ['SIM_BUS'],
                      cpb=[12000000, 67500000], sim_cpb=12000000, clocks=600000),
    # The CLOCK and the number of sectors. The first one is the reader of the Tang Nano 20K.
    # The simulation has a slow CLOCK: then the start of the card is short, and there is time for many sectors.
    'sd_cache': Design({'sd_cache': 'fv_sd_cache'}, ['bus_rules.v'], ['SIM_BUS'],
                       cpb=[(67500000, 4), (12000000, 4), (12000000, 2)], sim_cpb=1000000, clocks=1600000),
    'peripherals': Design({'peripherals': 'fv_peripherals', 'spi': 'fv_spi', 'uart': 'fv_uart'}, ['bus_rules.v', 'spi_port.v'], ['SIM_BUS'],
                          cpb=[1250, 234], sim_cpb=15, clocks=800000),
    # peripherals with the color LED registers
    'peripherals_rgb': Design({'peripherals': 'fv_peripherals', 'spi': 'fv_spi', 'uart': 'fv_uart'}, ['bus_rules.v', 'spi_port.v'],
                              ['SIM_BUS', 'SIM_peripherals', 'RGB_LED'], cpb=[234], sim_cpb=15, clocks=800000),
    # peripherals with all parts that a define switches on
    'peripherals_parts': Design({'peripherals': 'fv_peripherals', 'spi': 'fv_spi', 'uart': 'fv_uart', 'uart_buffer': 'fv_uart_buffer',
                                 'multiplier': 'fv_multiplier'},
                                ['bus_rules.v', 'spi_port.v'], ['SIM_BUS', 'SIM_peripherals', 'RGB_LED', 'UART_BUFFER=4', 'MULTIPLIER'],
                                cpb=[234], sim_cpb=15, clocks=800000),
    # the multiplier made of a multiplier block, as in the system design of the Tang Nano 20K
    'peripherals_block': Design({'peripherals': 'fv_peripherals', 'spi': 'fv_spi', 'uart': 'fv_uart', 'multiplier': 'fv_multiplier'},
                                ['bus_rules.v', 'spi_port.v'], ['SIM_BUS', 'SIM_peripherals', 'MULTIPLIER', 'MULTIPLIER_BLOCK'],
                                cpb=[586], sim_cpb=15, clocks=800000),
    'w65c832': Design({'w65c832': 'fv_w65c832', 'addressing_mode': None, 'reg_mode': None},
                      ['bus_rules.v', '../fv_memory_bus.v'], ['FV_CPU', 'FV_STALL', 'TANG_NANO'], clocks=400000),
}
MODULE = {'bus_ram': 'memory_bus', 'memory_bus_cache': 'memory_bus', 'peripherals_rgb': 'peripherals',
          'peripherals_parts': 'peripherals', 'peripherals_block': 'peripherals', 'multiplier_block': 'multiplier',
          'times_8': 'multiplier'}                  # top module, if it is not the name


def tool(name, args, cwd, ok=(0,)):
    # Two runs of yosys that start in the same second can use the same file in TEMP.
    env = dict(ENV, TEMP=str(cwd), TMP=str(cwd))
    p = subprocess.run([name] + [str(a) for a in args], executable=str(OSS / 'bin' / (name + '.exe')), cwd=cwd, env=env,
                       capture_output=True, text=True, timeout=TIMEOUT)
    if p.returncode not in ok:
        raise RuntimeError(f'{name} failed in {cwd}\n{p.stdout[-3000:]}{p.stderr[-3000:]}')
    return p.stdout


def see(text):
    """//SEE lines -> a wire a_b for each signal a.b inside a submodule. In the
    solver, a register named here loses its start value, so name a wire.
    //SEE NAME: ... is for designs with the define NAME."""
    out = []
    for part, line in re.findall(r'^//SEE (?:(\w+): )?(.*)$', text, re.M):
        w = line.split()
        out.append(f'`ifdef {part}\n' * bool(part))
        for n, s in zip(w[::2], w[1::2]):
            r = f'[{int(n) - 1}:0]'
            out.append(f'wire {r} {s.replace(".", "_")};\n`ifdef FV_SIM\nassign {s.replace(".", "_")} = {s};\n`else\n'
                       f'(* hierconn *) wire {r} \\{s} ;\nassign {s.replace(".", "_")} = \\{s} ;\n`endif\n')
        out.append('`endif\n' * bool(part))
    return ''.join(out) + text


def notes():
    """MIDI note n has 440 * 2 ** ((n - 69) / 12) Hz: the period in clocks at 12 MHz."""
    rows = ''.join(f'    {n}: f_period = {round(12e6 / (440 * 2 ** ((n - 69) / 12)))};\n' for n in range(60, 97))
    return f'function [16:0] f_period(input [7:0] note);\n  case (note)\n{rows}    default: f_period = 0;\n  endcase\nendfunction\n'


def prepare(name, work, defect=None):
    """Copies of the sources, with the properties inside and at most one defect."""
    d = D[name]
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    files = ['fv.vh']
    shutil.copy(HERE / 'fv.vh', work)
    if any(f == 'w65c832' for f in d.src):
        for f in SRC.glob('*.vinc'):
            shutil.copy(f, work)
    hit = defect is None
    for mod, prop in d.src.items():
        text = (SRC / (mod + '.v')).read_text()
        if defect and defect[0] == mod + '.v':
            assert text.count(defect[1]) == 1, (name, defect, text.count(defect[1]))
            text, hit = text.replace(defect[1], defect[2]), True
        if prop:
            i = text.rindex('endmodule')
            text = text[:i] + see((HERE / (prop + '.vh')).read_text()) + text[i:]
        (work / (mod + '.v')).write_text(text)
        files.append(mod + '.v')
    assert hit, defect
    for f in d.more:
        text = re.sub(r'\(\* anyseq \*\) wire (?:\[(\d+):0\])? *(\w+);',
                      lambda m: f'`ANYSEQ({int(m[1] or 0) + 1}, {m[2]}, raw_clk)', (HERE / f).read_text())
        f = 'model_' + pathlib.Path(f).name
        (work / f).write_text(text)
        files.append(f)
    if 'peripherals' in d.src:
        (work / 'notes.vh').write_text(notes())
    if name == 'rom' or 'rom.v' in files:
        data = [(i * 167 + (i >> 5) * 29 + 91) & 255 for i in range(4096)]
        (work / 'rom.txt').write_text(''.join(f'{b:02x}\n' for b in data))
        (work / 'rom_expected.txt').write_text(''.join(f'{b:02x}' for b in reversed(data)))
    return files


def prove(name, files, work, cpb):
    """Base case from power-up and induction from any state. -> result, names of the assertions, first failure"""
    top = MODULE.get(name, name)
    defs = ' '.join('-D' + x for x in D[name].defines)
    param = {'uart': 'CLKS_PER_BIT', 'sd_card': 'CLOCK', 'uart_buffer': 'SIZE'}.get(name, 'UART_CLKS_PER_BIT')
    if name == 'sd_cache':
        cpb = f'CLOCK {cpb[0]} -set SECTORS {cpb[1]}'
        param, cpb = f'chparam -set {cpb} {top}; ', cpb.replace(' -set ', '_').replace(' ', '')
    else:
        param = f'chparam -set {param} {cpb} {top}; ' if cpb else ''
    if name.startswith('memory_bus'):
        param = f'chparam -set ROM_FILE "fv_rom.hex" -set UART_CLKS_PER_BIT 77 -set CLOCK 88 {top}; '
    smt2 = f'{name}_{cpb}.smt2'
    (work / f'{name}_{cpb}.ys').write_text(
        f'read_verilog -sv -formal {defs} {" ".join(files)}\n{param}\nhierarchy -check -top {top}\nproc -norom\nflatten\n'
        'opt -keepdc -fast\nmemory_nordff\nmemory_collect\nopt -keepdc -full\nasync2sync\ndffunmap\nchformal -lower\n'
        f'opt_clean\ncheck -assert\nwrite_smt2 -wires {smt2}\n')
    tool('yosys', ['-q', '-s', f'{name}_{cpb}.ys'], work)
    names = re.findall(r'^; yosys-smt2-assert \d+ (\S+)', (work / smt2).read_text(), re.M)
    # For the sums of the multiplier: one query with all steps written out. Then yices sees that the
    # two sides are the same sum, and needs 1 s. It needs minutes with one step after the other.
    more = ['--unroll', '--noincr'] if 'multiplier' in D[name].src else []
    for part in (['-t', '2'], ['-t', '1', '-i']):
        out = tool('yosys-smtbmc', ['-s', 'yices', '--noinfo'] + more + part + [smt2], work, (0, 1))
        st = re.findall(r'Status: (\w+)', out)
        if st != ['PASSED']:
            return 'FAIL', names, ('from power-up: ' if len(part) == 2 else 'induction: ') + ', '.join(re.findall(r'Assert failed in \S+ (.*)', out))
    return 'PASS', names, ''


def for_iverilog(work):
    """The CPU sources with the edits that iverilog needs (as in tb/run_cpu_tests.py)."""
    for f in ('w65c832.v', 'addressing_mode.v', 'reg_mode.v'):
        text = (work / f).read_text()
        lines = ''.join(re.findall(r'^`include .*\n', text, re.M))
        text = re.sub(r'^`include .*\n', '', text, flags=re.M)
        end = re.search(r'^\);\n', text, re.M).end()
        text = text[:end] + lines + text[end:]
        if f == 'w65c832.v':
            a, clock = text.index('// Flags.\n'), text.index('// Clock.\n')
            b = text.index('wire flag_c;\n', a) + len('wire flag_c;\n')
            text = text[:clock] + text[a:b] + text[clock:a] + text[b:]
        (work / f).write_text(text)


def simulate(name, files, work, want=()):
    """-> Counter of the lines FAIL, LINK, ASSUME, HIT. Stops when all of want have failed."""
    d = D[name]
    if name == 'w65c832':
        shutil.copytree(work, work / 'sim', dirs_exist_ok=True)
        work = work / 'sim'
        for_iverilog(work)
    defs = ['FV_SIM', 'SIM_' + name] + d.defines + [f'CPB={d.sim_cpb}'] * bool(d.sim_cpb)
    tool('iverilog', ['-g2012', '-I.', '-s', 'sim', '-o', 'sim.vvp'] + ['-D' + x for x in defs] +
         ['fv.vh', HERE / 'sim.v'] + files[1:], work)
    p = subprocess.Popen(['vvp', '-n', 'sim.vvp', f'+clocks={d.clocks}'], executable=str(OSS / 'bin' / 'vvp.exe'), cwd=work,
                         env=ENV, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    timer = threading.Timer(TIMEOUT, p.kill)
    timer.start()
    seen, left, done = collections.Counter(), set(want), False
    for line in p.stdout:
        line = line.strip()
        done |= '$finish called' in line
        if re.match(r'(FAIL|LINK|ASSUME|HIT) \w+$', line):
            seen[line] += 1
            left.discard(line[5:])
            if want and not left:
                p.kill()
                done = True
                break
    p.stdout.close()
    p.wait()
    timer.cancel()
    if not done:
        raise RuntimeError(f'the simulation of {name} did not end in {work}')
    return seen


def covers(name, files, work):
    text = ''.join((work / f).read_text() for f in files[1:])
    for part in ('RGB_LED', 'UART_BUFFER', 'MULTIPLIER'):     # without its define, the covers of a part do not exist
        if not any(x.split('=')[0] == part for x in D[name].defines):
            text = re.sub(r'^`ifdef %s\n.*?^`(else|endif)\n' % part, '', text, flags=re.M | re.S)
    return set(re.findall(r'`COVER\((\w+)', text)) | \
        ({'rom_all_addresses'} if name == 'rom' else set())


def check(name):
    """Proof and simulation of one design as it is."""
    work = BUILD / name
    files = prepare(name, work)
    rows, props = [], set()
    for cpb in D[name].cpb:
        t = time.time()
        state, names, why = prove(name, files, work, cpb)
        props = {n.split('.')[-1] for n in names if n.split('.')[-1].startswith('P_')}
        rows.append((name + (f' {cpb}' if cpb else ''), len(props), len(names), state, why, time.time() - t))
    t = time.time()
    seen = simulate(name, files, work)
    bad = sorted(x for x in seen if not x.startswith('HIT')) + sorted('not reached: ' + x for x in covers(name, files, work)
                                                                      if 'HIT ' + x not in seen)
    return rows, props, bad, time.time() - t


def attempt(i, name, defect, want):
    """One defect. -> what did not go as it must"""
    work = BUILD / f'{name}_{i}'
    try:
        files = prepare(name, work, defect)
        seen = simulate(name, files, work, want)
        bad = [f'{w} did not fail in simulation' for w in want if 'FAIL ' + w not in seen]
        if prove(name, files, work, D[name].cpb[0])[0] != 'FAIL':
            bad.append('the proof did not fail')
    except (RuntimeError, AssertionError, subprocess.TimeoutExpired) as e:
        bad = [str(e)[-600:]]
    if not bad:
        shutil.rmtree(work, ignore_errors=True)
    return bad


def hashes():
    return {f.name: hashlib.sha256(f.read_bytes()).hexdigest() for f in sorted(SRC.glob('*.v*'))
            if f.stem in {m for d in D.values() for m in d.src}}


SCOPE = """
Proven for runs of any length, from power-up (induction over one clock):
  memory_bus   all 2^24 addresses: the right target gets the access, no other one does, the CPU gets
               its data, bus_halt only from 0xc000 up, bus_fast only for RAM and ROM. All pins and parameters.
  ram, rom     any address and data. A write changes only its own address. Also through memory_bus
               with the timing of the CPU: the byte that the CPU takes in the first clock is the one of its
               address, and each write access writes RAM one time. All 4096 bytes of a ROM file: simulation of each address.
  CPU side     the core obeys the bus rules (bus_rules.v) that the other proofs use as input rules.
  spi          any byte in both directions, 8 pulses, any divisor and start time, full 8 bit
               div_count. The divisor can change in a transfer: the data stays right.
  uart         any byte, 8N1, bit length CLKS_PER_BIT = 1250 (default), 234 (Tang Nano 20K at
               27 MHz) and 586 (at 67.5 MHz), also 256 and 15. Each bit edge can be early or late
               by half a bit less 6 clocks (4.7 % baud error).
  peripherals  each register reads and writes as in README.md, with the real spi.v and uart.v.
               A UART byte stays ready until a read returns it, or a newer byte replaces it.
               With RGB_LED (design peripherals_rgb): the color LED registers 0x8014 to 0x8016 write,
               read back and drive rgb, and a reset sets them to 0.
               All 37 notes: the period is right to 3 clocks at 12 MHz (the default CLOCK), and a new
               note starts within its half period. After reset the tone is off.
  uart_buffer  2048, 16 and 2 bytes. No byte is lost, doubled or out of order. Also through the registers.
  multiplier   the product of any two operands. A read of it never begins before it is ready. The proof has the
               steps "A times 8 bits" and "sum of the four": the simulation also compares with the operator *.
               With MULTIPLIER_BLOCK (designs multiplier_block and peripherals_block) it is the operator * of
               the source. The operands are then the same for two clocks before each read of the product.
  sd_card      At 12 MHz (default) and 67.5 MHz. 512 byte buffer, real shift register and delays.
               The CPU gets the byte of the card at its address, for any address and card content. Commands, order, 80 clocks before CS.
  sd_cache     The same for the reader with SECTORS sectors: 4 at 67.5 and 12 MHz, and 2 at 12 MHz. Also: the CPU
               goes on 5 clocks after the card sent its byte, or earlier. A sector stays until SECTORS more loads
               began. No load of a sector that is in the buffer. A load ends also when the CPU does not wait for it.
               With it (design memory_bus_cache) a write to the card area does not reach the reader or halt the CPU.
Assumed:
  - Inputs are synchronous to raw_clk. (tang20k_system.v has registers for uart_rx and the button.
    The core has none.) The UART line is high at power-up.
  - Power-up value 0 for the outputs without a start value: SCLK, MOSI, SPI busy, speaker.
  - The SPI slave holds its bit while SCLK is high. The SD card shows its bit one raw_clk after the
    falling edge of SCLK or earlier.
  - The SD card answers. While it does not, or if it reports an error, the CPU waits for ever.
  - The data token does not come as the first byte after the command (a card may not do that).
Not proven: src/math_unit.v and its wait (tb/run_math_tb.py tests them), a real SD card or its analog timing, synthesis and the FPGA bitstream.
"""


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--only', default='', help='text in the name of the design')
    ap.add_argument('--no-defects', action='store_true')
    ap.add_argument('--keep', action='store_true', help='keep build/ after a pass')
    ap.add_argument('--jobs', type=int, default=6)
    a = ap.parse_args()
    start, t0, ok = hashes(), time.time(), True
    shutil.rmtree(BUILD, ignore_errors=True)
    names = [n for n in D if a.only in n]
    assert names, 'no design has such a name'
    props, broken, total = set(), set(), 0

    with Pool(a.jobs) as ex:
        print(f'{"design":18}{"properties":>11}{"with links":>11}  {"proof":6}{"s":>6}')
        for n, (rows, p, bad, dt) in zip(names, ex.map(check, names)):
            for name, np, na, state, why, sec in rows:
                print(f'{name:18}{np:11}{na:11}  {state:6}{sec:6.1f}  {why}')
                ok &= state == 'PASS'
            print(f'{"":18}simulation, {D[n].clocks} clocks, {dt:.0f} s: ' + ('no failure, each case reached' if not bad else '; '.join(bad)))
            ok &= not bad
            props |= p
        if not a.no_defects:
            jobs = [(i, d[0], d[1:4], d[4]) for i, d in enumerate(DEFECTS, 1) if d[0] in names]
            print(f'\nplanted defects: {len(jobs)}', flush=True)
            caught = 0
            for (i, n, d, want), bad in zip(jobs, ex.map(lambda j: attempt(*j), jobs)):
                broken |= set() if bad else set(want)
                caught += not bad
                if bad:
                    print(f'  MISSED {i} {n}: {d[1]!r} -> {d[2]!r}: ' + '; '.join(bad))
            print(f'  {caught}/{len(jobs)} caught, in simulation and by the proof')
            unbroken = sorted(props - broken)
            print(f'  {len(props) - len(unbroken)}/{len(props)} properties have a defect that breaks them' + ''.join('\n  NONE FOR ' + x for x in unbroken))
            ok &= caught == len(jobs) and not unbroken
    print(SCOPE)
    for f, h in start.items():
        print(f'sha256 {h}  src/{f}')
    if hashes() != start:
        print('src/ CHANGED DURING THE RUN: this result is for no single version')
        ok = False
    if ok and not a.keep:
        shutil.rmtree(BUILD, ignore_errors=True)
        shutil.rmtree(HERE / '__pycache__', ignore_errors=True)
    print(f'{len(props)} properties and {len(DEFECTS)} defects, {time.time() - t0:.0f} s')
    print('RESULT:', 'PASS' if ok else 'FAIL', '(only a part was run)' if a.only or a.no_defects else '')
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
