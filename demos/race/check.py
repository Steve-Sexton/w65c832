#!/usr/bin/env python3
"""Test race.asm in the simulated monitor design. Exit code 0 only if all is right.

  python check.py             everything, 3 simulations side by side
  python check.py <text>      only jobs with this text in their line

  clocks     the true clocks of each lane: the Clocks counter of the monitor at the start and
             the end of each unit of work, for 2 complete generations
  race       the program as it is, one complete race. At each picture: the cells of the 3 lanes
             against a Python model of the Game of Life, and the CPU time of each lane. At some
             pictures and at the end: all 6144 pixels and the text LCD. At the end: checksums,
             and the numbers on the screen against the true clocks
  random     two short races, one after the other, from a random start pattern
  defect     a planted defect must fail

Each job also compares the start pattern (if it is not random), the background and the colors
with fixed checksums.

Needs Verilator (OSS CAD Suite), g++ (or SST_GXX) and naken_asm (or NAKEN_ASM). Works in
tangnano20k/tb/build/race and deletes it after a pass.
"""
import concurrent.futures
import os
import random
import re
import shutil
import sys
import zlib

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
TB = os.path.join(REPO, "tangnano20k", "tb")
WORK = os.path.join(TB, "build", "race")
sys.path[:0] = [os.path.join(REPO, "tangnano20k"), os.path.join(REPO, "tangnano20k", "tools"), TB]
import monitor  # noqa: E402
import run_cpu_tests  # noqa: E402
import run_monitor_tb  # noqa: E402
from lcd_models import wide  # noqa: E402
from run_lcd_tb import OLD_PICTURE, lcd_lines, window_errors  # noqa: E402
from sim_link import FastLink, verilate  # noqa: E402

PROGRAM = os.path.join(HERE, "race.asm")
BITS = (8, 16, 32)
TOLERANCE = 0.0015              # of the numbers that the program shows, against the true clocks
# The table at 0xFF00 of race.asm.
NAMES = ["unit_8", "unit_8_end", "unit_16", "unit_16_end", "unit_32", "unit_32_end",
         "picture_done", "race_done", "pattern", "background", "palette"]
# Addresses in race.asm.
GEN, USED, ALLOW, PICTURE = 0x10, 0x20, 0x60, 0x1400
# CRC-32 of the tables. The model reads them from the program, so only this finds a wrong one.
# After a change of a table: look at the picture on page 2, then write the new checksum here.
TABLES = {"pattern": (256, 0xF0B438F5), "background": (768, 0xE2B96EB5), "palette": (36, 0x3FCE6060)}
UNITS = 33                      # units of 2 rows in a generation


def constant(name, text=run_cpu_tests.read(PROGRAM)):
    return int(re.search(r"^%s\s+equ\s+(\d+)" % name, text, re.M)[1])


# ---- The Python model ----

def life(rows):
    """One generation. rows: 64 numbers of 32 bits, bit 31 = the left cell. Outside is empty."""
    cell = [[0] * 34] + [[0] + [r >> 31 - x & 1 for x in range(32)] + [0] for r in rows] + [[0] * 34]
    out = []
    for y in range(1, 65):
        row = 0
        for x in range(1, 33):
            count = sum(cell[y + b][x + a] for a in (-1, 0, 1) for b in (-1, 0, 1)) - cell[y][x]
            row = row << 1 | (count == 3 or count == 2 and cell[y][x])
        out.append(row)
    return out


def generations(rows, count):
    out = [rows]
    for _ in range(count):
        out.append(life(out[-1]))
    return out


def checksum(rows):
    total = 0
    for row in rows:
        total = ((total << 1 | total >> 31) + row) & 0xFFFFFFFF
    return total


def picture(lanes, finished, background, palette):
    """The 6144 pixels, RGB 5 6 5."""
    out = []
    for y in range(64):
        for lane in range(3):
            group = 2 if y < 2 else 1 if finished[lane] else 0
            colors = palette[(group * 3 + lane) * 4:][:4]
            for x in range(31, -1, -1):
                out.append(wide(colors[(background[lane * 64 + y] >> x & 1) * 2 + (lanes[lane][y] >> x & 1)]))
    return out


# ---- The program in the simulation ----

class Failed(Exception):
    """A check found something wrong."""


def check(good, text, *values):
    if not good:
        raise Failed(text % values)


def longs(data):
    return [int.from_bytes(data[n:n + 4], "little") for n in range(0, len(data), 4)]


