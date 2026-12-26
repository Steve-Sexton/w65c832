#!/usr/bin/env python3
"""Simulate the serial link of the monitor (rtl/monitor_link.v) and test the PC tools on it.

  python run_link_tb.py             everything
  python run_link_tb.py <text>      only jobs with this text in their line

  link      tb_monitor_link: the module alone, each group of checks. One time at the real baud
            rates with text at the full rate
  tool      test_monitor.py: monitor.py with a fake link: keys, questions, errors, programs
  session   monitor.py on the simulated monitor design: a person who uses each key
  board     monitor_board.py on the same simulation
  buttons   S1 and S2 on the same simulation
  demo      asm/monitor_demo.asm at full speed, with presses of S1 and S2
  wait      a write and a read on the SD card without a card: the CPU waits for ever, and
            all keys, both pages, the buttons and a new program must work
  real      the whole design in Verilator with the times of the board: 27 MHz, both baud
            rates, the reset of the CPU, 60 pictures in a second, and the USB delay. All
            of monitor_board.py, session, and key L with breakpoints
  defect    a planted defect in monitor_link.v, or in the monitor design, must fail

Needs Icarus Verilog and Verilator (OSS CAD Suite), g++ (or SST_GXX) and naken_asm (or NAKEN_ASM). No board. Works in
tb/build/link and deletes it after a pass.
"""
import contextlib
import io
import os
import re
import shutil
import subprocess
import sys
import types

sys.dont_write_bytecode = True
TB = os.path.dirname(os.path.abspath(__file__))
HERE = os.path.dirname(TB)
WORK = os.path.join(TB, "build", "link")
sys.path[:0] = [os.path.join(HERE, "tools"), TB, HERE]
import build  # noqa: E402,F401  (puts the OSS CAD Suite on the PATH)
import fast_build  # noqa: E402
import layout  # noqa: E402
import monitor  # noqa: E402
import monitor_board  # noqa: E402
import run_cpu_tests  # noqa: E402
import run_monitor_tb  # noqa: E402
from sim_link import FastLink, SimLink, verilate  # noqa: E402
from slots import Pool  # noqa: E402

LINK = os.path.join(HERE, "rtl", "monitor_link.v")
SERIAL = os.path.join(HERE, "rtl", "serial.v")
# The monitor design without the video.
DESIGN = [os.path.join(HERE, name) for name in build.BUILDS["monitor"][2]
          if name.startswith("rtl/") and "video" not in name and name not in ("rtl/monitor_top.v", "rtl/ws2812.v")]
PARTS = ["w65c832.v", "addressing_mode.v", "reg_mode.v", "peripherals.v", "sd_card.v", "spi.v", "uart.v"]
FAST = ["-Ptb_monitor_link.BIT=4", "-Ptb_monitor_link.UART=35"]     # the same ratio as 27 and 234
GROUPS = {1: "each command", 2: "wrong values", 3: "commands that stop in the middle", 4: "memory",
          5: "memory without a grant", 6: "text at the full rate", 7: "bytes to the program", 8: "random bytes"}

