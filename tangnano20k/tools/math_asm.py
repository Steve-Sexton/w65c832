#!/usr/bin/env python3
"""Assembler for the programs of the math unit.

  python math_asm.py                     all .math files of the project
  python math_asm.py cube.math ...       only these files
  python math_asm.py --check             write nothing. Exit code 1 if a file is missing or old
  python math_asm.py --init <folder>     the contents of the block RAM, for the build:
                                         math_init.vh (primitive SP) and math_program.txt (simulation)

For each <name>.math it writes 3 files next to the source. Commit them with the source.
  <name>.hex    the words, for $readmemh. @ is the address in the program memory
  <name>.lst    the listing: each source line, then its words with address and operation. The
                operation is made again from the word
  <name>.inc    for naken_asm: the addresses of the programs. For the user page also the bytes

How to write a program
  .page user                 or .page library. The first statement. The page has 256 words
  .program m33p              a program: the CPU starts it. It must reach END
  .subroutine cosine         only for CAL. It must reach RET or END
  next:                      a label inside a program
  MACC r3,r0; RND r12,30     operations. ; separates them
  speed = r5                 another name for a register
  HALF = q30(0.5)            a number. q30(x) is x times 2^30, rounded. q1 to q32 are possible
  .org 0x40                  continue at this address of the page
  # text                     a comment
Numbers can use + - * / << >> and ( ). A program can use the names of the library with CAL and
JMP. Upper and lower case are the same for operations, not for other names.

Operations, with D, A, B = registers:
  END D           MUL, MULU D,A,B,n     MACC A,B      RND D,n        CMP A,B       MOV D,B
  ADD, SUB, AND, OR, EOR, MIN, MAX D,A,B              ABS, CLZ D,A   SHR, SHL D,A,n
  SHRV, SHLV D,A,B,n                    LDC D,number  CNT n          LOOP, BF, BNF, JMP, CAL to
  RET
tb/math_model.py has the exact rules of the operations.

The assembler also follows each way through a program. It finds these errors:
- a way that runs past the last word of the program (END, RET or JMP is missing)
- a program that has no way to END, or a subroutine that has no way to RET or END
- CAL inside a subroutine, and RET without CAL
- LOOP without CNT before it. Each LOOP needs its own CNT, because a LOOP that ends leaves the count
  at 0. So a loop inside a loop is an error too: there is only one count
It does not find a program that has a way to END but never takes it: the time limit of the unit stops
such a program. It also does not find a LOOP that uses the rest of the count of a loop that ended with
BF, BNF or JMP.
"""
import argparse
import ast
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
PROJECT = os.path.dirname(os.path.dirname(HERE))
LIBRARY = os.path.join(HERE, "math_library.math")
SKIP = {".git", "graft", "build", "__pycache__", "node_modules", ".venv"}
PAGES = {"user": 0, "library": 256}

# Operation: number, operands. d a b: registers. n: 0 to 63. s: 0 to 31. c: 1 to 511.
# t: an address. w: 32 bits in the next word.
OPERATIONS = {
    "END": (0, "d"), "MUL": (1, "dabn"), "ADD": (2, "dab"), "SUB": (3, "dab"), "CMP": (4, "ab"),
    "MACC": (5, "ab"), "MOV": (6, "db"), "RND": (7, "dn"), "SHR": (8, "das"), "SHL": (9, "das"),
    "LOOP": (10, "t"), "BF": (11, "t"), "JMP": (12, "t"), "CNT": (13, "c"), "MULU": (14, "dabn"),
    "LDC": (15, "dw"), "AND": (16, "dab"), "OR": (17, "dab"), "EOR": (18, "dab"), "ABS": (19, "da"),
    "MIN": (20, "dab"), "MAX": (21, "dab"), "CLZ": (22, "da"), "SHRV": (23, "dabs"), "SHLV": (24, "dabs"),
    "BNF": (25, "t"), "CAL": (28, "t"), "RET": (29, ""),
}
NAMES = {number: name for name, (number, _) in OPERATIONS.items()}
PLACE = {"d": 5, "a": 10, "b": 15, "n": 20, "s": 20, "c": 20, "t": 20}
LIMITS = {"n": (0, 63), "s": (0, 31), "c": (1, 511), "t": (0, 511), "w": (-1 << 31, (1 << 32) - 1)}


class SourceError(Exception):
    """All errors of one source: a list of (line number, text)."""

    def __init__(self, errors, name="source"):
        self.errors = sorted(errors)
        super().__init__("\n".join("%s:%d: error: %s" % (name, line, text) for line, text in self.errors))


