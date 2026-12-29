"""try, catch, finally and rescue in any order, against the same in Python."""

import sys

from common import OPTIONS, Skip, Work, no_places, same

PYTHON = '''import sys
sys.setrecursionlimit(10000)
class E(Exception): pass
def turn(i): return -(-i % 7) if i < 0 else i % 7
def at(xs, i):
    i = turn(i)
    if not 0 <= i < 5: raise E(f"index {i} is out of bounds (length 5)")
    return xs[i]
def put(xs, i, v):
    # The value is known before the place is looked at, as in Zeus.
    i = turn(i)
    if not 0 <= i < 5: raise E(f"index {i} is out of bounds (length 5)")
    xs[i] = v
def div(a):
    a = -(-a % 3) if a < 0 else a % 3
    if a == 0: raise E("division by zero")
    return 12 // a if a > 0 else -(12 // -a)
def resc(a, b):
    try: return a()
    except E: return b()
'''


class Maker:
    """Each part is made twice: for Zeus, and for Python."""

    def __init__(self, r):
        self.r = r
        self.names = 0
        self.functions = 0
        self.zeus, self.python = [], []

    def new(self, letter):
        self.names += 1
        return f"{letter}{self.names}"

    def out(self, depth, zeus, python=None):
        if zeus is not None:
            self.zeus.append("  " * depth + zeus)
        if python is not None:
            self.python.append("    " * depth + python)

    def value(self, vs, deep=2):
        r = self.r
        how = r.randrange(9 if deep else 3)
        if how <= 2:
            v = str(r.randrange(5)) if how == 0 else r.choice(vs)
            return v, v
        (a, x), (b, y) = self.value(vs, deep - 1), self.value(vs, deep - 1)
        if how <= 4:
            sign = "+-"[how - 3]
            return f"({a} {sign} {b})", f"({x} {sign} {y})"
        if how == 5:
            return f"xs[{a} % 7]", f"at(xs, {x})"
        if how == 6 and self.functions:
            f = f"f{r.randrange(self.functions)}"
            return f"{f}({a}, {b})", f"{f}({x}, {y})"
        if how == 7:
            return f"(12 / ({a} % 3))", f"div({x})"
        return f"({a} rescue {b})", f"resc(lambda: {x}, lambda: {y})"

    def condition(self, vs):
        (a, x), (b, y) = self.value(vs, 1), self.value(vs, 1)
        sign = self.r.choice(["<", ">", "==", "!="])
        return f"{a} {sign} {b}", f"{x} {sign} {y}"

    def block(self, depth, vs, deep, loop, last):
        """Whether nothing can come after it. `last`: in a `finally`."""
        vs = list(vs)
        self.out(depth, None, "pass")
        return any(self.statement(depth, vs, deep, loop, last) for _ in range(self.r.randrange(1, 4)))

    def valued(self, depth, vs, deep, loop, last, name):
        """A block whose last line is its value."""
        vs = list(vs)
        self.out(depth, None, "pass")
        for _ in range(self.r.randrange(0, 3)):
            self.statement(depth, vs, deep, loop, last)
        a, x = self.value(vs)
        self.out(depth, a, f"{name} = {x}")

    def caught(self, depth):
        e = self.new("e")
        self.out(depth, f"catch {e}", f"except E as {e}:")
        self.out(depth + 1, f"print({e})", f"print({e})")

    def finally_(self, depth, vs, deep):
        self.out(depth, "finally", "finally:")
        self.block(depth + 1, vs, deep - 1, False, True)

    def statement(self, depth, vs, deep, loop, last):
        r = self.r
        how = r.randrange(14)
        writable = [v for v in vs if v[0] != "i"]
        if how <= 1:
            v, (a, x) = self.new("v"), self.value(vs)
            self.out(depth, f"{v} = {a}", f"{v} = {x}")
            vs.append(v)
        elif how == 2 and writable:
            v, (a, x) = r.choice(writable), self.value(vs)
            self.out(depth, f"{v} = {a}", f"{v} = {x}")
        elif how == 3:
            a, x = self.value(vs)
            self.out(depth, f'print("p", {a})', f'print("p", {x})')
        elif how == 4:
            (a, x), (b, y) = self.value(vs, 1), self.value(vs, 1)
            self.out(depth, f"xs[{a} % 7] = {b}", f"put(xs, {x}, {y})")
        elif how == 5:
            a, x = self.condition(vs)
            self.out(depth, f'throw "t#{{{vs[0]}}}" if {a}', f'if {x}: raise E("t" + str({vs[0]}))')
        elif how == 6 and deep and r.random() < 0.6:
            a, x = self.condition(vs)
            self.out(depth, f"if {a}", f"if {x}:")
            one = self.block(depth + 1, vs, deep - 1, loop, last)
            self.out(depth, "else", "else:")
            two = self.block(depth + 1, vs, deep - 1, loop, last)
            self.out(depth, "end")
            return one and two
        elif how == 7 and deep:
            i, n = self.new("i"), r.randrange(1, 4)
            self.out(depth, f"for {i} in 0...{n}", f"for {i} in range({n}):")
            self.block(depth + 1, [*vs, i], deep - 1, True, last)
            self.out(depth, "end")
        elif how == 8 and not last:
            (a, x), (b, y) = self.condition(vs), self.value(vs)
            self.out(depth, f"return {b} if {a}", f"if {x}: return {y}")
        elif how == 9 and loop:
            word, python = r.choice([("break", "break"), ("next", "continue")])
            a, x = self.condition(vs)
            self.out(depth, f"{word} if {a}", f"if {x}: {python}")
        elif how == 10 and deep:
            v = self.new("v")
            self.out(depth, f"{v} = try", "try:")
            self.valued(depth + 1, vs, deep - 1, loop, last, v)
            self.caught(depth)
            self.valued(depth + 1, vs, deep - 1, loop, last, v)
            if r.random() < 0.4:
                self.finally_(depth, vs, deep)
            self.out(depth, "end")
            vs.append(v)
        elif deep:
            self.out(depth, "try", "try:")
            one, two = self.block(depth + 1, vs, deep - 1, loop, last), True
            catches = r.random() < 0.75
            if catches:
                self.caught(depth)
                two = self.block(depth + 1, vs, deep - 1, loop, last)
            if not catches or r.random() < 0.5:
                self.finally_(depth, vs, deep)
            self.out(depth, "end")
            return one and two
        return False

    def program(self):
        for n in range(5):
            self.out(0, f"def f{n}(a: Int, b: Int) -> Int", f"def f{n}(a, b):")
            self.out(1, "xs = [a, b, 3, 4, 5]", "xs = [a, b, 3, 4, 5]")
            vs = ["a", "b"]
            for _ in range(self.r.randrange(3, 8)):
                if self.statement(1, vs, 3, False, False):
                    break
            a, x = self.value(vs)
            self.out(1, a, f"return {x}")
            self.out(0, "end\n")
            self.functions += 1
        for n in range(5):
            for a in range(3):
                self.out(0, "try", "try:")
                self.out(1, *[f"print(f{n}({a}, {4 - a * 3}))"] * 2)
                self.out(0, "catch e", "except E as e:")
                self.out(1, *['print("main", e)'] * 2)
                self.out(0, "end")
        return "\n".join(self.zeus) + "\n", PYTHON + "\n".join(self.python) + "\n"


def one(r, work: Work):
    zeus, python = Maker(r).program()
    want = work.run(sys.executable, "-I", work.write("program.py", python))
    if want.returncode:
        raise Skip(f"Python: {want.stderr[-100:].strip()}")
    if len(want.stdout) > 400_000:
        raise Skip("it prints too much")
    got = work.run(work.build(work.write("program.zs", zeus), *r.choice(OPTIONS)))
    same("Zeus and Python", no_places(got.stdout + got.stderr), want.stdout)
