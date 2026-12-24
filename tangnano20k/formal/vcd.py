"""Small VCD reader for the counterexamples of yosys-smtbmc."""


def read(path):
    names, scope, vals, frames, t = {}, [], {}, [], None
    for line in open(path):
        w = line.split()
        if not w:
            continue
        if w[0] == '$scope':
            scope.append(w[2])
        elif w[0] == '$upscope':
            scope.pop()
        elif w[0] == '$var':
            names.setdefault(w[3], []).append('.'.join(scope[1:] + [w[4].lstrip('\\')]))
        elif line[0] == '#':
            if t is not None:
                frames.append((t, dict(vals)))
            t = int(line[1:])
        elif line[0] == 'b':
            for n in names.get(w[1], []):
                vals[n] = w[0][1:]
        elif line[0] in '01xz' and len(w) == 1:
            for n in names.get(line[1:].strip(), []):
                vals[n] = line[0]
    frames.append((t, dict(vals)))
    return frames


def hexv(v):
    return format(int(v, 2), '0%dx' % ((len(v) + 3) // 4)) if set(v) <= {'0', '1'} else v


if __name__ == '__main__':
    import sys
    fr = [f for t, f in read(sys.argv[1]) if t % 10 == 0]
    for n in sys.argv[2:]:
        print('%-26s' % n, ' '.join(hexv(f.get(n, '?')) for f in fr))
