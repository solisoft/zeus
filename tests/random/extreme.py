"""Every function of the language, with the values where a mistake would hide:
the smallest and the largest integers, `nan`, sizes below 0, empty texts and
texts that are not UTF-8.

The program must do the same with and without optimisations, and touch no memory
that is not its own: an answer that LLVM may choose freely differs between the
two, or a sanitizer sees it.
"""

import watched
from common import Work, same



class Least(int):
    """No sign can be before 9223372036854775808, which is too large."""

    def __str__(self):
        return "0x8000000000000000"

    __repr__ = __str__

    def __format__(self, _):
        return str(self)


LOW, HIGH = Least(-(2**63)), 2**63 - 1
INTS = [LOW, LOW + 1, -(2**62), -(2**53), -(2**32), -(2**31) - 1, -(2**31), -129, -128, -65, -64, -2, -1, 0, 1, 2, 3, 7, 10]
INTS += [16, 31, 32, 36, 37, 63, 64, 65, 127, 128, 255, 256, 32767, 32768, 55296, 65535, 65536, 1114111, 1114112]
INTS += [2**31 - 1, 2**31, 2**32, 2**53, 2**61, 2**62, HIGH - 1, HIGH]
# For what makes something of this size.
SIZES = [LOW, LOW + 1, -(2**32), -2, -1, 0, 1, 2, 3, 7, 8, 9, 100, 2**60, 2**61, 2**62, HIGH - 1, HIGH]
FLOATS = ["(0.0 / 0.0)", "(1.0 / 0.0)", "(-1.0 / 0.0)", "-0.0", "0.0", "0.1", "0.5", "-0.5", "1.5", "2.5", "-2.5", "1e-5"]
FLOATS += ["5e-324", "2.2250738585072014e-308", "1.7976931348623157e308", "-1.7976931348623157e308", "1e18", "1e16"]
FLOATS += ["9223372036854774784.0", "9223372036854775808.0", "-9223372036854775808.0", "-9223372036854777856.0", "1e19"]
FLOATS += ["0.49999999999999994", "4503599627370497.5", "1.005", "123456.789", "3.4028235677973366e38", "65520.0", "1e300"]
TEXTS = ['""', '" "', '"a"', '"é"', '"\\0"', '"👍🏽"', '"ß"', '"İ"', '"aab"', '"a,b,,c"', '"x" * 100', '"é" * 40', '"\\r\\n"', '"a\\n\\nb"']
TEXTS += ['"é".byteslice(0, 1)', '"é".byteslice(1, 1)', '"👍".byteslice(0, 3)', '"-9223372036854775808"', '"9223372036854775807"']
TEXTS += ['"9223372036854775808"', '"-9223372036854775809"', '"1e400"', '"-1e-400"', '"nan"', '"inf"', '"0x1f"', '" 12 "', '"+5"']
TEXTS += ['"1_000"', '"-"', '"."', '"1."', '".5"', '"1e"', '"12abc"', '"0" * 400 + "1"', '"1" * 400', '"0." + "0" * 400 + "1"']
WHOLES = ["[]", "[5]", "[1, 2, 3]", f"[{LOW}, {HIGH}]", f"[{HIGH}, 1]", f"[{LOW}, -1]", "Array.new(70, 3)", "[3, 1, 2, 1, 3, 0, -1, 7, 9]"]
REALS = ["[]", "[0.5]", "[1.5, 0.0 / 0.0, 2.5]", "[-0.0, 0.0]", "[1e308, 1e308]", "Array.new(70, 0.1)", "[1.0 / 0.0, -1.0 / 0.0]"]

HEAD = """
def shown(n: Int, text: String)
  print(n, text.bytesize, text.byteslice(0, [text.bytesize, 200].min).bytes)
end

def pick(xs: Int[], i: Int) -> Int
  xs[i]
end

def lane(xs: Float[], i: Int) -> Float
  xs.load(i).sum
end

# At the end, or just past it.
def near_i(xs: Int[], by: Int) -> Int
  xs[xs.length + by]
end

def near_f(xs: Float[], by: Int) -> Float
  xs.load(xs.length + by).sum
end

def near_t(s: String, by: Int, count: Int) -> String
  s.byteslice(s.bytesize + by, count)
end

def near_c(s: String, by: Int, to: Int) -> String
  s.substring(s.length + by, to)
end
"""


