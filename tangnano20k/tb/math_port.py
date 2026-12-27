"""Reference model of the bus port of the math unit, for run_math_tb.py. It knows the clocks.

  unit = Unit(library)              512 words: the program memory after the start
  unit.read(0x9)                    accesses, one after the other. gap: free clocks before
  unit.write(0xA, 5, gap=3)
  unit.reset()
  unit.records                      for tb_math_unit.v: each access with its clocks and its byte
  unit.irqs                         the clocks in which irq must change

It was written from the plan (section 1, registers, start, done and interrupt) and from the rules
in the header of src/math_unit.v. math_model.py says what a program does.

Clock numbers: an access starts in clock T. It has its effect in clock S: S = T if it does not wait,
or the third clock after the last clock of the program. The effect can be seen from S + 1 on.
A value None is not known: the rules do not say what it is. It is not compared.
"""
import math_model

DATA, STATUS, CONTROL, REG, START, START_LIB, AUTO_PC, PROGRAM, PADDR, ID = 0, 4, 8, 9, 10, 11, 12, 13, 14, 15
BUSY, DONE, OVERFLOW, ERROR, FLAG = 0x80, 0x40, 4, 2, 1
AUTO, LIBRARY_PAGE, IRQ_ON = 0x80, 0x40, 0x20


