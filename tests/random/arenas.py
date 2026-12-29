"""Programs full of arenas, watched by an address sanitizer.

A line that the compiler refuses is taken out, so what is left is at the edge
of what it accepts. The program must use no memory that was given back, and
print what it prints when no arena gives anything back.
"""

import re
import threading

import watched
from common import Skip, Work, same

NAMES = {"S": "String", "A": "String[]", "M": "String[][]", "B": "Bag", "H": "Hash<String, String[]>", "V": "Val"}
TYPES = list(NAMES)
LAST = {
    "S": '"lit"',
    "A": '["d"]',
    "M": '[["d"]]',
    "B": 'Bag.new(["d"], "d", [["d"]], 1)',
    "H": '{"d" => ["d"]}',
    "V": "Val.Zero",
}
HEAD = """
enum Val
  Names(all: String[])
  One(text: String)
  Pair(text: String, all: String[])
  Rows(rows: String[][])
  Zero

  def some -> String[]
    match self
      Val.Names(a) => a,
      Val.Pair(_, a) => a,
      Val.One(t) => [t],
      Val.Rows(m) => row(m),
      _ => [],
    end
  end
end

def show_v(v: Val)
  print(v.variant)
  match v
    Val.Names(a) => show_a(a),
    Val.One(t) => print(t),
    Val.Pair(t, a) if t == "lit" => show_a(a),
    Val.Pair(t, a) => begin
      print(t)
      show_a(a)
    end
    Val.Rows(m) => show_m(m),
    Val.Zero => print(0),
  end
end

def last(a: String[]) -> String
  return "none" if a.length == 0

  a[a.length - 1]
end

def row(m: String[][]) -> String[]
  return [] if m.length == 0

  m[m.length - 1]
end

def show_a(a: String[])
  for x in a
    print(x)
  end
end

def show_m(m: String[][])
  for r in m
    show_a(r)
  end
end

def show_b(b: Bag)
  show_a(b.names)
  show_m(b.rows)
  print(b.label)
end

def show_h(h: Hash<String, String[]>)
  h.each do |k, v|
    print(k)
    show_a(v)
  end
end

def pick(a: String[], b: String[]) -> String[]
  return a if a.length > b.length

  b
end

def with_new(f: Fn(String[]) -> Void)
  f(["w#{1}"])
end

def with_row(m: String[][], f: Fn(String[]) -> Void)
  f(m[0]) if m.length > 0
end

def make(f: Fn() -> String[]) -> String[]
  f()
end

def add_made(m: String[][], f: Fn() -> String[])
  m.push(f())
end

def same<T>(x: T, xs: T[]) -> T
  xs.push(x)
  xs[0]
end
"""


