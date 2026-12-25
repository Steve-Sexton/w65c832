#!/usr/bin/env python3
"""Control the CPU monitor on the Tang Nano 20K from the PC, with one key for each action.

  python monitor.py                    connect and show the keys
  python monitor.py program.asm        the same, but first load and run this program
  python monitor.py --port COM5        if there is more than one board
  python monitor.py --include FOLDER   a folder with .inc files. Or set NAKEN_INCLUDE

The FPGA must have the monitor design: python tools/board.py load build/monitor.fs
Needs pyserial. A program needs naken_asm on the PATH, or set NAKEN_ASM.
The protocol is in rtl/monitor_link.v. Class Link is also for monitor_board.py.
"""
import argparse
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time

KEYS = """\
 SPACE run or stop      1  IRQ                B  breakpoints
 S     one step         2  NMI                M  memory address
 N     many steps       R  reset              P  next page
 + -   speed            T  type to program    U  use of the buttons
 L     load a program   ?  show the keys      Q  quit"""

BAUD = 1000000
VERSION = 1
BLOCK = 2048                    # the longest read of the link
SPEEDS = ["1 per second", "2 per second", "5 per second", "10 per second", "50 per second", "full speed"]
RUN, SLOW, STEP, BREAK = range(4)
REASONS = {1: "key", 2: "breakpoint 1", 3: "breakpoint 2", 4: "breakpoint 3", 5: "breakpoint 4",
           6: "opcode", 7: "BRK or COP", 8: "IRQ", 9: "NMI", 10: "all steps done"}
OFF, CODE, WRITE = range(3)
# Where a program can be: RAM (the second 8 KB are the same memory as the first), program, program.
MEMORY = [(0x0000, 0x4000), (0x4000, 0x8000), (0xC000, 0x10000)]
FETCH, DECODE, ERROR, HALTED = 2, 4, 62, 63         # states of the core
ENDED = {HALTED: "The program ended with STP. R = reset.",
         ERROR: "The CPU found an unknown instruction. R = reset."}


PROJECT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
LCD_FILE = """\
%s needs the file %s. It is not in this project.
It is in the folder "include" of naken_asm (https://github.com/mikeakohn/naken_asm).
Tell this tool the folder, for example:  --include C:\\naken_asm\\include
or set the variable NAKEN_INCLUDE. test/winbond_lcd.asm draws the same and does not need it."""


class UserError(Exception):
    """A normal error: the text tells the user what to do."""


class LinkError(Exception):
    """No answer or a wrong one."""


class Refused(LinkError):
    """The answer E."""


# ---- The link ----

class State:
    """The answer of command Q, 64 bytes. After a stop, status shows a running CPU until the
    present instruction is complete. status is the first byte, so the registers of a stopped CPU
    are from after the stop. rtl/monitor_system.v has the same order."""
    FORMAT = "<BBB IIIHHHBBH B12sHB 3s5s5s3s3s3s B"
    SIZE = 64

    def __init__(self, data):
        (self.status, self.reason, self.speed,
         self.a, self.x, self.y, self.s, self.d, self.pc, self.pbr, self.dbr, flags,
         types, addresses, self.opcode, self.switches, *counters, bits) = struct.unpack(State.FORMAT.replace(" ", ""), data)
        self.flags = flags & 0x3FF          # E16 E8 N V M X D I Z C
        self.cpu = flags >> 10              # the state of the core
        self.breakpoints = [(types >> 2 * n & 3, int.from_bytes(addresses[3 * n:3 * n + 3], "little"))
                            for n in range(4)]
        # Decimal counters, 4 bits for each digit.
        (self.hits, self.instructions, self.clocks, self.irqs, self.nmis, self.breaks) = (
            int(c[::-1].hex()) for c in counters)
        (self.irq_waits, self.s1, self.s2, self.page, self.window_set, self.mode_system,
         self.program_select) = (bits >> n & 1 for n in range(7))

    @property
    def running(self):
        return self.status in (RUN, SLOW)

    @property
    def address(self):
        return self.pbr << 16 | self.pc

    def line(self, stack=False):
        letters = "".join(n if self.flags >> 7 - i & 1 else n.lower() for i, n in enumerate("NVMXDIZC"))
        return "%02X:%04X  A %08X  X %08X  Y %08X  %s%s" % (
            self.pbr, self.pc, self.a, self.x, self.y, "S %04X  " % self.s if stack else "", letters)