class Wrong(Exception):
    """One error. The caller knows the line."""


class Code:
    """The result of assemble()."""

    def __init__(self):
        self.page = None
        self.words = {}         # address -> word
        self.numbers = set()    # addresses of the second word of LDC
        self.line = {}          # address -> source line
        self.names = {}         # program or label -> address
        self.programs = {}      # name -> (".program" or ".subroutine", address, number of words)
        self.source = []        # source lines


# ---- words ----

def encode(name, **fields):
    """One word. The fields are d, a, b, n, s, c or t."""
    number, _ = OPERATIONS[name]
    for field, value in fields.items():
        number |= value << PLACE[field]
    return number


def decode(word):
    """The operation of one word as text. "?" if the assembler does not make such a word."""
    name = NAMES.get(word & 31)
    if name is None:
        return "?"
    texts, fields = [], {}
    for kind in OPERATIONS[name][1]:
        if kind == "w":
            texts.append("number")
            continue
        value = word >> PLACE[kind] & (31 if kind in "dab" else 63 if kind in "ns" else 511)
        if kind not in "dab" and not LIMITS[kind][0] <= value <= LIMITS[kind][1]:
            return "?"
        fields[kind] = value
        texts.append("r%d" % value if kind in "dab" else "0x%03x" % value if kind == "t" else "%d" % value)
    return (name + " " + ",".join(texts)).strip() if encode(name, **fields) == word else "?"


# ---- numbers and names of the source ----

def number_of(text, constants):
    """The value of a number text. It can have a fraction."""
    def value(node):
        if isinstance(node, ast.Constant) and type(node.value) in (int, float):
            return node.value
        if isinstance(node, ast.Name):
            if node.id not in constants:
                raise Wrong("unknown name '%s'" % node.id)
            if isinstance(constants[node.id], str):
                raise Wrong("'%s' is a register, not a number" % node.id)
            return constants[node.id]
        if isinstance(node, ast.UnaryOp) and isinstance(node.op, (ast.USub, ast.UAdd)):
            return -value(node.operand) if isinstance(node.op, ast.USub) else value(node.operand)
        if isinstance(node, ast.BinOp):
            x, y = value(node.left), value(node.right)
            if isinstance(node.op, (ast.LShift, ast.RShift)):
                if type(x) is not int or type(y) is not int or not 0 <= y <= 64:
                    raise Wrong("wrong shift in '%s'" % text)
                return x << y if isinstance(node.op, ast.LShift) else x >> y
            if isinstance(node.op, ast.Div):
                if not y:
                    raise Wrong("division by 0 in '%s'" % text)
                return x / y
            for kind, result in ((ast.Add, x + y), (ast.Sub, x - y), (ast.Mult, x * y)):
                if isinstance(node.op, kind):
                    return result
        if isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and len(node.args) == 1 and not node.keywords:
            bits = re.fullmatch(r"q([1-9]\d?)", node.func.id)
            if bits and int(bits[1]) <= 32:
                return round(value(node.args[0]) * (1 << int(bits[1])))
        raise Wrong("cannot read the number '%s'" % text)

    try:
        tree = ast.parse(text.strip(), mode="eval").body
    except (SyntaxError, ValueError):
        raise Wrong("cannot read the number '%s'" % text) from None
    try:
        return value(tree)
    except (OverflowError, ValueError):         # ValueError: infinite minus infinite
        raise Wrong("the number '%s' is too large" % text) from None


def integer_of(text, constants, kind):
    low, high = LIMITS[kind]
    value = number_of(text, constants)
    if type(value) is not int:
        raise Wrong("'%s' is not a whole number. Use for example q30( )" % text)
    if not low <= value <= high:
        raise Wrong("%s is not in the range %d to %d" % (text, low, high))
    return value


def register_of(text, constants):
    text = constants.get(text) if isinstance(constants.get(text), str) else text
    match = re.fullmatch(r"r(\d+)", text)
    if not match:
        raise Wrong("'%s' is not a register" % text)
    if int(match[1]) > 31:
        raise Wrong("there is no register %s, only r0 to r31" % text)
    return int(match[1])


# ---- assembler ----

