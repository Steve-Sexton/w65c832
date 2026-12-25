#!/usr/bin/env python3
"""The screens of the CPU monitor, 80 x 30 characters each.

  python layout.py    write these files to ../build:
    page<n>_text_<part>.hex, page<n>_attr_<part>.hex, page<n>.txt
                      the drawings with example values. Page 1 is the picture of hdmitest
    monitor_text_<part>.hex, monitor_attr_<part>.hex
                      page 1 of the monitor design, with spaces for the live values
    monitor_table_lo.hex, monitor_table_hi.hex
                      the table of the painter, see ../rtl/monitor_paint.v

In the text and color files, the address of a character is row * 128 + column. A part
has 2048 bytes. Text is code page 437. A color byte is 16 * background + foreground.
"""
import os
import types

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROWS, COLUMNS = 30, 80
# Each color has one meaning.
LABEL, VALUE, CHANGED, HEAD, LCD_TEXT, BREAK, UNUSED = 0x07, 0x0F, 0x0E, 0x0B, 0x0A, 0x4F, 0x08
TITLE, KEYS, LCD_WINDOW, GOES, WAITS = 0x1F, 0x70, 0x18, 0x2F, 0x6F

# The painter table. These lists have the order of the lists in monitor_values.v.
CHAR, HEX, DECIMAL, READ_STACK, READ_WINDOW = 1, 2, 3, 4, 5
CHAR_COLORS = [LABEL, VALUE, TITLE, GOES, WAITS, BREAK]
FLAG_COLOR = 6                  # VALUE for a flag that is 1, UNUSED for 0
FLAGS = "CZIDXMVN"
SIZES = [("a", 8), ("x", 8), ("y", 8), ("s", 4), ("d", 4), ("pc", 4), ("pbr", 2), ("dbr", 2), ("p", 2),
         *((flag, 1) for flag in FLAGS), ("e8", 1), ("e16", 1), ("instructions", 10), ("clocks", 10),
         ("irq", 5), ("nmi", 5), ("brk", 5), ("address", 4), ("byte", 2)]
WIDTH = dict(SIZES)
FIRST_DIGIT = {name: sum(size for _, size in SIZES[:n]) for n, (name, _) in enumerate(SIZES)}
# A, X and Y have three groups each: digits 1 and 2, 3 and 4, 5 to 8.
GROUPS = ["a", "a.16", "a.32", "x", "x.16", "x.32", "y", "y.16", "y.32", "s", "d", "pc", "pbr", "dbr", "p",
          *FLAGS, "e8", "e16", "byte", "address"]
STATES = [("RUN", GOES), ("SLOW", GOES), ("WAIT", WAITS), ("STOPPED", BREAK), ("ERROR", BREAK),
          ("BUS WAIT", WAITS), ("RESET", WAITS)]