class Unit:
    def __init__(self, library, limit=math_model.TIME_LIMIT):
        self.words, self.limit = list(library), limit
        self.registers = [0] * 32
        self.low = [0, 0, 0]
        self.first = self.end = None        # clocks of the program: the start is in clock first
        self.free = 0                       # the first clock in which an access does not wait
        self.last = 1                       # the last clock that is used
        self.records, self.irqs, self.irq = [], [], 0
        self._zero()

    def _zero(self):
        self.control = self.auto_pc = self.wp = self.rp = self.place = 0
        self.done = self.overflow = self.error = self.flag = 0

    # ---- the program ----

    def _run(self, clocks):
        """The program after this number of clocks, without a time limit of its own."""
        return math_model.run(self.words, self.start, self.registers, clocks + 1)

    def _take(self, clock):
        """Registers and FLAG after the clock in which something ended the program."""
        now, more = self._run(clock - self.first), self._run(clock - self.first + 2)
        # LDC has its effect 2 clocks before its end.
        self.registers = [x if x == y else None for x, y in zip(now.registers, more.registers)]
        self.flag = now.flag
        if now.rp is not None and not now.error:
            self.rp = now.rp

    def _overflow(self, before):
        """OVERFLOW in the clock `before`, or None."""
        seen = self._run(before - 1 - self.first).overflow
        if self.cleared and seen:           # is there one more after the CPU has cleared it?
            old = self._run(self.cleared - 1 - self.first).overflow
            return None if old else 1
        return seen or self.overflow

    def settle(self, clock):
        """The state at the start of this clock."""
        if self.first is None or self.end >= clock:
            return
        result, over = self.result, self._overflow(self.end + 1)
        self.registers, self.flag, self.overflow = list(result.registers), result.flag, over
        if result.error and result.clocks >= self.limit:
            # The operation that the time limit cuts can have an effect or not. LDC: see _take
            more = self._run(self.end - self.first + 2)
            self.registers = [x if x == y else None for x, y in zip(self.registers, more.registers)]
            self.flag = self.flag if self.flag == more.flag else None
            self.overflow = self.overflow if result.overflow == more.overflow else None
            self.rp = self.rp if more.error else None
        elif result.rp is not None:
            self.rp = result.rp
        self.error |= result.error
        self.done = 1
        self.first = None
        self._irq(self.end + 1)

    def _begin(self, clock, start):
        assert None not in self.registers, "a program needs known registers"
        self.start, self.first, self.cleared = start, clock, 0
        self.result = math_model.run(self.words, start, self.registers, self.limit)
        self.end = clock + self.result.clocks
        self.free = self.end + 3
        self.done = self.flag = 0

    def _irq(self, clock):
        """irq from this clock on."""
        level = int(self.done and self.control & IRQ_ON != 0)
        if level != self.irq:
            self.irq = level
            self.irqs.append(clock)

    # ---- accesses ----

    def _byte(self, address, clock):
        """What a read gives, and which of its bits are known."""
        if 4 <= address < 8:
            if self.first is not None:
                now, over = self._run(clock - 1 - self.first), self._overflow(clock)
                bits = [(BUSY, 1), (DONE, 0), (OVERFLOW, over), (ERROR, self.error), (FLAG, now.flag)]
            else:
                bits = [(BUSY, 0), (DONE, self.done), (OVERFLOW, self.overflow), (ERROR, self.error), (FLAG, self.flag)]
            return (sum(bit for bit, value in bits if value),
                    0x38 | sum(bit for bit, value in bits if value is not None))
        if address < 4:
            value = None if self.rp is None else self.registers[self.rp]
            return (0, 0) if value is None else (value >> 8 * address & 255, 255)
        if address == REG:
            return self.wp, 255
        if address == PROGRAM:
            word = self.words[(self.control >> 6 & 1) << 8 | self.place >> 2]
            return word >> 8 * (self.place & 3) & 255, 255
        if address in (CONTROL, AUTO_PC, ID):
            return {CONTROL: self.control, AUTO_PC: self.auto_pc, ID: 0x31}[address], 255
        return 0, 0                         # START, START_LIB, PADDR: a read has no meaning

    def _effect(self, clock, write, address, data):
        if address == ID or 4 < address < 8:
            return
        if not write:
            if address == 3 and self.rp is not None:
                self.rp = self.rp + 1 & 31
            elif address == PROGRAM:
                self.place = self.place + 1 & 1023
        elif address == STATUS:
            running = self.first is not None
            if data & BUSY:
                if running:
                    self.overflow = self._overflow(clock)
                    self._take(clock)
                    self.first, self.free = None, clock + 3
                self.done, running = 0, False
            if data & DONE:
                self.done = 0
            if data & OVERFLOW:
                self.overflow = 0
                if running:
                    self.cleared = clock
            if data & ERROR:
                self.error = 0
        elif address < 3:
            self.low[address] = data
        elif address == 3:
            self.registers[self.wp] = data << 24 | self.low[2] << 16 | self.low[1] << 8 | self.low[0]
            if self.control & AUTO and self.wp == self.control & 31:
                self.wp = 0
                self._begin(clock, (self.control & LIBRARY_PAGE) << 2 | self.auto_pc)
            else:
                self.wp = self.wp + 1 & 31
        elif address == CONTROL:
            self.control = data
        elif address == REG:
            self.wp = self.rp = data & 31
        elif address in (START, START_LIB):
            self._begin(clock, (address & 1) << 8 | data)
        elif address == AUTO_PC:
            self.auto_pc = data
        elif address == PADDR:
            self.place = data << 2
        elif address == PROGRAM:
            byte = self.place & 3
            if byte < 3:
                self.low[byte] = data
            if byte & 1:
                half = data << 8 | self.low[byte - 1]
                old = self.words[self.place >> 2]
                self.words[self.place >> 2] = old & 0xFFFF | half << 16 if byte == 3 else old & 0xFFFF0000 | half
            self.place = self.place + 1 & 1023
        self._irq(clock + 1)

    def access(self, write, address, data=0, gap=1, more=0, cut=0, at=None):
        """One access. gap: clocks without an access before it. at: starts in this clock, if it can.
        more: it stays on for more clocks. cut: it ends after this number of clocks."""
        begin = max(self.last + 1 + gap, at or 0)
        effect = begin if 4 <= address < 8 or address == ID else max(begin, self.free)
        ready = begin + 1 + (effect - begin) // 2 * 2       # the CPU looks at halt in each second clock
        if cut and effect >= begin + cut:
            self.records.append((2, begin, write << 12 | address << 8 | data, 0, 0, 0, cut))
            self.last = begin + cut - 1
            return 0
        self.settle(effect)
        value, known = (0, 0) if write or cut else self._byte(address, effect)
        self.records.append((2, begin, write << 12 | address << 8 | data, ready - begin + 1, more, known << 8 | value & known, cut))
        self._effect(effect, write, address, data)
        self.last = begin + cut - 1 if cut else ready + more
        return value

    def read(self, address, **when):
        return self.access(0, address, **when)

    def write(self, address, data, **when):
        self.access(1, address, data, **when)

    def reset(self, clocks=1, gap=1, at=None):
        begin = max(self.last + 1 + gap, at or 0)
        self.settle(begin)
        if self.first is not None:
            self._take(begin)
            self.first, self.free = None, begin + 3
        self.records.append((3, begin, clocks))
        self._zero()
        self.last = begin + clocks - 1
        self._irq(begin + 1)

    # ---- as a program of the CPU does it ----

    def number(self, value, **when):
        """One number to register WP."""
        for n in range(4):
            self.write(DATA + n, value >> 8 * n & 255, **when)

    def load(self, address, words):
        self.write(PADDR, address)
        for word in words:
            for n in range(4):
                self.write(PROGRAM, word >> 8 * n & 255)

    def repair(self, value, place=None):
        """After STOP, reset or the time limit some registers are not known, but a program needs all of
        them. This writes a number to them. place: the new WP, also if nothing was to do."""
        if self.first is not None and self.result.error:
            self.read(REG)                  # it waits for the end
        if None in self.registers or self.rp is None:
            control, place = self.control, self.wp if place is None else place
            self.write(CONTROL, control & 0x7F)
            for n in range(32):
                if self.registers[n] is None:
                    self.write(REG, n)
                    self.number(value)
            self.write(REG, place)
            self.write(CONTROL, control)
        elif place is not None:
            self.write(REG, place)

    def compare(self, registers=range(32)):
        """Read all that the CPU can see."""
        self.read(STATUS)
        self.read(REG)
        for byte in range(4):               # register RP
            self.read(DATA + byte)
        self.read(CONTROL)
        self.read(AUTO_PC)
        for n in registers:
            self.write(REG, n)
            for byte in range(4):
                self.read(DATA + byte)