class Link:
    """The protocol. port: like serial.Serial, with a timeout for read. text gets each byte
    that the program sends."""
    QUIET = 0.15                # longer than TIMEOUT in monitor_link.v

    def __init__(self, port, text=lambda data: None, sleep=time.sleep):
        self.port, self.text, self.sleep = port, text, sleep
        self.data = b""         # received, not used yet
        self.version = 0
        self.connect()

    def connect(self):
        """Find the start of an answer, also when a tool stopped before in the middle of a
        command and while the program sends text."""
        for _ in range(3):
            self.sleep(self.QUIET)
            for _ in range(100):        # a program can send all the time
                waiting = self.port.in_waiting
                if waiting:
                    self.port.read(waiting)
                if waiting < 64:
                    break
            self.port.write(b"?")
            data = b""
            while len(data) < 8192:
                more = self.port.read(max(1, self.port.in_waiting))
                if not more:
                    break
                data += more
                found = self._version(data, 0) or self._version(data, 1)
                if found:
                    self.version, end = found
                    self.data = data[end:]
                    if self.version & 15 != VERSION:
                        raise UserError("The monitor on the board has another version. Build and load it again.")
                    return
        raise UserError("The board does not run the monitor. Load it first:\n"
                        "  python tools/board.py load build/monitor.fs")

    @staticmethod
    def _version(data, at):
        """The version and the end of its answer. at = 1: data starts in the middle of a text pair."""
        while at < len(data):
            letter = data[at:at + 1]
            if letter == b"t":
                at += 2
            elif letter in (b"K", b"E"):
                at += 1
            elif data[at:at + 2] == b"DM" and len(data) > at + 2:
                return data[at + 2], at + 3
            else:
                return None
        return None

    def _more(self):
        data = self.port.read(max(1, self.port.in_waiting))
        if not data:
            raise LinkError("no answer")
        self.data += data

    def _text(self, wait):
        """Take the text pairs at the start of the data. wait: until something else comes."""
        text, count = bytearray(), 0
        try:
            while True:
                while len(self.data) < 2 and (wait and not self.data or self.data == b"t"):
                    self._more()
                if self.data[:1] != b"t":
                    return
                end = 0
                while self.data[end:end + 1] == b"t" and end + 1 < len(self.data):
                    text.append(self.data[end + 1])
                    end += 2
                self.data = self.data[end:]
                count += end
                if wait and count > 100000:
                    raise LinkError("no answer in the text")
        finally:
            if text:
                self.text(bytes(text))

    def poll(self):
        """Take the text that came since the last call."""
        if self.port.in_waiting:
            self.data += self.port.read(self.port.in_waiting)
        self._text(False)
        if self.data:
            wrong, self.data = self.data, b""
            raise LinkError("unexpected data %r" % wrong[:8])

    def command(self, data, count=0):
        """Send a command and return the count bytes after D."""
        self.poll()
        self.port.write(data)
        self._text(True)
        first, self.data = self.data[:1], self.data[1:]
        if first == b"E":
            raise Refused("the board refused the command %r" % data[:1])
        if first != (b"D" if count or data in (b"C", b"G") else b"K"):
            raise LinkError("wrong answer %r" % first)
        while len(self.data) < count:
            self._more()
        answer, self.data = self.data[:count], self.data[count:]
        return answer

    def state(self):
        data = self.command(b"Q", State.SIZE)
        try:
            return State(data)
        except ValueError:
            raise LinkError("a counter is not decimal") from None

    def stop(self):
        self.command(b"H")

    def run(self):
        self.command(b"R")

    def step(self, count=1):
        self.command(struct.pack("<cI", b"S", count))

    def speed(self, number):
        self.command(b"V" + bytes([number]))

    def breakpoint(self, slot, kind, address=0):
        """slot 0 to 3, kind OFF, CODE or WRITE."""
        self.command(b"B" + bytes([slot, kind]) + address.to_bytes(3, "little"))

    def opcode(self, value, on=True):
        self.command(b"O" + bytes([value, on]))

    def switches(self, bits):
        """Stop at: 1 BRK and COP, 2 IRQ, 4 NMI."""
        self.command(b"F" + bytes([bits]))

    def window(self, address=None):
        """None: the memory window follows D."""
        self.command(b"A" + bytes([address is not None]) + (address or 0).to_bytes(3, "little"))

    def page(self, number):
        self.command(b"P" + bytes([number]))

    def buttons(self, system):
        self.command(b"U" + bytes([system]))

    def reset(self, start=0x4000):
        self.command(b"X" + bytes([start == 0x4000]))

    def irq(self):
        self.command(b"1")

    def nmi(self):
        self.command(b"2")

    def type(self, value):
        """False: 16 bytes wait already."""
        try:
            self.command(b"T" + bytes([value]))
            return True
        except Refused:
            return False

    def write(self, address, data):
        for i in range(0, len(data), BLOCK):
            part = data[i:i + BLOCK]
            self.command(struct.pack("<cHH", b"W", address + i, len(part)) + part)

    def read(self, address, count):
        return b"".join(self.command(struct.pack("<cHH", b"G", address + i, min(BLOCK, count - i)),
                                     min(BLOCK, count - i)) for i in range(0, count, BLOCK))

    def screen(self):
        """The 30 lines of text and the 2400 colors, or None if the design has no copy of them."""
        if not self.version & 16:       # see monitor_link.v
            return None
        data = self.command(b"C", 4800)
        return [data[i:i + 80].decode("latin-1") for i in range(0, 2400, 80)], data[2400:]

    def close(self):
        self.port.close()