# what is wrong, text, damaged text, group that must find it
DEFECTS = [
    ("a FIFO byte is lost", "if (text_half) text_out <= text_out + 1;",
     "if (text_half) text_out <= text_out + 1 + (text_out[7:0] == 8'd99);", 6),
    ("text inside an answer", "!tx_start && state < READ && text_waits", "!tx_start && text_waits", 6),
    ("an answer does not wait for the text", "if (!text_waits && tx_idle)", "if (tx_idle)", 6),
    ("address with the high byte first", "block_start  = arguments[23:8]",
     "block_start  = { arguments[15:8], arguments[23:16] }", 4),
    ("no hold during W", "if (command == \"W\") hold_cpu <= 1;", "", 4),
    ("the hold stays after W", "      begin\n        hold_cpu   <= 0;", "      begin", 4),
    ("W reaches I/O", "failed  <= !in_memory;", "failed  <= 0;", 4),
    ("G reaches I/O", "if (in_memory && block_length", "if (block_length", 4),
    ("the end of a block is not checked", "wire [16:0] block_end    = block_start + block_length;",
     "wire [16:0] block_end    = block_start + 1;", 4),
    ("a refused W does not take its data", "state   <= WRITE_BYTE;", "state   <= in_memory ? WRITE_BYTE : ANSWER;", 4),
    ("no timeout in the arguments", "end else if (late)\n        state <= ANSWER;", "end", 3),
    ("no timeout in the data of W", "end else if (late) begin\n        left   <= 0;", "end else if (1'b0) begin\n        left   <= 0;", 3),
    ("no timeout for the memory", "if (mem_grant || late) begin", "if (mem_grant) begin", 5),
    ("a byte goes out before the program read the last one", "!type_busy && !unread &&", "!type_busy &&", 7),
    ("a full FIFO to the program takes a byte", "if (!type_full) begin answer", "if (1'b1) begin answer", 7),
    ("a reset does not empty the FIFO to the program", ".clear (reset)", ".clear (1'b0)", 7),
    ("the read of 0x800C is seen too late", ".rx_ready_clear (program_read && !program_read_last)",
     ".rx_ready_clear (!program_read && program_read_last)", 7),
    ("type and slot swapped", "bp_slot <= arguments[1:0];", "bp_slot <= arguments[9:8];", 1),
    ("count of 16 bits", "cmd_count <= arguments[31:8];", "cmd_count <= arguments[23:8];", 1),
    ("speed 6 is possible", "if (last < 6)", "if (last < 8)", 2),
]

SYSTEM = "rtl/monitor_system.v"
# The same for the monitor design: the test of monitor_board.py that must find it, or buttons
SYSTEM_DEFECTS = [
    ("the link reads while the painter does", SYSTEM, "(port_free || link_write) && !fields_request &&",
     "port_free || 0 &&", "memory"),
    ("W writes without a grant", SYSTEM, "(link_grant && link_write)", "(link_write)", "memory"),
    ("Q has the counters of IRQ and NMI exchanged", SYSTEM, "counters_now[119:100], 4'd0, counters_now[99:80]",
     "counters_now[99:80], 4'd0, counters_now[119:100]", "interrupts"),
    ("the CPU always starts at 0x4000", SYSTEM, ".button_program_select (program_select)",
     ".button_program_select (1'b1)", "reset"),
    ("Q has S1 and S2 exchanged", SYSTEM, "s2_down, s1_down, irq_waits,", "s1_down, s2_down, irq_waits,", "buttons"),
    ("the reset by the buttons needs no time", "rtl/buttons.v", "both_count == CLOCK - 1", "both_count == 5", "buttons"),
    ("I/O is fast: the CPU does not wait", "rtl/monitor_memory_bus.v", "bus_fast = bank_0 && !is_io;",
     "bus_fast = bank_0;", "typing"),
    ("a write changes the byte before it, as on the board with write mode 0", "rtl/monitor_memory_bus.v",
     "if (write_a) memory[address_a] <= data_a;",
     "if (write_a) begin memory[address_a] <= data_a; if (address_b == 11'h024 && address_a == 11'h625) memory[11'h624] <= 8'h08; end",
     "neighbors"),
    ("the painter copies page 2 without gaps", "rtl/monitor_copy.v", "gap    <= 1;", "gap    <= 0;", "real page"),
]
TOOL_DEFECT = "    if state.status != BREAK:\n        link.run()\n    return state", "    link.run()\n    return state"


def compile_link(folder, change=None, flags=()):
    os.makedirs(folder)
    text = run_cpu_tests.read(LINK)
    if change:
        assert text.count(change[0]) == 1, "the defect does not fit: %s" % change[0]
        text = text.replace(*change)
    path = os.path.join(folder, "monitor_link.v")
    run_cpu_tests.write(path, text)
    vvp = os.path.join(folder, "bench.vvp")
    build.tool("iverilog", "-g2012", "-s", "tb_monitor_link", *flags, "-o", vvp, os.path.join(TB, "tb_monitor_link.v"),
               path, SERIAL, os.path.join(run_cpu_tests.SRC, "uart.v"))
    return vvp


