"""What texts, numbers and arrays can do, against Soli: the same text for both."""

from common import OPTIONS, Missing, Work, has, same

LETTERS = ["ab,", "aé ,", "xyz😀ß", " \t\nab", "ΑΣσ .a", "0123456789.-+e, ", "aB1Zz", "\r\nab"]


def quoted(s):
    for a, b in ("\\", "\\\\"), ('"', '\\"'), ("\n", "\\n"), ("\t", "\\t"), ("\r", "\\r"):
        s = s.replace(a, b)
    return f'"{s}"'


class Maker:
    def __init__(self, r):
        self.r = r
        self.lines = []

    def text(self, letters=None, longest=12):
        r = self.r
        letters = letters or r.choice(LETTERS)
        return "".join(r.choice(letters) for _ in range(r.randrange(0, r.choice([3, longest, 40]))))

    def part(self, s):
        """A piece of `s`, or something else."""
        if s and self.r.random() < 0.7:
            at = self.r.randrange(len(s))
            return s[at : at + self.r.randrange(0, 4)]
        return self.text(longest=3)

    def number(self):
        r = self.r
        how = r.random()
        if how < 0.3:
            return str(r.randrange(-(10 ** r.randrange(1, 20)), 10 ** r.randrange(1, 20)))
        if how < 0.5:
            return f"{r.uniform(-1000, 1000):.{r.randrange(0, 6)}f}"
        if how < 0.6:
            return f"{r.uniform(-1000, 1000):.{r.randrange(0, 18)}e}"
        return self.text("0123456789.-+e, ", 10)

    def of_text(self):
        r = self.r
        s = self.text()
        a, b, c = quoted(s), quoted(self.part(s)), quoted(self.text(longest=3))
        n = r.randrange(-6, 14)
        width = max(n, 0)
        filled = r.choice([f"{width}", f"{width}, {c}", f'{width}, "-"'])
        plain = "trim strip lstrip rstrip upcase downcase capitalize reverse length bytesize empty?"
        asks = "starts_with? ends_with? includes? contains? include? starts_with ends_with contains"
        return r.choice([
            f'{a}.split({b}).join("|")',
            f'{a}.lines.join("|")',
            f'{a}.chars.join("|")',
            f"{a}.{r.choice(plain.split())}",
            f"{a}.{r.choice(plain.split())}",
            f"{a}.{r.choice(asks.split())}({b})",
            f"{a}.{r.choice(asks.split())}({b})",
            f"{a}.index_of({b})",
            f"{a}.replace({b}, {c})",
            f"{a}.{r.choice(['lpad', 'rpad'])}({filled})",
            f"{a} * {width}",
            f"{a}.count({b})",
            f"{a}.substring({n})",
            f"{a}.substring({n}, {r.randrange(-3, 16)})",
            f"{a}.delete_{r.choice(['prefix', 'suffix'])}({b})",
            f"{a} == {r.choice([a, b, c])}",
            f"{a}.ord" if s else f"{a}.length",
        ])  # fmt: skip

    def of_number(self):
        r = self.r
        base = r.choice([2, 8, 10, 16, 36])
        digits = "".join(r.choice("0123456789abcdefxz-+") for _ in range(r.randrange(0, 9)))
        return r.choice([
            f"{quoted(self.number())}.to_i",
            f"{quoted(self.number())}.to_f",
            f"{quoted(digits)}.to_i({base})",
            f"{r.randrange(0, 10 ** r.randrange(1, 18))}.to_s({base})",
            f"{round(r.uniform(0, 1000), r.randrange(1, 8))!r}.round({r.randrange(-6, 14)})",
            f"{r.randrange(0, 20)}.clamp({r.randrange(-9, 10)}, {r.randrange(-9, 10)})",
        ])  # fmt: skip

    def of_array(self):
        r = self.r
        n, width = r.randrange(-6, 14), r.randrange(0, 9)
        if r.random() < 0.5:
            xs = [self.text(longest=3) for _ in range(r.randrange(1, 6))]
            one = quoted(r.choice(xs))
            all = ["min", "max", 'reverse.join(",")', f"includes?({one})", f"index_of({one})", "join", f"join({one})"]
            what = r.choice([*all, 'sort.join(",")'])
            return f"[{', '.join(map(quoted, xs))}].{what}"
        xs = [r.randrange(-5, 6) for _ in range(r.randrange(1, 8))]
        all = ["min", "max", "includes?(3)", "index_of(2)", "count(1)", "count { |x| x > 0 }", "empty?"]
        lists = ["reverse", f"take({width})", f"drop({width})", f"slice({n})", f"slice({n}, {r.randrange(-9, 9)})"]
        what = r.choice(all + [f'{l}.join(",")' for l in lists])
        return f"[{', '.join(map(str, xs))}].{what}"

    def statement(self, n):
        r = self.r
        how = r.randrange(24)
        if how == 0:
            text, name = quoted(self.number()), r.choice(["int", "float"])
            self.lines += [f"r{n} = try", f"  {name}({text}).to_s", "catch e", '  "bad"', "end", f"print(r{n})"]
        elif how == 1:
            self.lines += [f"for c in {quoted(self.text())}", '  print("<" + c + ">")', "end"]
        else:
            value = (self.of_text if how < 14 else self.of_number if how < 19 else self.of_array)()
            self.lines.append(f'print("[" + ({value}).to_s + "]")')


def one(r, work: Work):
    if not has("soli"):
        raise Missing("soli is not installed")
    m = Maker(r)
    for n in range(150):
        m.statement(n)
    text = "\n".join(m.lines) + "\n"
    want = work.in_soli(text)
    if want.returncode:
        raise AssertionError(f"Soli refuses it: {(want.stdout + want.stderr)[-600:]}")
    got = work.run(work.build(work.write("program.zs", text), *r.choice(OPTIONS)))
    same("Zeus and Soli", got.stdout + got.stderr, want.stdout)
