#!/usr/bin/env python3
"""Test sha256.asm in the simulation. No board.

  python -B check.py             everything
  python -B check.py <text>      only jobs with this text in their line

  start      the first text, the picture and the text LCD. The clocks on the screen against the
             counter of the monitor, and the clocks of one block for other texts. The comparison
             with 16 other groups of words, for each part of its code
  lengths    random letters, one after the other: the hash of each length from 0 to 183. Also
             pictures, a full line, and BACKSPACE over the ends of the lines on the screen
  texts      complete lines with ENTER: the examples of NIST, the borders of a block, random texts.
             All bytes of the serial port must be right
  buttons    S1 and S2 at many random clocks, also in the first measurement and in an open line.
             S1 after lines with 3, 6 and 183 letters
  defect     a planted defect in a copy of the program must be found

The real PC tool (tools/monitor.py) loads the program into the complete monitor design in Verilator.
The keys go through its key T. The expected hashes come from hashlib of Python, and the expected
texts, colors and pictures are in this file. Exit code 0 only if all is right.

Before the reset, each job fills the 8 KB RAM with random bytes, because a reset does not clear it.

Needs OSS CAD Suite, g++ (or SST_GXX) and naken_asm (or NAKEN_ASM), as tb/run_lcd_tb.py does. Works in
tangnano20k/tb/build/sha256 and deletes it after a pass.
"""
import hashlib
import os
import random
import re
import shutil
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
TB = os.path.join(os.path.dirname(os.path.dirname(HERE)), "tangnano20k", "tb")
WORK = os.path.join(TB, "build", "sha256")
sys.path[:0] = [TB]
import run_lcd_tb  # noqa: E402  (also sets the paths of the modules below)
import monitor  # noqa: E402
import run_cpu_tests  # noqa: E402
import run_monitor_tb  # noqa: E402
from lcd_models import TextArea, wide  # noqa: E402
from sim_link import FastLink, verilate  # noqa: E402
from slots import Pool  # noqa: E402

DIRTY, LENGTH, HASH = 0x14, 0x30, 0x220     # addresses of variables in sha256.asm
NAMES = ["one_block", "one_block_end", "main_loop", "main_updated", "compare_lanes", "print_lane",
         "add_8", "empty_8", "add_16", "empty_16", "add_32", "empty_32"]    # the table at 0xFF00
WORDS, ADDITIONS = 0xA0, 0xC0               # the 8 words of the comparison, and after them T1, E and A
MAXIMUM = 183
TOLERANCE = 0.0005                          # of the clocks of a block on the screen
OLD_RAM = random.Random(65832).randbytes(0x2000)
NIST_56 = "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"
# The published results. So hashlib is tested too.
PUBLISHED = {"": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
             "abc": "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
             NIST_56: "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"}

INTRO = ("\r\nSHA-256: a text gives 256 bits. Change one letter: about half of them change.\r\n"
         "W65C832: a 6502 with 32 bit registers. Each word of SHA-256 fits in A.")
PROMPT = "\r\nType a line (key T): "
RESULT = re.compile(r"\r\n((?:[0-9a-f]{8} ){8})\r\nLength (\d+), blocks of 64 bytes: (\d)\. One block: (\d+) clocks, "
                    r"(\d+\.\d\d) ms at 27 MHz\r\n(.*?)(?=\r\n)")
TABLE = re.compile(r"\rThe 7 additions of one round, with 3 sizes of A:\r\n 8 bit A: +(\d+) clocks, speed (\d+\.\d\d) x\r\n"
                   r"16 bit A: +(\d+) clocks, speed (\d+\.\d\d) x\r\n32 bit A: +(\d+) clocks, speed (\d+\.\d\d) x(?=\r\n)")
FIRST = "The standard, FIPS 180-4, has the same result for abc"