def link_job(folder, group, change=None, flags=FAST, *more):
    vvp = compile_link(folder, change, flags)
    out = subprocess.run(["vvp", "-n", vvp, "+group=%d" % group, *more], capture_output=True, text=True).stdout
    last = [x for x in out.splitlines() if x.startswith("tb_monitor_link: ")]
    passed = "tb_monitor_link: ALL TESTS PASSED" in out
    return passed, last[0][17:] if last else out[-300:]


def defect_job(folder, change, group):
    passed, text = link_job(folder, group, change)
    return not passed and "errors in groups %d" % group in text, "NOT found" if passed else "found: " + text


def system(folder, change=None):
    """Compile the monitor design, with one change. The memory has the demo. Returns the file for
    SimLink: for Verilator if there is a change, see fast_build.py."""
    os.makedirs(folder)
    design = list(DESIGN)
    if change:
        name, old, new = change
        text = run_cpu_tests.read(os.path.join(HERE, name))
        assert text.count(old) == 1, "the defect does not fit: %s" % old
        run_cpu_tests.write(os.path.join(folder, "changed.v"), text.replace(old, new))
        design[design.index(os.path.join(HERE, name))] = os.path.join(folder, "changed.v")
    layout.write(folder)
    build.tool(sys.executable, os.path.join(HERE, "tools", "disasm_table.py"),
               os.path.join(HERE, "formal", "optable.txt"), os.path.join(folder, "disasm_table.hex"))
    memory = monitor.assemble(os.path.join(HERE, "asm", "monitor_demo.asm"))
    for block in [*range(8, 16), *range(24, 32)]:
        run_cpu_tests.write(os.path.join(folder, "demo_%02d.txt" % block),
                            "".join("%02x\n" % memory.get(a, 0) for a in range(block * 2048, block * 2048 + 2048)))
    flags = ["-DTANG_NANO", "-DRGB_LED", "-DDEBUG_PORT", "-I" + run_cpu_tests.SRC]
    files = [os.path.join(TB, "tb_monitor_pc.v"), *design, *(os.path.join(run_cpu_tests.SRC, name) for name in PARTS)]
    if change and fast_build.has_msvc():
        return fast_build.compile_bench(folder, "tb_monitor_pc", files, flags, WORK)
    vvp = os.path.join(folder, "bench.vvp")
    build.tool("iverilog", "-g2012", *flags, "-s", "tb_monitor_pc", "-o", vvp, *files)
    return vvp


def board_job(folder, tests, change=None):
    return board_tests(SimLink(system(folder, change)), tests, {"PAGES": 3, "ROUNDS": 2500, "STOPS": 16, "PICTURE": 0.6, "PLACES": 2})


def board_tests(port, tests, settings):
    try:
        board = monitor_board.Board(port, port.sleep)
        for name, value in settings.items():
            setattr(board, name, value)
        out = io.StringIO()
        with OUTPUT.to(out):
            failed = monitor_board.run(board, tests)
        return not failed, "\n    ".join(["%d tests" % len(tests)] + out.getvalue().splitlines())
    finally:
        port.end()


def buttons_job(folder, change=None):
    return buttons_test(SimLink(system(folder, change)))