class Maker:
    def __init__(self, r):
        self.r = r
        self.names = 0
        self.functions, self.methods = [], []
        self.lines = []

    def new(self, letter):
        self.names += 1
        return f"{letter}{self.names}"

    def value(self, t, vs, deep=0):
        r = self.r
        own = [v for v, x in vs if x == t]
        if own and r.random() < 0.55:
            return r.choice(own)
        if deep > 2:
            return LAST[t]
        fit = [f for f in self.functions if f[2] == t]
        if fit and r.random() < 0.3:
            return self.call(r.choice(fit), vs, deep + 1)

        def v(t):
            return self.value(t, vs, deep + 1)

        how, n = r.randrange(8), r.randrange(99)
        if t == "S":
            return [
                lambda: '"lit"',
                lambda: f'"v#{{{n}}}"',
                lambda: f"last({v('A')})",
                lambda: f"{v('B')}.label",
                lambda: f'({v("S")} + "p")',
                lambda: f'({v("S")} + "s")',
                lambda: f'"q#{{{v("S")}}}"',
                lambda: f"same({v('S')}, {v('A')})",
            ][how]()
        if t == "A":
            if r.random() < 0.12:
                return f"{v('V')}.some"
            return [
                lambda: f'["n#{{{n}}}"]',
                lambda: f"[{v('S')}]",
                lambda: f"row({v('M')})",
                lambda: f"{v('B')}.names",
                lambda: f"pick({v('A')}, {v('A')})",
                lambda: f"make() {{ {v('A')} }}",
                lambda: f'({v("H")}.get("k") ?? {v("A")})',
                lambda: f"same({v('A')}, {v('M')})",
            ][how]()
        if t == "M":
            return [
                lambda: f"[{v('A')}]",
                lambda: f"[{v('A')}, {v('A')}]",
                lambda: f"{v('B')}.rows",
                lambda: '[["z"]]',
                lambda: f"{v('M')}.filter {{ |x| x.length > 0 }}",
                lambda: f"[1, 2].map {{ |i| {v('A')} }}",
            ][how % 6]()
        if t == "V":
            return [
                lambda: f"Val.Names({v('A')})",
                lambda: f"Val.One({v('S')})",
                lambda: f"Val.Pair({v('S')}, {v('A')})",
                lambda: f"Val.Rows({v('M')})",
                lambda: "Val.Zero",
                lambda: f'Val.Pair("lit", {v("A")})',
            ][how % 6]()
        if t == "H":
            return f'{{"k" => {v("A")}}}' if how % 2 else f"{{{v('S')} => {v('A')}}}"
        if how < 6:
            return f"Bag.new({v('A')}, {v('S')}, {v('M')}, {n % 9})"
        return f"{v('B')}.with(label: {v('S')})"

    def call(self, f, vs, deep):
        return f"{f[0]}({', '.join(self.value(t, vs, deep) for t in f[1])})"

    def shown(self, v, t):
        return f"print({v})" if t == "S" else f"show_{t.lower()}({v})"

    def inside(self, depth, first, vs):
        """`first`, a block, and its end."""
        self.lines.append("  " * depth + first)
        self.block(depth + 1, vs)
        self.lines.append("  " * depth + "end")

    def block(self, depth, vs):
        vs = list(vs)
        for _ in range(self.r.randrange(2, 6)):
            self.statement(depth, vs)
        for v, t in vs:
            if t != "A?" and self.r.random() < 0.5:
                self.lines.append("  " * depth + self.shown(v, t))

    def statement(self, depth, vs):
        r, out = self.r, lambda text: self.lines.append("  " * depth + text)
        how = r.randrange(25)

        def v(t):
            return self.value(t, vs)

        def of(t):
            return [v for v, x in vs if x == t]

        if how < 3:
            t = r.choice(TYPES)
            name = self.new("v")
            if t == "A" and r.random() < 0.3:
                out(f"let {name}: String[]? = nil")
                vs.append((name, "A?"))
            else:
                out(f"{name} = {v(t)}")
                vs.append((name, t))
        elif how < 5 and vs:
            name, t = r.choice(vs)
            out(f"{name} = {v(t[0])}")
        elif how < 8:
            out(f"{v('A')}.push({v('S')})")
        elif how == 8:
            out(f"{v('M')}.push({v('A')})")
        elif how == 9 and of("B"):
            field, t = r.choice([("names", "A"), ("label", "S"), ("rows", "M")])
            out(f"{r.choice(of('B'))}.{field} = {v(t)}")
        elif how == 10 and of("H"):
            out(f"{r.choice(of('H'))}[{v('S')}] = {v('A')}")
        elif how in (11, 12) and of("AM"[how - 11]):
            name = r.choice(of("AM"[how - 11]))
            out(f"{name}[0] = {v('SA'[how - 11])} if {name}.length > 0")
        elif how in (13, 14) and depth < 4:
            self.inside(depth, "arena", vs)
        elif how == 15 and depth < 4:
            self.inside(depth, f"for {self.new('i')} in 0..1", vs)
        elif how == 16 and depth < 4:
            self.inside(depth, f"if {v('A')}.length > {r.randrange(3)}", vs)
        elif how in (17, 18) and self.functions:
            f = r.choice(self.functions)
            called = self.call(f, vs, 0)
            out(self.shown(called, f[2]) if f[2] else called)
        elif how == 19 and self.methods and of("B"):
            name, params = r.choice(self.methods)
            out(f"{r.choice(of('B'))}.{name}({', '.join(v(t) for t in params)})")
        elif how == 20:
            x = self.new("x")
            begin = r.choice(["with_new()", f"with_row({v('M')})"])
            self.inside(depth, f"{begin} do |{x}|", [*vs, (x, "A")])
        elif how == 21 and of("A?"):
            name = r.choice(of("A?"))
            self.inside(depth, f"if {name} != nil", [*(x for x in vs if x[0] != name), (name, "A")])
        elif how == 21:
            out(f"add_made({v('M')}) {{ {v('A')} }}")
        elif how in (22, 23) and depth < 4:
            n = self.new("")
            out(f"match {v('V')}")
            arms = [
                (f"Names(a{n})", [(f"a{n}", "A")]),
                (f"One(s{n})", [(f"s{n}", "S")]),
                (f"Pair(s{n}, a{n})", [(f"s{n}", "S"), (f"a{n}", "A")]),
                (f"Rows(m{n})", [(f"m{n}", "M")]),
            ]
            for arm, more in r.sample(arms, r.randrange(1, 4)):
                self.inside(depth + 1, f"Val.{arm} => begin", vs + more)
            out('  _ => print("no"),')
            out("end")
        elif how == 24:
            t, name = r.choice("SAMV"), self.new("v")
            z = f"z{name}"
            arm = {"S": f"One({z}) => {z}", "A": f"Names({z}) => {z}", "M": f"Rows({z}) => {z}", "V": "Zero => Val.Zero"}
            out(f"{name} = match {v('V')}")
            out(f"  Val.{arm[t]},")
            out(f"  _ => {v(t)},")
            out("end")
            vs.append((name, t))

    def params(self, least, most):
        types = [self.r.choice(TYPES) for _ in range(self.r.randrange(least, most))]
        vs = [(f"p{i}", t) for i, t in enumerate(types)]
        return types, vs, ", ".join(f"{v}: {NAMES[t]}" for v, t in vs)

    def program(self):
        r = self.r
        self.lines = ["struct Bag", "  names: String[]", "  label: String", "  rows: String[][]", "  n: Int"]
        fields = [("@names", "A"), ("@label", "S"), ("@rows", "M"), ("self", "B")]
        for i in range(r.randrange(1, 4)):
            types, vs, text = self.params(0, 3)
            self.lines += ["", f"  def m{i}" + (f"({text})" if text else "")]
            self.block(2, vs + fields)
            self.lines.append("  end")
            self.methods.append((f"m{i}", types))
        self.lines += ["end", *HEAD.split("\n")]
        for i in range(r.randrange(2, 6)):
            types, vs, text = self.params(1, 4)
            back = r.choice([*TYPES, None, None])
            self.lines.append(f"def f{i}({text})" + (f" -> {NAMES[back]}" if back else ""))
            self.block(1, vs)
            if back:
                self.lines.append("  " + self.value(back, vs))
            self.lines += ["end", ""]
            self.functions.append((f"f{i}", types, back))
        self.block(0, [])
        self.block(0, [])
        return self.lines


