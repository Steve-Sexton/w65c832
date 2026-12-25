#!/usr/bin/env python3
"""Test tools/monitor.py with a fake link: no board, no pyserial and no simulation.
session() uses each key on the simulated link. run_link_tb.py calls it.

  python test_monitor.py
"""
import io
import os
import re
import struct
import sys
import tempfile
import types
import unittest
from unittest import mock

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools"))
import monitor  # noqa: E402

LETTERS = {b"?": 0, b"R": 0, b"H": 0, b"1": 0, b"2": 0, b"Q": 0, b"C": 0, b"X": 1, b"V": 1, b"F": 1, b"P": 1,
           b"U": 1, b"T": 1, b"O": 2, b"S": 4, b"A": 4, b"W": 4, b"G": 4, b"B": 5}


class FakePort:
    """The board. log: all commands but Q. noise: text of the program that comes before each answer."""

    def __init__(self, noise=b"", version=33, start=b""):
        self.out, self.log, self.noise, self.version = bytearray(start), [], noise, version
        self.memory = bytearray(65536)
        self.status, self.reason, self.speed, self.cpu = 1, 0, 2, 2
        self.types, self.addresses, self.opcode, self.switches, self.bits = 0, bytearray(12), 0, 0, 0x40
        self.pc = 0x4000
        self.full = self.closed = self.dead = self.gone = False
        self.stuck = False              # the CPU is in an instruction that does not end
        self.bad_byte = None
        self.queries = 0
        self.resetting = 0              # so many answers to Q until the first instruction
        self.later = None               # the status after this time

    in_waiting = property(lambda self: self._alive() or len(self.out))

    def _alive(self):
        if self.gone:
            raise OSError("ClearCommError failed (PermissionError(13, ...))")

    def read(self, count):
        self._alive()
        data = bytes(self.out[:count])
        del self.out[:count]
        return data

    def close(self):
        self.closed = True

    def write(self, data):
        self._alive()
        assert not self.closed
        letter = data[:1]
        if self.dead:
            return
        if letter != b"Q":
            self.log.append(bytes(data))
        length = LETTERS[letter]
        a = data[1:1 + length]
        assert len(a) == length and (letter == b"W" or len(data) == 1 + length), data
        for c in self.noise:
            self.out += b"t" + bytes([c])
        answer = b"K"
        if letter == b"?":
            answer = b"DM" + bytes([self.version])
        elif letter == b"R":
            self.status, self.reason = 0 if self.speed == 5 else 1, 0
        elif letter == b"H":
            self.status, self.reason = 2, 1
        elif letter == b"S":
            self.status, self.reason = 2, 10
            self.pc += struct.unpack("<I", a)[0]
        elif letter == b"V":
            self.speed = a[0]
        elif letter == b"B":
            self.types = self.types & ~(3 << 2 * a[0]) | a[1] << 2 * a[0]
            self.addresses[3 * a[0]:3 * a[0] + 3] = a[2:]
        elif letter == b"O":
            self.opcode = a[1] << 8 | a[0]
        elif letter == b"F":
            self.switches = a[0]
        elif letter == b"P":
            self.bits = self.bits & ~8 | a[0] << 3
        elif letter == b"U":
            self.bits = self.bits & ~32 | a[0] << 5
        elif letter == b"X":
            self.bits = self.bits & ~64 | a[0] << 6
            self.pc = 0x4000 if a[0] else 0xC000
            stops = [n for n in range(4) if self.types >> 2 * n & 3 == 1 and
                     self.addresses[3 * n:3 * n + 3] == self.pc.to_bytes(3, "little")]
            self.later = (3, 2 + stops[0]) if stops else (2, 0)
            self.status, self.reason, self.resetting = 1, 0, 3
        elif letter == b"T" and self.full:
            answer = b"E"
        elif letter == b"W":
            address, count = struct.unpack("<HH", a)
            assert len(data) == 5 + count
            self.memory[address:address + count] = data[5:]
        elif letter == b"G":
            address, count = struct.unpack("<HH", a)
            assert count <= monitor.BLOCK
            answer = bytearray(b"D" + self.memory[address:address + count])
            if self.bad_byte is not None and address <= self.bad_byte < address + count:
                answer[1 + self.bad_byte - address] ^= 0x10
        elif letter == b"Q":
            self.queries += 1
            if self.later:
                self.resetting -= 1
                if self.resetting < 0:
                    (self.status, self.reason), self.later = self.later, None
            answer = b"D" + struct.pack("<BBBIIIHHHBBHB12sHB3s5s5s3s3s3sB", 1 if self.stuck else self.status,
                                        self.reason, self.speed, 0x12345678, 0x210, 0x2000, 0x1FB, 0,
                                        self.pc & 0xFFFF, 0, 0, self.cpu << 10 | 0x105, self.types, bytes(self.addresses), self.opcode, self.switches,
                                        b"\x01\0\0", b"\x34\x12\0\0\0", b"\x89\x67\x05\0\0", b"\2\0\0", b"\1\0\0",
                                        b"\0\0\0", self.bits)
        elif letter == b"C":
            answer = b"D" + (bytes(4800) if self.version & 16 else b"")
        self.out += answer


