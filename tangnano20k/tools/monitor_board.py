#!/usr/bin/env python3
"""Test the CPU monitor on the Tang Nano 20K. No person is needed.

  python monitor_board.py                   all tests
  python monitor_board.py step breaks       only these tests
  python monitor_board.py --load ../build/monitor.fs     load the FPGA first

Each test loads its own small program. At the end the board has the last of them: load the
FPGA again to get the demo back. Needs pyserial and naken_asm, as monitor.py.
"""
import argparse
import os
import random
import sys
import tempfile
import time

import monitor
from monitor import BREAK, CODE, FETCH, HALTED, OFF, WRITE, LinkError, Refused, UserError

START = ".65832\n.org 0x4000\n  nop\n  nop\n"      # each test starts at the breakpoint after this
GO = 0x4002

STEPS = START + """
  lda.b #0x7f
  clc
  adc.b #0x01
  tax
  inx
  txs
  clc
  xce              ; 65816
  rep #0x30
  lda.w #0x1234
  pha
  tax
  inx
  sec
  clv
  .db 0x42, 0xfb   ; 65832, E8 = 1
  rep #0x30
  lda.l #0x89abcdef
  tax
  inx
  phx
  ply
  sty 0x0300
  jsr sub
  stp
sub:
  dey
  rts
"""
# After each step: PC, A, X, Y (only the digits of the present size), S, flags with a large letter = 1.
STEP_TABLE = """
4004 7F       .        .        .    nvMXdIzc
4005 7F       .        .        .    nvMXdIzc
4007 80       .        .        .    NVMXdIzc
4008 80       80       .        .    NVMXdIzc
4009 80       81       .        .    NVMXdIzc
400A 80       81       .        0181 NVMXdIzc
400B 80       81       .        0181 NVMXdIzc
400C 80       81       .        0181 NVMXdIzC
400E .        0081     .        0181 NVmxdIzC
4011 1234     0081     .        0181 nVmxdIzC
4012 1234     0081     .        017F nVmxdIzC
4013 1234     1234     .        017F nVmxdIzC
4014 1234     1235     .        017F nVmxdIzC
4015 1234     1235     .        017F nVmxdIzC
4016 1234     1235     .        017F nvmxdIzC
4018 .        .        .        017F nVmxdIzc
401A .        .        .        017F nVmxdIzc
401F 89ABCDEF .        .        017F NVmxdIzc
4020 89ABCDEF 89ABCDEF .        017F NVmxdIzc
4021 89ABCDEF 89ABCDF0 .        017F NVmxdIzc
4022 89ABCDEF 89ABCDF0 .        017B NVmxdIzc
4023 89ABCDEF 89ABCDF0 89ABCDF0 017F NVmxdIzc
4026 89ABCDEF 89ABCDF0 89ABCDF0 017F NVmxdIzc
402A 89ABCDEF 89ABCDF0 89ABCDF0 017D NVmxdIzc
402B 89ABCDEF 89ABCDF0 89ABCDEF 017D NVmxdIzc
4029 89ABCDEF 89ABCDF0 89ABCDEF 017F NVmxdIzc
"""

LOOP = START + """
  sec
  clv
  .db 0x42, 0xfb   ; 65832, E8 = 1
  rep #0x30
  ldx.l #0
loop:              ; 400D
  inx
  stx 0x0300       ; 400E
  jmp loop         ; 4011
"""
LOOP_START = 0x400D

BRK = START + """
  ldx.b #0xff
  txs
loop:
  inx
  brk
  .db 0
  jmp loop
handler:
  rti
.org 0xfffe
  .dw handler
"""

INTERRUPTS = START + """
  ldx.b #0xff
  txs
  CHANGE_I
loop:              ; 4006
  inx
  jmp loop
irq:               ; 400A
  inc 0x0310
  rti
nmi:               ; 400E
  inc 0x0314
  rti
.org 0xfffa
  .dw nmi, 0, irq
"""
IRQ_HANDLER, NMI_HANDLER = 0x400A, 0x400E