class Run:
    """The program race.asm with changes, in its own copy of the simulation, stopped at its start."""

    def __init__(self, number, changes):
        folder = os.path.join(WORK, "run%d" % number)
        shutil.copytree(os.path.join(WORK, "0"), folder, ignore=shutil.ignore_patterns("obj"))
        text = run_cpu_tests.read(PROGRAM)
        for old, new in changes:
            assert text.count(old) == 1, old
            text = text.replace(old, new)
        source = os.path.join(folder, "race.asm")
        run_cpu_tests.write(source, text)
        self.generations, self.budget = constant("GENERATIONS", text), constant("BUDGET", text)
        memory = monitor.assemble(source)
        self.at = {name: memory[0xFF00 + 2 * n] | memory[0xFF01 + 2 * n] << 8 for n, name in enumerate(NAMES)}

        tables = {name: bytes(memory[self.at[name] + n] for n in range(count)) for name, (count, _) in TABLES.items()}
        own_pattern = not any(old.startswith("pattern:\n") for old, _ in changes)     # not from noise()
        for name, (_, want) in TABLES.items():
            got = zlib.crc32(tables[name])
            check(got == want or name == "pattern" and not own_pattern,
                  "the table %s has the checksum %08X, not %08X", name, got, want)
        self.model = generations(longs(tables["pattern"]), self.generations)
        self.background, self.palette = longs(tables["background"]), tables["palette"]
        self.text = bytearray()
        self.port = FastLink(os.path.join(folder, "fast.exe"))
        self.link = monitor.Link(self.port, text=self.text.extend, sleep=self.port.sleep)
        self.link.speed(5)
        monitor.load(self.link, memory)
        self.link.page(1)

    def stop_at(self, *names):
        """Breakpoints. Run until the CPU stops there again with go()."""
        for slot in range(4):
            if slot < len(names):
                self.link.breakpoint(slot, 1, self.at[names[slot]])
            else:
                self.link.breakpoint(slot, 0)

    def go(self):
        """Run to the next breakpoint. -> its name and the Clocks counter."""
        self.link.run()
        for _ in range(3000):
            self.port.sleep(0.02)
            state = self.link.state()
            if not state.running:
                return next(name for name, address in self.at.items() if address == state.pc), state.clocks
        raise Failed("the program does not come to its breakpoint: " + state.line())

    def lanes(self):
        """Generation, used clocks and cells of each lane, and the clocks that each can use."""
        data = self.link.read(0, 0x100)
        cells = longs(self.link.read(PICTURE, 768))
        gen, used = longs(data[GEN:GEN + 12]), [n / 64 for n in longs(data[USED:USED + 12])]
        for lane, bits in enumerate(BITS):
            check(gen[lane] <= self.generations, "%d bit lane: generation %d", bits, gen[lane])
            check(cells[lane * 64:lane * 64 + 64] == self.model[gen[lane]],
                  "%d bit lane: wrong cells in generation %d", bits, gen[lane])
        return gen, used, longs(data[ALLOW:ALLOW + 4])[0] / 64

    def screen(self, gen, used, speeds=None):
        """All pixels of the color LCD and all characters of the text LCD."""
        frame = self.port.frame()
        want = picture([self.model[g] for g in gen], [g == self.generations for g in gen],
                       self.background, self.palette)
        wrong = window_errors(frame, want)
        check(not wrong, "%d dots of the color LCD are wrong, first at %s", len(wrong), wrong[:1])
        lines = ["BITS " + "%5d" * 3 % BITS, "GEN  " + "%5d" * 3 % tuple(gen),
                 "KCLK " + "%5d" * 3 % tuple(int(u) // 1000 for u in used),
                 "SPEED" + "%5s" * 3 % tuple(speeds) if speeds else "SAME CPU TIME = FAIR"]
        got = lcd_lines(frame)
        check(got == lines, "the text LCD shows %s, not %s", got, lines)

    def table(self):
        """The table on the serial port: (clocks, clocks of a generation, speed, checksum) of each lane."""
        lines = bytes(self.text).decode("latin-1").split("\f")[-1].split("\r\n")
        check(len(lines) == 9 and max(map(len, lines)) <= 78, "the text has not 9 lines of 78: %s", lines)
        rows = []
        for bits, line in zip(BITS, lines[5:8]):
            found = re.fullmatch(r" *(\d+) +(\d+) +(\d+) +(\d+\.\d\d) x +([0-9A-F]{8})", line)
            check(found and int(found[1]) == bits, "wrong line in the table: %r", line)
            rows.append((int(found[2]), int(found[3]), found[4], int(found[5], 16)))
        for bits, row in zip(BITS, rows):
            check(row[3] == checksum(self.model[-1]), "%d bit lane: checksum %08X, not %08X",
                  bits, row[3], checksum(self.model[-1]))
        check(lines[8] == "The 3 checksums are the same: the same result in less time.", "last line: %r", lines[8])
        return rows


def true_clocks(run, count):
    """Clocks of the units of count complete generations of each lane, with the Clocks counter."""
    result = []
    for bits in BITS:
        first, last = "unit_%d" % bits, "unit_%d_end" % bits
        run.stop_at(first, last)
        units = []
        name, start = run.go()
        if name == last:
            name, start = run.go()
        while len(units) < UNITS * count:
            check(name == first, "stop at %s", name)
            name, end = run.go()
            check(name == last, "stop at %s", name)
            units.append(end - start)
            name, start = run.go()
        parts = {sum(units[n:n + UNITS]) for n in range(0, len(units), UNITS)}
        check(len(parts) == 1, "%d bit lane: the generations need different times: %s", bits, parts)
        result += parts
    return result


def compare(run, rows, true):
    """The numbers of the table against the true clocks of one generation."""
    worst = 0
    for bits, row, one in zip(BITS, rows, true):
        for shown, want in ((row[0], one * run.generations), (row[1], one), (float(row[2]), true[0] / one)):
            error = shown / want - 1
            slack = 0.005 / want if shown < 100 else 0      # a speed has 2 digits after the point
            if not slack:
                worst = max(worst, abs(error))
            check(abs(error) <= TOLERANCE + slack, "%d bit lane: the program shows %s, the true value is %.2f (%+.2f %%)",
                  bits, shown, want, error * 100)
    return worst


def one_race(run, screens):
    """Run to the end of a race with all checks. screens: look at the picture each so many stops."""
    pictures, biggest, seen = 0, [0, 0, 0], []
    run.stop_at("picture_done", "race_done")
    run.text.clear()
    while True:
        name, _ = run.go()
        gen, used, allow = run.lanes()
        if name == "race_done":
            break
        pictures += 1
        for lane, bits in enumerate(BITS):
            if gen[lane] < run.generations:             # each lane used its time, and at most one unit more
                biggest[lane] = max(biggest[lane], used[lane] - allow)
                check(0 <= used[lane] - allow < 3600, "%d bit lane: %d clocks used, %d are allowed", bits, used[lane], allow)
            elif lane not in seen:
                seen.append(lane)
        if pictures % screens == 0:
            run.screen(gen, used)
    check(gen == [run.generations] * 3, "the race ends at the generations %s", gen)
    rows = run.table()
    check([r[0] for r in rows] == [int(u) for u in used], "the table shows not the clocks in memory")
    run.screen(gen, used, [r[2] for r in rows])
    return rows, pictures, seen


def noise(seed=1):
    """A change of the program: a random start pattern."""
    text = run_cpu_tests.read(PROGRAM)
    old = text[text.index("pattern:\n"):text.index("background:\n")]
    rnd = random.Random(seed)
    rows = [rnd.getrandbits(32) for _ in range(64)]
    return old, "pattern:\n" + "".join("  .dc32 0x%08x\n" % r for r in rows)


SHORT = [("GENERATIONS equ 112", "GENERATIONS equ 12"), ("HOLD        equ 24000000", "HOLD        equ 2000")]


# ---- Jobs: each returns a text, or raises Failed ----

def clocks_job(number, _true):
    run = Run(number, [])
    try:
        true = true_clocks(run, 2)
        return true, "one generation: %s clocks. Speed 1.00, %.2f, %.2f" % (
            ", ".join("%d" % t for t in true), true[0] / true[1], true[0] / true[2])
    finally:
        run.port.end()


def race_job(number, true, *changes):
    run = Run(number, changes)
    try:
        rows, pictures, seen = one_race(run, 12)
        check(seen == [2, 1, 0], "the lanes finish in the order %s", seen)
        worst = compare(run, rows, true)
        return None, "%d pictures. The program shows %s clocks, %s for a generation, speed %s. Largest error of the clocks %.2f %%" % (
            pictures, *(", ".join(str(r[n]) for r in rows) for n in range(3)), worst * 100)
    finally:
        run.port.end()


def random_job(number, true, *changes):
    run = Run(number, [*SHORT, noise(), *changes])
    try:
        for _ in range(2):
            rows, pictures, _ = one_race(run, 5)
            worst = compare(run, rows, true)
        return None, "2 races of %d generations. Largest error of the clocks %.2f %%" % (run.generations, worst * 100)
    finally:
        run.port.end()


# Name, job, change of the program, and the text of the check that must find it.
DEFECTS = [
    ("16 bit lane: a carry between the 2 words is lost", random_job,
     ("  lda p + 40 + 0\n  ror\n  COUNT(p, 0)\n  RULE(p, 0)\n  RULE(p, 2)\n",
      "  lda p + 40 + 0\n  lsr\n  COUNT(p, 0)\n  RULE(p, 0)\n  RULE(p, 2)\n"), "wrong cells"),
    ("the clock counts 24 clocks for each turn, not 23", random_job,
     ("  sbc temp               ; 23\n", ""), "the true value"),
    ("the clock does not start again after the copy of a lane", random_job,
     ("  bne copy_loop\n  sep #0x20\n  CLOCK_START\n  rep #0x20\n", "  bne copy_loop\n"), "the true value"),
    ("the 32 bit lane gets two times the CPU time", random_job,
     ("  cmp allow\n", "  cpx.l #8\n  bne lane_fair\n  lsr\nlane_fair:\n  cmp allow\n"), "are allowed"),
    ("the finish line has 1 row, not 2", random_job, ("  cpy.l #8 ", "  cpy.l #4 "), "dots of the color LCD"),
    ("the checksum of lane 2 is wrong for the compare", random_job,
     ("results_compare:\n", "results_compare:\n  inc sums + 4\n"), "last line: 'ERROR: the checksums are NOT the same.'"),
    ("the checksum of lane 3 is wrong for the compare", random_job,
     ("results_compare:\n", "results_compare:\n  inc sums + 8\n"), "last line: 'ERROR: the checksums are NOT the same.'"),
    ("the start pattern has 1 wrong cell", race_job,
     ("0x0001c000, 0x00024000", "0x0001c000, 0x00024001"), "the table pattern"),
    ("the number 32 has 1 wrong row", random_job,
     ("0x003c003c, 0x003c003c, 0x003c003c, 0x003c003c, 0x003c003c, 0x7ffc7ffc",
      "0x003c003c, 0x003c003c, 0x003c003c, 0x003c003c, 0x7ffc003c, 0x7ffc7ffc"), "the table background"),
    ("the right lane is red, not green", random_job,
     ("  .db 0x04, 0x5d, 0x0c, 0x5d\n", "  .db 0x20, 0xf5, 0x60, 0xf5\n"), "the table palette"),
]


def main():
    if sys.argv[1:2] in (["-h"], ["--help"]):
        sys.exit(__doc__)
    wanted = " ".join(sys.argv[1:])
    jobs = [("race     the complete program", race_job, (), None),
            ("random   two races from a random start", random_job, (), None)]
    jobs += [("defect   " + name, job, (change,), found) for name, job, change, found in DEFECTS]
    jobs = [job for job in jobs if wanted in job[0]]
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_monitor_tb.WORK = WORK
    run_cpu_tests.SRC = os.path.join(WORK, "cpu")
    run_cpu_tests.prepare_sources()
    verilate(run_monitor_tb.monitor_folder(0, run_monitor_tb.DEMO, OLD_PICTURE))
    failures = 0

    def report(good, name, note):
        print("%s %s: %s" % ("PASS" if good else "FAIL", name, note[:400]), flush=True)
        return not good

    # The other jobs need the true clocks.
    try:
        true, note = clocks_job(1, None)
    except Exception as error:
        report(False, "clocks", "%s: %s" % (type(error).__name__, error))
        return 1
    report(True, "clocks   the true clocks of each lane", note)

    def run(number, function, changes):
        try:
            return None, function(number, true, *changes)[1]
        except Exception as error:      # a job that breaks must not stop the others
            return error, str(error)

    with concurrent.futures.ThreadPoolExecutor(3) as pool:
        results = [pool.submit(run, n + 2, job[1], job[2]) for n, job in enumerate(jobs)]
        for (name, _, _, found), result in zip(jobs, results):
            error, note = result.result()
            if found:                   # only the right check counts, not a run that breaks
                good = isinstance(error, Failed) and found in note
                note = ("found: " if good else "not found: ") + note
            else:
                good = error is None
                if error and not isinstance(error, Failed):
                    note = "%s: %s" % (type(error).__name__, note)
            failures += report(good, name, note)
    print("%d of %d jobs passed" % (len(jobs) + 1 - failures, len(jobs) + 1))
    if not failures:
        shutil.rmtree(WORK)
        if not os.listdir(os.path.dirname(WORK)):
            os.rmdir(os.path.dirname(WORK))
    return failures


if __name__ == "__main__":
    sys.exit(main())