def buttons_test(port):
    try:
        board = monitor_board.Board(port, port.sleep)
        link = board.link

        def press(s1, s2, seconds):
            port.buttons(s1, s2)
            port.sleep(seconds)
            state = link.state()
            port.buttons(0, 0)
            port.sleep(0.05)
            return state, link.state()

        wrong = []
        board.begin(monitor_board.INTERRUPTS.replace("CHANGE_I", "cli"))
        link.run()
        for s1, s2, irqs, nmis in ((1, 0, 1, 0), (0, 1, 1, 1), (0, 1, 1, 2), (1, 0, 2, 2)):
            down, after = press(s1, s2, 0.05)
            if (down.s1, down.s2, after.s1, after.s2, after.irqs, after.nmis) != (s1, s2, 0, 0, irqs, nmis):
                wrong.append("S1 = %d, S2 = %d: %d IRQ and %d NMI" % (s1, s2, after.irqs, after.nmis))
        after = press(1, 1, 0.5)[1]
        if (after.irqs, after.nmis) != (3, 3):
            wrong.append("both for 0.5 seconds: not one IRQ and one NMI")
        link.breakpoint(1, monitor.CODE, 0x4123)
        after = press(1, 1, 1.1)[1]
        if (after.irqs, after.nmis, after.hits, after.breakpoints[1]) != (0, 0, 0, (monitor.CODE, 0x4123)):
            wrong.append("both for 1.1 seconds: not a reset, or the breakpoint is lost")
        link.buttons(True)
        down, after = press(1, 0, 0.05)
        if down.cpu > 1 or down.instructions or after.irqs or not after.mode_system:
            wrong.append("use as in the system design: S1 is not the reset")
        return not wrong, "; ".join(wrong) or "IRQ, NMI, reset after 1 second, S1 = reset with the key U"
    finally:
        port.end()


def demo_job(folder):
    """3 passes of the demo. Each press must reach its handler, and the CPU must never wait."""
    port = SimLink(system(folder))
    text = bytearray()
    try:
        link = monitor.Link(port, text.extend, port.sleep)
        state = link.state()
        if (state.status, state.speed) != (monitor.SLOW, 2):
            return False, "wrong speed at the start"
        link.speed(5)
        presses = [0, 0]
        for n in range(200):
            button = n % 2
            port.buttons(not button, button)
            port.sleep(0.03)
            port.buttons(0, 0)
            port.sleep(0.03)
            presses[button] += 1
            state = link.state()
            if state.cpu in monitor.ENDED or state.status != monitor.RUN:
                return False, "the demo stops: " + state.line()
            passes = link.read(0x0230, 1)[0]
            if passes >= 3 and n >= 9:
                break
        port.sleep(0.1)
        state = link.state()
        counts = [int.from_bytes(link.read(a, 4), "little") for a in (0x0200, 0x0204)]
        good = passes >= 3 and presses == counts == [state.irqs, state.nmis] and len(text) >= passes
        return good, "%d passes, %d and %d presses, handlers %d and %d, counters %d and %d, text %r" % (
            passes, *presses, *counts, state.irqs, state.nmis, bytes(text))
    finally:
        port.end()


def system_defect_job(folder, change, test):
    good, text = (buttons_job(folder, change) if test == "buttons" else
                  board_tests(real_design(folder, change), ["page"], {}) if test == "real page" else
                  board_job(folder, [test], change))
    return not good, ("NOT found" if good else "found: " + text.splitlines()[-1].strip())


def found_job(result):
    good, text = result
    return not good, ("NOT found" if good else "found: " + text)


def wait_job(folder, write, change=None):
    return wait_test(SimLink(system(folder, change)), write)


def wait_test(port, write):
    """The CPU waits for an SD card that is not there."""
    wrong = []

    def screen(page, state):
        port.sleep(0.6)
        line = link.screen()[0][0]
        if state not in line or "PAGE %d" % page not in line:
            wrong.append("page %d, not %s: %s" % (page, state, line.strip()))

    try:
        board = monitor_board.Board(port, port.sleep)
        link = board.link
        board.begin(monitor_board.START + "  clc\n  xce\n  lda.b #1\n  %s 0x010000\nend:\n  jmp end\n"
                    % ("sta.l" if write else "lda.l"))
        link.speed(2)
        link.run()
        port.sleep(1.2)
        first = link.state()
        screen(1, "BUS WAIT")
        if link.state().clocks == first.clocks or link.state().instructions != first.instructions:
            wrong.append("the counters: %d and %d" % (link.state().clocks, link.state().instructions))
        link.page(1)
        screen(2, "BUS WAIT")
        link.page(0)
        link.write(0x0300, b"abc")
        if link.read(0x0300, 3) != b"abc":
            wrong.append("the PC cannot use the memory")
        port.buttons(1, 1)                      # the reset by the buttons
        port.sleep(1.1)
        port.buttons(0, 0)
        port.sleep(0.3)
        if not link.state().running or link.state().instructions > 5:
            wrong.append("both buttons do not make a reset: " + link.state().line())
        port.sleep(1.5)
        screen(1, "BUS WAIT")
        board.begin(monitor_board.LOOP)         # another program
        if board.step(6).x != 1:
            wrong.append("a new program does not run")
        return not wrong, "; ".join(wrong) or "BUS WAIT on both pages, memory, buttons, a new program"
    except monitor.LinkError as error:
        return False, "; ".join([*wrong, "link: %s" % error])
    finally:
        port.end()


