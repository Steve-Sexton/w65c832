#!/usr/bin/env python3
"""The screens of the CPU monitor, 80 x 30 characters each.

  python layout.py    write these files to ../build:
    page<n>_text_<part>.hex, page<n>_attr_<part>.hex, page<n>.txt
                      the drawings with example values. Page 1 is the picture of hdmitest
    monitor_text_<part>.hex, monitor_attr_<part>.hex
                      both pages of the monitor design, with spaces for the live fields
    monitor_table_lo.hex, monitor_table_hi.hex
                      the table of the painter, see ../rtl/monitor_paint.v

In the files page<n>, the address of a character is row * 128 + column. In the files of the
monitor design it is memory_place(). A part has 2048 bytes. Text is code page 437. A color byte is 16 * background + foreground.
"""
import os
import types

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROWS, COLUMNS = 30, 80
# Each color has one meaning.
LABEL, VALUE, CHANGED, HEAD, LCD_TEXT, BREAK, UNUSED = 0x07, 0x0F, 0x0E, 0x0B, 0x0A, 0x4F, 0x08
TITLE, KEYS, LCD_WINDOW, GOES, WAITS = 0x1F, 0x70, 0x18, 0x2F, 0x6F

# The painter table, see ../rtl/monitor_paint.v. The lists have the order of the lists in
# ../rtl/monitor_values.v.
CHAR, HEX, DECIMAL, READ_STACK, READ_WINDOW, CHAR_NOT, JUMP = 1, 2, 3, 4, 5, 6, 7
CHAR_COLORS = [LABEL, VALUE, TITLE, GOES, WAITS, BREAK, None, CHANGED]
FLAG_COLOR = 6                  # VALUE for a fact that is true, UNUSED for false
FLAGS = "CZIDXMVN"
KEY_BAR = "S1 IRQ S2 NMI both 1 s: reset  SPACE run/stop  S step  +- speed  P page  ? keys"
LCD_ROW, LCD_COLUMN = 13, 31    # the color LCD on page 2, 16 x 48 characters
SIZES = [("a", 8), ("x", 8), ("y", 8), ("s", 4), ("d", 4), ("pc", 4), ("pbr", 2), ("dbr", 2), ("p", 2),
         *((flag, 1) for flag in FLAGS), ("e8", 1), ("e16", 1), ("instructions", 10), ("clocks", 10),
         ("irq", 5), ("nmi", 5), ("brk", 5), ("hits", 5), ("data_address", 6), ("data", 8), ("count", 1),
         ("bp1", 6), ("bp2", 6), ("bp3", 6), ("bp4", 6), ("op", 2), ("bank", 2), ("address", 4), ("byte", 2)]
WIDTH = dict(SIZES)
FIRST_DIGIT = {name: sum(size for _, size in SIZES[:n]) for n, (name, _) in enumerate(SIZES)}
# A, X, Y and the data have three groups each: digits 1 and 2, 3 and 4, 5 to 8.
GROUPS = ["a", "a.16", "a.32", "x", "x.16", "x.32", "y", "y.16", "y.32", "s", "d", "pc", "pbr", "dbr", "p",
          *FLAGS, "e8", "e16", "data", "data.16", "data.32", "byte", "label", "value"]
STATES = [("RUN", GOES), ("SLOW", GOES), ("STEP", WAITS), ("BREAK", BREAK), ("WAIT", WAITS), ("STOPPED", BREAK),
          ("ERROR", BREAK), ("BUS WAIT", WAITS), ("RESET", WAITS)]
SPEEDS = ["1 per s", "2 per s", "5 per s", "10 per s", "50 per s", "full"]
REASONS = ["key", "breakpoint 1", "breakpoint 2", "breakpoint 3", "breakpoint 4", "opcode", "BRK or COP", "IRQ", "NMI",
           "step done"]