class Maker:
    def __init__(self, r):
        self.r = r

    def pick(self, *kinds):
        return self.r.choice(kinds)()

    def size(self):
        return self.r.choice([str(self.r.choice(SIZES)), f"n{self.r.randrange(4)}", str(self.r.randrange(-3, 12))])

    def int(self, depth=2):
        r = self.r
        if depth == 0 or r.random() < 0.3:
            return r.choice([str(r.choice(INTS)), f"i{r.randrange(4)}", str(r.randrange(-9, 70))])
        a, b = (lambda: self.int(depth - 1)), (lambda: self.int(depth - 1))
        return r.choice(
            [
                lambda: f"({a()} {r.choice(['+', '-', '*', '/', '%', '<<', '>>', '&', '|', '^'])} {b()})",
                lambda: f"(-({a()}))",
                lambda: f"({a()}).{r.choice(['abs', 'to_i', 'to_byte.to_i', 'to_i8.to_i', 'to_i16.to_i', 'to_i32.to_i'])}",
                lambda: f"({a()}).{r.choice(['gcd', 'lcm', 'pow'])}({b()})",
                lambda: f"({a()}).clamp({b()}, {self.int(0)})",
                lambda: f"[{a()}, {b()}].{r.choice(['min', 'max', 'sum'])}",
                lambda: f"({self.float(depth - 1)}).{r.choice(['to_i', 'round', 'floor', 'ceil'])}",
                lambda: f"int({self.float(depth - 1)})",
                lambda: f"int({self.text(0)})",
                lambda: f"({self.text(depth - 1)}).{r.choice(['length', 'bytesize', 'to_i', 'ord', 'lines.length', 'chars.length'])}",
                lambda: f"({self.text(0)}).to_i({r.choice(INTS)})",
                lambda: f"({self.text(0)}).byte({a()})",
                lambda: f"({self.text(0)}).{r.choice(['index_of', 'count'])}({self.text(0)})",
                lambda: f"({self.ints(depth - 1)}).{r.choice(['length', 'sum', 'pop'])}",
                lambda: f"(({self.ints(depth - 1)}).{r.choice(['min', 'max', 'first', 'last'])} ?? {self.int(0)})",
                lambda: f"({self.ints(0)}).{r.choice(['index_of', 'count'])}({a()})",
                lambda: f"({self.ints(0)}).dot({self.ints(0)})",
                lambda: f"pick({self.ints(0)}, {a()})",
                lambda: f"near_i({self.ints(depth - 1)}, {r.randrange(-3, 3)})",
            ]
        )()

    def float(self, depth=2):
        r = self.r
        if depth == 0 or r.random() < 0.3:
            return r.choice([r.choice(FLOATS), f"f{r.randrange(4)}"])
        a = lambda: self.float(depth - 1)
        return r.choice(
            [
                lambda: f"({a()} {r.choice(['+', '-', '*', '/'])} {a()})",
                lambda: f"({a()}).{r.choice(['abs', 'sqrt', 'to_f', 'to_f32.to_f', 'to_f16.to_f'])}",
                lambda: f"({a()}).round({r.choice(INTS)})",
                lambda: f"({a()}).clamp({a()}, {self.float(0)})",
                lambda: f"({a()}).pow({r.choice([a, lambda: self.int(0)])()})",
                lambda: f"({self.int(depth - 1)}).{r.choice(['to_f', 'sqrt', 'to_f32.to_f', 'to_f16.to_f'])}",
                lambda: f"[{a()}, {a()}].{r.choice(['min', 'max', 'sum'])}",
                lambda: f"({self.text(0)}).to_f",
                lambda: f"float({self.text(0)})",
                lambda: f"({self.reals(depth - 1)}).sum",
                lambda: f"(({self.reals(0)}).{r.choice(['min', 'max', 'first', 'last'])} ?? 0.25)",
                lambda: f"({self.reals(0)}).dot({self.reals(0)})",
                lambda: f"lane({self.reals(0)}, {self.int(depth - 1)})",
                lambda: f"near_f({self.reals(0)}, {r.randrange(-6, 3)})",
            ]
        )()

    def text(self, depth=2):
        r = self.r
        if depth == 0 or r.random() < 0.3:
            return r.choice([r.choice(TEXTS), f"t{r.randrange(4)}"])
        a = lambda: self.text(depth - 1)
        return r.choice(
            [
                lambda: f"({a()} + {a()})",
                lambda: f"({a()}) * {self.size()}",
                lambda: f"({a()}).{r.choice(['trim', 'lstrip', 'rstrip', 'upcase', 'downcase', 'capitalize', 'reverse', 'inspect'])}",
                lambda: f"({a()}).{r.choice(['delete_prefix', 'delete_suffix'])}({self.text(0)})",
                lambda: f"({a()}).replace({self.text(0)}, {self.text(0)})",
                lambda: f"({a()}).{r.choice(['lpad', 'rpad'])}({self.size()}, {self.text(0)})",
                lambda: f"({a()}).substring({self.int(depth - 1)}, {self.int(0)})",
                lambda: f"({a()}).substring({self.int(depth - 1)})",
                lambda: f"({a()}).byteslice({self.int(depth - 1)}, {self.int(0)})",
                lambda: f"({a()}).split({self.text(0)}).join({self.text(0)})",
                lambda: f"({a()}).{r.choice(['lines', 'chars', 'split'])}.inspect",
                lambda: f"near_t({a()}, {r.randrange(-3, 3)}, {self.int(0)})",
                lambda: f"near_c({a()}, {r.randrange(-3, 3)}, {self.int(0)})",
                lambda: f"({self.int(depth - 1)}).chr",
                lambda: f"({self.int(depth - 1)}).to_s({r.choice(INTS)})",
                lambda: f"({self.float(depth - 1)}).to_s",
                lambda: f"({self.ints(depth - 1)}).inspect",
                lambda: f"({self.reals(depth - 1)}).join({self.text(0)})",
                lambda: f"({a()}).bytes.slice({self.int(0)}, {self.int(0)}).to_s",
            ]
        )()

    def ints(self, depth=1):
        r = self.r
        if depth == 0 or r.random() < 0.3:
            return r.choice([r.choice(WHOLES[1:]), f"a{r.randrange(3)}"])
        a = lambda: self.ints(depth - 1)
        return r.choice(
            [
                lambda: f"({a()}).{r.choice(['take', 'drop'])}({self.int(0)})",
                lambda: f"({a()}).slice({self.int(0)}, {self.int(0)})",
                lambda: f"({a()}).slice({self.int(0)})",
                lambda: f"({a()}).{r.choice(['sort', 'reverse'])}",
                lambda: f"({a()}).sort_by {{ |x| x.to_f * {self.float(0)} }}",
                lambda: f"({a()} + {a()})",
                lambda: f"Array.new({self.size()}, {self.int(0)})",
                lambda: f"Int.from_bytes(({a()}).to_bytes.take({r.randrange(20)}))",
                lambda: f"({a()}).map {{ |x| x {r.choice('+-*/%&|^')} {self.int(0)} }}",
            ]
        )()

    def reals(self, depth=1):
        r = self.r
        if depth == 0 or r.random() < 0.3:
            return r.choice([r.choice(REALS[1:]), f"b{r.randrange(3)}"])
        a = lambda: self.reals(depth - 1)
        return r.choice(
            [
                lambda: f"({a()}).{r.choice(['sort', 'reverse'])}",
                lambda: f"({a()}).slice({self.int(0)}, {self.int(0)})",
                lambda: f"Array.new({self.size()}, {self.float(0)})",
                lambda: f"({a()}).map {{ |x| x * {self.float(0)} }}",
            ]
        )()