class FakeKeys:
    """keys: a string or a list. A function in the list is called. None is a moment without a key."""

    def __init__(self, keys):
        self.keys = list(keys)

    def get(self):
        if not self.keys:
            raise AssertionError("the tool did not stop after the last key")
        key = self.keys.pop(0)
        return key() and None if callable(key) else key


def run(keys, port=None, arguments=()):
    """-> the port, the text on the terminal without the key list, and the exit code."""
    port = port or FakePort()
    out = io.StringIO()
    code = monitor.main(list(arguments), port, FakeKeys(keys), out, lambda seconds: None)
    return port, out.getvalue().replace(monitor.KEYS + "\n", "", 1), code


class Asm:
    """A folder with .asm files, and naken_asm."""

    def __init__(self, **files):
        self.files = files

    def __enter__(self):
        self.folder = tempfile.TemporaryDirectory()
        for name, text in self.files.items():
            with open(os.path.join(self.folder.name, name + ".asm"), "w") as fp:
                fp.write(text)
        return lambda name: os.path.join(self.folder.name, name + ".asm")

    def __exit__(self, *_):
        self.folder.cleanup()


GOOD = ".65832\n.org 0x4000\nstart:\n  lda.b #1\n  jmp start\n.org 0xfffc\n  .dw start\n"


