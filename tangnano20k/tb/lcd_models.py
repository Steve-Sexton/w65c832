"""Models of the two LCDs and of the text area of the monitor (rtl/lcd_ssd1331.v, lcd_text.v and
monitor_text.v), and of the picture of test/lcd.asm. For run_lcd_tb.py and run_monitor_tb.py."""
import os
import re

ARGUMENTS = {0x15: 2, 0x75: 2, 0x21: 7, 0x22: 10, 0x23: 6, 0x24: 4, 0x25: 4, 0x26: 1,
             0x27: 5, 0xAB: 5, 0xB8: 32}
ARGUMENTS.update({c: 1 for c in (0x81, 0x82, 0x83, 0x87, 0x8A, 0x8B, 0x8C, 0xA0, 0xA1, 0xA2,
                                 0xA8, 0xAD, 0xB0, 0xB1, 0xB3, 0xBB, 0xBE, 0xFD)})


def wide(c):
    """RRRGGGBB to RGB 5 6 5."""
    r, g, b = c >> 5, (c >> 2) & 7, c & 3
    return ((r << 2 | r >> 1) << 11) | ((g << 3 | g) << 5) | (b << 3 | b << 1 | b >> 1)


def rgb(c):
    """RGB 5 6 5 to the 24 bits on the HDMI pins."""
    r, g, b = c >> 11, c >> 5 & 63, c & 31
    return (r << 3 | r >> 2) << 16 | (g << 2 | g >> 4) << 8 | b << 3 | b >> 2