def find_port():
    import serial.tools.list_ports
    ports = [p.device for p in serial.tools.list_ports.comports() if p.vid == 0x0403 and p.pid == 0x6010]
    if not ports:
        raise UserError("No board found. Connect the USB cable.")
    if len(ports) > 1:
        raise UserError("More than one board found. Use --port with one of: " + ", ".join(ports))
    return ports[0]


def open_port(name=None):
    try:
        import serial
    except ImportError:
        raise UserError("pyserial is missing. Run:  python -m pip install pyserial") from None
    name = name or find_port()
    try:
        port = serial.Serial(name, BAUD, timeout=1, write_timeout=2)
        if hasattr(port, "set_buffer_size"):    # Windows: room for the text while naken_asm runs
            port.set_buffer_size(rx_size=1 << 18)
        return port
    except OSError as error:
        if "PermissionError" in str(error) or "denied" in str(error):
            raise UserError("%s is in use. Close the other program that uses the board." % name) from None
        raise UserError("%s does not open. Is the USB cable connected?" % name) from None


# ---- Programs ----

def read_hex(text):
    """Intel hex -> {address: byte}."""
    memory, high = {}, 0
    for line in text.split():
        record = bytes.fromhex(line[1:])
        count, kind, data = record[0], record[3], record[4:-1]
        if kind == 0:
            start = high + (record[1] << 8 | record[2])
            memory.update((start + i, data[i]) for i in range(count))
        elif kind == 2:
            high = int.from_bytes(data, "big") << 4
        elif kind == 4:
            high = int.from_bytes(data, "big") << 16
    return memory


def assemble(path, includes=()):
    """Assemble a file with naken_asm -> {address: byte}. Include files can be next to it, in
    the folder of this project, or in the folders includes."""
    path = os.path.abspath(path)
    if not os.path.isfile(path):
        raise UserError("File not found: " + path)
    naken = os.environ.get("NAKEN_ASM") or shutil.which("naken_asm")
    if not naken:
        raise UserError("naken_asm not found. Put it on the PATH or set NAKEN_ASM.")
    includes = [os.path.dirname(path), PROJECT, *includes, *filter(None, [os.environ.get("NAKEN_INCLUDE")])]
    with tempfile.TemporaryDirectory() as folder:
        out = os.path.join(folder, "program.hex")
        try:
            result = subprocess.run([naken, *("-I" + name for name in includes), "-q", "-type", "hex", "-o", out, os.path.basename(path)],
                                    cwd=os.path.dirname(path), capture_output=True, text=True, errors="replace")
        except OSError:
            raise UserError("naken_asm does not start: %s. Check NAKEN_ASM." % naken) from None
        text = result.stdout + result.stderr
        missing = re.search(r"include file '(.*?)'", text)
        if missing and missing[1].startswith("lcd/"):
            raise UserError(LCD_FILE % (os.path.basename(path), missing[1]))
        errors = [x.strip() for x in text.splitlines() if re.search("error|cannot", x, re.I) and "**" not in x]
        if result.returncode or errors or not os.path.exists(out):
            raise UserError("%s: %s" % (os.path.basename(path), errors[0] if errors else "naken_asm failed"))
        with open(out) as fp:
            memory = read_hex(fp.read())
    check_addresses(memory, os.path.basename(path))
    return memory