TEXT = START + """
  ldy.b #PAGES
  ldx.b #0
wait:
  lda 0x800d
  and.b #1         ; busy
  bne wait
  stx 0x800b
  inx
  bne wait
  dey
  bne wait
  stp
"""

ECHO = START + """
wait:
  lda 0x800d
  and.b #2         ; a byte is there
  beq wait
  ldx 0x800c
  inx
busy:
  lda 0x800d
  and.b #1
  bne busy
  stx 0x800b
  jmp wait
"""

LONG = START + """
  sec
  clv
  .db 0x42, 0xfb   ; 65832, E8 = 1
  rep #0x30
  ldx.l #0x01ff
  txs
  lda.l #1
  ldy.l #ROUNDS
again:
  sta 0x0340
  asl
  clc
  adc.l #0x01234567
  eor 0x0340
  pha
  plx
  txa
  dey
  bne again
  sta 0x0340
  stp
"""

PAGE_2 = START + """
  lda.b #33
  ldy.b #10        ; 10 lines of 78 characters
line:
  ldx.b #78
send:
  sta 0x800b       ; serial port
  jsr next
wait:
  lda 0x800d
  and.b #1
  bne wait
  lda 0x0300
  dex
  bne send
  dey
  bne line
  lda.b #0x7c      ; clear the text LCD
  jsr send_lcd
  lda.b #0x2d
  jsr send_lcd
  lda.b #33
  ldx.b #80
lcd:
  jsr send_lcd
  jsr next
  dex
  bne lcd
  stp
next:              ; 33 to 122, again and again
  inc
  cmp.b #123
  bne next_end
  lda.b #33
next_end:
  sta 0x0300
  rts
send_lcd:
  pha
  sta 0x800e       ; SPI port 1
  lda.b #0
  sta 0x8011
  lda.b #2
  sta 0x8010
wait_lcd:
  lda 0x8010
  and.b #1
  bne wait_lcd
  lda.b #1
  sta 0x8011
  pla
  rts
"""

# The loop at write_code is a copy of the one in the rotozoomer demo, at the same address: it
# writes 4 bytes at 3 places in each of 96 parts of 31 bytes. The time between the accesses and
# the addresses of the program can be important.
NEIGHBORS = START + """
  sec
  clv
  .db 0x42, 0xfb   ; 65832, E8 = 1
  rep #0x30
again:
  lda.l #0x00020000
  sta 0x3c
  stz 0x4c
  stz 0x50
  stz 0x64
  ldx.l #0
  txy
  jmp write_code
.org 0xdf46
write_code:
  tya
  sta 0x0403,x
  clc
  adc 0x50
  tay
  lda 0x64
  sta 0x040f,x
  clc
  adc 0x4c
  sta 0x64
  lda 0x3c
  sta 0x0418,x
  txa
  clc
  adc.l #31
  tax
  cpx.l #31*96
  bne write_code
  inc 0x20
  jmp again
"""
PART = bytes.fromhex("98186900000000386a4a85118a186900000000 8510b213 0900000200 8d0180")
# The second port of the memory stays at the address after a read. At 0024, a RAM with the wrong
# write mode changed 0E24 on the board (docs/fpga-memory.md). Without reads it stays at 0000: then
# 0C00 has the same low 9 bits. The other places are like 0E24: the byte before the last 4 written
# bytes of a part, with address bits 10 and 9 changed.
STAYS = [0x0024, 0x0000] + [(0x0417 + 31 * n ^ 0x0600) & 0x07FF for n in (35, 47, 59, 71, 77, 85, 95)]

SECOND_START = START + "here:\n  jmp here\n.org 0xc000\n  nop\nthere:\n  jmp there\n"


class Failed(Exception):
    pass