class Keys(unittest.TestCase):
    def one(self, keys, sent, text, **state):
        port = FakePort()
        for name, value in state.items():
            setattr(port, name, value)
        port, shown, code = run(keys + "q", port)
        self.assertEqual((port.log[1:], code), (sent, 0))
        self.assertIn(text, shown)
        self.assertTrue(port.closed)
        self.assertTrue(shown.endswith("Bye.\n"), shown)
        return shown

    def test_run_and_stop(self):
        self.one(" ", [b"H"], "STOP   00:4000  A 12345678  X 00000210  Y 00002000  nvmxdIzC")
        self.one(" ", [b"R"], "RUN    5 per second", status=2)
        self.one(" ", [b"R"], "RUN    full speed", status=3, speed=5)

    def test_step(self):
        self.one("s", [b"S\1\0\0\0"], "STOP   00:4001", status=2)
        self.one("S", [b"S\1\0\0\0"], "STOP   00:4001", status=2)

    def test_many(self):
        self.one("n1250\r", [b"S\xe2\x04\0\0"], "RUN    1250 steps")
        port = FakePort()
        _, text, _ = run([*"n3\r", *[None] * 30, "s", "q"], port)
        self.assertIn("STOP   all steps done  00:4003", text)
        self.assertIn("STOP   00:4004", text)       # one step: no reason
        self.assertLess(max(map(len, text.splitlines())), 79)
        self.one("n12x\b34\r", [b"S\x86\0\0\0"], "RUN    134 steps")
        self.one("n0\r", [], "Give a number from 1 to 9999999.")
        self.one("n10000000\r", [], "Give a number from 1 to 9999999.")
        self.one("n\r", [], "Give a number")
        self.one("n12\x1b", [], "Cancelled.")

    def test_speed(self):
        self.one("+", [b"V\3"], "Speed: 10 per second")
        self.one("=", [b"V\3"], "Speed: 10 per second")
        self.one("-", [b"V\1"], "Speed: 2 per second")
        self.one("+", [b"V\5"], "Speed: full speed", speed=5)
        self.one("-", [b"V\0"], "Speed: 1 per second", speed=0)

    def test_breakpoints(self):
        self.one("b14012\rc", [b"B\0\1\x12\x40\0"], "Breakpoint 1: code 00:4012")
        self.one("B4" + "01:2300\rw", [b"B\3\2\0\x23\1"], "Breakpoint 4: write 01:2300")
        self.one("b2$C000\rC", [b"B\1\1\0\xc0\0"], "Breakpoint 2: code 00:C000")
        self.one("b30x0300\rw", [b"B\2\2\0\3\0"], "Breakpoint 3: write 00:0300")
        self.one("b20\r", [b"B\1\0\0\0\0"], "Breakpoint 2: off")
        self.one("b24012\r0", [b"B\1\0\0\0\0"], "Breakpoint 2: off")
        self.one("b20000\rw", [b"B\1\2\0\0\0"], "Breakpoint 2: write 00:0000")
        self.one("b2\r", [], "Give a hex address")
        self.one("b21234567\r", [], "Give a hex address")
        self.one("b\x1b", [], "Cancelled.")
        self.one("b24012\r\x1b", [], "Cancelled.")
        self.one("bo54\r", [b"O\x54\1"], "Opcode breakpoint: 54")
        self.one("bo\r", [b"O\0\0"], "Opcode breakpoint: off")
        self.one("bo123\r", [], "Give 2 hex digits")
        self.one("bb", [b"F\1"], "Stop at BRK and COP: on")
        self.one("bi", [b"F\5"], "Stop at IRQ: off", switches=7)
        self.one("bn", [b"F\4"], "Stop at NMI: on")
        text = self.one("b14012\rcb20300\rwbo54\rbnb\x1b", [b"B\0\1\x12\x40\0", b"B\1\2\0\3\0", b"O\x54\1", b"F\4"], "")
        self.assertIn("Set now: 1 code 00:4012, 2 write 00:0300, opcode 54, NMI\n", text)
        self.assertIn("Set now: nothing\n", text)

    def test_memory(self):
        self.one("m0200\r", [b"A\1\0\2\0"], "Memory window: 00:0200")
        self.one("m\r", [b"A\0\0\0\0"], "Memory window: follows D")
        self.one("m0\r", [b"A\1\0\0\0"], "Memory window: 00:0000")
        self.one("mxx\r", [], "Give a hex address")

    def test_others(self):
        self.one("r", [b"X\1"], "Reset. Start at 4000")
        self.one("r", [b"X\0"], "Reset. Start at C000", bits=0)
        self.one("p", [b"P\1"], "Page 2")
        self.one("pp", [b"P\1", b"P\0"], "Page 1")

    def test_a_design_with_one_page(self):
        port, text, _ = run("p?q", FakePort(version=1))
        self.assertEqual(port.log, [b"?"])
        self.assertIn("The screen has only page 1.", text)
        self.assertNotIn("next page", text)
        self.assertEqual(text.count("SPACE run or stop"), 2)
        self.one("1", [b"1"], "IRQ sent")
        self.one("2", [b"2"], "NMI sent")
        self.one("u", [b"U\1"], "Buttons: S1 = reset, S2 = button of the program")
        self.one("uu", [b"U\1", b"U\0"], "Buttons: S1 = IRQ, S2 = NMI")
        self.one("?", [], monitor.KEYS)
        self.one("z", [], "z has no action. ? shows the keys.")
        self.one("\r\x1b\t", [], "This key has no action")

    def test_type(self):
        self.one("tQ s1\r\x1b", [b"TQ", b"T ", b"Ts", b"T1", b"T\r"], "Typing ended.")
        shown = self.one("tab\x1b", [b"Ta"] * 20 + [b"Tb"] * 20, "The program does not read.", full=True)
        self.assertEqual(shown.count("does not read"), 1)

    def test_every_key_is_in_the_list(self):
        tool = monitor.Tool(None, None, None)
        for key in tool.actions:
            name = {" ": "SPACE", "=": "+", "_": "-", "h": "?"}.get(key, key.upper())
            self.assertRegex(monitor.KEYS, r"(?m)(^|\s)%s(\s|$)" % re.escape(name))
        self.assertLess(max(map(len, monitor.KEYS.splitlines())), 79)