class Ssd1331:
    """bits: COLOR_BITS of the design. The memory has one or two halves of one byte for each place."""

    def __init__(self, bits=16):
        self.bits = bits
        self.halves = [[0] * (96 * 64) for _ in range(bits // 8)]       # high bytes, low bytes
        self.shown, self.view_half, self.waiting = 0, False, False
        self.reset()

    def reset(self):
        self.remap, self.window, self.pointer = 0x72, [[0, 95], [0, 63]], [0, 0]
        self.command, self.need, self.taken, self.high = None, 0, 0, None
        self.waiting = False

    def two_pictures(self):
        return self.bits == 16 and self.remap >> 6 == 3

    def vblank(self):
        """The start of a vertical blank."""
        if self.waiting:
            self.shown ^= 1
            self.waiting = False

    def send(self, dc, value):
        if not dc:
            self.high = None
            if not self.need:
                self.command, self.need, self.taken = value, ARGUMENTS.get(value, 0), 0
                return
            self.need -= 1
            self.taken += 1
            if self.command in (0x15, 0x75):
                axis = 0 if self.command == 0x15 else 1
                value &= 0x7F if axis == 0 else 0x3F
                if self.taken == 1:
                    self.window[axis][0] = self.pointer[axis] = value
                else:
                    self.window[axis][1] = value
            elif self.command == 0xA0:
                self.remap = value
                self.waiting = False
        elif self.remap >> 6 in (0, 3):
            self.pixel(wide(value))
        elif self.high is None:
            self.high = value
        else:
            self.pixel(self.high << 8 | value)
            self.high = None

    def pixel(self, color):
        col, row = self.pointer
        if self.remap & 4:
            color = (color & 0x1F) << 11 | (color & 0x07E0) | color >> 11
        if not self.waiting:
            self.view_half = self.two_pictures()
            if col < 96:
                x = col if self.remap & 2 else 95 - col
                y = row if self.remap & 16 else 63 - row
                self.write(y * 96 + x, color)
            if self.view_half and self.pointer == [self.window[0][1], self.window[1][1]]:
                self.waiting = True
        first, second = (1, 0) if self.remap & 1 else (0, 1)
        limit = (128, 64)
        for axis in (first, second):
            if self.pointer[axis] == self.window[axis][1]:
                self.pointer[axis] = self.window[axis][0]      # and the other axis steps
            else:
                self.pointer[axis] = (self.pointer[axis] + 1) % limit[axis]
                break

    def write(self, place, color):
        short = (color >> 13) << 5 | ((color >> 8) & 7) << 2 | ((color >> 3) & 3)
        if self.bits == 8:
            self.halves[0][place] = short
        elif self.two_pictures():
            self.halves[1 - self.shown][place] = short
        else:
            self.halves[0][place], self.halves[1][place] = color >> 8, color & 255

    @property
    def ram(self):
        """The colors on the screen, 96 x 64 places. The tests of the demos read this."""
        return [self.color(x, y) for y in range(64) for x in range(96)]

    def color(self, x, y):
        """What the screen shows at a place."""
        if x > 95:
            return 0
        place = y * 96 + x
        if self.bits == 8 or self.view_half:
            return wide(self.halves[self.shown][place])
        return self.halves[0][place] << 8 | self.halves[1][place]


class TextLcd:
    def __init__(self):
        self.reset()

    def reset(self):
        self.cells, self.place, self.skip = [0x20] * 80, 0, None

    def send(self, value):
        if self.skip == "bar" and value == ord("-"):
            self.reset()
        elif self.skip:
            self.skip = None
        elif value == ord("|"):
            self.skip = "bar"
        elif value == 0xFE:
            self.skip = "fe"
        else:
            self.cells[self.place] = value
            self.place = (self.place + 1) % 80

    def lines(self):
        """The 4 lines."""
        return ["".join(map(chr, self.cells[row * 20:row * 20 + 20])) for row in range(4)]

    def screen(self):
        out = []
        for row in range(4):
            for col in range(32):
                out.append("%02x" % (self.cells[row * 20 + col] if col < 20 else 0x20))
        return out


class TextArea:
    def __init__(self):
        self.reset()

    def reset(self):
        self.text, self.col, self.pending = [[]], 0, False

    def advance(self):
        self.text.append([])
        self.col = 0

    def send(self, c):
        if c == 12:
            self.reset()
        elif c >= 32 and c != 127:
            if self.pending or self.col == 78:
                self.advance()
                self.pending = False
            line = self.text[-1]
            line[self.col:self.col + 1] = [c]
            self.col += 1
        elif c == 10:
            if self.pending:
                self.advance()
            self.pending = True
        elif c == 13 and not self.pending:
            self.col = 0
        elif c == 8 and not self.pending:
            self.col = max(self.col - 1, 0)

    def lines(self):
        """The 9 lines, the newest one last."""
        return ["".join(map(chr, line)) for line in ([[]] * 9 + self.text)[-9:]]

    def screen(self):
        shown = ([[]] * 9 + self.text)[-9:]
        out = []
        for row in range(16):
            for col in range(128):
                ok = row < 9 and col < len(shown[row])
                out.append("%02x" % (shown[row][col] if ok else 0x20))
        return out


def mandelbrot(n, repo):
    """The first n colors that test/lcd.asm computes (16 bit, 10 bits of fraction)."""
    with open(os.path.join(repo, "test", "lcd.asm")) as fp:
        colors = [int(v, 16) for v in re.findall(r"\.dc32 (0x\w+)", fp.read())]

    def mul(a, b):
        return ((a * b) >> 10) & 0xFFFF

    def size(a):
        return (-a) & 0xFFFF if a & 0x8000 else a

    out = []
    for k in range(n):
        r = (0xF800 + 0x20 * (k % 96)) & 0xFFFF
        i = (0xFC00 + 0x20 * (k // 96)) & 0xFFFF
        zr, zi, count = r, i, 15
        while count:
            zr2, zi2 = mul(size(zr), size(zr)), mul(size(zi), size(zi))
            if not (zr2 + zi2 - 4096) & 0x8000:
                break
            ti = mul(size(zr), size(zi))
            if (zr ^ zi) & 0x8000:
                ti = (-ti) & 0xFFFF
            zr, zi = (zr2 - zi2 + r) & 0xFFFF, (2 * ti + i) & 0xFFFF
            count -= 1
        out.append(colors[count])
    return out