def check(good, text):
    if not good:
        raise Failed(text)


def assemble(text):
    with tempfile.TemporaryDirectory() as folder:
        path = os.path.join(folder, "test.asm")
        with open(path, "w") as fp:
            fp.write(text)
        return monitor.assemble(path)


class Board:
    """The link and what all tests need."""
    PAGES = 16                  # of 256 bytes in the text test
    ROUNDS = 1000000            # of LONG
    STOPS = 60
    PLACES = len(STAYS)         # of the neighbors test
    PICTURE = 0.1               # seconds until the screen shows a change

    def __init__(self, port, sleep=time.sleep):
        self.text = b""
        self.sleep = sleep
        self.link = monitor.Link(port, self.receive, sleep)

    def receive(self, data):
        self.text += data

    def begin(self, text):
        """Load a program and stop at GO, with full speed and no other breakpoint."""
        link = self.link
        memory = assemble(text)
        link.stop()
        for slot in range(3):
            link.breakpoint(slot, OFF)
        link.breakpoint(3, CODE, GO)
        link.opcode(0, False)
        link.switches(0)
        link.speed(5)
        monitor.load(link, memory)
        for _ in range(300):
            state = link.state()
            if not state.running:
                if state.cpu == FETCH and state.address == GO:
                    link.breakpoint(3, OFF)
                    self.text = b""
                    return
                link.run()
            self.sleep(0.01)
        raise Failed("the program does not come to its start: " + state.line())

    def wait(self, good, seconds=5.0):
        """Wait until good(state)."""
        state = self.link.state()
        for _ in range(int(seconds * 100)):
            if good(state):
                return state
            self.sleep(0.01)
            state = self.link.state()
        raise Failed("no end after %g s: %s" % (seconds, state.line()))

    def stopped(self):
        return self.wait(lambda s: not s.running and s.cpu == FETCH)

    def step(self, count=1):
        self.link.step(count)
        return self.stopped()


def link_test(board):
    """commands with errors do not hang the link"""
    link = board.link
    refused = 0
    for bad in (b"z", b"\0", b"\xff", b"V\6", b"P\2", b"U\2", b"X\2", b"F\x08", b"S\0\0\0\0", b"S\0\0\0\1",
                b"B\4\1\0\0\0", b"B\0\3\0\0\0", b"O\0\2", b"A\2\0\0\0"):
        try:
            link.command(bad)
            raise Failed("the link accepts %r" % bad)
        except Refused:
            refused += 1
    for part in (b"S\1", b"B\0\1\2", b"W\0\2", b"W\0\2\4\0\1", b"G\0", b"T"):
        try:
            link.command(part)              # E after 100 ms
            raise Failed("the link accepts the part %r" % part)
        except Refused:
            refused += 1
    link.state()
    return "%d wrong commands" % refused


def memory_test(board):
    """write and read all of the memory, and nothing else"""
    link, rng = board.link, random.Random(1)
    link.stop()
    total = 0
    areas = [(low, min(high, 0x2000) if low == 0 else high) for low, high in monitor.MEMORY]
    want = {}
    for low, high in areas:
        want[low] = rng.randbytes(high - low)
        link.write(low, want[low])
    for low, high in areas:                 # after all writes: finds two addresses with one byte
        back = link.read(low, high - low)
        bad = [low + i for i in range(high - low) if back[i] != want[low][i]]
        check(not bad, "%d wrong bytes, the first at %04X" % (len(bad), bad[0] if bad else 0))
        total += high - low
    check(link.read(0x2000, 256) == want[0][:256], "0x2000 is not the same RAM as 0x0000")
    for address, count in ((0x7FFF, 2), (0x8000, 1), (0x800C, 1), (0xBFFF, 1), (0xBFFF, 2), (0xFFFF, 2)):
        for command in (lambda: link.write(address, bytes(count)), lambda: link.read(address, count)):
            try:
                command()
                raise Failed("%d bytes at %04X are not refused" % (count, address))
            except Refused:
                pass
    check(link.read(0x7FFF, 1) == want[monitor.MEMORY[1][0]][-1:] or monitor.MEMORY[1][1] != 0x8000, "7FFF changed")
    check(link.read(0xFFFF, 1) == want[monitor.MEMORY[-1][0]][-1:], "FFFF changed")
    return "%d bytes" % total


