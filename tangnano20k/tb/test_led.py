#!/usr/bin/env python3
"""The color LED logic of tools/board.py and tools/singlestep_board.py, with a
fake serial link: no board and no pyserial.

  python test_led.py [--swap]

A pass gives blue, then green. A failure, an error, Ctrl-C, a build that does not
answer and a run with no test give red and never green. --swap exchanges GREEN and
RED in the tools: the test must then fail. Exit code 1 = a case failed.
"""
import contextlib
import io
import os
import sys
import tempfile
import time
import types

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path[:0] = [HERE, os.path.join(HERE, "tools")]
# Always the fake, also with pyserial installed: no real port must be opened.
for name in ("serial", "serial.tools", "serial.tools.list_ports"):
    sys.modules[name] = types.ModuleType(name)
sys.modules["serial"].tools = sys.modules["serial.tools"]
sys.modules["serial.tools"].list_ports = sys.modules["serial.tools.list_ports"]
import board  # noqa: E402
import singlestep_board  # noqa: E402

BLUE, GREEN, RED = b"\x00\x00\x10", b"\x00\x10\x00", b"\x10\x00\x00"


class Link:
    """build: what '?' answers, b"V" (cputest) or b"S" (sst). While sending > 0 the
    FPGA sends data and ignores what it gets, as rtl/cputest_memory_bus.v does."""

    def __init__(self, build):
        self.build, self.colors, self.answer, self.sending = build, [], b"", 0
        self.dead = False

    def reset_input_buffer(self):
        self.answer = b""

    def write(self, data):
        if self.sending or self.dead:
            return
        if data[:1] == b"L" and len(data) == 4:
            self.colors.append(data[1:])
            self.answer += b"K"
        elif data == b"?":
            self.answer += self.build
        elif data == b"S" and self.build == b"V":
            self.answer += b"K"

    def read(self, count):
        if self.sending:
            self.sending -= 1
            return b"x" * count
        data, self.answer = self.answer[:count], self.answer[count:]
        return data


def run(tool, link, argv):
    """main() of a tool on the fake link: -> (exit code or exception, output)."""
    sys.modules["serial"].Serial = lambda *args, **kwargs: link
    sys.argv = argv
    output = io.StringIO()
    with contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
        try:
            result = tool.main()
        except BaseException as error:
            result = error
    return result, output.getvalue()


def stops_with(error, sending=0, dead=False):
    """A board test that stops with an error, maybe in the middle of a read."""
    def test(cpu, args):
        cpu.port.sending, cpu.port.dead = sending, dead
        raise error
    return test


def main():
    if "--swap" in sys.argv:
        board.GREEN, board.RED = board.RED, board.GREEN
    failed = 0

    def check(name, ok, note):
        nonlocal failed
        failed += not ok
        print("%s: %s%s" % ("PASS" if ok else "FAIL", name, "" if ok else " " + note))

    # board.py: name, the test that runs, colors, result
    ram = ["board.py", "--port", "fake", "ram"]
    io_error, ctrl_c, lost = IOError("got 5 of 4096 bytes"), KeyboardInterrupt(), SystemExit("lost")
    for name, test, colors, want in (
            ("pass", lambda cpu, args: 0, [BLUE, GREEN], 0),
            ("failure", lambda cpu, args: 2, [BLUE, RED], 2),
            ("error", stops_with(io_error), [BLUE, RED], io_error),
            ("Ctrl-C", stops_with(ctrl_c), [BLUE, RED], ctrl_c),
            ("exit", stops_with(lost), [BLUE, RED], lost),
            ("Ctrl-C in a read", stops_with(ctrl_c, sending=5), [BLUE, RED], ctrl_c),
            ("error, link dead", stops_with(io_error, dead=True), [BLUE], io_error),
            ("error, link never quiet", stops_with(io_error, sending=10 ** 9), [BLUE], io_error)):
        link = Link(b"V")
        board.ram = test
        begin = time.time()
        got, output = run(board, link, ram)
        check("board.py " + name, link.colors == colors and got == want and time.time() - begin < 10,
              "colors %s, result %r" % (link.colors, got))

    link = Link(b"S")
    got, output = run(board, link, ram)
    check("board.py, the build does not answer", link.colors == [RED] and isinstance(got, SystemExit)
          and "does not answer" in str(got), "colors %s, result %r" % (link.colors, got))

    with tempfile.TemporaryDirectory() as folder:
        sst = ["singlestep_board.py", "sst", folder, "--port", "fake"]
        real = singlestep_board.run_tests

        def error(*args):
            raise io_error

        for name, tests, colors, want in (
                ("pass", lambda *args: (3, 0), [BLUE, GREEN], 0),
                ("failure", lambda *args: (3, 1), [BLUE, RED], 1),
                ("error", error, [BLUE, RED], io_error),
                ("no test", real, [BLUE, RED], 1)):     # the folder is empty
            link = Link(b"S")
            singlestep_board.run_tests = tests
            got, output = run(singlestep_board, link, sst)
            check("singlestep_board.py " + name, link.colors == colors and got == want
                  and ("no test was run" in output) == (name == "no test"),
                  "colors %s, result %r" % (link.colors, got))
        link = Link(b"V")
        got, output = run(singlestep_board, link, sst)
        check("singlestep_board.py, the build does not answer",
              link.colors == [RED] and isinstance(got, SystemExit) and "does not answer" in str(got),
              "colors %s, result %r" % (link.colors, got))
    print("test_led: %s" % ("%d FAILED" % failed if failed else "ALL TESTS PASSED"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