def real_design(folder, change=None):
    """Compile the whole design with the times of the board."""
    run_monitor_tb.WORK = os.path.dirname(folder)
    work = run_monitor_tb.monitor_folder(os.path.basename(folder), run_monitor_tb.DEMO, change)
    return FastLink(verilate(work, True), True)


def real_board_job(folder, tests):
    return board_tests(real_design(folder), tests, {"ROUNDS": 100000, "PLACES": 1})


def real_load_job(folder, change=None):
    """Key L with a breakpoint on the first instruction: it must stop there, for any delay of
    the PC. Without the breakpoint the program must run. change: a defect in monitor.py."""
    import test_monitor
    tool = monitor
    if change:
        text = run_cpu_tests.read(monitor.__file__)
        assert text.count(change[0]) == 1
        tool = types.ModuleType("monitor_with_a_defect")
        tool.__file__ = monitor.__file__
        exec(text.replace(*change), tool.__dict__)
    path = os.path.join(folder, "loop.asm")
    port = real_design(folder)
    with open(path, "w") as fp:
        fp.write(monitor_board.LOOP)
    wrong = []
    try:
        for stop, delay in [(s, d) for s in (True, False) for d in (0, 0.0003, 0.0008, 0.0009, 0.001, 0.002, 0.016)]:
            if change and len(wrong) >= 3:      # the defect is found, and the text shows 3
                break
            port.latency = lambda d=delay: int(d * port.CLOCKS)
            keys = ["b", "1", *"4000", "\r", "c"] if stop else ["b", "1", "0", "\r"]
            out = io.StringIO()
            tool.main([], port, test_monitor.FakeKeys([*keys, "l", *path, "\r", *[None] * 30, "q"]), out, port.sleep)
            state = monitor.Link(port, sleep=port.sleep).state()
            at_start = state.address == 0x4000 and state.status == monitor.BREAK
            shown = re.search(r"Loaded.*\n(BREAK  breakpoint 1  00:4000 )?", out.getvalue())
            if at_start != stop or not shown or bool(shown[1]) != stop:
                wrong.append("delay %.1f ms, breakpoint %s: %s" % (delay * 1000, "on" if stop else "off", state.line()))
        return not wrong, "; ".join(wrong[:3]) or "stops at 4000 with 7 delays from 0 to 16 ms, and runs without the breakpoint"
    finally:
        port.end()


def real_session_job(folder):
    import test_monitor
    port = real_design(folder)
    try:
        return test_monitor.session(port, port.sleep, folder)
    finally:
        port.end()


def tool_job():
    result = subprocess.run([sys.executable, "-B", os.path.join(TB, "test_monitor.py")], capture_output=True, text=True)
    lines = (result.stdout + result.stderr).strip().splitlines()
    return result.returncode == 0, " | ".join(lines[-1:] if not result.returncode else lines[-25:])


def session_job(folder):
    import test_monitor
    port = SimLink(system(folder))
    try:
        return test_monitor.session(port, port.sleep, folder)
    finally:
        port.end()