def neighbors_test(board):
    """a write of the CPU does not change the bytes next to it, while the second port is near"""
    link, pause = board.link, 0.2           # the USB chip of the board needs the pauses
    want = PART * 96
    written = {3 + n for n in range(4)} | {15 + n for n in range(4)} | {24 + n for n in range(4)}
    board.begin(NEIGHBORS)
    passes = 0
    for stay in STAYS[:board.PLACES]:
        link.stop()
        link.write(0x0400, want)
        link.write(0x0020, bytes(4))
        link.run()
        for _ in range(3):
            board.sleep(pause)
            link.read(0x0800 + stay - 4, 4)
        board.sleep(pause)
        link.stop()
        board.sleep(pause)
        back = link.read(0x0400, len(want))
        bad = ["%04X is %02X, not %02X" % (0x0400 + i, back[i], want[i]) for i in range(len(want))
               if i % 31 not in written and back[i] != want[i]]
        check(not bad, "second port at %03X: %d wrong bytes: %s" % (stay, len(bad), ", ".join(bad[:4])))
        board.sleep(pause)
        count = int.from_bytes(link.read(0x0020, 4), "little")
        check(count, "the program does not run")
        passes += count
    return "%d places, %d times 1152 bytes" % (board.PLACES, passes)


def step_test(board):
    """registers and flags after each step"""
    board.begin(STEPS)
    table = [line.split() for line in STEP_TABLE.split("\n") if line]
    for number, (pc, a, x, y, s, flags) in enumerate(table):
        state = board.step()
        for name, want, got in (("A", a, state.a), ("X", x, state.x), ("Y", y, state.y)):
            check(want == "." or got & (1 << 4 * len(want)) - 1 == int(want, 16),
                  "step %d: %s must be %s: %s" % (number + 1, name, want, state.line(True)))
        check(state.address == int(pc, 16) and (s == "." or state.s == int(s, 16))
              and state.line().split()[-1] == flags, "step %d must be %s S %s %s: %s" % (
                  number + 1, pc, s, flags, state.line(True)))
    check(board.link.read(0x0300, 4) == bytes.fromhex("f0cdab89"), "wrong bytes at 0300")
    return "%d steps in 3 modes" % len(table)


def many_test(board):
    """run a number of instructions"""
    board.begin(LOOP)
    before = board.stopped().instructions
    state = board.step(5)
    check(state.address == LOOP_START and state.x == 0, "5 steps: " + state.line())
    state = board.step(3000)
    check(state.address == LOOP_START and state.x == 1000, "3000 steps: " + state.line())
    check(state.instructions - before == 3005, "the counter shows %d" % (state.instructions - before))
    check(state.reason == 10, "wrong reason %d" % state.reason)
    return "3005 instructions"