class Watch(unittest.TestCase):
    def test_a_break_shows(self):
        port = FakePort()

        def hit():
            port.status, port.reason, port.pc = 3, 2, 0x4012
        _, text, _ = run([hit] + [None] * 30 + ["q"], port)
        self.assertEqual(text.count("BREAK  breakpoint 1  00:4012  A 12345678"), 1)

    def test_the_state_of_the_cpu(self):
        for cpu, text in ((63, "ended with STP. R = reset"), (62, "unknown instruction")):
            port = FakePort()
            port.cpu = cpu
            _, shown, _ = run([*[None] * 60, "q"], port)
            self.assertEqual(shown.count(text), 1)
            port = FakePort()
            _, shown, _ = run([lambda: setattr(port, "cpu", cpu), *[None] * 60, "q"], port)
            self.assertEqual(shown.count(text), 1)          # the user did nothing

    def test_a_stop_inside_an_instruction(self):
        for cpu, text in ((4, "waits (WAI). 1 = IRQ or 2 = NMI wakes it. Then it stops."), (20, "No SD card?")):
            port = FakePort()
            port.cpu, port.stuck = cpu, True

            def end():
                port.cpu, port.stuck = 2, False
            _, shown, _ = run([" ", *[None] * 60, end, *[None] * 60, "q"], port)
            self.assertEqual((shown.count(text), shown.count("STOP   00:4000")), (1, 1))
            port = FakePort()
            port.cpu, port.stuck = cpu, True
            port, shown, _ = run("  q", port)               # the second SPACE takes the stop back
            self.assertEqual(port.log[1:], [b"H", b"R"])


    def test_a_stop_just_before_a_key(self):
        for key in (" ", "s", "n5\r"):
            port = FakePort()

            def stop():
                port.status, port.reason, port.pc = 3, 2, 0x4123
            _, shown, _ = run([None, stop, *key, "q"], port)
            self.assertEqual(port.log, [b"?"], key)             # the key does not run past the stop
            self.assertEqual(shown.count("BREAK  breakpoint 1  00:4123"), 1)


class Text(unittest.TestCase):
    def test_text_between_answers(self):
        port, text, _ = run([None, " ", None, "q"], FakePort(noise=b"tDKE"))
        # The text before the first answer is old. Then: Q of show, and Q, Q, H and Q of SPACE.
        self.assertEqual(text.count("tDKE"), 5)
        self.assertIn("STOP   00:4000", text)

    def test_lines_do_not_mix(self):
        port = FakePort()
        say = lambda data: lambda: port.out.extend(b"".join(b"t" + bytes([c]) for c in data))
        _, text, _ = run([say(b"abc"), None, "p", say(b"d\r\ne\rf\n"), None, "p", say(b"\x1b[2J\xff"), None, "q"], port)
        self.assertIn("\nabc\nPage 2\nd\ne\nf\nPage 1\n.[2J.\nBye.\n", text)

    def test_text_waits_during_a_question(self):
        port = FakePort()
        say = lambda data: lambda: port.out.extend(b"".join(b"t" + bytes([c]) for c in data))
        _, text, _ = run(["n", "1", say(b"HELLO"), None, "2", "\r", None, "q"], port)
        self.assertIn("(number, Enter) 12\nHELLO\nRUN    12 steps", text)

    def test_half_a_pair(self):
        port = FakePort()
        half = lambda data: lambda: port.out.extend(data)
        read = port.read

        def slow(count):                    # the second half comes a little later
            data = read(count)
            if data == b"" and count:
                return b"x"
            return data
        port.read = slow
        _, text, _ = run([half(b"t"), None, "q"], port)
        self.assertIn("x\nBye.", text)