def check_addresses(memory, name="program"):
    """Raise UserError if the monitor cannot load the program."""
    if not memory:
        raise UserError("%s has no code." % name)
    for address in sorted(memory):
        if 0x8000 <= address < 0xC000:
            raise UserError("%s has code or data at %04X. 8000 to BFFF is for the I/O registers." % (name, address))
        if address > 0xFFFF:
            raise UserError("%s has code or data at %06X. That is on the SD card. The monitor cannot load it."
                            % (name, address))
        if 0x2000 <= address < 0x4000 and address - 0x2000 in memory:
            raise UserError("%s has data at %04X and at %04X. That is the same RAM." % (name, address - 0x2000, address))
    if 0x4000 not in memory and 0xC000 not in memory:
        raise UserError("%s must start at 4000 or C000 (.org 0x4000)." % name)


def load(link, memory):
    """Stop, write, read back, compare, reset. -> start address. The CPU is stopped or runs as
    the design does it after a reset."""
    link.stop()
    for low, high in MEMORY:
        used = [a for a in memory if low <= a < high]
        if low == 0x0000:               # only the bytes of the program, in blocks without holes
            blocks = []
            for a in sorted(used):
                if blocks and a == blocks[-1][0] + len(blocks[-1][1]):
                    blocks[-1][1].append(memory[a])
                else:
                    blocks.append((a, bytearray([memory[a]])))
        else:                           # all of it: nothing stays from the program before
            blocks = [(low, bytearray(memory.get(a, 0) for a in range(low, high)))]
        for address, data in blocks:
            link.write(address, bytes(data))
        for address, data in blocks:
            back = link.read(address, len(data))
            if back != data:
                bad = next(i for i in range(len(data)) if back[i] != data[i])
                raise UserError("Load error at %04X: wrote %02X, read %02X. Try again."
                                % (address + bad, data[bad], back[bad]))
    start = 0x4000 if 0x4000 in memory else 0xC000
    link.reset(start)
    return start


def run_from_reset(link, sleep=time.sleep):
    """Run after load(). The CPU needs 0.45 ms until its first instruction, and it can stop there
    at a breakpoint: then it must stay. -> the state before the run."""
    for _ in range(100):
        state = link.state()
        if not state.running:
            break
        sleep(0.002)
    if state.status != BREAK:
        link.run()
    return state


# ---- The tool ----

class Keys:
    """Keys of the Windows terminal, without Enter."""

    def __init__(self):
        try:
            import msvcrt
        except ImportError:
            raise UserError("This tool needs a Windows terminal.") from None
        self.msvcrt = msvcrt

    def get(self):
        """A character, or None."""
        if not self.msvcrt.kbhit():
            return None
        key = self.msvcrt.getwch()
        if key in "\0\xe0":             # arrows and function keys: two characters
            self.msvcrt.getwch()
            return None
        if key == "\3":
            raise KeyboardInterrupt
        return key


class Screen:
    """The terminal. Text of the program and lines of the tool do not mix in one line."""

    def __init__(self, out=sys.stdout):
        self.out, self.start, self.last, self.kept = out, True, "", None

    def _write(self, text):
        self.out.write(text)
        self.out.flush()

    def line(self, text):
        self._write(("" if self.start else "\n") + text + "\n")
        self.start = True

    def prompt(self, text):
        self._write(("" if self.start else "\n") + text)
        self.start = False

    def echo(self, text):
        self._write(text)
        self.start = text[-1] == "\n"

    def program(self, data):
        """Bytes that the program sent. During a question they wait."""
        if self.kept is not None:
            self.kept += data
            return
        text = ""
        for c in map(chr, data):
            if c == "\n" and self.last == "\r":
                pass                    # CR LF is one new line
            elif c in "\r\n":
                text += "\n"
            elif c in "\b\t" or " " <= c <= "~":
                text += c
            else:
                text += "."
            self.last = c
        if text:
            self._write(text)
            self.start = text[-1] == "\n"

    def keep(self):
        self.kept = b""

    def release(self):
        data, self.kept = self.kept, None
        self.program(data)