FACTS = ["always", "6502", "65816", "65832", "a 8", "a 16", "a 32", "x 8", "x 16", "x 32", *FLAGS,
         *(name for name, _ in STATES), *SPEEDS, *REASONS, "read", "write", "bp1 off", "bp2 off", "bp3 off", "bp4 off",
         "bp1 write", "bp2 write", "bp3 write", "bp4 write", "op on", "sw BRK", "sw IRQ", "sw NMI", "s1", "s2",
         "irq waits", "irq masked", "nmi waits"]
assert len(FACTS) <= 64


def sizes(v):
    """Bits of A and of X and Y (rule R1)."""
    if v.e16 and v.e8:
        return 8, 8
    a = 8 if v.p & 0x20 else 32 if v.e8 else 16
    return a, 8 if v.p & 0x10 else 16 if v.e16 else 32


def place(address):
    """RAM shows two times, at 0x0000 and at 0x2000."""
    return address & 0xDFFF if address < 0x4000 else address


class Page:
    def __init__(self):
        self.text = [[" "] * COLUMNS for _ in range(ROWS)]
        self.attr = [[LABEL] * COLUMNS for _ in range(ROWS)]
        self.table = []         # entries of the painter
        self.title = []         # its entries of the title, the same for both pages
        self.live = {}          # the places that it writes, with the color of a space there
        self.lines = []         # the places of the characters that monitor_lines.v writes

    def put(self, row, col, text, color=LABEL):
        assert col + len(text) <= COLUMNS, (row, col, text)
        for i, c in enumerate(text):
            assert self.text[row][col + i] == " ", ("overlap", row, col + i, text)
            self.text[row][col + i], self.attr[row][col + i] = c, color

    def head(self, row, col, text):
        self.put(row, col, text, HEAD)

    def line(self, row, col, width, text, color):
        """A field that monitor_lines.v writes."""
        for i in range(width):
            self.lines.append((row, col + i))
        self.put(row, col, text.ljust(width), color)

    # Live fields: each one shows its value, and adds its entries to the table. The painter
    # does the entries in this order, so a later one can write over an earlier one.

    def add(self, row, col, kind, bits=0):
        if kind in (CHAR, CHAR_NOT, HEX, DECIMAL):
            self.live.setdefault((row, col), self.attr[row][col])
        self.table.append(row * 128 + col | kind << 12 | bits)

    def set(self, row, col, text, color):
        for i, c in enumerate(text):
            self.text[row][col + i], self.attr[row][col + i] = c, color

    def when(self, row, col, fact, text, color, true, kind=CHAR):
        """This text if the fact is true (or with CHAR_NOT, if it is not)."""
        for i, c in enumerate(text):
            self.add(row, col + i, kind, ord(c) << 15 | FACTS.index(fact) << 23 | CHAR_COLORS.index(color) << 29)
        if true:
            self.set(row, col, text, color)

    def choice(self, row, col, options, chosen):
        """One of some texts: (fact, text, color). The first one is there if no fact is true."""
        width = max(len(text) for _, text, _ in options)
        for n, (fact, text, color) in enumerate(options):
            self.when(row, col, fact if n else "always", text if n else text.ljust(width), color,
                      not n or fact == chosen)

    def digits(self, row, col, name, value, v, group=None, used=99, first=0, width=0):
        """A hex number, or some of its digits. used: the digits above are dark gray."""
        width = width or WIDTH[name]
        for i in range(width):
            n = first + width - 1 - i       # digit 0 is the last one
            part = "" if name not in ("a", "x", "y", "data") or n < 2 else ".16" if n < 4 else ".32"
            color = {"label": LABEL, "value": VALUE}.get(
                group, UNUSED if n >= used else CHANGED if name in v.changed else VALUE)
            self.add(row, col + i, HEX, FIRST_DIGIT[name] + n << 15 | GROUPS.index((group or name) + part) << 23)
            self.set(row, col + i, "%X" % (value >> 4 * n & 15), color)

    def long_address(self, row, col, name, value, v):
        """Bank and address, for example 00:4012."""
        self.digits(row, col, name, value, v, "value", first=4, width=2)
        self.digits(row, col + 3, name, value, v, "value", width=4)

    def decimal(self, row, col, name, value):
        width = WIDTH[name]
        for i in range(width):
            self.add(row, col + i, DECIMAL,
                     FIRST_DIGIT[name] + width - 1 - i << 15 | (i == 0) << 23 | (i == width - 1) << 24)
        self.set(row, col, "%*d" % (width, value % 10 ** width), VALUE)

    def flag(self, row, col, fact, text, value):
        for i, c in enumerate(text):
            self.add(row, col + i, CHAR, ord(c) << 15 | FACTS.index(fact) << 23 | FLAG_COLOR << 29)
        self.set(row, col, text, VALUE if value else UNUSED)

    def byte(self, row, col, kind, offset, address, v, address_col=None):
        """A byte of memory, with its address before it if address_col is given."""
        self.add(row, col, kind, offset << 15)
        if address_col is not None:
            self.digits(row, address_col, "address", address & 0xFFFF, v, "label")
        for i in range(2):
            self.add(row, col + i, HEX, FIRST_DIGIT["byte"] + 1 - i << 15 | GROUPS.index("byte") << 23)
        if 0x8000 <= address < 0xC000 or address > 0xFFFF:
            self.set(row, col, "--", VALUE)
        else:
            self.set(row, col, "%02X" % v.memory(address), CHANGED if place(address) in v.written else VALUE)