class Connect(unittest.TestCase):
    def test_in_the_middle_of_text(self):
        for start in (b"", b"t", b"a", b"atb", b"tatb", b"ttt", b"EEtx"):
            for noise in (b"", b"ab", b"tt", b"DM"):
                port = FakePort(noise=noise)
                port.write = lambda data, port=port, start=start: (
                    port.out.extend(start) if data == b"?" else None, FakePort.write(port, data))[1]
                self.assertEqual(run("q", port)[2], 0, (start, noise))

    def test_no_monitor(self):
        for wrong in (b"", b"V", b"\xff\xff\xff"):
            port = FakePort()
            port.write = lambda data: port.out.extend(wrong)
            _, text, code = run("q", port)
            self.assertEqual(code, 1)
            self.assertIn("The board does not run the monitor. Load it first:", text)
            self.assertTrue(port.closed)

    def test_other_version(self):
        _, text, code = run("q", FakePort(version=2))
        self.assertEqual((text, code), ("The monitor on the board has another version. Build and load it again.\n", 1))

    def test_an_answer_is_lost(self):
        port = FakePort()
        write = port.write

        def lose():
            port.write = lambda data: setattr(port, "write", write)     # one command disappears
        _, text, code = run([lose, "p", "p", "q"], port)
        self.assertIn("The link had an error. Connecting again.\nPage 2\n", text)
        self.assertEqual(code, 0)

    def test_wrong_data(self):
        port = FakePort()
        write = port.write

        def damage(data):
            write(data)
            if data == b"Q":
                port.out[-20:-1] = b"\xff" * 19
                port.write = write
        _, text, code = run([lambda: setattr(port, "write", damage), "p", "q"], port)
        self.assertIn("The link had an error. Connecting again.", text)
        self.assertEqual(code, 0)

    def test_the_board_stops_to_answer(self):
        port = FakePort()
        _, text, code = run([lambda: setattr(port, "dead", True), "p"], port)
        self.assertIn("The board does not run the monitor.", text)
        self.assertEqual((code, port.closed), (1, True))

    def test_the_cable_is_pulled(self):
        port = FakePort()
        _, text, code = run([lambda: setattr(port, "gone", True), None], port)
        self.assertTrue(text.endswith("The board is gone. Connect the USB cable and start the tool again.\n"), text)
        self.assertEqual((code, port.closed), (1, True))

    def test_ctrl_c(self):
        def ctrl_c():
            raise KeyboardInterrupt
        for keys in ([ctrl_c], ["n", "1", ctrl_c], ["t", "a", ctrl_c], ["b", ctrl_c]):
            port, text, code = run(keys)
            self.assertEqual((code, port.closed), (0, True))
            self.assertTrue(text.endswith("\nBye.\n"))


class Ports(unittest.TestCase):
    """open_port with a fake pyserial."""

    def message(self, ports, error=None, arguments=()):
        serial = types.ModuleType("serial")
        tools, listing = types.ModuleType("serial.tools"), types.ModuleType("serial.tools.list_ports")
        listing.comports = lambda: [types.SimpleNamespace(device=n, vid=v, pid=0x6010) for n, v in ports]
        serial.tools, tools.list_ports = tools, listing

        def port(name, baud, **_):
            if error:
                raise OSError(error)
            return FakePort()
        serial.Serial = port
        out = io.StringIO()
        with mock.patch.dict(sys.modules, {"serial": serial, "serial.tools": tools, "serial.tools.list_ports": listing}):
            code = monitor.main(list(arguments), None, FakeKeys("q"), out, lambda s: None)
        return code, out.getvalue()

    def test_messages(self):
        self.assertEqual(self.message([]), (1, "No board found. Connect the USB cable.\n"))
        self.assertEqual(self.message([("COM1", 0x1234)]), (1, "No board found. Connect the USB cable.\n"))
        self.assertEqual(self.message([("COM3", 0x403), ("COM5", 0x403)]),
                         (1, "More than one board found. Use --port with one of: COM3, COM5\n"))
        self.assertEqual(self.message([("COM3", 0x403)], "could not open port: PermissionError(13, 'Access is denied.')"),
                         (1, "COM3 is in use. Close the other program that uses the board.\n"))
        self.assertEqual(self.message([("COM3", 0x403)], "FileNotFoundError(2)")[1],
                         "COM3 does not open. Is the USB cable connected?\n")
        self.assertEqual(self.message([("COM3", 0x403)])[0], 0)
        self.assertEqual(self.message([], None, ["--port", "COM9"])[0], 0)

    def test_no_pyserial(self):
        out = io.StringIO()
        with mock.patch.dict(sys.modules, {"serial": None}):
            code = monitor.main([], None, FakeKeys("q"), out)
        self.assertEqual((code, out.getvalue()), (1, "pyserial is missing. Run:  python -m pip install pyserial\n"))