def hex_address(text):
    """4012, 00:4012, 0x4012, $4012 -> number, or None."""
    text = re.sub(r"^(0x|\$)", "", text.strip().lower()).replace(":", "")
    return int(text, 16) if re.fullmatch("[0-9a-f]{1,6}", text) else None


class Tool:
    TICK = 0.01
    WATCH = 25                          # ticks from one look at a running program to the next
    PATIENCE = 120                      # ticks until a stop must come: more than 1 second

    def __init__(self, link, keys, screen, sleep=time.sleep, includes=()):
        self.link, self.keys, self.screen, self.sleep = link, keys, screen, sleep
        self.includes = includes
        self.file = None
        self.watching = False           # the CPU runs: tell the user when it stops
        self.counting = False           # it runs a number of steps
        self.stopping = False           # it did not stop yet: it is inside WAI
        self.ticks = 0
        self.actions = {" ": self.run_stop, "s": self.step, "n": self.many, "+": self.faster, "=": self.faster,
                        "-": self.slower, "_": self.slower, "b": self.breakpoints, "m": self.memory,
                        "r": self.reset, "p": self.page, "t": self.type, "1": self.irq, "2": self.nmi,
                        "u": self.buttons, "l": self.load, "?": self.help, "h": self.help}

    # -- One loop for keys and text --

    def tick(self):
        """Take the text of the program, wait a moment, and return a key or None."""
        self.link.poll()
        key = self.keys.get()
        if key is None:
            self.sleep(self.TICK)
        return key

    def main(self):
        while True:
            try:
                key = self.tick()
                if key is None:
                    self.watch()
                elif key.lower() == "q":
                    return
                elif key.lower() in self.actions:
                    self.actions[key.lower()]()
                elif key not in "\r\n\x1b":
                    self.screen.line("%s has no action. ? shows the keys." % (key if key.isprintable() else "This key"))
            except UserError as error:
                self.screen.line(str(error))
            except Refused:
                self.screen.line("The board refused this. Try again.")
            except LinkError:
                self.screen.line("The link had an error. Connecting again.")
                self.link.connect()     # UserError here ends the tool
                self.watching = self.link.state().running

    def watch(self):
        self.ticks += 1
        if self.watching and self.ticks >= self.WATCH:
            self.ticks = 0
            state = self.link.state()
            if not state.running or state.cpu in ENDED:
                self.stopping = False
                self.show(state)

    def ask(self, question, good, name=False):
        """A line of input, or None after Esc. good: the characters that are possible."""
        self.screen.keep()
        self.screen.prompt(question + " ")
        text = ""
        try:
            while True:
                key = self.tick()
                if key is None:
                    continue
                if key in "\r\n":
                    self.screen.echo("\n")
                    return text.strip()
                if key == "\x1b":
                    self.screen.line("Cancelled.")
                    return None
                if key == "\b":
                    if text:
                        text = text[:-1]
                        self.screen.echo("\b \b")
                elif key.isprintable() and (name or key.lower() in good):
                    text += key
                    self.screen.echo(key)
        finally:
            self.screen.release()

    def choose(self, question, good):
        """One key of good, or None after Esc."""
        self.screen.keep()
        self.screen.prompt(question + " ")
        try:
            while True:
                key = self.tick()
                if key == "\x1b":
                    self.screen.line("Cancelled.")
                    return None
                if key and key.lower() in good:
                    self.screen.echo(key + "\n")
                    return key.lower()
        finally:
            self.screen.release()

    # -- What the keys do --

    def show(self, state=None):
        """One line: the state and the registers. Watch the CPU if it runs."""
        state = state or self.link.state()
        self.watching = state.running and state.cpu not in ENDED
        if state.cpu in ENDED:
            self.screen.line("END    " + state.line())
            self.screen.line(ENDED[state.cpu])
            return
        if state.running:
            self.screen.line("RUN    " + SPEEDS[min(state.speed, 5)])
            return
        name = "BREAK  " if state.status == BREAK else "STOP   "
        reason = REASONS.get(state.reason, "") if state.status == BREAK or self.counting else ""
        self.counting = False
        self.screen.line(name + (reason and reason + "  ") + state.line())

    def show_stop(self):
        """The state after a stop or a step. A step can wait for its turn, and the instruction
        can need a moment to end. With WAI or without an SD card it does not end."""
        for _ in range(self.PATIENCE):
            state = self.link.state()
            if not state.running or state.cpu in ENDED:
                self.stopping = False
                return self.show(state)
            self.sleep(self.TICK)
        self.stopping = self.watching = True
        self.screen.line("The program waits (WAI). 1 = IRQ or 2 = NMI wakes it. Then it stops." if state.cpu == DECODE else
                         "The CPU cannot end this instruction. No SD card? R = reset.")

    def stopped_before(self):
        """A breakpoint can stop the CPU just before a key. Then show the stop, and the key does
        nothing: it must not run past a stop that nobody saw."""
        if not self.watching:
            return False
        state = self.link.state()
        if state.running or state.cpu in ENDED:
            return False
        self.stopping = False
        self.show(state)
        return True

    def run_stop(self):
        if self.stopped_before():
            return
        if self.link.state().running and not self.stopping:
            self.link.stop()
            self.show_stop()
        else:
            self.stopping = False
            self.link.run()
            self.show()

    def step(self):
        if self.stopped_before():
            return
        self.link.step()
        self.show_stop()

    def many(self):
        text = self.ask("How many steps? (number, Enter)", "0123456789")
        if text is None:
            return
        if not text or not 1 <= int(text) <= 9999999:
            raise UserError("Give a number from 1 to 9999999.")
        if self.stopped_before():
            return
        self.link.step(int(text))
        self.stopping = False
        self.watching = self.counting = True
        self.screen.line("RUN    %d steps" % int(text))

    def change_speed(self, change):
        speed = min(5, max(0, self.link.state().speed + change))
        self.link.speed(speed)
        self.screen.line("Speed: " + SPEEDS[speed])

    def faster(self):
        self.change_speed(1)

    def slower(self):
        self.change_speed(-1)

    def breakpoints(self):
        state = self.link.state()
        what = [("" if kind == OFF else "%d %s %02X:%04X" % (n + 1, ("", "code", "write", "?")[kind], a >> 16, a & 0xFFFF))
                for n, (kind, a) in enumerate(state.breakpoints)]
        what += ["opcode %02X" % (state.opcode & 0xFF)] if state.opcode & 0x100 else []
        what += [name for bit, name in enumerate(("BRK", "IRQ", "NMI")) if state.switches >> bit & 1]
        self.screen.line("Set now: " + (", ".join(filter(None, what)) or "nothing"))
        key = self.choose("Which? 1 to 4 = address, O = opcode, B = BRK, I = IRQ, N = NMI:", "1234obin")
        if key is None:
            return
        if key in "bin":
            bit = "bin".index(key)
            self.link.switches(state.switches ^ 1 << bit)
            self.screen.line("Stop at %s: %s" % (("BRK and COP", "IRQ", "NMI")[bit],
                                                 "off" if state.switches >> bit & 1 else "on"))
        elif key == "o":
            text = self.ask("Opcode? (2 hex digits, Enter. Only Enter = off)", "0123456789abcdef")
            if text is None:
                return
            if len(text) > 2:
                raise UserError("Give 2 hex digits, for example 54.")
            self.link.opcode(int(text or "0", 16), bool(text))
            self.screen.line("Opcode breakpoint: " + ("%02X" % int(text, 16) if text else "off"))
        else:
            self.address_breakpoint(int(key) - 1)

    def address_breakpoint(self, slot):
        text = self.ask("Address? (hex, Enter. 0 = clear)", "0123456789abcdefx$:")
        if text is None:
            return
        kind = "0"
        if text != "0":                 # 0000 is the address 0
            address = hex_address(text)
            if address is None:
                raise UserError("Give a hex address, for example 4012 or 01:2000.")
            kind = self.choose("C = code (stop before it), W = write (stop after it), 0 = clear:", "cw0")
            if kind is None:
                return
        if kind == "0":
            self.link.breakpoint(slot, OFF)
            self.screen.line("Breakpoint %d: off" % (slot + 1))
        else:
            self.link.breakpoint(slot, CODE if kind == "c" else WRITE, address)
            self.screen.line("Breakpoint %d: %s %02X:%04X" % (slot + 1, "code" if kind == "c" else "write",
                                                             address >> 16, address & 0xFFFF))

    def memory(self):
        text = self.ask("Memory address? (hex, Enter. Only Enter = follow D)", "0123456789abcdefx$:")
        if text is None:
            return
        address = hex_address(text) if text else None
        if text and address is None:
            raise UserError("Give a hex address, for example 0200.")
        self.link.window(address)
        self.screen.line("Memory window: " + ("%02X:%04X" % (address >> 16, address & 0xFFFF) if text else "follows D"))

    def reset(self):
        start = 0x4000 if self.link.state().program_select else 0xC000
        self.link.reset(start)
        self.stopping = False
        self.watching = True
        self.screen.line("Reset. Start at %04X" % start)

    def page(self):
        if not self.link.version & 32:
            raise UserError("The screen has only page 1.")
        page = 1 - self.link.state().page
        self.link.page(page)
        self.screen.line("Page %d" % (page + 1))

    def irq(self):
        self.link.irq()
        self.screen.line("IRQ sent")

    def nmi(self):
        self.link.nmi()
        self.screen.line("NMI sent")

    def buttons(self):
        system = not self.link.state().mode_system
        self.link.buttons(system)
        self.screen.line("Buttons: S1 = reset, S2 = button of the program" if system else "Buttons: S1 = IRQ, S2 = NMI")

    def type(self):
        self.screen.line("Type to the program. Esc ends this.")
        full = False
        while True:
            key = self.tick()
            if key == "\x1b":
                self.screen.line("Typing ended.")
                return
            if key is None or ord(key) > 127:
                continue
            for _ in range(20):         # the program can need a moment to read
                if self.link.type(ord(key)):
                    full = False
                    break
                self.sleep(self.TICK)
            else:
                if not full:            # say it one time
                    self.screen.line("The program does not read. This key is lost. Esc, then SPACE = run.")
                full = True

    def load(self, path=None):
        if path is None:
            again = " Only Enter = %s" % os.path.basename(self.file) if self.file else ""
            path = self.ask("Which .asm file? (name, Enter.%s)" % again, "", name=True)
            if path is None:
                return
            path = path.strip('"') or self.file
            if not path:
                raise UserError("No file name. Press L again.")
        memory = assemble(path, self.includes)
        self.file = path
        start = load(self.link, memory)
        state = run_from_reset(self.link, self.sleep)
        self.stopping = False
        self.watching = True
        self.screen.line("Loaded %s, %d bytes, start at %04X. Speed: %s" % (
            os.path.basename(path), len(memory), start, SPEEDS[min(state.speed, 5)]))
        if state.status == BREAK:
            self.show(state)

    def help(self):
        self.screen.line(KEYS if self.link.version & 32 else re.sub(" *P  next page", "", KEYS))


