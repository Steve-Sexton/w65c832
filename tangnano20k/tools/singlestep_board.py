#!/usr/bin/env python3
"""Run single instruction test vectors on the Tang Nano 20K (single step build).

  python singlestep_board.py sst <SingleStepTests/65816/v1 folder> [--count 100]
  python singlestep_board.py vectors <file made by make_vectors.py>

Each test sets every register, runs one instruction on the FPGA and compares
A, X, Y, S, D, DBR, PBR, PC, P, E8, E16 and all memory bytes with the vector.
The color LED is blue during the run, then green when all tests passed and red
after a failure, an error or a run with no test. A run with no test is a failure.
"""
import argparse
import collections
import glob
import json
import os
import random
import struct
import sys
import time

import serial

import board

ENTRIES = 40
HIGH_A = 0x5AA50000     # must survive every 8 and 16 bit operation
ANSWER = 4 + 17         # bytes of an answer before the memory: status, S, missed, log


class Test:
    __slots__ = ("name", "op", "mode", "before", "after", "memory", "expect", "stops")
    # before / after: dict a x y s d dbr pbr pc p e8 e16
    # memory: {address: value}, expect: {address: value}


def setup(r):
    """Instructions that load the state r, from any mode of the core."""
    # REP #$40; SEC; XFE (42 FB): E16 = 0, E8 = 1. REP #$30: 32 bit A, X, Y.
    code = bytes([0xc2, 0x40, 0x38, 0x42, 0xfb, 0xc2, 0x30])
    code += bytes([0xab, r["dbr"]])                     # PLB
    code += b"\xa9" + struct.pack("<I", r["d"]) + b"\x5b"
    code += b"\xa9" + struct.pack("<I", r["s"]) + b"\x1b"
    code += b"\xa2" + struct.pack("<I", r["x"])
    code += b"\xa0" + struct.pack("<I", r["y"])
    code += b"\xa9" + struct.pack("<I", r["a"])
    # REP / SEP set C and V to the new E8 and E16, then XFE.
    v, c = r["e16"], r["e8"]
    code += bytes([0xc2, 0x41, 0xe2, v << 6 | c, 0x42, 0xfb])
    code += bytes([0xc2, 0xff, 0xe2, r["p"]])
    code += bytes([0x5c, r["pc"] & 255, r["pc"] >> 8, r["pbr"]])
    return code


def packet(t):
    code = setup(t.before)
    # The bytes only in the result get 0 first; the instruction must write them.
    addresses = list(t.memory) + [a for a in t.expect if a not in t.memory]
    out = b"T" + bytes([len(code)]) + code
    out += struct.pack("<I", t.after["pbr"] << 16 | t.after["pc"])[:3]
    out += bytes([len(addresses)])
    for a in addresses:
        out += struct.pack("<I", a)[:3] + bytes([t.memory.get(a, 0)])
    return out, addresses


def judge(t, addresses, answer):
    """Returns a list of differences."""
    if t.stops:
        return [] if answer[0] == 2 else ["did not stop"]
    if answer[0] != 1:
        return ["did not reach %06X" % (t.after["pbr"] << 16 | t.after["pc"])]
    s, missed = struct.unpack("<HB", answer[1:4])
    # The log is what the CPU pushed: P, P after XFE (C = E8, V = E16), A, X, Y, D, DBR.
    log = answer[4:ANSWER]
    got = dict(a=int.from_bytes(log[2:6], "big"), x=int.from_bytes(log[6:10], "big"),
               y=int.from_bytes(log[10:14], "big"), d=int.from_bytes(log[14:16], "big"),
               dbr=log[16], s=s, p=log[0], e8=log[1] & 1, e16=log[1] >> 6 & 1)
    bad = ["%s=%X expected %X" % (k, v, t.after[k]) for k, v in got.items() if v != t.after[k]]
    for a, v in zip(addresses, answer[ANSWER:]):
        want = t.expect.get(a, t.memory.get(a))
        if v != want:
            bad.append("[%06X]=%02X expected %02X" % (a, v, want))
    if missed:
        bad.append("%d writes to other addresses" % missed)
    return bad


def core_rules(t):
    """The place where the README.md in the root folder differs from the 65816 of the vectors.
    Changes the expected result to the documented one; returns its name."""
    r = t.before
    if t.mode == "e" and t.op in (0x0b, 0x22, 0x2b, 0x62, 0x6b, 0xab, 0xd4, 0xf4, 0xfc):
        # In 6502 mode S stays in page 1, for the new 65816 instructions too.
        low = r["s"] & 0xff
        if t.op in (0x2b, 0x6b, 0xab):
            move = {a: a - 0x100 for a in t.memory if low >= 0xfd and 0x200 <= a <= 0x202}
        else:
            move = {a: a + 0x100 for a in t.expect
                    if low <= 2 and 0xfd <= a <= 0xff and a not in t.memory}
        if move:
            t.memory = {move.get(a, a): v for a, v in t.memory.items()}
            t.expect = {move.get(a, a): v for a, v in t.expect.items()}
            return "stack stays in page 1"
    return None