def example():
    """The values of the drawing."""
    return types.SimpleNamespace(
        a=0x5678, x=0x210, y=0x2000, s=0x1FB, d=0x200, pc=0x4012, pbr=0, dbr=0, p=0x05, e16=0, e8=0,
        instructions=1234, clocks=56789, irq=2, nmi=1, brk=0, changed={"x", "pc", "data"}, written={0x210, 0x211},
        window=0x200, memory=lambda a: {0x1FC: 0x12, 0x1FD: 0x40, 0x1FF: 0x34, 0x210: 0x78, 0x211: 0x56}.get(a, 0),
        state="BREAK", speed=3, reason=2, hits=1, points=[(1, 0x4012), (2, 0x300), (0, 0), (0, 0)], op=(0, 0), sw=1,
        s1=0, s2=0, irq_waits=1, masked=1, nmi_waits=0, data=(0x210, 0x5678, 2, "write"),
        next=("00:4012", "9D 00 00", "STA 0000,X"),
        output=[""] * 4 + ["W65C832 demo", "mode 6502: ok", "mode 65816: ok", "mode 65832: ok", "count 0042"],
        lcd=["Tang Nano running", "w65c832 (32bit 6502)", "code", ""],
        history=[("00:4011", "INX"), ("00:400F", "BNE 4020"), ("00:400C", "STA 0000,X"), ("00:400B", "INX"),
                 ("00:4008", "LDA #5678"), ("00:4005", "LDX #00000200"), ("00:4003", "REP #30"), ("00:4002", "XFE")])


def title(p, v, number):
    """The first and the last line, the same on both pages but for the number."""
    p.attr[0] = [TITLE] * COLUMNS
    p.put(0, 1, "W65C832 MONITOR", TITLE)
    p.choice(0, 19, [("", " " * 10, TITLE), *((name, " %s " % name, color) for name, color in STATES)], v.state)
    p.choice(0, 30, [("", "", TITLE), *((text, text, TITLE) for text in REASONS)], REASONS[v.reason - 1] if v.reason else "")
    p.put(0, 51, "speed", TITLE)
    p.choice(0, 57, [("", "", TITLE), *((text, text, TITLE) for text in SPEEDS)], SPEEDS[v.speed])
    p.put(0, 71, "PAGE %d/2" % number, TITLE)
    p.title, p.table = p.table, []
    p.attr[29] = [KEYS] * COLUMNS
    p.put(29, 1, KEY_BAR, KEYS)