def main(arguments=None, port=None, keys=None, out=None, sleep=time.sleep):
    """port, keys, out and sleep are for the tests."""
    parser = argparse.ArgumentParser(description="Control the CPU monitor on the Tang Nano 20K.")
    parser.add_argument("program", nargs="?", help=".asm file to load and run")
    parser.add_argument("--port", help="serial port, for example COM5")
    parser.add_argument("--include", metavar="FOLDER", action="append", default=[],
                        help="folder with .inc files, for example the folder include of naken_asm")
    options = parser.parse_args(arguments)
    screen = Screen(out or sys.stdout)
    try:
        keys = keys or Keys()
        port = port or open_port(options.port)
        try:
            tool = Tool(Link(port, screen.program, sleep), keys, screen, sleep, options.include)
            tool.help()
            if options.program:
                try:
                    tool.load(options.program)
                except UserError as error:
                    screen.line(str(error))
                    tool.show()
            else:
                tool.show()
            tool.main()
        finally:
            port.close()
        screen.line("Bye.")
        return 0
    except KeyboardInterrupt:
        screen.line("Bye.")
        return 0
    except UserError as error:
        screen.line(str(error))
    except LinkError:
        screen.line("The board does not answer. Start the tool again.")
    except OSError:
        screen.line("The board is gone. Connect the USB cable and start the tool again.")
    return 1


if __name__ == "__main__":
    sys.exit(main())