def sst_tests(folder, count, seed):
    """count tests from random places in each file."""
    rng = random.Random(seed)
    skipped = collections.Counter()
    rules = collections.Counter()
    for path in sorted(glob.glob(os.path.join(folder, "*.json"))):
        name = os.path.basename(path)[:4]
        op = int(name[:2], 16)
        size = os.path.getsize(path)
        done = set()
        with open(path, "rb") as fp:
            if op in (0x44, 0x54):      # MVN, MVP: 100 tests in each file
                every = iter(json.load(fp))
            else:
                every = None
            while every or len(done) < (count if op not in (0xcb, 0xdb) else 2):
                if every:
                    v = next(every, None)
                    if v is None:
                        break
                else:
                    fp.seek(rng.randrange(size - 4000))
                    fp.readline()
                    line = fp.readline().strip().rstrip(b",")
                    if line.endswith(b"]}]"):
                        line = line[:-1]
                    v = json.loads(line)
                if v["name"] in done:
                    continue
                done.add(v["name"])
                t = Test()
                t.name, t.op, t.mode = v["name"], op, name[3]
                t.before, t.after = [
                    dict(a=q["a"] | HIGH_A, x=q["x"], y=q["y"], s=q["s"], d=q["d"], dbr=q["dbr"],
                         pbr=q["pbr"], pc=q["pc"], p=q["p"], e8=q["e"], e16=1)
                    for q in (v["initial"], v["final"])]
                t.memory = dict(v["initial"]["ram"])
                t.expect = dict(v["final"]["ram"])
                if op == 0x42:
                    # The vectors give no value (null) for the second byte of WDM: a 65816 does
                    # not use it. Here 42 FB is XFE, so give a byte that is not FB.
                    t.memory[t.before["pbr"] << 16 | t.before["pc"] + 1 & 0xffff] = 0xea
                t.stops = op in (0xcb, 0xdb)
                if len(set(t.memory) | set(t.expect)) > ENTRIES:
                    skipped["block moves of more than %d memory bytes" % ENTRIES] += 1
                    continue
                rules[core_rules(t)] += 1
                if not t.stops and (t.after["pbr"] << 16 | t.after["pc"]) in t.memory:
                    skipped["the next instruction address is also data of the test"] += 1
                    continue
                yield t
    del rules[None]
    for reason, n in rules.items():
        print("%d tests with the result of the root README.md: %s" % (n, reason))
    for reason, n in skipped.items():
        print("not run on the board: %d (%s)" % (n, reason))


def vector_tests(path):
    """Lines: op mode before(11) after(11) stops n addr:value(n) addr:value.."""
    names = "a x y s d dbr pbr pc p e8 e16".split()
    skipped = collections.Counter()
    with open(path) as fp:
        for number, line in enumerate(fp, 1):
            f = line.split()
            t = Test()
            t.op, t.mode, t.name = int(f[0], 16), "cfg" + f[1], "line %d" % number
            t.before = dict(zip(names, (int(q, 16) for q in f[2:13])))
            t.after = dict(zip(names, (int(q, 16) for q in f[13:24])))
            t.stops = f[24] == "1"
            n = int(f[25])
            pairs = [tuple(int(z, 16) for z in q.split(":")) for q in f[26:]]
            t.memory, t.expect = dict(pairs[:n]), dict(pairs[n:])
            if len(set(t.memory) | set(t.expect)) > ENTRIES:
                skipped["more than %d memory bytes" % ENTRIES] += 1
                continue
            if not t.stops and (t.after["pbr"] << 16 | t.after["pc"]) in t.memory:
                skipped["the next instruction address is also data of the test"] += 1
                continue
            yield t
    for reason, n in skipped.items():
        print("not run on the board: %d (%s)" % (n, reason))


def run(tests, port, show):
    link = serial.Serial(port or board.find_port(), 1000000, timeout=2)
    time.sleep(0.1)
    link.reset_input_buffer()
    link.write(b"?")
    if link.read(1) != b"S":
        board.red_on_exit(link)             # the CPU test build takes 'L' too
        sys.exit("the single step build does not answer")

    count = wrong = 0

    def all_tests():
        nonlocal count, wrong
        count, wrong = run_tests(link, tests, show)
        return wrong or not count

    board.with_led(link, all_tests)
    if not count:
        print("FAIL: no test was run. Check the folder or the file that you gave.")
        return 1
    return wrong


def run_tests(link, tests, show):
    """-> number of tests, number that failed."""
    total = collections.Counter()
    failed = collections.Counter()
    examples = {}
    begin = time.time()

    def batch(group):
        packets = [packet(t) for t in group]
        link.write(b"".join(p for p, _ in packets))
        for t, (_, addresses) in zip(group, packets):
            size = ANSWER + len(addresses)
            answer = link.read(size)
            if len(answer) != size:
                sys.exit("lost the link at %s (%02X %s)" % (t.name, t.op, t.mode))
            key = (t.op, t.mode)
            total[key] += 1
            bad = judge(t, addresses, answer)
            if bad:
                failed[key] += 1
                examples.setdefault(key, []).append((t, bad))

    group = []
    for t in tests:
        if t.stops:            # the CPU reset after these takes longer
            batch([t])
            continue
        group.append(t)
        if len(group) == 60:
            batch(group)
            group = []
    batch(group)
    for key in sorted(failed):
        print("%02X %s: %d of %d failed" % (key[0], key[1], failed[key], total[key]))
        for t, bad in examples[key][:show]:
            print("    %s: %s" % (t.name, "; ".join(bad)))
    count, wrong = sum(total.values()), sum(failed.values())
    print("%d opcode/mode groups, %d tests, %d passed, %d failed, %.0f s" %
          (len(total), count, count - wrong, wrong, time.time() - begin))
    return count, wrong


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("source", choices=["sst", "vectors"])
    parser.add_argument("path")
    parser.add_argument("--count", type=int, default=100, help="sst: tests per file")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--port")
    parser.add_argument("--show", type=int, default=1, help="failures to print per group")
    args = parser.parse_args()
    tests = (sst_tests(args.path, args.count, args.seed) if args.source == "sst"
             else vector_tests(args.path))
    return 1 if run(tests, args.port, args.show) else 0


if __name__ == "__main__":
    sys.exit(main())