def breaks_test(board):
    """each kind of breakpoint"""
    link = board.link

    def runs_to(address, reason, x, what):
        link.run()
        state = board.stopped()
        check(state.status == BREAK and state.address == address and state.reason == reason and
              (x is None or state.x == x), "%s: reason %d, %s" % (what, state.reason, state.line()))
        return state

    board.begin(LOOP)
    hits = board.stopped().hits
    for slot in range(4):
        link.breakpoint(slot, CODE, LOOP_START)
        for _ in range(2):
            state = runs_to(LOOP_START, 2 + slot, None, "code")
        link.breakpoint(slot, OFF)
    x = state.x
    link.breakpoint(1, WRITE, 0x0300)
    runs_to(0x4011, 3, x + 1, "write")
    link.breakpoint(1, WRITE, 0x010300)     # another bank
    link.breakpoint(2, CODE, 0x01400E)
    link.breakpoint(0, CODE, 0x4011)
    runs_to(0x4011, 2, x + 2, "24 bits")
    for slot in range(3):
        link.breakpoint(slot, OFF)
    link.opcode(0x8E)                       # STX
    runs_to(0x400E, 6, None, "opcode")
    link.opcode(0x8E, False)
    link.run()
    board.sleep(0.05)
    check(link.state().running, "it stops without a breakpoint")
    link.stop()
    check(board.stopped().hits - hits == 11, "the counter shows %d breaks" % (board.stopped().hits - hits))
    board.begin(BRK)
    link.switches(1)
    runs_to(0x400B, 7, None, "BRK")
    return "code, write, opcode, BRK, 24 bit addresses"


def interrupts_test(board):
    """IRQ and NMI: each comes one time"""
    link = board.link
    counts = lambda: (link.read(0x0310, 1)[0], link.read(0x0314, 1)[0])
    board.begin(INTERRUPTS.replace("CHANGE_I", "cli"))
    link.write(0x0310, bytes(8))
    board.step(4)
    link.irq()
    board.sleep(0.02)
    check(board.step().address == IRQ_HANDLER, "the step after an IRQ does not go to the handler")
    board.step(2)
    link.nmi()
    board.sleep(0.02)
    check(board.step().address == NMI_HANDLER, "the step after an NMI does not go to the handler")
    board.step(2)
    link.run()
    for _ in range(9):
        link.irq()
        board.sleep(0.02)
        link.nmi()
        board.sleep(0.02)
    link.nmi()
    board.sleep(0.02)
    link.switches(2)
    link.irq()
    state = board.stopped()
    check(state.reason == 8 and state.address == IRQ_HANDLER, "IRQ switch: " + state.line())
    link.switches(4)
    link.run()
    link.nmi()
    state = board.stopped()
    check(state.reason == 9 and state.address == NMI_HANDLER, "NMI switch: " + state.line())
    board.step(2)
    check(counts() == (11, 12), "11 IRQ and 12 NMI gave %d and %d" % counts())
    check((state.irqs, state.nmis) == (11, 12), "the counters show %d and %d" % (state.irqs, state.nmis))
    board.begin(INTERRUPTS.replace("CHANGE_I", "sei"))
    link.write(0x0310, bytes(8))
    link.irq()
    link.run()
    board.sleep(0.05)
    link.stop()
    state = board.stopped()
    check(counts()[0] == 0 and state.irqs == 0, "an IRQ comes with I = 1")
    check(state.irq_waits, "the IRQ does not wait")
    return "11 IRQ and 12 NMI, IRQ with I = 1 waits"


def text_test(board):
    """text at 115,200 baud while commands run"""
    link, rng = board.link, random.Random(2)
    board.begin(TEXT.replace("PAGES", str(board.PAGES)))
    image = link.read(0x4000, 256)
    link.run()
    commands = 0
    while len(board.text) < 256 * board.PAGES - 100 and commands < 5000:
        kind = rng.randrange(4)
        if kind == 0:
            link.speed(5)
        elif kind == 1:
            link.state()
        elif kind == 2:
            check(link.read(0x4000, 256) == image, "wrong data from the memory")
        else:
            link.read(0x4000, 1024)
        commands += 1
    board.wait(lambda s: s.cpu == HALTED)
    board.sleep(0.05)
    link.poll()
    check(board.text == bytes(range(256)) * board.PAGES, "%d bytes of %d came, or they are wrong"
          % (len(board.text), 256 * board.PAGES))
    return "%d bytes with %d commands" % (len(board.text), commands)