class Output:
    """print of each thread to its own place."""

    def __init__(self, real):
        self.real, self.places = real, {}

    def _place(self):
        import threading
        return self.places.get(threading.get_ident(), self.real)

    def write(self, text):
        return self._place().write(text)

    def flush(self):
        self._place().flush()

    @contextlib.contextmanager
    def to(self, place):
        import threading
        self.places[threading.get_ident()] = place
        try:
            yield
        finally:
            del self.places[threading.get_ident()]


OUTPUT = Output(sys.stdout)


def main():
    wanted = " ".join(sys.argv[1:])
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    run_cpu_tests.SRC = os.path.join(WORK, "src")
    run_cpu_tests.prepare_sources()
    # The simulation is slow: load only a part of the program memory, with the vectors.
    monitor.MEMORY = [(0x0000, 0x4000), (0x4000, 0x4400), (0xC000, 0xC100), (0xDF00, 0xDF80), (0xFF00, 0x10000)]
    sys.stdout = OUTPUT
    folder = lambda n: os.path.join(WORK, "job%d" % n)
    names = list(monitor_board.TESTS)
    # Not page: in the fast bench, the program sends a byte in less time than the painter needs.
    fast = [name for name in names if name != "page"]
    jobs = [("tool      monitor.py with a fake link", lambda n: tool_job())]
    jobs += [("link      %s" % text, lambda n, g=group: link_job(folder(n), g)) for group, text in GROUPS.items()]
    jobs += [("link      each command, without the copy of the screen",
              lambda n: link_job(folder(n), 1, None, [*FAST, "-Ptb_monitor_link.SCREEN=0"])),
             ("link      text at the full rate, real baud rates", lambda n: link_job(folder(n), 6, None, (), "+rounds=1")),
             ("session   monitor.py with the CPU", lambda n: session_job(folder(n))),
             ("buttons   S1 and S2", lambda n: buttons_job(folder(n))),
             ("demo      3 passes with presses", lambda n: demo_job(folder(n))),
             ("wait      write without an SD card", lambda n: wait_job(folder(n), True)),
             ("wait      read without an SD card", lambda n: wait_job(folder(n), False)),
             ("real      monitor.py", lambda n: real_session_job(folder(n))),
             ("real      S1 and S2", lambda n: buttons_test(real_design(folder(n)))),
             ("real      write without an SD card", lambda n: wait_test(real_design(folder(n)), True)),
             ("real      key L and breakpoints", lambda n: real_load_job(folder(n)))]
    jobs += [("real      monitor_board.py, part %d" % (part + 1), lambda n, p=part: real_board_job(folder(n), names[p::3]))
             for part in range(3)]
    jobs += [("board     monitor_board.py, part %d" % (part + 1), lambda n, p=part: board_job(folder(n), fast[p::2]))
             for part in range(2)]
    jobs += [("defect    " + text, lambda n, c=(old, new), g=group: defect_job(folder(n), c, g))
             for text, old, new, group in DEFECTS]
    jobs += [("defect    " + text, lambda n, c=(name, old, new), t=test: system_defect_job(folder(n), c, t))
             for text, name, old, new, test in SYSTEM_DEFECTS]
    jobs += [("defect    key L does not look for a breakpoint", lambda n: found_job(real_load_job(folder(n), TOOL_DEFECT)))]
    jobs = [job for job in jobs if wanted in job[0]]
    failed = 0

    def run(number, job):
        try:
            return job(number)
        except Exception as error:      # a job that breaks must not stop the others
            return False, "%s: %s" % (type(error).__name__, error)

    with Pool(10) as pool:
        for name, result in [(job[0], pool.submit(run, n, job[1])) for n, job in enumerate(jobs)]:
            good, text = result.result()
            failed += not good
            print("%s %s: %s" % ("PASS" if good else "FAIL", name, text), flush=True)
    print("%d of %d jobs passed" % (len(jobs) - failed, len(jobs)))
    if not failed:
        shutil.rmtree(WORK)
        with contextlib.suppress(OSError):
            os.rmdir(os.path.dirname(WORK))
    return failed


if __name__ == "__main__":
    sys.exit(main())