class Load(unittest.TestCase):
    def test_load(self):
        with Asm(good=GOOD) as path:
            port = FakePort()
            port.memory[:] = b"\xaa" * 65536
            port, text, code = run("q", port, [path("good")])
        self.assertEqual(code, 0)
        self.assertIn("Loaded good.asm, 7 bytes, start at 4000. Speed: 5 per second", text)
        self.assertEqual(port.memory[0x4000:0x4006], bytes.fromhex("a9014c004000"))
        self.assertEqual(port.memory[0xFFFA:], bytes.fromhex("000000400000"))
        self.assertFalse(any(port.memory[0x4006:0x8000]) or any(port.memory[0xC000:0xFFFC]))
        self.assertEqual(set(port.memory[:0x4000]), {0xAA})             # RAM: not in the program
        letters = "".join(c[:1].decode() for c in port.log)
        self.assertRegex(letters, r"^\?H(W+G+)+XR$")                    # stop, write, read, reset, run
        self.assertEqual(port.log[-2:], [b"X\1", b"R"])

    def test_load_with_a_breakpoint_on_the_first_instruction(self):
        with Asm(good=GOOD) as path:
            port, text, _ = run(["b", "2", *"4000", "\r", "c", "l", *path("good"), "\r", *[None] * 30, "q"])
        self.assertEqual(port.log[-1:], [b"X\1"])                       # no R: it must stay there
        self.assertEqual(text.count("BREAK  breakpoint 2  00:4000"), 1)

    def test_ram_and_c000(self):
        with Asm(ram=".65832\n.org 0x0200\n .db 1,2,3\n.org 0x2300\n .db 4\n.org 0xc000\n nop\n") as path:
            port, text, _ = run(["l", *path("ram"), "\r", "q"])
        self.assertIn("start at C000", text)
        self.assertEqual(port.memory[0x0200:0x0204] + port.memory[0x2300:0x2301], bytes([1, 2, 3, 0, 4]))
        self.assertEqual(port.log[-2:], [b"X\0", b"R"])

    def test_the_same_file_again(self):
        with Asm(good=GOOD) as path:
            port, text, _ = run(["l", *('"%s"' % path("good")), "\r", "l", "\r", "q"])
        self.assertIn("Only Enter = good.asm", text)
        self.assertEqual(text.count("Loaded good.asm"), 2)
        self.assertIn("No file name.", run("l\rq")[1])

    def test_include_files(self):
        head = ".65832\n.org 0x4000\n"
        with Asm(lcd=head + '.include "lcd/ssd1331.inc"\n lda.b #SSD1331_DISPLAY_ON\n',
                 project=head + '.include "test/registers.inc"\n nop\n') as path:
            self.assertIn("Loaded project.asm", run("q", None, [path("project")])[1])
            text = run("q", None, [path("lcd")])[1]
            self.assertIn("lcd.asm needs the file lcd/ssd1331.inc. It is not in this project.", text)
            self.assertIn("--include", text)
            folder = os.path.join(os.path.dirname(path("lcd")), "include")
            os.makedirs(os.path.join(folder, "lcd"))
            with open(os.path.join(folder, "lcd", "ssd1331.inc"), "w") as fp:
                fp.write("SSD1331_DISPLAY_ON equ 0xaf\n")
            self.assertIn("Loaded lcd.asm, 2 bytes", run("q", None, [path("lcd"), "--include", folder])[1])
            with mock.patch.dict(os.environ, {"NAKEN_INCLUDE": folder}):
                self.assertIn("Loaded lcd.asm, 2 bytes", run("q", None, [path("lcd")])[1])

    def test_errors(self):
        head = ".65832\n.org 0x4000\n nop\n"
        with Asm(syntax=head + " foo #1\n", io=head + ".org 0x8000\n .db 1\n", sd=head + ".org 0x10000\n .db 1\n",
                 start=".65832\n.org 0x4100\n nop\n", include=head + '.include "no.inc"\n',
                 twice=head + ".org 0x0100\n .db 1\n.org 0x2100\n .db 2\n", empty=".65832\n") as path:
            for name, want in (("syntax", "syntax.asm: Error: Unknown instruction 'foo'"),
                               ("io", "io.asm has code or data at 8000. 8000 to BFFF is for the I/O registers."),
                               ("sd", "sd.asm has code or data at 010000. That is on the SD card."),
                               ("start", "start.asm must start at 4000 or C000"), ("include", "Cannot open include file 'no.inc'"),
                               ("twice", "twice.asm has data at 0100 and at 2100. That is the same RAM."),
                               ("empty", "empty.asm"), ("missing", "File not found: ")):
                port, text, code = run("pq", None, [path(name)])
                self.assertIn(want, text)
                self.assertEqual((port.log[1:], code), ([b"P\1"], 0), name)     # nothing sent, the tool goes on

    def test_no_assembler(self):
        with Asm(good=GOOD) as path:
            with mock.patch.dict(os.environ, {"NAKEN_ASM": "", "PATH": ""}):
                self.assertIn("naken_asm not found. Put it on the PATH or set NAKEN_ASM.", run("q", None, [path("good")])[1])
            with mock.patch.dict(os.environ, {"NAKEN_ASM": "C:/no/naken_asm.exe"}):
                self.assertIn("naken_asm does not start", run("q", None, [path("good")])[1])

    def test_a_wrong_byte_in_the_memory(self):
        with Asm(good=GOOD) as path:
            port = FakePort()
            port.bad_byte = 0x4001
            port, text, _ = run("q", port, [path("good")])
        self.assertIn("Load error at 4001: wrote 01, read 11. Try again.", text)
        self.assertNotIn(b"R", port.log)