def typing_test(board):
    """bytes to the program, also while it is stopped"""
    link, rng = board.link, random.Random(3)
    board.begin(ECHO)
    data = rng.randbytes(17)
    for c in data:
        check(link.type(c), "a byte is refused while the CPU is stopped")
        board.sleep(0.001)
    check(not link.type(0), "18 bytes wait: the last one must be refused")
    link.run()
    more = rng.randbytes(60)
    for c in more:
        for _ in range(1000):
            if link.type(c):
                break
        else:
            raise Failed("the program does not read")
    board.sleep(0.1)
    link.poll()
    check(board.text == bytes(c + 1 & 255 for c in data + more), "%d of %d bytes came back, or they are wrong"
          % (len(board.text), len(data + more)))
    return "%d bytes and back" % len(data + more)


def reset_test(board):
    """start at 0x4000 and 0xC000, and the settings of page, window and buttons"""
    link = board.link
    board.begin(SECOND_START)
    link.reset(0xC000)
    link.run()
    board.sleep(0.02)
    link.stop()
    check(board.stopped().address == 0xC001, "wrong start: " + board.stopped().line())
    link.reset(0x4000)
    link.run()
    board.sleep(0.02)
    link.stop()
    check(board.stopped().address == GO, "wrong start: " + board.stopped().line())
    for on in (1, 0):
        link.page(on)
        link.window(0x4000 if on else None)
        link.buttons(on)
        state = link.state()
        check((state.page, state.window_set, state.mode_system) == (on, on, on), "a setting does not change")
    return "both starts, 3 settings"