# The words of the comparison: H, S1, ch, K, W, D, S0, maj. T1 = the first 5, E = D + T1, A = T1 + S0 + maj
ROUND = 0x5BE0CD19, 0x3587272B, 0x1F85C98C, 0x428A2F98, 0x61626380, 0xA54FF53A, 0xCE20B47E, 0x3A6FE667


def sums(group):
    return [n & 0xFFFFFFFF for n in (sum(group[:5]), sum(group[:6]), sum(group[:5]) + sum(group[6:]))]


def carry_cases():
    """The 8 and 16 bit code has a place for each number of carries out of the low 16 bits. So: one
    group of words for each number (0 to 3, and 1 more from the word W) and each carry of S0 and maj."""
    rnd, cases = random.Random(16), {}
    while len(cases) < 16:
        group = [rnd.getrandbits(32) for _ in ROUND]
        low = [n & 0xFFFF for n in group]
        first, total = sum(low[:4]), sum(low[:5])
        after = (total & 0xFFFF) + low[6]
        cases[first >> 16, (total >> 16) - (first >> 16), after >> 16, (after & 0xFFFF) + low[7] >> 16] = group
    return list(cases.values())


class Wrong(Exception):
    """The program does not do what this test expects."""


def check(good, text, *values):
    if not good:
        raise Wrong(text % values)


def sha(text):
    return hashlib.sha256(text.encode("ascii")).digest()


for _text, _hash in PUBLISHED.items():
    assert sha(_text).hex() == _hash


def words(digest):
    return " ".join(digest[n:n + 8] for n in range(0, 64, 8))


def different(a, b):
    """The number of bits that are different."""
    return bin(int.from_bytes(a, "big") ^ int.from_bytes(b, "big")).count("1")


