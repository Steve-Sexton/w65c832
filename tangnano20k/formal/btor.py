"""Fix constants and start values in a BTOR2 file written by Yosys."""
import itertools
import re


class Btor:
    def __init__(self, path):
        self.lines, self.names, self.sorts, self.node = [], {}, {}, {}
        self.cache = {}
        for line in open(path):
            body = line.split(';')[0].split()
            if not body:
                continue
            self.lines.append(body)
            nid, kind = int(body[0]), body[1]
            self.node[nid] = body
            if kind == 'sort':
                self.sorts[nid] = int(body[3])
            elif kind == 'state' and len(body) == 4:
                self.names[body[3]] = nid
            elif kind == 'uext' and len(body) == 6 and body[4] == '0':
                self.names.setdefault(body[5], int(body[3]))

    def leaf(self, nid, bit):
        """The state and bit behind one bit of a node: (nid, bit), 0 for a constant 0,
        None for anything else."""
        w = self.node[nid]
        kind, a = w[1], [int(x) for x in w[3:5] if re.fullmatch(r'-?\d+', x)]
        if kind == 'state':
            return nid, bit
        if kind == 'const':
            return 0 if w[3][-1 - bit] == '0' else None
        if kind == 'zero':
            return 0
        if kind == 'uext':
            return self.leaf(a[0], bit) if bit < self.width(a[0]) else 0
        if kind == 'slice':
            return self.leaf(a[0], bit + a[1])
        if kind == 'concat':
            low = self.width(a[1])
            return self.leaf(a[1], bit) if bit < low else self.leaf(a[0], bit - low)
        if kind == 'or':
            p, r = self.leaf(a[0], bit), self.leaf(a[1], bit)
            return p if r == 0 else r if p == 0 else None
        if kind == 'and':
            return 0 if 0 in (self.leaf(a[0], bit), self.leaf(a[1], bit)) else None
        return None

    def width(self, nid):
        return self.sorts[int(self.node[nid][2])]

    def write(self, path, consts, starts):
        """consts: anyconst name -> int. starts: state name -> string of 0, 1 and
        x (msb first, x = any value)."""
        shape = tuple(consts), tuple((k, re.sub('[01]', '#', v)) for k, v in starts.items())
        if shape not in self.cache:
            self.cache[shape] = self.template(list(consts), dict(shape[1]))
        text = self.cache[shape]
        for i, v in enumerate(consts.values()):
            text = text.replace(f'@{i}@', str(v))
        bits = iter(c for v in starts.values() for c in v if c != 'x')
        for i, c in enumerate(bits):
            text = text.replace(f'${i}$', c)
        assert '@' not in text and '$' not in text
        with open(path, 'w', newline='\n') as f:
            f.write(text)

    def template(self, consts, starts):
        """The file with @i@ for the i-th constant and $i$ for the i-th start bit."""
        const = {self.names[n]: f'@{i}@' for i, n in enumerate(consts)}
        k = -1
        bits = {}
        for name, v in starts.items():
            for i, c in enumerate(v):
                if c != 'x':
                    k += 1
                    nid, bit = self.leaf(self.names[name], len(v) - 1 - i)
                    bits.setdefault(nid, ['x'] * self.width(nid))[-1 - bit] = f'${k}$'
        start = bits
        out, new, n_out = [], {}, 0

        def emit(*w):
            nonlocal n_out
            n_out += 1
            out.append(' '.join(map(str, (n_out,) + w)))
            return n_out

        # The start values must come before the states: they get their own sorts.
        first = {}
        for nid, v0 in start.items():
            acc, width = None, 0
            for free, part in ((f, list(g)) for f, g in itertools.groupby(v0, lambda c: c == 'x')):
                s = emit('sort', 'bitvec', len(part))
                v = emit('state', s) if free else emit('const', s, ''.join(part))
                if free:
                    emit('next', s, v, v)
                width += len(part)
                acc = v if acc is None else emit('concat', emit('sort', 'bitvec', width), acc, v)
            first[nid] = acc
        for w in self.lines:
            nid, kind = int(w[0]), w[1]
            if kind == 'sort':
                new[nid] = emit(*w[1:])
                continue
            if kind in ('init', 'next') and int(w[3]) in (const if kind == 'next' else start):
                continue
            if nid in const:
                assert kind == 'state', w
                new[nid] = emit('constd', new[int(w[2])], const[nid])
                continue
            args = list(w[2:])
            # n = how many arguments are node numbers, m = how many to keep: the
            # name of a node comes last and is dropped
            nums = len(list(itertools.takewhile(lambda x: re.fullmatch(r'-?\d+', x), args)))
            n, m = {'const': (1, 2), 'constd': (1, 2), 'consth': (1, 2), 'uext': (2, 3), 'sext': (2, 3),
                    'slice': (2, 4), 'state': (1, 1), 'input': (1, 1), 'bad': (1, 1),
                    'constraint': (1, 1)}.get(kind, (nums, nums))
            args = args[:m]
            for i in range(n):
                a = int(args[i])
                args[i] = -new[-a] if a < 0 else new[a]
            new[nid] = emit(kind, *args)
            if nid in first:
                emit('init', args[0], new[nid], first[nid])
        return '\n'.join(out) + '\n'