def speed_test(board):
    """instructions in a second"""
    link, result = board.link, []
    board.begin(LOOP)
    for number, want in ((2, 5), (3, 10), (4, 50)):
        link.speed(number)
        link.run()
        first = link.state().instructions
        board.sleep(1)
        got = link.state().instructions - first
        link.stop()
        result.append(got)
        check(abs(got - want) <= 1 + want // 10, "speed %d: %d in a second, not %d" % (number, got, want))
    link.speed(5)
    return "%d, %d and %d" % tuple(result)


def screen_test(board):
    """the text on the screen has the registers"""
    link = board.link
    board.begin(LOOP)
    state = board.step(1000)
    board.sleep(board.PICTURE)
    screen = link.screen()
    if screen is None:
        return "not tested: the design has no copy of the screen"
    lines, _ = screen
    check("W65C832 MONITOR" in lines[0], "no title: %r" % lines[0])
    text = " \n".join(lines)
    for want in (r"\bA +%08X " % state.a, r"\bX +%08X " % state.x, r"\bY +%08X " % state.y, r"\bPC +%04X " % state.pc):
        check(monitor.re.search(want, text, monitor.re.I), "not on the screen: " + want)
    return "title, A, X, Y, PC"


def page_test(board):
    """page 2 has the text of the program and the text LCD. The PC reads it 40 times"""
    link = board.link
    board.begin(PAGE_2)
    link.run()
    link.page(1)
    wrong = 0
    try:
        board.wait(lambda s: s.cpu == HALTED)
        link.stop()                         # now each picture of the screen is written again
        board.sleep(board.PICTURE)
        # A read finds a fault of the painter only if both use the same line at the same time.
        # 5 reads were not always enough.
        for _ in range(40):
            screen = link.screen()
            if screen is None:
                return "not tested: the design has no copy of the screen"
            lines = screen[0]
            check("PAGE 2" in lines[0], "it is not page 2: %r" % lines[0])
            text = lambda first, count: "".join(chr(33 + n % 90) for n in range(first, first + count))
            wants = [(3 + n, 1, text(78 * (n + 1), 78)) for n in range(9)] + [(14 + n, 2, text(20 * n, 20)) for n in range(4)]
            wrong += sum(a != b for row, column, want in wants for a, b in zip(want, lines[row][column:]))
    finally:
        link.page(0)
    check(not wrong, "%d of 31280 characters wrong" % wrong)
    return "9 lines of text, 4 lines of the LCD"


def yellow_test(board):
    """after a stop from full speed, yellow is what the last instruction changed"""
    link = board.link
    board.begin(LOOP)
    link.window(0x0300)
    try:
        # After INX, X is new. After STX, only the memory is new. PC is always new.
        for address, x_new, byte_new in ((LOOP_START + 1, True, False), (0x4011, False, True)):
            link.breakpoint(0, CODE, address)
            for _ in range(2):
                link.run()
                board.stopped()
                board.sleep(board.PICTURE)
                screen = link.screen()
                if screen is None:
                    return "not tested: the design has no copy of the screen"
                yellow = lambda row, column: screen[1][row * 80 + column] == 0x0E     # places: layout.py
                found = [yellow(3, 13), yellow(4, 13), yellow(8, 13), yellow(16, 57)]
                check(found == [False, x_new, True, byte_new], "at %04X yellow is: A %d, X %d, PC %d, byte at 0300 %d"
                      % (address, *found))
    finally:
        link.window(None)
        link.breakpoint(0, OFF)
    return "registers and memory at 2 breakpoints"


def stops_test(board):
    """a long program with random stops and steps gives the right result"""
    link, rng = board.link, random.Random(4)
    a = 1
    for _ in range(board.ROUNDS):
        a = ((a << 1) + 0x01234567 ^ a) & 0xFFFFFFFF
    board.begin(LONG.replace("ROUNDS", str(board.ROUNDS)))
    link.run()
    inside = 0
    for _ in range(board.STOPS):
        board.sleep(rng.random() * 0.02)
        link.stop()
        if link.state().cpu == HALTED:
            break
        for _ in range(rng.randrange(4)):
            link.step(rng.randrange(1, 50))
        link.read(0x4000, 64)
        inside += 1
        link.run()
    board.wait(lambda s: s.cpu == HALTED, 30)
    got = int.from_bytes(link.read(0x0340, 4), "little")
    check(got == a, "the result is %08X, not %08X" % (got, a))
    check(inside > board.STOPS // 4, "only %d stops inside the program" % inside)
    return "%d rounds, %d stops" % (board.ROUNDS, inside)


TESTS = {name[:-5]: test for name, test in list(globals().items()) if name.endswith("_test")}


def run(board, names=()):
    """-> list of the tests that failed."""
    failed = []
    for name in names or TESTS:
        try:
            text, word = TESTS[name](board), "PASS"
        except Failed as error:
            text, word = str(error), "FAIL"
        except LinkError as error:
            text, word = "link: %s" % error, "FAIL"
            board.link.connect()
        if word == "FAIL":
            failed.append(name)
        print("%-10s %s: %s: %s" % (name, word, TESTS[name].__doc__, text), flush=True)
    return failed


def main():
    parser = argparse.ArgumentParser(description="Test the CPU monitor on the Tang Nano 20K.")
    parser.add_argument("tests", nargs="*", help=" ".join(TESTS))
    parser.add_argument("--port")
    parser.add_argument("--load", metavar="FILE", help="bitstream to load first")
    options = parser.parse_args()
    if set(options.tests) - set(TESTS):
        parser.error("the tests are: " + " ".join(TESTS))
    try:
        port = monitor.open_port(options.port)      # first the clear errors: no board, no pyserial
        if options.load:
            port.close()
            import board as loader                  # tools/board.py
            loader.load(options.load)
            time.sleep(1)
            port = monitor.open_port(options.port)
        try:
            failed = run(Board(port), options.tests)
        finally:
            port.close()
    except UserError as error:
        sys.exit(str(error))
    except OSError:
        sys.exit("The board is gone. Connect the USB cable and start again.")
    print("%d of %d tests passed" % (len(options.tests or TESTS) - len(failed), len(options.tests or TESTS)))
    return len(failed)


if __name__ == "__main__":
    sys.exit(main())