def assemble(source, library=None, name="source"):
    """Text of a source -> Code. library: the Code of the library, for a source that uses its names.
    Raises SourceError with all errors that it finds."""
    code, errors, constants = Code(), [], {}
    code.source = source.splitlines()
    todo = []                                   # (address, line number, operation, operands, constants)
    places = {}                                 # program or label -> (line number, its program)
    pc, program = None, None
    outside = library.names if library else {}

    def new_name(text):
        if not re.fullmatch(r"[A-Za-z_]\w*", text) or not text.isascii():
            raise Wrong("'%s' is not a name" % text)
        if re.fullmatch(r"[rq]\d+", text) or text.upper() in OPERATIONS:
            raise Wrong("'%s' has a meaning already" % text)
        if text.lower() in {old.lower() for old in [*code.names, *outside]} or text in constants:
            raise Wrong("the name '%s' is there already" % text)

    def statement(text, number):
        nonlocal pc, program
        word, _, rest = text.partition(" ")
        rest = rest.strip()
        if word == ".page":
            if code.page is not None or rest not in PAGES:
                raise Wrong("write .page user or .page library, one time")
            code.page = pc = PAGES[rest]
            return
        if "=" in text:
            left, right = (part.strip() for part in text.split("=", 1))
            new_name(left)
            right = constants[right] if isinstance(constants.get(right), str) else right
            if re.fullmatch(r"r\d+", right):
                register_of(right, constants)
                constants[left] = right
            else:
                constants[left] = number_of(right, constants)
            return
        if code.page is None:
            raise Wrong("write .page user or .page library first")
        if word in (".program", ".subroutine"):
            new_name(rest)
            code.names[rest] = pc
            program = rest
            code.programs[rest] = word, pc, 0
            places[rest] = number, program
            return
        if word == ".org":
            place = code.page + number_of(rest, constants)
            if type(place) is not int or not pc <= place < code.page + 256:
                raise Wrong(".org must be a higher address of the page, up to 255")
            pc, program = place, None
            return
        if word.startswith("."):
            raise Wrong("unknown word '%s'" % word)
        if program is None:
            raise Wrong("write .program or .subroutine first")
        if text.endswith(":"):
            label = text[:-1].strip()
            new_name(label)
            code.names[label] = pc
            places[label] = number, program
            return
        if word.upper() not in OPERATIONS:
            raise Wrong("unknown operation '%s'" % word)
        size = 2 if word.upper() == "LDC" else 1
        if pc + size > code.page + 256:
            if pc <= code.page + 256:           # one time is enough
                pc = code.page + 1024
                raise Wrong("the page is full: 256 words")
            return
        todo.append((pc, number, word.upper(), [part.strip() for part in rest.split(",")] if rest else [], dict(constants)))
        for place in range(pc, pc + size):
            code.line[place] = number
            code.words[place] = 0
        if size == 2:
            code.numbers.add(pc + 1)
        kind, first, _ = code.programs[program]
        pc += size
        code.programs[program] = kind, first, pc - first

    for number, line in enumerate(code.source, 1):
        text = line.partition("#")[0].replace("\t", " ").strip()
        label = re.match(r"\s*([^\s:;=.,]+)\s*:(.*)", text)     # a label can stand in front of an operation
        parts = [label[1] + ":", *label[2].split(";")] if label else text.split(";")
        for part in parts:
            try:
                if part.strip():
                    statement(part.strip(), number)
            except Wrong as error:
                errors.append((number, str(error)))

    def target(text, known):
        if text in code.names:
            return code.names[text]
        if text in outside:
            return outside[text]
        value = integer_of(text, known, "t")
        if value in code.numbers or library and value in library.numbers:
            raise Wrong("address %s is the number of LDC, not an operation" % text)
        if value not in code.words and not (library and value in library.words):
            raise Wrong("there is no operation at address %s" % text)
        return value

    for place, number, operation, operands, known in todo:
        kinds = OPERATIONS[operation][1]
        try:
            if len(operands) != len(kinds):
                raise Wrong("%s needs %d operands, not %d" % (operation, len(kinds), len(operands)))
            fields = {}
            for kind, text in zip(kinds, operands):
                if kind in "dab":
                    fields[kind] = register_of(text, known)
                elif kind == "t":
                    fields[kind] = target(text, known)
                elif kind == "w":
                    code.words[place + 1] = integer_of(text, known, "w") & 0xFFFFFFFF
                else:
                    fields[kind] = integer_of(text, known, kind)
            code.words[place] = encode(operation, **fields)
        except Wrong as error:
            errors.append((number, str(error)))
    if not errors:
        for name, (number, owner) in places.items():
            _, first, size = code.programs[owner]
            if not size:
                errors.append((places[owner][0], "'%s' has no operation" % owner))
            elif not first <= code.names[name] < first + size:
                errors.append((number, "there is no operation after the label '%s' in '%s'" % (name, owner)))
    if code.page is None and not errors:
        errors.append((1, "there is no .page"))
    if not errors:
        errors = check_flow(code, library)
    if errors:
        raise SourceError(set(errors), name)
    return code