def program(r):
    make = Maker(r)
    out = [HEAD]
    # The program cannot know these while it is compiled.
    out.append("seed = System.argv.length")
    for n in range(4):
        out.append(f"i{n} = {r.choice(INTS)}\ni{n} = 1 if seed > 5")
        out.append(f"n{n} = {r.choice(SIZES)}\nn{n} = 1 if seed > 5")
        out.append(f"f{n} = {r.choice(FLOATS)}\nf{n} = 1.0 if seed > 5")
        out.append(f"t{n} = {r.choice(TEXTS)}\nt{n} = \"b\" if seed > 5")
    for n in range(3):
        out.append(f"let a{n}: Int[] = {r.choice(WHOLES)}\na{n}.push(1) if seed > 5")
        out.append(f"let b{n}: Float[] = {r.choice(REALS)}\nb{n}.push(1.0) if seed > 5")
    for n in range(120):
        made = r.choice([make.int, make.float, make.text, lambda: make.ints(2), lambda: make.reals(2)])()
        out.append(f"try\n  shown({n}, ({made}).inspect)\ncatch e\n  shown({n}, e)\nend")
    return "\n".join(out) + "\n"


def accepted(work, text):
    """The program without what the compiler refuses."""
    lines = text.split("\n")
    for _ in range(30):
        wrong = work.errors(work.write("program.zs", "\n".join(lines) + "\n"))
        if not wrong:
            return "\n".join(lines) + "\n"
        for at in sorted({d["span"]["line"] - 1 for d in wrong}, reverse=True):
            if not lines[at].startswith("  shown("):
                raise AssertionError(f"line {at + 1} is refused: {wrong[0]['message']}")
            del lines[at - 1 : at + 4]
    raise AssertionError("a refused line comes back")


def one(r, work: Work):
    source = "program.zs"
    accepted(work, program(r))
    want = None
    for options in ([], ["-O0"], ["--native"]):
        done = work.run(work.build(source, *options))
        if done.returncode:
            raise AssertionError(f"it stops with {options}: {done.returncode} {done.stderr[:900]}")
        want = want or done.stdout
        same(f"with {options}", done.stdout, want)
    done = watched.run(work, watched.build(work, source, watched.MEMORY, watched.kept(watched.MEMORY), "watched"))
    same("with the sanitizer", done.stdout, want)