def page1(v=None):
    """Page 1 with the values v, or the drawing with an example in each field."""
    v = v or example()
    p = Page()
    title(p, v, 1)
    a, x = sizes(v)
    p.head(2, 1, "REGISTERS")
    for i, (name, size) in enumerate((("a", a), ("x", x), ("y", x), ("s", 0), ("d", 0), ("pc", 0), ("pbr", 0),
                                      ("dbr", 0))):
        p.put(3 + i, 1, name.upper())
        p.digits(3 + i, 14 - WIDTH[name], name, getattr(v, name), v, used=size // 4 or 8)
        if size:
            fact = "a" if name == "a" else "x"
            p.choice(3 + i, 16, [("", "8", LABEL), (fact + " 16", "16", LABEL), (fact + " 32", "32", LABEL)],
                     "%s %d" % (fact, size))
            p.put(3 + i, 19, "bit")

    p.head(2, 26, "FLAGS")
    p.put(2, 33, "P =")
    p.digits(2, 37, "p", v.p, v)
    for i, (name, text) in enumerate((("N", "negative"), ("V", "overflow"), ("M", "A is 8 bit"),
                                      ("X", "X, Y are 8 bit"), ("D", "decimal"), ("I", "IRQ blocked"),
                                      ("Z", "zero"), ("C", "carry"))):
        value = v.p >> FLAGS.index(name) & 1
        p.put(3 + i, 26, name)
        p.digits(3 + i, 28, name, value, v)
        p.flag(3 + i, 31, name, text, value)

    p.head(2, 50, "MODE")
    p.choice(3, 50, [("", "6502", VALUE), ("65816", "65816", VALUE), ("65832", "65832", VALUE)],
             "65832" if not v.e16 else "6502" if v.e8 else "65816")
    p.put(3, 62, "E16")
    p.digits(3, 66, "e16", v.e16, v)
    p.put(3, 70, "E8")
    p.digits(3, 73, "e8", v.e8, v)
    p.head(5, 50, "COUNTERS")
    for i, (label, name) in enumerate((("Instructions", "instructions"), ("Clocks", "clocks"), ("IRQ", "irq"),
                                       ("NMI", "nmi"), ("BRK, COP", "brk"))):
        p.put(6 + i, 50, label)
        p.decimal(6 + i, 76 - WIDTH[name], name, getattr(v, name))

    # monitor_lines.v writes the characters of NEXT and HISTORY. Their colors are here.
    p.put(12, 1, "NEXT")
    p.line(12, 7, 7, v.next[0], VALUE)
    p.line(12, 17, 14, v.next[1], LABEL)
    p.line(12, 34, 20, v.next[2], VALUE)
    p.head(15, 1, "HISTORY")
    p.put(15, 10, "newest first")
    for i, (address, text) in enumerate((v.history + [("", "")] * 8)[:8]):
        p.line(16 + i, 1, 7, address, LABEL)
        p.line(16 + i, 10, 20, text, VALUE)

    address, value, count, kind = v.data
    p.put(13, 1, "DATA")
    p.long_address(13, 7, "data_address", address, v)
    p.put(13, 9, ":", VALUE)
    p.choice(13, 17, [("", "none", LABEL), ("read", "read", LABEL), ("write", "write", LABEL)], kind)
    p.digits(13, 24, "data", value, v, used=(0, 2, 4, 8, 8)[count])
    p.digits(13, 34, "count", count, v, "label")
    p.put(13, 36, "bytes")

    p.head(15, 32, "STACK")
    p.put(15, 39, "S + 1")
    for i in range(8):
        address = v.s + 1 + i & 0xFFFF
        p.byte(16 + i, 39, READ_STACK, i, address, v, 32)
    p.head(15, 50, "MEMORY")
    p.digits(15, 58, "bank", v.window >> 16, v, "label")
    p.put(15, 60, ":")
    p.add(15, 61, READ_WINDOW)
    p.digits(15, 61, "address", v.window & 0xFFFF, v, "label")
    for i in range(64):
        address = v.window & 0xFF0000 | v.window + i & 0xFFFF
        p.byte(16 + i // 8, 56 + 3 * (i % 8), READ_WINDOW, i, address, v, None if i % 8 else 50)

    p.head(25, 1, "BREAKPOINTS")
    p.put(25, 33, "hits")
    p.decimal(25, 38, "hits", v.hits)
    for i, (row, col) in enumerate(((26, 1), (27, 1), (26, 17), (27, 17))):
        name, number = "bp%d" % (i + 1), str(i + 1)
        kind, address = v.points[i]
        p.when(row, col, "always", number, LABEL, True)
        p.when(row, col, REASONS[i + 1], number, BREAK, v.reason == i + 2)
        p.when(row, col + 2, "always", "code ", VALUE, True)
        p.when(row, col + 2, name + " write", "write", VALUE, kind == 2)
        p.when(row, col + 10, "always", ":", VALUE, True)
        p.long_address(row, col + 8, name, address, v)
        p.when(row, col + 2, name + " off", "off".ljust(13), LABEL, kind == 0)
    p.put(26, 33, "opcode")
    p.digits(26, 40, "op", v.op[1], v, "value")
    p.when(26, 42, "always", " ", LABEL, True)
    p.when(26, 40, "op on", "off", LABEL, not v.op[0], CHAR_NOT)
    for i, name in enumerate(("BRK", "IRQ", "NMI")):
        p.flag(27, 33 + 4 * i, "sw " + name, name, v.sw >> i & 1)

    p.head(25, 50, "BUTTONS")
    p.put(26, 50, "S1")
    p.choice(26, 53, [("", "up", LABEL), ("s1", "down", CHANGED)], "s1" if v.s1 else "")
    p.put(27, 50, "S2")
    p.choice(27, 53, [("", "up", LABEL), ("s2", "down", CHANGED)], "s2" if v.s2 else "")
    p.put(26, 58, "IRQ")
    p.when(26, 62, "always", "none".ljust(18), LABEL, True)
    p.when(26, 62, "irq waits", "waits", CHANGED, v.irq_waits)
    p.when(26, 67, "irq masked", ": I flag is 1", CHANGED, v.irq_waits and v.masked)
    p.put(27, 58, "NMI")
    p.choice(27, 62, [("", "none", LABEL), ("nmi waits", "waits", CHANGED)], "nmi waits" if v.nmi_waits else "")

    p.put(28, 1, "OUTPUT")
    p.line(28, 8, 71, v.output[-1][:71], VALUE)
    return p


def page2(v=None):
    """The same for page 2. The place of the color LCD has spaces: rtl/monitor_window.v puts
    the picture there."""
    drawing = v is None
    v = v or example()
    p = Page()
    title(p, v, 2)
    p.head(2, 1, "PROGRAM OUTPUT")
    p.put(2, 17, "serial port, newest at the bottom")
    for i, text in enumerate(v.output):
        p.line(3 + i, 1, 78, text, VALUE)
    p.head(12, 1, "TEXT LCD")
    p.put(12, 11, "SPI port 1, 20 x 4")
    p.put(13, 1, chr(218) + chr(196) * 20 + chr(191))
    for i, text in enumerate(v.lcd):
        p.put(14 + i, 1, chr(179))
        p.line(14 + i, 2, 20, text, LCD_TEXT)
        p.put(14 + i, 22, chr(179))
    p.put(18, 1, chr(192) + chr(196) * 20 + chr(217))
    p.head(12, 31, "COLOR LCD")
    p.put(12, 42, "SPI port 0, 96 x 64, shown 4 x larger")
    if drawing:
        for row in range(LCD_ROW, LCD_ROW + 16):
            p.attr[row][LCD_COLUMN:LCD_COLUMN + 48] = [LCD_WINDOW] * 48
        p.put(20, 48, "96 x 64 pixels", TITLE)

    p.head(20, 1, "REGISTERS")
    a, x = sizes(v)
    for i, (name, size) in enumerate((("a", a), ("x", x), ("y", x))):
        p.put(21 + i, 1, name.upper())
        p.digits(21 + i, 6, name, getattr(v, name), v, used=size // 4)
    p.put(24, 1, "PC")
    p.digits(24, 7, "pbr", v.pbr, v)
    p.put(24, 9, ":", VALUE)
    p.digits(24, 10, "pc", v.pc, v)
    p.put(25, 1, "P")
    for i, name in enumerate(reversed(FLAGS)):
        value = v.p >> FLAGS.index(name) & 1
        p.when(25, 6 + i, name, name, VALUE, value)
        p.when(25, 6 + i, name, name.lower(), VALUE, not value, CHAR_NOT)
    p.head(27, 1, "INSTRUCTIONS")
    p.decimal(27, 15, "instructions", v.instructions)
    return p


def memory_place(page, row, col):
    """The place of a character in the memory with both pages: rtl/screen_place.v."""
    if page == 1:
        return row * COLUMNS + col
    if row < 13:
        return 2400 + row * COLUMNS + col
    if row == 29:
        return 3440 + col
    return 3520 + (row - 13) * 32 + col if col < 32 else 4095


def hex_file(path, data, digits=2):
    with open(path, "w") as fp:
        fp.write("".join("%0*x\n" % (digits, n) for n in data))


def write_pages(folder, name, pages, place):
    """pages: {number: page}. place(number, row, column) is the address of a character."""
    text, attr = [0x20] * 4096, [LABEL] * 4096
    for number, page in pages.items():
        for row in range(ROWS):
            for col in range(COLUMNS):
                text[place(number, row, col)] = ord(page.text[row][col])
                attr[place(number, row, col)] = page.attr[row][col]
    for kind, data in (("text", text), ("attr", attr)):
        for part in range(2):
            hex_file(os.path.join(folder, "%s_%s_%d.hex" % (name, kind, part)), data[part * 2048:part * 2048 + 2048])


def write(folder):
    for n, page in ((1, page1()), (2, page2())):
        write_pages(folder, "page%d" % n, {n: page}, lambda number, row, col: row * 128 + col)
        with open(os.path.join(folder, "page%d.txt" % n), "w", encoding="utf-8") as fp:
            for row in page.text:
                fp.write(bytes(map(ord, row)).decode("cp437").rstrip() + "\n")
    first, second = page1(example()), page2(example())
    for page in (first, second):
        for (row, col), color in page.live.items():
            page.text[row][col], page.attr[row][col] = " ", color
        for row, col in page.lines:
            page.text[row][col] = " "
    write_pages(folder, "monitor", {1: first, 2: second}, memory_place)
    # The painter starts at entry 0. On page 1 it does this page, then the title. On page 2 it
    # does the title, then this page. An entry 0 is the end.
    assert first.title == second.title
    at_title = 1 + len(first.table)
    at_second = at_title + len(first.title) + 2
    jump = lambda target: JUMP << 12 | target << 15
    table = [jump(at_title), *first.table, *first.title, jump(at_second), 0, *second.table, 0]
    assert len(table) <= 1024
    table += [0] * (1024 - len(table))
    hex_file(os.path.join(folder, "monitor_table_lo.hex"), [n & 0xFFFF for n in table], 4)
    hex_file(os.path.join(folder, "monitor_table_hi.hex"), [n >> 16 for n in table], 4)


if __name__ == "__main__":
    os.makedirs(os.path.join(HERE, "build"), exist_ok=True)
    write(os.path.join(HERE, "build"))