def check_flow(code, library=None):
    """Follows each way through each program. The docstring of the file says what it finds.
    -> list of (line, text)"""
    words = {**(library.words if library else {}), **code.words}
    owner = {}
    for part in filter(None, (library, code)):
        for name, (_, first, size) in part.programs.items():
            owner.update((place, name) for place in range(first, first + size))
    errors = set()
    for name, (kind, first, _) in code.programs.items():
        # One state: address, return address (None: not in a subroutine, -1: the caller is not known),
        # last line of this source (for a message about the library), and if there was a CNT for the next LOOP.
        inside = kind == ".subroutine"
        todo, seen = [(first, -1 if inside else None, code.line[first], inside)], set()
        found, ends = set(), False
        while todo:
            state = todo.pop()
            if state in seen:
                continue
            seen.add(state)
            place, back, line, counted = state
            line = code.line.get(place, line)
            operation, to, following = NAMES[words[place] & 31], words[place] >> 20 & 511, place + 1
            ends = ends or operation == "END" or operation == "RET" and back == -1
            ways = []                           # (next address, return address)
            if operation == "RET":
                if back is None:
                    found.add((line, "RET in '%s' without CAL" % name))
                elif back >= 0:
                    ways = [(back, None)]
            elif operation == "CAL":
                if back is not None:
                    found.add((line, "CAL in a subroutine: there is only one level"))
                elif following not in owner or owner[following] != owner[place]:
                    found.add((line, "nothing comes after CAL"))
                else:
                    ways = [(to, following)]
            elif operation != "END":
                if operation in ("JMP", "LOOP", "BF", "BNF"):
                    ways = [(to, back)]
                if operation == "LOOP" and not counted:
                    found.add((line, "LOOP without CNT before it. Each LOOP needs its own CNT"))
                if operation != "JMP":
                    following += operation == "LDC"
                    if following in owner and owner[following] == owner[place]:
                        ways.append((following, back))
                    else:
                        found.add((line, "'%s' runs past its last word. END, RET or JMP is missing" % owner[place]))
            ended = operation == "LOOP"         # the way after LOOP: the count is 0
            todo += [(way, back, line, operation == "CNT" or counted and not (ended and way == following)) for way, back in ways]
        if not ends and not found:
            found.add((code.line[first], "'%s' has no way to %s" % (name, "RET or END" if inside else "END")))
        errors |= found
    return sorted(errors)


# ---- output ----

def hex_text(code, name):
    lines, last = ["// %s, made by math_asm.py. 1 word of 32 bits in each line." % name], None
    for place in sorted(code.words):
        if place - 1 != last:
            lines.append("@%03x" % place)
        lines.append("%08x" % code.words[place])
        last = place
    return "\n".join(lines) + "\n"


def listing_text(code, name):
    page = next(page for page, first in PAGES.items() if first == code.page)
    lines = ["%s, made by math_asm.py. Page: %s, %d of 256 words" % (name, page, len(code.words)), "",
             " line  source", "         address word      operation", ""]
    places = {}
    for place in sorted(code.words):
        places.setdefault(code.line[place], []).append(place)
    for number, line in enumerate(code.source, 1):
        lines.append(("%5d  %s" % (number, line)).rstrip())
        for place in places.get(number, []):
            word = code.words[place]
            text = "number %d" % (word - (word >> 31 << 32)) if place in code.numbers else decode(word)
            lines.append("         %03x     %08x  %s" % (place, word, text))
    lines += ["", "Programs", "         address words  start  name"]
    for program, (kind, first, size) in code.programs.items():
        note = "" if kind == ".program" else " (subroutine)"
        lines.append("         %03x     %5d  0x%02x   %s%s" % (first, size, first & 255, program, note))
    return "\n".join(lines) + "\n"