def picture(now, before):
    """The 6144 pixels: 16 x 16 bits of 4 x 4 pixels, and right of it 2 pictures of 2 x 2 pixels."""
    hues = 0xE0, 0xF0, 0xFC, 0x1C, 0x1F, 0x4B, 0x8B, 0xEB       # red to pink, RRRGGGBB
    dark, black, white = 0x25, 0x00, 0xFF

    def bit(data, line, place):
        return data[line * 2 + place // 8] >> (7 - place % 8) & 1

    new = bytes(a ^ b for a, b in zip(now, before))
    out = []
    for y in range(64):
        for x in range(96):
            if x < 64:
                color = black if x % 4 == 3 or y % 4 == 3 else hues[y // 8] if bit(now, y // 4, x // 4) else dark
            elif y < 32:
                color = hues[y // 4] if bit(before, y // 2, x // 2 - 32) else dark
            else:
                color = white if bit(new, y // 2 - 16, x // 2 - 32) else black
            out.append(wide(color))
    return out


def following(text):
    """What S1 makes of a line."""
    last = ord(text[-1]) + 1
    return text[:-1] + chr(32 if last == 127 else last)


class Demo:
    """The program in the simulated design, at full speed."""

    def __init__(self, folder, change=None):
        text = run_cpu_tests.read(os.path.join(HERE, "sha256.asm"))
        for old, new in change or ():
            assert text.count(old) == 1, old
            text = text.replace(old, new)
        source = os.path.join(folder, "sha256.asm")
        run_cpu_tests.write(source, text)
        self.text = bytearray()
        self.port = FastLink(os.path.join(folder, "fast.exe"))
        self.link = monitor.Link(self.port, self.text.extend, sleep=self.port.sleep)
        self.link.speed(5)
        self.link.stop()
        self.link.write(0x0000, OLD_RAM)
        self.memory = monitor.assemble(source)
        monitor.load(self.link, self.memory)    # with a reset at its end
        self.link.page(1)
        self.at = {name: self.memory[0xFF00 + 2 * n] | self.memory[0xFF01 + 2 * n] << 8 for n, name in enumerate(NAMES)}
        self.done = 0                           # bytes of the text that are checked
        self.printed = None                     # the last printed hash
        self.clocks = None                      # of a block, on the screen

    # -- Run --

    def wait(self, clocks):
        self.port.sleep(clocks / self.port.CLOCKS)
        self.link.poll()

    def until(self, good, what, limit=60):
        """Run until good() is true. limit: in 100,000 clocks without new text."""
        idle, size = 0, len(self.text)
        while not good():
            self.wait(100000)
            idle = 0 if len(self.text) != size else idle + 1
            size = len(self.text)
            check(idle < limit, "the program stopped: %s. The last text: %r", what, self.output()[-60:])

    def output(self):
        return self.text.decode("latin-1")

    def start(self):
        self.link.run()
        self.until(lambda: self.output().count(PROMPT) == 2, "no first result", 150)
        self.wait(5000)

    def stop_at(self, *names):
        for slot in range(4):
            if slot < len(names):
                self.link.breakpoint(slot, monitor.CODE, self.at[names[slot]])
            else:
                self.link.breakpoint(slot, monitor.OFF)

    def go(self):
        self.link.run()
        for _ in range(2000):
            self.port.sleep(0.01)
            state = self.link.state()
            if state.status == monitor.BREAK:
                return state
        raise Wrong("the program does not come to its breakpoint")

    def type(self, text):
        """The key T of the PC tool."""
        for letter in text:
            for _ in range(2000):
                if self.link.type(ord(letter)):
                    break
                self.port.sleep(0.01)
            else:
                raise Wrong("the program does not read its keys")

    def variable(self, address, size=4):
        return int.from_bytes(self.link.read(address, size), "little")

    # -- Compare --

    def expect(self, text):
        """The next bytes of the serial port."""
        got = self.output()[self.done:self.done + len(text)]
        check(got == text, "the serial port sent %r, not %r", got[-90:], text[-90:])
        self.done += len(text)

    def expect_result(self, text, first=False):
        """The lines after ENTER, up to the next prompt."""
        found = RESULT.match(self.output(), self.done)
        check(found, "no result after %r: %r", text, self.output()[self.done:self.done + 150])
        self.done = found.end()
        digest = bytes.fromhex(found[1])
        check(digest == sha(text), "the hash of %r is %s, not %s", text, digest.hex(), sha(text).hex())
        check(int(found[2]) == len(text) and int(found[3]) == (len(text) + 9 + 63) // 64,
              "length %s and %s blocks for %d letters", found[2], found[3], len(text))
        clocks = int(found[4])
        check(self.clocks in (None, clocks), "%d clocks, before it was %s", clocks, self.clocks)
        self.clocks = clocks
        check(abs(clocks / 27000 - float(found[5])) <= 0.0051, "%d clocks are not %s ms", clocks, found[5])
        want = FIRST if first else "%d of 256 bits are different from the result before" % different(digest, self.printed)
        check(found[6] == want, "the line after the hash is %r, not %r", found[6], want)
        self.printed = digest

    def expect_table(self):
        found = TABLE.match(self.output(), self.done)
        check(found, "no table: %r", self.output()[self.done:self.done + 150])
        self.done = found.end()
        clocks = [int(found[n]) for n in (1, 3, 5)]
        for n, own in enumerate(clocks):
            check(abs(clocks[0] / own - float(found[2 * n + 2])) <= 0.0051, "wrong speed: %s", found[0])
        return clocks

    def expect_start(self):
        self.expect(INTRO + PROMPT + "abc")
        self.expect_result("abc", True)
        self.expect(PROMPT)

    def expect_end(self):
        self.link.poll()
        check(self.done == len(self.text), "too much text: %r", self.output()[self.done:])

    def screens(self, text, before):
        """Both LCDs after the line text. before: the hash of the picture before."""
        now = sha(text)
        lines = ["SHA-256 of your line", "Length %3d, blocks %d" % (len(text), (len(text) + 72) // 64),
                 "Bits changed %3d/256" % different(now, before),
                 "Line is full. ENTER" if len(text) == MAXIMUM else "S1 letter S2 compare"]
        for _ in range(9):                      # the monitor copies the text LCD 4 times each second
            self.wait(1000000)
            frame = self.port.frame()
            got = run_lcd_tb.lcd_lines(frame)
            if got == lines:
                break
        check(got == lines, "the text LCD shows %s, not %s", got, lines)
        wrong = run_lcd_tb.window_errors(frame, picture(now, before))
        check(not wrong, "%d dots of the color LCD are wrong after %r, first at %s", len(wrong), text, wrong[:1])

    def page_lines(self):
        """The 9 lines of page 2, from the text of the serial port."""
        self.link.poll()
        area = TextArea()
        for byte in self.text:
            area.send(byte)
        return [line.rstrip() for line in area.lines()]

    def line_on_page(self, text):
        """The end of page 2 must show the open line, folded after 78 letters."""
        whole = (PROMPT[2:] + text).rstrip()
        lines = [whole[n:n + 78].rstrip() for n in range(0, max(len(whole), 1), 78)]
        got = self.page_lines()[-len(lines):]
        check(got == lines, "page 2 shows %s, not %s", got, lines)


def start(demo):
    """The first screen. Then the clocks."""
    demo.start()
    demo.expect_start()
    demo.expect_end()
    demo.screens("abc", sha(""))
    page = demo.page_lines()
    check(max(map(len, page)) <= 78 and page[2].startswith("SHA-256") and page[5] == words(PUBLISHED["abc"]),
          "page 2 shows %s", page)
    # The true clocks of a block, also of other texts.
    true = []
    for text in ("abd", "", "~" * 60, "W65C832"):
        demo.stop_at("one_block")
        demo.type(text + "\r")
        first = demo.go()
        demo.stop_at("one_block_end")
        true.append(demo.go().clocks - first.clocks)
        demo.stop_at()
        demo.link.run()
        count = demo.output().count(PROMPT)
        demo.until(lambda: demo.output().count(PROMPT) > count, "no result")
        demo.expect(text)
        demo.expect_result(text)
        demo.expect(PROMPT)
    check(max(true) - min(true) <= 2, "a block takes %s clocks", true)
    check(abs(demo.clocks - true[0]) <= true[0] * TOLERANCE, "the screen says %d clocks, true are %d", demo.clocks, true[0])
    # The table of S2. Its true clocks: from the start of each job to its RTS.
    demo.stop_at("compare_lanes")
    demo.port.buttons(0, 1)
    demo.go()
    demo.port.buttons(0, 0)

    def give(group):
        demo.link.write(WORDS, b"".join(n.to_bytes(4, "little") for n in group) + bytes(12))    # and clear the sums

    def right(name, group):
        got = [demo.variable(ADDITIONS + n) for n in (0, 4, 8)]
        check(got == sums(group), "%s: the sums are %08x %08x %08x", name, *got)

    times = []
    for name in NAMES[6:]:
        demo.stop_at(name)
        state = demo.go()
        first = state.clocks
        demo.link.write(ADDITIONS, bytes(12))
        while demo.memory[state.pc] != 0x60:
            demo.link.step()
            state = demo.link.state()
            while state.running:                # PC is right only after the instruction
                state = demo.link.state()
        times.append(state.clocks - first)
        if name.startswith("add"):
            right(name, ROUND)
            # The program calls the job 23 times. Here the next calls get other words.
            demo.go()
            for group in carry_cases():
                give(group)
                demo.go()                       # the start of the next call: this one is complete
                right(name, group)
            give(ROUND)
    lanes = [a - b for a, b in zip(times[::2], times[1::2])]
    demo.stop_at()
    demo.link.run()
    count = demo.output().count(PROMPT)
    demo.until(lambda: demo.output().count(PROMPT) > count, "no table")
    shown = demo.expect_table()
    check(all(abs(a - b) <= 1 for a, b in zip(shown, lanes)), "the table says %s clocks, true are %s", shown, lanes)
    demo.expect(PROMPT)
    demo.expect_end()
    # The clocks from the start of the hash to the end of the pictures, for one key
    demo.stop_at("one_block")
    demo.type("x")
    first = demo.go()
    demo.stop_at("main_updated")
    return "a block: %s clocks, the screen says %d. 7 additions: %s clocks, the screen says %s. A key: %d clocks" % (
        sorted(set(true)), demo.clocks, lanes, shown, demo.go().clocks - first.clocks)


def lengths(demo, seed):
    rnd = random.Random(seed)
    demo.start()
    demo.expect_start()
    text, before = "", sha("abc")

    def key(letter, new):
        """One key, and the hash of the new line."""
        nonlocal text, before
        old = sha(text) if text or demo.typed else sha("abc")
        demo.type(letter)
        demo.until(lambda: demo.variable(LENGTH) == len(new) and not demo.variable(DIRTY), "the key %r has no effect" % letter)
        data = b"".join(demo.link.read(HASH + n, 4)[::-1] for n in range(0, 32, 4))
        check(data == sha(new), "the hash of %d letters %r is %s, not %s", len(new), new, data.hex(), sha(new).hex())
        text, before, demo.typed = new, old, True

    demo.typed = False
    demo.type("\b\t\x01")                       # no effect in an empty line
    for n in range(MAXIMUM):
        letter = chr(rnd.randrange(32, 127))
        key(letter, text + letter)
        if n + 1 in (1, 55, 56, 64, 119, 120, MAXIMUM):
            demo.screens(text, before)
            demo.line_on_page(text)
    demo.type("xyz")                            # the line is full
    demo.wait(1200000)
    demo.screens(text, before)
    demo.line_on_page(text)
    while len(text) > 130:                      # over one end of a line on the screen
        key(rnd.choice("\b\x7f"), text[:-1])
        demo.wait(20000)
        demo.line_on_page(text)
    demo.type("!")
    demo.until(lambda: demo.variable(LENGTH) == 131, "no new letter")
    text += "!"
    demo.type("\b" * 80)                        # fast, over the other end
    text = text[:-80]
    demo.until(lambda: demo.variable(LENGTH) == len(text) and not demo.variable(DIRTY), "no fast BACKSPACE")
    demo.wait(100000)
    demo.line_on_page(text)
    demo.type("\b" * 60 + "\r")                 # an empty line
    demo.until(lambda: demo.output().count("Length 0,"), "no result for the empty line")
    demo.until(lambda: demo.output().endswith(PROMPT), "no prompt")
    demo.done = demo.output().rindex("\r\n", 0, demo.output().rindex("\r\nLength 0,"))
    demo.expect_result("")
    demo.expect(PROMPT)
    demo.expect_end()
    return "each length from 0 to %d, 56 x BACKSPACE one by one, 140 fast" % MAXIMUM


def lines(count):
    """The texts for the job texts."""
    rnd = random.Random(count)
    out = ["", "abc", NIST_56, "", "W65C832", "a" * 55, "a" * 56, "a" * 63, "a" * 64, "a" * 119, "a" * 120, "a" * MAXIMUM]
    while len(out) < count:
        out.append("".join(chr(rnd.randrange(32, 127)) for _ in range(rnd.choice((rnd.randrange(1, 60), rnd.randrange(1, MAXIMUM + 1))))))
    return out[:count]


def texts(demo, count):
    demo.start()
    demo.expect_start()
    for n, text in enumerate(lines(count)):
        # ENTER is CR, LF or both. Letters after the end of a full line are not used.
        demo.type(text + ("xy" if len(text) == MAXIMUM else "") + ("\r", "\n", "\r\n")[n % 3])
        demo.until(lambda: demo.output().count(PROMPT) == n + 3, "no result for %r" % text)
        demo.wait(5000)
        demo.expect(text)
        demo.expect_result(text)
        demo.expect(PROMPT)
        demo.expect_end()
    return "%d lines" % count


def buttons(demo, presses):
    rnd = random.Random(7)
    link = demo.link
    # In the first measurement: it must start again, and the result is late.
    link.run()
    demo.until(lambda: demo.output() == INTRO, "no first text")
    for _ in range(3):
        demo.wait(rnd.randrange(300000, 900000))
        link.irq()
        link.nmi()
    demo.until(lambda: demo.output().count("Length 6") or demo.output().count("Length 3") == 4, "no 3 lines of S1", 250)
    text, results, tables = "abc", 0, 0
    demo.expect_start()

    def follow(new):
        """Check all text until the program is quiet. new: the presses of S1 since the last call."""
        nonlocal text, results, tables
        seen, last_table = 0, False
        demo.until(lambda: demo.output().count("Length") == results + new + 1, "S1 has no result", 120)
        demo.wait(3000000)
        while demo.done < len(demo.output()):
            if demo.output()[demo.done] == "\r" and TABLE.match(demo.output(), demo.done):
                check(not last_table, "two tables, one after the other")
                table = demo.expect_table()
                demo.table = demo.table or table
                check(all(abs(a - b) <= 1 for a, b in zip(table, demo.table)), "the table changed: %s, %s", table, demo.table)
                last_table = True
                tables += 1
            else:
                text = following(text)
                demo.expect(text)
                demo.expect_result(text)
                seen += 1
                last_table = False
            demo.expect(PROMPT)
        check(seen == new, "%d presses of S1 gave %d results", new, seen)
        results += seen

    demo.table = None
    follow(3)
    check(tables, "S2 has no table")
    # At random clocks: while it prints, calculates, draws and measures.
    for n in range(presses):
        for button in rnd.sample(("irq", "nmi", "nmi"), 3):
            demo.wait(rnd.randrange(1000, 1500000))
            getattr(link, button)()
        if n % 6 == 5:
            follow(6)
    follow(presses % 6)
    # On the pins, in an open line. S1 changes its last letter, S2 waits until ENTER.
    before = tables
    demo.type("Hello~")
    demo.wait(1500000)
    demo.port.buttons(1, 1)
    demo.wait(1500000)
    demo.port.buttons(0, 0)
    demo.wait(1500000)
    demo.expect("Hello~\b ")
    demo.expect_end()
    demo.screens("Hello ", sha("Hello~"))
    demo.type("\b?\r")
    demo.until(lambda: demo.output().endswith(PROMPT) and TABLE.search(demo.output(), demo.done), "S2 does not wait for ENTER")
    demo.expect("\b \b?")
    demo.expect_result("Hello?")
    demo.expect(PROMPT)
    demo.expect_table()
    demo.expect(PROMPT)
    # The result must still be on page 2, and S2 again must change nothing.
    link.nmi()
    demo.wait(3000000)
    demo.expect_end()
    page = demo.page_lines()
    check(words(sha("Hello?").hex()) in page, "S2 wiped the result: %s", page)
    # S1 with no open line uses the last line, also if it does not have 3 letters.
    for text in ("Hello?", "s" * MAXIMUM):
        if len(text) == MAXIMUM:
            demo.type(text + "\r")
            demo.until(lambda: demo.output().endswith(PROMPT) and demo.output().count(text), "no result for a full line")
            demo.expect(text)
            demo.expect_result(text)
            demo.expect(PROMPT)
        count = demo.output().count(PROMPT)
        link.irq()
        demo.until(lambda: demo.output().count(PROMPT) > count, "S1 has no result")
        demo.expect(following(text))
        demo.expect_result(following(text))
        demo.expect(PROMPT)
        demo.wait(3000000)
        demo.expect_end()
    check(link.state().irqs == presses + 6 and link.state().nmis == 2 * presses + 5, "the presses are not all counted")
    return "%d x S1, %d x S2, %d tables" % (presses + 6, 2 * presses + 5, before + 1)


DEFECTS = [
    ("rotate by 24 loads the wrong byte in s0", texts, 1, [("  lda T+3                ; rotated right by 24", "  lda T+2")]),
    ("56 letters get only one block", texts, 3, [("  adc.l #72 ", "  adc.l #71 ")]),
    ("one of the 64 constants has a wrong bit", texts, 1, [("0xc67178f2", "0xc67178f3")]),
    ("the RAM is not cleared after a reset", texts, 1, [("  stz 0x00               ; clear", "  bra no_clear ; clear"),
                                                       ("  cli\n\n  sep #0x20\n  stz SPI_DIV_0", "no_clear:\n  cli\n\n  sep #0x20\n  stz SPI_DIV_0")]),
    ("one 8 bit addition loses its carry", start, None, [("  adc R_D+3\n", "  clc\n  adc R_D+3\n")]),
    ("the 16 bit code for 3 carries adds only 2", start, None, [("  HIGH_16(sec, sec, sec)\n", "  HIGH_16(sec, sec, clc)\n")]),
    ("S1 always uses 3 letters", buttons, 6, [("  lda LAST\n", "  lda.l #TOP-3\n")]),
    ("the handler of S1 loads A", buttons, 6, [("irq_handler:\n", "irq_handler:\n  lda.b #0\n")]),
    ("the handler of S1 uses direct page", buttons, 12, [
        ("PRESS1  equ 0x0200 ", "PRESS1  equ 0x00f0 "), ("irq_handler:\n  inc.w PRESS1", "irq_handler:\n  inc PRESS1")]),
]


def main():
    if sys.argv[1:2] in (["-h"], ["--help"]):
        sys.exit(__doc__)
    wanted = " ".join(sys.argv[1:])
    # (text of the line, function, its argument after the demo, change of the program)
    jobs = [("start    the first screen and the clocks", start, (), None),
            ("lengths  random letters, one by one", lengths, (1,), None),
            ("texts    lines with ENTER", texts, (40,), None),
            ("buttons  S1 and S2 at random clocks", buttons, (30,), None)]
    jobs += [("defect   " + name, function, () if number is None else (number,), change) for name, function, number, change in DEFECTS]
    jobs = [job for job in jobs if wanted in job[0]]
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_monitor_tb.WORK = WORK
    run_cpu_tests.SRC = os.path.join(WORK, "cpu")
    run_cpu_tests.prepare_sources()
    # One design for all jobs. Each job gets a copy, because the picture is a file.
    design = run_monitor_tb.monitor_folder("design", run_monitor_tb.DEMO, run_lcd_tb.OLD_PICTURE)
    verilate(design)

    def run(number, function, arguments, change):
        folder = os.path.join(WORK, str(number))
        shutil.copytree(design, folder, ignore=shutil.ignore_patterns("obj", "*.cpp", "*.o"))
        demo = None
        try:
            demo = Demo(folder, change)
            return [], function(demo, *arguments)
        except Wrong as error:
            return [str(error)], ""
        except Exception as error:      # a job that breaks must not stop the others
            return None, "%s: %s" % (type(error).__name__, error)
        finally:
            if demo:
                demo.port.end()

    failures = 0
    with Pool(2) as pool:
        results = [pool.submit(run, n, *job[1:]) for n, job in enumerate(jobs)]
        for (name, _, _, change), result in zip(jobs, results):
            failed, note = result.result()
            # A defect counts only if a comparison found it, not if the run broke.
            good = failed is not None and bool(failed) == bool(change)
            failures += not good
            print("%s %s: %s" % ("PASS" if good else "FAIL", name, ("found: " if change and failed else "") + (
                failed[0] if failed else note)), flush=True)
    print("%d of %d jobs passed" % (len(jobs) - failures, len(jobs)))
    if not failures:
        shutil.rmtree(WORK)
        if not os.listdir(os.path.dirname(WORK)):
            os.rmdir(os.path.dirname(WORK))
    return failures or not jobs


if __name__ == "__main__":
    sys.exit(main())
