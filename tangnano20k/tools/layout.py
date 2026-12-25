#!/usr/bin/env python3
"""The two screens of the CPU monitor, 80 x 30 characters each, with example values.

  python layout.py    write ../build/page<n>_text.hex, page<n>_attr.hex and page<n>.txt

In the .hex files, the address of a character is row * 128 + column (4096 bytes).
Text is code page 437. A color byte is 16 * background + foreground.
"""
import os

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROWS, COLUMNS = 30, 80
# Each color has one meaning.
LABEL, VALUE, CHANGED, HEAD, LCD_TEXT, BREAK, DIM = 0x07, 0x0F, 0x0E, 0x0B, 0x0A, 0x4F, 0x08
TITLE, KEYS, LCD_WINDOW = 0x1F, 0x70, 0x18


class Page:
    def __init__(self):
        self.text = [[" "] * COLUMNS for _ in range(ROWS)]
        self.attr = [[LABEL] * COLUMNS for _ in range(ROWS)]

    def put(self, row, col, text, color=LABEL):
        assert col + len(text) <= COLUMNS, (row, col, text)
        for i, c in enumerate(text):
            assert self.text[row][col + i] == " ", ("overlap", row, col + i, text)
            self.text[row][col + i], self.attr[row][col + i] = c, color

    def title(self, page):
        self.attr[0] = [TITLE] * COLUMNS
        self.put(0, 1, "W65C832 MONITOR", TITLE)
        self.put(0, 19, " BREAK ", BREAK)
        self.put(0, 28, "breakpoint 1", TITLE)
        self.put(0, 51, "speed 10 per s", TITLE)
        self.put(0, 71, "PAGE %d/2" % page, TITLE)

    def keys(self, text):
        self.attr[29] = [KEYS] * COLUMNS
        self.put(29, 1, text, KEYS)

    def head(self, row, col, text):
        self.put(row, col, text, HEAD)


def page1():
    p = Page()
    p.title(1)
    p.head(2, 1, "REGISTERS")
    regs = [("A", "00005678", 4, "16 bit"), ("X", "00000210", 8, "32 bit"), ("Y", "00002000", 8, "32 bit"),
            ("S", "01FB", 4, ""), ("D", "0000", 4, ""), ("PC", "4012", 4, ""), ("PBR", "00", 2, ""), ("DBR", "00", 2, "")]
    for i, (name, value, active, size) in enumerate(regs):
        color = CHANGED if name in ("X", "PC") else VALUE
        p.put(3 + i, 1, name)
        p.put(3 + i, 6 + 8 - len(value), value[:len(value) - active], DIM)
        p.put(3 + i, 14 - active, value[len(value) - active:], color)
        p.put(3 + i, 16, size)
    p.head(2, 26, "FLAGS")
    p.put(2, 33, "P =")
    p.put(2, 37, "05", VALUE)
    names = [("N", 0, "negative"), ("V", 0, "overflow"), ("M", 0, "A is 8 bit"), ("X", 0, "X, Y are 8 bit"),
             ("D", 0, "decimal"), ("I", 1, "IRQ blocked"), ("Z", 0, "zero"), ("C", 1, "carry")]
    for i, (f, v, text) in enumerate(names):
        p.put(3 + i, 26, f)
        p.put(3 + i, 28, str(v), VALUE)
        p.put(3 + i, 31, text, VALUE if v else DIM)
    p.head(2, 50, "MODE")
    p.put(3, 50, "65832", VALUE)
    p.put(3, 62, "E16")
    p.put(3, 66, "0", VALUE)
    p.put(3, 70, "E8")
    p.put(3, 73, "0", VALUE)
    p.head(5, 50, "COUNTERS")
    for i, (name, n) in enumerate([("Instructions", 1234), ("Clocks", 56789), ("IRQ", 2), ("NMI", 1), ("BRK, COP", 0)]):
        p.put(6 + i, 50, name)
        p.put(6 + i, 66, "%10d" % n, VALUE)
    p.put(12, 1, "NEXT")
    p.put(12, 7, "00:4012", VALUE)
    p.put(12, 17, "9D 00 00")
    p.put(12, 34, "STA 0000,X", VALUE)
    p.put(13, 1, "DATA")
    p.put(13, 7, "00:0210", VALUE)
    p.put(13, 17, "write")
    p.put(13, 24, "00005678", CHANGED)
    p.put(13, 34, "2 bytes")
    p.head(15, 1, "HISTORY")
    p.put(15, 10, "newest first")
    for i, (a, t) in enumerate([("00:4011", "INX"), ("00:400F", "BNE 4020"), ("00:400C", "STA 0000,X"),
                                ("00:400B", "INX"), ("00:4008", "LDA #5678"), ("00:4005", "LDX #00000200"),
                                ("00:4003", "REP #30"), ("00:4002", "XFE")]):
        p.put(16 + i, 1, a)
        p.put(16 + i, 10, t, VALUE)
    p.head(15, 32, "STACK")
    p.put(15, 39, "S + 1")
    for i, b in enumerate(["12", "40", "00", "34", "00", "00", "00", "00"]):
        p.put(16 + i, 32, ("%04X" % (0x01FC + i)))
        p.put(16 + i, 39, b, VALUE)
    p.head(15, 50, "MEMORY")
    p.put(15, 58, "00:0200")
    for i in range(8):
        p.put(16 + i, 50, "%04X" % (0x200 + 8 * i))
        for k in range(8):
            changed = i == 2 and k < 2
            p.put(16 + i, 56 + 3 * k, "%02X" % ([0x78, 0x56][k] if changed else 0), CHANGED if changed else VALUE)
    p.head(25, 1, "BREAKPOINTS")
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
    p.head(25, 50, "BUTTONS")
    p.put(26, 50, "S1 up")
    p.put(26, 58, "IRQ waits: I flag is 1", CHANGED)
    p.put(27, 50, "S2 up")
    p.put(27, 58, "NMI none")
    p.put(28, 1, "OUTPUT")
    p.put(28, 9, "count 0042", VALUE)
    p.keys("SPACE run/stop  S step  N many  +- speed  B break  M memory  R reset  P page")
    return p


def page2():
    p = Page()
    p.title(2)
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
    p.keys("SPACE run/stop  S step  T type to the program  +- speed  R reset  P page")
    return p


def write(folder):
    for n, page in ((1, page1()), (2, page2())):
        text, attr = [0x20] * 4096, [LABEL] * 4096
        for row in range(ROWS):
            for column in range(COLUMNS):
                text[row * 128 + column] = ord(page.text[row][column])
                attr[row * 128 + column] = page.attr[row][column]
        for name, data in (("text", text), ("attr", attr)):
            with open(os.path.join(folder, "page%d_%s.hex" % (n, name)), "w") as fp:
                fp.write("".join("%02x\n" % b for b in data))
        with open(os.path.join(folder, "page%d.txt" % n), "w", encoding="utf-8") as fp:
            for row in page.text:
                fp.write(bytes(map(ord, row)).decode("cp437").rstrip() + "\n")


if __name__ == "__main__":
    os.makedirs(os.path.join(HERE, "build"), exist_ok=True)
    write(os.path.join(HERE, "build"))