def include_text(code, name):
    stem = re.sub(r"\W", "_", os.path.splitext(name)[0])
    start = "START (0x803a)" if code.page == 0 else "START_LIB (0x803b)"
    lines = ["; Made by tangnano20k/tools/math_asm.py from %s. Do not change this file." % name,
             "; Include it in front of the code that uses its names: naken_asm needs that.%s"
             % (" Jump over the bytes." if code.page == 0 else ""),
             "; Programs of the math unit: numbers for %s." % start]
    for program, (kind, first, _) in code.programs.items():
        if kind == ".program":
            lines.append("MATH_%s equ 0x%02x" % (program.upper(), first & 255))
    if code.page == 0 and code.words:
        first, last = min(code.words), max(code.words)
        lines += ["", "; To load them: write %s_FIRST to PADDR (0x803e). Then write all bytes to" % stem.upper(),
                  "; PROGRAM (0x803d), one after the other. The low byte of each word is first.",
                  "%s_FIRST equ 0x%02x" % (stem.upper(), first), "%s_BYTES equ %d" % (stem.upper(), 4 * (last - first + 1)),
                  "%s_code:" % stem]
        for place in range(first, last + 1, 4):
            words = [code.words.get(n, 0) for n in range(place, min(place + 4, last + 1))]
            lines.append("  .db " + ", ".join("0x%02x" % (word >> 8 * n & 255) for word in words for n in range(4)))
    return "\n".join(lines) + "\n"


def image(*codes):
    """512 words: the program memory after the bitstream is loaded. An empty word is 0 (END r0)."""
    words = [0] * 512
    for code in codes:
        for place, word in code.words.items():
            words[place] = word
    return words


def init_texts(words):
    """The block RAM of 1024 x 16 bits, the low half of a word first. -> (math_init.vh, math_program.txt)"""
    halves = [half for word in words for half in (word & 0xFFFF, word >> 16)]
    rows = [halves[n:n + 16] for n in range(0, 1024, 16)]
    rows = ["".join("%04x" % half for half in reversed(row)) for row in rows]
    return ("".join("  .INIT_RAM_%02X (256'h%s),\n" % (n, row) for n, row in enumerate(rows)),
            "".join("%04x\n" % half for half in halves))


# ---- files ----

def read(path):
    with open(path, encoding="utf-8") as fp:
        return fp.read()


def load_library():
    return assemble(read(LIBRARY), name=os.path.basename(LIBRARY))


def load(path, library):
    """Code of one file. The library itself does not see another library."""
    if os.path.abspath(path) == LIBRARY:
        return library
    code = assemble(read(path), library, os.path.basename(path))
    if code.page:
        raise SourceError([(1, "only math_library.math can use the library page")], os.path.basename(path))
    return code


def outputs(path, library):
    """-> {path of the file: text}"""
    name, stem = os.path.basename(path), os.path.splitext(path)[0]
    if os.path.exists(stem + ".asm"):
        text = "%s.asm has the same name. Its .hex and .lst would be the same files" % os.path.basename(stem)
        raise SourceError([(1, text)], name)
    code = load(path, library)
    return {stem + ".hex": hex_text(code, name), stem + ".lst": listing_text(code, name),
            stem + ".inc": include_text(code, name)}


def find():
    found = []
    for folder, folders, files in os.walk(PROJECT):
        folders[:] = [name for name in folders if name not in SKIP]
        found += [os.path.join(folder, name) for name in files if name.endswith(".math")]
    return sorted(found)


def write(path, text):
    with open(path, "w", encoding="utf-8", newline="\n") as fp:
        fp.write(text)


def main(arguments=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("files", nargs="*", help=".math files. Without one: all of the project")
    parser.add_argument("--check", action="store_true", help="write nothing, compare only")
    parser.add_argument("--init", metavar="FOLDER", help="write math_init.vh and math_program.txt there, and nothing else")
    options = parser.parse_args(arguments)
    try:
        library = load_library()
    except SourceError as error:
        print(error)
        return 1
    if options.init:
        os.makedirs(options.init, exist_ok=True)
        for name, text in zip(("math_init.vh", "math_program.txt"), init_texts(image(library))):
            write(os.path.join(options.init, name), text)
        return 0
    failed = old = 0
    paths = [os.path.abspath(path) for path in options.files] or find()
    for path in paths:
        try:
            files = outputs(path, library)
        except (SourceError, OSError) as error:
            failed += 1
            print(error)
            continue
        for out, text in files.items():
            if os.path.exists(out) and read(out) == text:
                continue
            old += 1
            print("%s %s" % ("FAIL missing or old:" if options.check else "wrote", os.path.basename(out)))
            if not options.check:
                write(out, text)
    print("%d source files, %d with errors, %d files %s"
          % (len(paths), failed, old, "missing or old" if options.check else "written"))
    if old and options.check:
        print("Run python tools/math_asm.py in the folder tangnano20k.")
    return 1 if failed or old and options.check else 0


if __name__ == "__main__":
    sys.exit(main())