def accepted(work, lines):
    """The program without the lines that are refused."""
    for _ in range(60):
        wrong = work.errors(work.write("program.zs", "\n".join(lines) + "\n"))
        if not wrong:
            return
        for i in {d["span"]["line"] - 1 for d in wrong}:
            line = lines[i].strip()
            if re.match(r"(def|struct|enum|match|\w+ = match|Val\.|_ =>|end|else)\b|_ =>", line):
                raise Skip("a line that cannot go away is refused")
            opens = line.startswith("for ") or line.endswith("|") or line.startswith("if ")
            # The lines inside it stay.
            lines[i] = "if 1 > 0" if opens else ""
    raise Skip("there is always one more error")


once = threading.Lock()
compiled = []


def one(r, work: Work):
    with once:
        if not compiled:
            import atexit
            import tempfile

            folder = tempfile.TemporaryDirectory(prefix="zeus-watched-")
            atexit.register(folder.cleanup)
            compiled.append(watched.runtime(watched.MEMORY, folder.name))
    lines = Maker(r).program()
    accepted(work, lines)
    work.write("kept.zs", "\n".join(re.sub(r"^(\s*)arena$", r"\1if 1 > 0", l) for l in lines) + "\n")
    got, want = (
        watched.run(work, watched.build(work, f"{name}.zs", watched.MEMORY, compiled[0], name)) for name in ("program", "kept")
    )
    same("with and without arenas", got.stdout + no_name(got.stderr), want.stdout + no_name(want.stderr))


def no_name(text):
    return re.sub(r"(program|kept)\.zs", "", text)