SPEEDS = ["speed 1 per s", "speed 2 per s", "speed 5 per s", "speed 10 per s", "speed 50 per s", "full speed"]
FACTS = ["always", "6502", "65816", "65832", "a 8", "a 16", "a 32", "x 8", "x 16", "x 32", *FLAGS,
         *(name for name, _ in STATES), *SPEEDS]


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
        self.live = {}          # the places that it writes, with the color of a space there

    def put(self, row, col, text, color=LABEL):
        assert col + len(text) <= COLUMNS, (row, col, text)
        for i, c in enumerate(text):
            assert self.text[row][col + i] == " ", ("overlap", row, col + i, text)
            self.text[row][col + i], self.attr[row][col + i] = c, color

    def head(self, row, col, text):
        self.put(row, col, text, HEAD)

    # Live fields: each one shows its value, and adds its entries to the table.

    def add(self, row, col, kind, bits=0):
        if kind in (CHAR, HEX, DECIMAL):
            self.live.setdefault((row, col), self.attr[row][col])
        self.table.append(row * 128 + col | kind << 12 | bits)

    def digits(self, row, col, name, value, v, group=None):
        """A hex number."""
        width = WIDTH[name]
        a, x = sizes(v)
        used = {"a": a // 4, "x": x // 4, "y": x // 4}.get(name, width)
        for i in range(width):
            n = width - 1 - i   # digit 0 is the last one
            part = "" if name not in "axy" or n < 2 else ".16" if n < 4 else ".32"
            color = UNUSED if n >= used else CHANGED if name in v.changed else VALUE
            self.add(row, col + i, HEX, FIRST_DIGIT[name] + n << 15 | GROUPS.index((group or name) + part) << 22)
            self.put(row, col + i, "%X" % (value >> 4 * n & 15), LABEL if group else color)

    def decimal(self, row, col, name, value):
        width = WIDTH[name]
        self.put(row, col, "%*d" % (width, value % 10 ** width), VALUE)
        for i in range(width):
            self.attr[row][col + i] = VALUE
            self.add(row, col + i, DECIMAL,
                     FIRST_DIGIT[name] + width - 1 - i << 15 | (i == 0) << 22 | (i == width - 1) << 23)

    def choice(self, row, col, options, chosen):
        """One of some texts. options: (fact, [(text, color), ...]), all with one length."""
        for fact, parts in options:
            cells = [(c, color) for text, color in parts for c in text]
            for i, (c, color) in enumerate(cells):
                self.add(row, col + i, CHAR,
                         ord(c) << 15 | FACTS.index(fact) << 23 | CHAR_COLORS.index(color) << 29)
                if fact == chosen:
                    self.put(row, col + i, c, color)

    def flag(self, row, col, name, text, value):
        self.put(row, col, text, VALUE if value else UNUSED)
        for i, c in enumerate(text):
            self.add(row, col + i, CHAR, ord(c) << 15 | FACTS.index(name) << 23 | FLAG_COLOR << 29)

    def byte(self, row, col, kind, offset, address, v, address_col=None):
        """A byte of memory, with its address before it if address_col is given."""
        self.add(row, col, kind, offset << 15)
        if address_col is not None:
            self.digits(row, address_col, "address", address, v, "address")
        for i in range(2):
            self.add(row, col + i, HEX, FIRST_DIGIT["byte"] + 1 - i << 15 | GROUPS.index("byte") << 22)
        if 0x8000 <= address < 0xC000:
            self.put(row, col, "--", VALUE)
        else:
            self.put(row, col, "%02X" % v.memory(address), CHANGED if place(address) in v.written else VALUE)


def example():
    """The values of the drawing."""
    return types.SimpleNamespace(
        a=0x5678, x=0x210, y=0x2000, s=0x1FB, d=0, pc=0x4012, pbr=0, dbr=0, p=0x05, e16=0, e8=0,
        instructions=1234, clocks=56789, irq=2, nmi=1, brk=0, changed={"x", "pc"}, written={0x210, 0x211},
        window=0x200, memory=lambda a: {0x1FC: 0x12, 0x1FD: 0x40, 0x1FF: 0x34, 0x210: 0x78, 0x211: 0x56}.get(a, 0),
        state=None, speed=3)


def page1(v=None):
    """Page 1 with the values v, or the drawing with an example in each field."""
    drawing = v is None
    v = v or example()
    p = Page()
    p.attr[0] = [TITLE] * COLUMNS
    p.put(0, 1, "W65C832 MONITOR", TITLE)
    if drawing:
        p.put(0, 19, " BREAK ", BREAK)
        p.put(0, 28, "breakpoint 1", TITLE)
        p.put(0, 71, "PAGE 1/2", TITLE)
    else:
        p.choice(0, 19, [(name, [(" %s " % name, color), (" " * (8 - len(name)), TITLE)]) for name, color in STATES],
                 v.state)
        p.put(0, 71, "PAGE 1", TITLE)
    p.choice(0, 51, [(text, [(text.ljust(14), TITLE)]) for text in SPEEDS], SPEEDS[v.speed])

    a, x = sizes(v)
    p.head(2, 1, "REGISTERS")
    for i, (name, size) in enumerate((("a", a), ("x", x), ("y", x), ("s", 0), ("d", 0), ("pc", 0), ("pbr", 0),
                                      ("dbr", 0))):
        p.put(3 + i, 1, name.upper())
        p.digits(3 + i, 14 - WIDTH[name], name, getattr(v, name), v)
        if size:
            fact = "a" if name == "a" else "x"
            p.choice(3 + i, 16, [("%s %d" % (fact, n), [("%-2d" % n if n > 8 else "8 ", LABEL)]) for n in (8, 16, 32)],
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
    p.choice(3, 50, [(mode, [(mode.ljust(5), VALUE)]) for mode in ("6502", "65816", "65832")],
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

    p.head(15, 32, "STACK")
    p.put(15, 39, "S + 1")
    for i in range(8):
        address = v.s + 1 + i & 0xFFFF
        p.byte(16 + i, 39, READ_STACK, i, address, v, 32)
    p.head(15, 50, "MEMORY")
    p.put(15, 58, "00:")
    p.add(15, 61, READ_WINDOW)
    p.digits(15, 61, "address", v.window, v, "address")
    for i in range(64):
        address = v.window + i & 0xFFFF
        p.byte(16 + i // 8, 56 + 3 * (i % 8), READ_WINDOW, i, address, v, None if i % 8 else 50)

    p.put(12, 1, "NEXT")
    p.put(13, 1, "DATA")
    p.head(15, 1, "HISTORY")
    p.put(15, 10, "newest first")
    p.head(25, 1, "BREAKPOINTS")
    p.head(25, 50, "BUTTONS")
    p.put(28, 1, "OUTPUT")
    p.attr[29] = [KEYS] * COLUMNS
    if drawing:
        page1_examples(p)
    else:                       # not live yet
        for row, col in (12, 7), (13, 7), (16, 1), (26, 1), (26, 50), (28, 9):
            p.put(row, col, "--")
    return p


def page1_examples(p):
    """The fields of the drawing that the monitor design does not have yet."""
    p.put(12, 7, "00:4012", VALUE)
    p.put(12, 17, "9D 00 00")
    p.put(12, 34, "STA 0000,X", VALUE)
    p.put(13, 7, "00:0210", VALUE)
    p.put(13, 17, "write")
    p.put(13, 24, "00005678", CHANGED)
    p.put(13, 34, "2 bytes")
    for i, (a, t) in enumerate([("00:4011", "INX"), ("00:400F", "BNE 4020"), ("00:400C", "STA 0000,X"),
                                ("00:400B", "INX"), ("00:4008", "LDA #5678"), ("00:4005", "LDX #00000200"),
                                ("00:4003", "REP #30"), ("00:4002", "XFE")]):
        p.put(16 + i, 1, a)
        p.put(16 + i, 10, t, VALUE)
    p.put(26, 1, "1 code  00:4012", BREAK)
    p.put(27, 1, "2 write 00:0300", VALUE)
    p.put(26, 19, "3 off")
    p.put(27, 19, "4 off")
    p.put(26, 28, "opcode off")
    p.put(27, 28, "BRK on", VALUE)
    p.put(26, 41, "IRQ off")
    p.put(27, 41, "NMI off")
    p.put(25, 41, "hits")
    p.put(25, 46, "1", VALUE)
    p.put(26, 50, "S1 up")
    p.put(26, 58, "IRQ waits: I flag is 1", CHANGED)
    p.put(27, 50, "S2 up")
    p.put(27, 58, "NMI none")
    p.put(28, 9, "count 0042", VALUE)
    p.put(29, 1, "SPACE run/stop  S step  N many  +- speed  B break  M memory  R reset  P page", KEYS)


def page2():
    p = Page()
    p.attr[0] = [TITLE] * COLUMNS
    for col, text, color in (1, "W65C832 MONITOR", TITLE), (19, " BREAK ", BREAK), (28, "breakpoint 1", TITLE), \
            (51, "speed 10 per s", TITLE), (71, "PAGE 2/2", TITLE):
        p.put(0, col, text, color)
    p.head(2, 1, "PROGRAM OUTPUT")
    p.put(2, 17, "serial port, newest at the bottom")
    for i, t in enumerate(["W65C832 demo", "mode 6502: ok", "mode 65816: ok", "mode 65832: ok", "count 0042"]):
        p.put(3 + i, 1, t, VALUE)
    p.head(12, 1, "TEXT LCD")
    p.put(12, 11, "SPI port 1, 20 x 4")
    p.put(13, 1, chr(218) + chr(196) * 20 + chr(191))
    for i, t in enumerate(["Tang Nano running", "w65c832 (32bit 6502)", "code", ""]):
        p.put(14 + i, 1, chr(179))
        p.put(14 + i, 2, t, LCD_TEXT)
        p.put(14 + i, 22, chr(179))
    p.put(18, 1, chr(192) + chr(196) * 20 + chr(217))
    p.head(12, 31, "COLOR LCD")
    p.put(12, 42, "SPI port 0, 96 x 64, shown 4 x larger")
    for r in range(13, 29):
        p.attr[r][31:79] = [LCD_WINDOW] * 48
    p.put(20, 48, "LCD WINDOW", TITLE)
    p.head(20, 1, "REGISTERS")
    for i, (n, v) in enumerate([("A", "00005678"), ("X", "00000210"), ("Y", "00002000")]):
        p.put(21 + i, 1, n)
        p.put(21 + i, 6, v, VALUE)
    p.put(24, 1, "PC")
    p.put(24, 7, "00:4012", VALUE)
    p.put(25, 1, "P")
    p.put(25, 6, "nvmxdIzC", VALUE)
    p.head(27, 1, "INSTRUCTIONS")
    p.put(27, 15, "1234", VALUE)
    p.attr[29] = [KEYS] * COLUMNS
    p.put(29, 1, "SPACE run/stop  S step  T type to the program  +- speed  R reset  P page", KEYS)
    return p


def hex_file(path, data, digits=2):
    with open(path, "w") as fp:
        fp.write("".join("%0*x\n" % (digits, n) for n in data))


def write_page(folder, name, page):
    text, attr = [0x20] * 4096, [LABEL] * 4096
    for row in range(ROWS):
        for col in range(COLUMNS):
            text[row * 128 + col] = ord(page.text[row][col])
            attr[row * 128 + col] = page.attr[row][col]
    for kind, data in (("text", text), ("attr", attr)):
        for part in range(2):
            hex_file(os.path.join(folder, "%s_%s_%d.hex" % (name, kind, part)), data[part * 2048:part * 2048 + 2048])


def write(folder):
    for n, page in ((1, page1()), (2, page2())):
        write_page(folder, "page%d" % n, page)
        with open(os.path.join(folder, "page%d.txt" % n), "w", encoding="utf-8") as fp:
            for row in page.text:
                fp.write(bytes(map(ord, row)).decode("cp437").rstrip() + "\n")
    v = example()
    v.state = "SLOW"
    page = page1(v)
    for (row, col), color in page.live.items():
        page.text[row][col], page.attr[row][col] = " ", color
    write_page(folder, "monitor", page)
    table = page.table + [0]    # 0 is the end
    assert len(table) <= 1024
    table += [0] * (1024 - len(table))
    hex_file(os.path.join(folder, "monitor_table_lo.hex"), [n & 0xFFFF for n in table], 4)
    hex_file(os.path.join(folder, "monitor_table_hi.hex"), [n >> 16 for n in table], 4)


if __name__ == "__main__":
    os.makedirs(os.path.join(HERE, "build"), exist_ok=True)
    write(os.path.join(HERE, "build"))