class Console(unittest.TestCase):
    """Class Keys with a fake msvcrt."""

    def test_keys(self):
        waiting = list("a\xe0H\0;b\3")
        fake = types.ModuleType("msvcrt")
        fake.kbhit, fake.getwch = lambda: bool(waiting), lambda: waiting.pop(0)
        with mock.patch.dict(sys.modules, {"msvcrt": fake}):
            keys = monitor.Keys()
            self.assertEqual([keys.get() for _ in range(4)], ["a", None, None, "b"])
            self.assertRaises(KeyboardInterrupt, keys.get)
            self.assertIsNone(keys.get())


SESSION = """
.65832
.org 0x4000
start:
  ldx.b #0xff
  txs
  ldx.b #0
  cli
loop:                    ; 4006
  inx
  stx 0x0300             ; 4007
wait:
  lda 0x800d
  and.b #2
  beq loop
  lda 0x800c
  sta 0x800b
  jmp loop
irq:                     ; 401A
  inc 0x0310
  rti
nmi:                     ; 401E
  inc 0x0314
  rti
.org 0xfffa
  .dw nmi, 0, irq
"""


def session(port, sleep, folder):
    """A person who uses each key. The CPU is real, so the answers come from it."""
    path = os.path.join(folder, "session.asm")
    with open(path, "w") as fp:
        fp.write(SESSION)
    wait = [None] * 25                  # more than one instruction at 5 per second
    keys = [*wait, " ", "s", "l", *path, "\r", *wait, "+", "+", "+", *wait,
            "b", "1", *"4006", "\r", "c", *wait, *[None] * 20, "s", " ", *[None] * 40, "b", "1", *"0", "\r",
            "b", "2", *"0300", "\r", "w", " ", *[None] * 40, "b", "2", "0", "\r",
            "1", "s", "2", "s", " ", *wait, "t", *"Hello", *wait, "\x1b", " ", "n", *"100", "\r", *[None] * 40,
            "b", "n", " ", "2", *[None] * 40, "b", "n", "m", *"0300", "\r", "p", "u", "r", *wait, "z", "q"]
    out = io.StringIO()
    code = monitor.main([], port, FakeKeys(keys), out, sleep)
    text = out.getvalue()
    place, missing = 0, []
    for want in (r"SPACE run or stop", r"RUN    5 per second", r"STOP   00:4\w{3}  A \w{8}", r"STOP   00:4\w{3}  A \w{8}",
                 r"Loaded session\.asm, 40 bytes, start at 4000\. Speed: 5 per second", r"Speed: 10", r"Speed: 50",
                 r"Speed: full speed", r"Breakpoint 1: code 00:4006", r"BREAK  breakpoint 1  00:4006 ",
                 r"STOP   00:4007 ", r"BREAK  breakpoint 1  00:4006 ", r"Breakpoint 1: off",
                 r"Breakpoint 2: write 00:0300", r"BREAK  breakpoint 2  00:400A ", r"Breakpoint 2: off",
                 r"IRQ sent", r"STOP   00:401A ", r"NMI sent", r"STOP   00:401E ", r"RUN    full speed",
                 r"Type to the program\. Esc ends this\.\nHello\nTyping ended\.", r"STOP   00:40", r"RUN    100 steps",
                 r"STOP   all steps done  00:40", r"Stop at NMI: on", r"BREAK  NMI  00:401E ", r"Stop at NMI: off",
                 r"Memory window: 00:0300", r"Page 2", r"Buttons: S1 = reset", r"Reset\. Start at 4000",
                 r"z has no action", r"Bye\.\n$"):
        found = re.compile(want).search(text, place)
        if found:
            place = found.end()
        else:
            missing.append(want)
    good = code == 0 and not missing and port.closed
    return good, "%d keys" % sum(k is not None for k in keys) if good else "not found: %s\n%s" % (missing, text)


if __name__ == "__main__":
    unittest.main()
