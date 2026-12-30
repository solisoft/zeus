"""Loops for the graphics card, through Vulkan, against the same on the cores:
what they compute, the errors they give back, and the arrays that go there and
return. `page.py` has the same programs in a browser."""

import re

import watched
from common import OPTIONS, Missing, Work, same

INTS = {"a": "Int", "b": "Int", "c": "Int32", "d": "Int16", "e": "Int8", "f": "Byte"}
FLOATS = {"x": "Float32", "y": "Float32", "z": "Float16"}
OTHERS = {"t": "Bool"}
KINDS = INTS | FLOATS | OTHERS


class Turn:
    """The body of a loop. An array that it writes is only used at `i`."""

    def __init__(self, r, names, writes, scalars, wrong):
        self.r, self.names, self.writes, self.scalars, self.wrong = r, names, writes, scalars, wrong
        self.ints, self.floats, self.count = ["i", *scalars], [], 0
        if len(scalars) > 1:
            self.floats = ["u", "v", "spot.x", "near(spot)"]

    def at(self, name):
        if name in self.writes:
            return "i"
        # The index stays inside, unless the program has to fail.
        if self.wrong and self.r.random() < 0.3:
            return self.r.choice([f"i + {self.r.randint(0, 3)}", f"i * {self.r.randint(1, 3)}", "i - 1"])
        return self.r.choice(["i", "i", f"(i * {self.r.randint(1, 9)} + {self.r.randint(0, 9)}) % n", "n - 1 - i"])

    def int(self, depth=0):
        r = self.r
        way = r.random()
        if depth > 2 or way < 0.3:
            return r.choice([*self.ints, str(r.randint(-9, 99)), "n"])
        if way < 0.5:
            name = r.choice([n for n in self.names if n in INTS] or ["i"])
            return name if name == "i" else f"{name}[{self.at(name)}]"
        a, b = self.int(depth + 1), self.int(depth + 1)
        return r.choice([
            f"({a} + {b})",
            f"({a} - {b})",
            f"({a} % 1000 * ({b} % 100))",
            f"({a} / {r.choice([2, 3, 7, -5])})",
            f"({a} % {r.choice([2, 10, 97, -8])})",
            f"({a} & {b})",
            f"({a} | {b})",
            f"({a} ^ {b})",
            f"({a} >> {r.randint(0, 9)})",
            f"({a} % 1000 << {r.randint(0, 9)})",
            f"[{a}, {b}].{r.choice(['min', 'max'])}",
            f"(-{a})",
            f"({a}).abs",
            f"mix({a} % 500, {b} % 500)",
            f"({self.float(depth + 1)}).{r.choice(['round', 'floor', 'ceil', 'to_i'])}",
        ])  # fmt: skip

    def float(self, depth=0):
        """Quarters, of a size that 32 bits hold: the answer is exact."""
        r = self.r
        way = r.random()
        if depth > 2 or way < 0.3:
            return r.choice([*self.floats, f"({self.int(3)} % 512).to_f32"])
        if way < 0.6:
            name = r.choice([n for n in self.names if n in FLOATS] or ["i"])
            return "i.to_f32" if name == "i" else f"{name}[{self.at(name)}]"
        a, b = self.float(depth + 1), self.float(depth + 1)
        return r.choice([
            f"({a} + {b})",
            f"({a} - {b})",
            f"({a} * {r.choice(['2', '0.5', '3', '-1'])})",
            f"(({a} % 32) * ({b} % 32))",
            f"[{a}, {b}].{r.choice(['min', 'max'])}",
            f"({a}).abs",
            f"near(Place.new(x: {a} % 64, y: {b} % 64))",
        ])  # fmt: skip

    def bool(self, depth=0):
        r = self.r
        way = r.random()
        if depth < 2 and way < 0.3:
            return f"({self.bool(depth + 1)} {r.choice(['and', 'or'])} {self.bool(depth + 1)})"
        if way < 0.4:
            return f"(not {self.bool(depth + 1)})"
        if way < 0.45 and self.floats[:1] == ["u"]:
            return "g"
        if way < 0.5 and "t" in self.names:
            return f"t[{self.at('t')}]"
        sign = r.choice(["<", "<=", ">", ">=", "==", "!="])
        if way < 0.75:
            return f"({self.int(1)} {sign} {self.int(1)})"
        if way < 0.85:
            return f"({self.int(1)}).{r.choice(['even?', 'odd?', 'zero?'])}"
        return f"({self.float(1)} {sign} {self.float(1)})"

    def value(self, name):
        kind = KINDS[name]
        if kind == "Bool":
            return self.bool()
        if kind == "Float32":
            return f"(({self.float()} * 4).round % 4000).to_f32 * 0.25"
        if kind == "Float16":
            return f"((({self.float()} * 4).round % 400).to_f32 * 0.25).to_f16"
        e = self.int()
        if kind == "Int":
            return e if self.r.random() < 0.5 else f"{e} % 100_000"
        end = {"Int32": ("% 1_000_000", "to_i32"), "Int16": ("% 30_000", "to_i16"), "Int8": ("% 120", "to_i8")}
        more, to = end.get(kind, ("", "to_byte"))
        return f"({e} {more}).{to}"

    def line(self, depth, loop=False):
        r, p = self.r, "  " * depth
        way = r.random()
        self.count += 1
        if way < 0.15:
            name = f"k{self.count}"
            made = [f"{p}{name} = {self.int()}"]
            self.ints.append(name)
            return made
        if way < 0.25:
            name = f"g{self.count}"
            made = [f"{p}{name} = {self.float()}"]
            self.floats.append(name)
            return made
        if way < 0.4 and depth < 5:
            made = [f"{p}if {self.bool()}", *self.inside(depth + 1, loop)]
            if r.random() < 0.4:
                made += [p + "else", *self.inside(depth + 1, loop)]
            return [*made, p + "end"]
        if way < 0.5 and depth < 4:
            j = f"j{self.count}"
            to = f"{r.choice(['...', '..'])}{r.randint(0, 6)}"
            before = len(self.ints)
            self.ints.append(j)
            made = [f"{p}for {j} in {r.randint(-1, 2)}{to}", *self.inside(depth + 1, True), p + "end"]
            del self.ints[before:]
            return made
        if way < 0.57 and depth < 4:
            w = f"w{self.count}"
            made = [f"{p}{w} = {r.randint(0, 5)}", f"{p}while {w} < {r.randint(3, 9)}", f"{p}  {w} += {r.randint(1, 3)}"]
            return [*made, *self.inside(depth + 1, True), p + "end"]
        others = sorted(n for n in self.names if n not in self.writes and KINDS[n] in ("Int", "Int32", "Float32"))
        if way < 0.59 and depth < 3 and others:
            name, e, j = r.choice(others), f"e{self.count}", f"j{self.count}"
            ints, floats = len(self.ints), len(self.floats)
            (self.floats if name in FLOATS else self.ints).append(e)
            self.ints.append(j)
            some = [f"{p}  break if {j} > {r.randint(1, 9)}", *self.inside(depth + 1, True)]
            if r.random() < 0.5:
                made = [f"{p}{name}.each_with_index do |{e}, {j}|", *some, p + "end"]
            else:
                made = [f"{p}{j} = 0", f"{p}for {e} in {name}", f"{p}  {j} += 1", *some, p + "end"]
            del self.ints[ints:], self.floats[floats:]
            return made
        if way < 0.62:
            word = "break" if loop and r.random() < 0.5 else "next"
            return [f"{p}{word} if {self.bool()}"]
        if way < 0.65 and self.wrong:
            return [r.choice([
                f"{p}throw \"no\" if i == {r.randint(0, 9)}",
                f"{p}assert({self.bool()})",
                f"{p}q{self.count} = 100 / ({self.int(2)} - {r.randint(0, 9)})",
                f"{p}q{self.count} = ({self.int(2)} + 1) * 1_000_000_007",
            ])]  # fmt: skip
        name = r.choice(sorted(self.writes))
        if KINDS[name] in ("Int", "Float32") and r.random() < 0.2:
            more = f"{self.int(1)} % 50" if KINDS[name] == "Int" else f"({self.int(1)} % 50).to_f32"
            return [f"{p}{name}[i] += {more}"]
        return [f"{p}{name}[i] = {self.value(name)}"]

    def inside(self, depth, loop):
        # What a block names is gone after it.
        ints, floats = len(self.ints), len(self.floats)
        lines = [l for _ in range(self.r.randint(1, 3)) for l in self.line(depth, loop)]
        del self.ints[ints:], self.floats[floats:]
        return lines


def loop(r, names, scalars, wrong, length="n"):
    names = r.sample(sorted(names), min(len(names), r.randint(1, 6)))
    writes = set(r.sample(names, min(len(names), r.randint(1, 3))))
    t = Turn(r, names, writes, scalars, wrong)
    body = [l for _ in range(r.randint(1, 5)) for l in t.line(1)]
    if not any(f"{w}[i]" in l for l in body for w in writes):
        w = sorted(writes)[0]
        body.append(f"  {w}[i] = {t.value(w)}")
    return [f"gpu for i in 0...{length}", *body, "end"], writes


def total(r, names):
    """Totals, exact ones."""
    t = Turn(r, sorted(names), set(), ["p", "k", "m"], False)
    how = r.choice(["s += {} % 1000", "s -= {} % 1000", "s = [s, {}].max", "s = [s, {}].min"])
    return ["s = 0", "gpu for i in 0...n", "  " + how.format(t.int()), "end", "print(s)"]


def seven(name):
    kind = KINDS[name]
    one = {"Bool": "true", "Float32": "7.to_f32", "Float16": "7.to_f32.to_f16"}.get(kind)
    return one or {"Int": "7", "Byte": "7.to_byte"}.get(kind) or f"7.to_i{kind[3:]}"


# Arrays that are in something else, for what follows.
HELD = """struct Held
  a: Int[]
  b: Int[]
  x: Float32[]
end

struct Holder
  one: Held
  more: Held[]
  maybe: Held?
end

def look(h: Held) -> Int
  h.a[0] ^ h.b[h.b.length - 1]
end

def look_all(t: Holder) -> Int
  out = look(t.one)
  for h in t.more
    out = out ^ look(h) + 1 if out < 1000
  end
  last = t.maybe
  out = out ^ look(last) if last != nil
  out
end

def made(a: Int[], n: Int) -> Int[]
  let out: Int[] = Array.new(n, 0)
  gpu for i in 0...n
    out[i] = a[i] % 1000 + i % 3
    a[i] = a[i] - 1
  end
  out
end

def total(xs: Int[]) -> Int
  xs.reduce(fn(sum, v) (sum + v) % 100_000, 0)
end

def spoil_all(xs: Int[]) -> Int
  xs[0] = 7
  xs[xs.length - 1]
end

def same(xs: Int[]) -> Int[]
  xs
end

def spoil(h: Held, v: Int)
  h.a[0] = v
  h.x[0] = 2
end

def spoil_one(t: Holder, v: Int) -> Held
  t.more[0].b[0] = v
  t.more[1]
end

def run_in(h: Held, n: Int, p: Int) -> Int
  work(h.a, h.b, h.x, n, p) + 1
end

def give(to: Int[], from: Int[], v: Int)
  to[0] = from[from.length - 1] % 1000 + v
end

def cross(t: Holder, n: Int, p: Int)
  give(t.one.a, t.one.b, p)
  run_in(t.one, n, 2)
  own = t.one.b
  own[n - 1] = t.one.a[0] % 100
  run_in(t.one, n, 3)
  give(t.one.b, t.one.a, 1)
end

def again(turns: Int, block: Fn(Int) -> Int) -> Int
  out = 0
  for i in 0...turns
    out = out ^ block(i)
  end
  out
end

def again_for(turns: Int, block: Fn(Int) -> Int) -> Int
  again(turns) { |i| block(i + 1) }
end

def beside(xs: Int[], turns: Int, block: Fn(Int) -> Int) -> Int
  out = xs[0]
  for i in 0...turns
    out = out ^ block(i) ^ xs[xs.length - 1]
    xs[0] = i
  end
  out ^ xs[0]
end

def beside_for(xs: Int[], block: Fn(Int) -> Int) -> Int
  first = xs[0]
  again(2, block) ^ first ^ xs[0]
end
"""


def held(r):
    """The card, the cores, or both, with arrays that are inside structs."""
    one, two = "Held.new(a: a, b: b, x: x)", "Held.new(a: b, b: a, x: y)"
    lines = [f"holder = Holder.new(one: {r.choice([one, two])}, more: [{one}, {two}], maybe: {r.choice([one, two, 'nil'])})"]
    lines.append(f"pair = {r.choice([one, two, 'holder.one', 'holder.more[1]'])}")
    for _ in range(r.randint(3, 8)):
        lines += r.choice([
            ["work(a, b, x, n, p)"],
            ["work(b, a, y, n, p)"],
            ["run_in(pair, n, p)"],
            ["run_in(holder.one, n, p)"],
            [f"run_in(holder.more[{r.randint(0, 1)}], n, p)"],
            ["print(look(pair))"],
            ["print(look(holder.one))"],
            ["print(look_all(holder))"],
            ["cross(holder, n, p)"],
            ["give(pair.a, pair.b, p)"],
            ["give(holder.one.b, holder.one.a, 5)"],
            ["pair.x[0] = pair.a[n - 1].to_f32 % 8"],
            ["run_in(pair, n, p)", "give(pair.b, pair.a, 3)", "run_in(pair, n, 1)"],
            ["print(pair.x[n - 1], holder.one.a[0])"],
            ["spoil(pair, 4)"],
            ["spoil(holder.one, p)"],
            ["lent = spoil_one(holder, p)", "lent.a[n - 1] = 3"],
            ["for h in holder.more", "  run_in(h, n, 2)", "  print(look(h))", "end"],
            ["print(holder.more.map { |h| look(h) })"],
            ["if n > 3", "  pair = holder.more[0]", "  run_in(pair, n, p)", "  spoil(pair, 1)", "end"],
            ["lists = [a, b]", "work(lists[0], lists[1], x, n, 3)", "print(lists[1][0])"],
            ["lists = [b, a]", "lists[0][0] = 9", "work(a, lists[0], x, n, 3)", "print(lists)"],
        ])  # fmt: skip
    return lines


def blocks(r):
    """The card, the cores, or both, in a block that a function runs."""
    lines = []
    for _ in range(r.randint(1, 3)):
        lines += r.choice([
            ["work(a, b, x, n, p)"],
            ["work(b, a, y, n, turn)"],
            ["a[0] += turn"],
            ["b[n - 1] = a[0]"],
            ["swap = a", "a = b", "b = swap"],
            ["let own: Int[] = Array.new(n, turn)", "work(own, b, x, n, p)", "a[n / 2] = own[0]"],
            ["again(2) do |deep|", "  work(a, b, x, n, deep)", "  b[0]", "end"],
        ])  # fmt: skip
        if lines.count("swap = a") > 1 or sum(l.startswith("let own") for l in lines) > 1:
            return blocks(r)
    what = r.choice(["again(3)", "again_for(2)", "beside(a, 2)", "beside(b, 3)", "beside_for(a)", "beside_for(b)"])
    before, after = r.choice([("", ""), ("print(", ")"), ("got = ", ""), ("got = a[0] ^ ", " ^ a[0]"), ("p = ", " % 10")])
    last = r.choice(["turn", "a[0]", "b[n - 1]", "work(a, b, x, n, p)"])
    lines = [f"{before}{what} do |turn|", *["  " + l for l in lines], f"  {last}", f"end{after}"]
    return lines + (["print(got)"] if before.startswith("got") else [])


def mixed(r, n):
    """A line where the card and the cores work on the same arrays."""

    def part(depth=0):
        xs = r.choice(["a", "b", "pair.a"] + ["made(a, n)", "made(b, n)", "same(made(a, n))", "same(b)"] * 2)
        one = r.choice([
            f"total({xs})",
            f"spoil_all({xs})",
            f"{xs}[{r.choice(['0', 'n - 1'])}]",
            "work(a, b, x, n, p)",
            "work(b, a, y, n, 2)",
            f"{xs}.map {{ |v| v % 10 + a[0] % 10 }}[0]",
            "run_in(pair, n, p)",
            "look(pair)",
        ])  # fmt: skip
        if depth < 2 and r.random() < 0.25:
            lines = r.choice(["work(a, b, x, n, turn)", "b[0] += turn; made(b, n)[0]", "total(made(b, n)) ^ b[0]"])
            return f"again({r.randint(1, 3)}) {{ |turn| {lines.split('; ')[-1]} }}"
        return one

    parts = " ^ ".join(part() for _ in range(r.randint(2, 4)))
    lines = [f"pair{n} = Held.new(a: b, b: a, x: x)"]
    lines += r.choice([
        [f"print({parts})"],
        [f"got{n} = {parts}", f"print(got{n}, a[0], b[n - 1])"],
        [f"a[0] = {parts}"],
        [f"print(a[0]) if {parts} > 5"],
        [f"print({part()}, {part()}, {part()})"],
        [f"for q in 0...3", f"  b[n - 1] = {parts}", "end"],
        ["a = same(made(b, n))", f"print({parts})"],
        [f"b = made(a, n) if {parts} > 50", "print(b[0])"],
        [f"k{n} = 0", f"while {part()} % 7 > 2 and k{n} < 4", f"  k{n} += 1", "end"],
    ])  # fmt: skip
    return [l.replace("pair", f"pair{n}") if not l.startswith("pair") else l for l in lines]


def cores(r, names):
    """Something that the cores do with the arrays, between two loops."""
    name = r.choice(sorted(names))
    one = seven(name)
    at = r.choice(["0", "n - 1", "n / 2"])
    return r.choice([
        [f"print({name})"],
        [f"print({name}[{at}])"],
        [f"{name}[{at}] = {one}"],
        [f"same_{name} = {name}", f"same_{name}[{at}] = {one}", f"print({name}[{at}])"],
        [f"for q in 0...n", f"  {name}[q] = {name}[n - 1 - q]", "end"],
        [f"{name} = {name}.reverse"],
        [f"{name} = {name}.slice(0, n)", f"print({name}.length)"],
        [f"for v in {name}", f"  print(v) if v != {name}[0]", "  break", "end"],
        [f"print({name}.map {{ |v| v == {name}[0] }})"],
        [f"parallel for q in 0...n", f"  {name}[q] = {one} if q % 3 == 1", "end"],
        ["swap = a", "a = b", "b = swap"],
        ["other = x", "x = y", "y = other"],
        ["work(a, b, x, n, p)"],
        ["work(b, a, y, n, 3)", "print(b[0])"],
        ["print(work(a, b, y, n, p) + a[0])"],
        ["for round in 0...3", "  work(a, b, x, n, round)", "  swap = a", "  a = b", "  b = swap", "end"],
        ["[1, 2].each do |v|", "  work(a, b, x, n, v)", "  a[0] += v", "end"],
        ["while a[0] % 5 != 0 and p < 20", "  p += 1", "  work(a, b, x, n, p)", "  a[0] = a[0] + 1", "end"],
        ["held = [a, b]", "held[1][0] = 5", "print(b[0], held[0])"],
        ["for one in [a, b]", "  work(one, a.slice(0, n), x, n, p)", "  print(one[0])", "end"],
        ["arena", "  let own: Int[] = Array.new(n, p)", "  work(own, b, x, n, p)", "  print(own)", "end"],
        ["p = a[0] % 10"],
        # Arrays that are gone when the next ones take their place.
        [
            f"for round in 0...{r.randint(2, 5)}",
            "  arena",
            f"    let own: Int[] = Array.new(n * {r.choice([1, 2, 40])} + round, round)",
            "    work(own, b, x, n, p)",
            f"    for q in 0...{r.randint(1, 3)}",
            "      let small: Int[] = Array.new(n * (q + 1), q)",
            "      small[0] += own[q]",
            "      a[q] += small[0] + small[small.length - 1]",
            "    end",
            "  end",
            *r.choice([[], ["  work(a, b, y, n, round)"]]),
            "end",
        ],
    ])  # fmt: skip


def large(r):
    """A loop that the card starts and gives back, as a number has more than 32
    bits: the arrays are then as before it, also those that only the card had."""
    step = r.choice(["a[i] = a[i] % 1000 + i", "a[i] = i", "a[i] += 1"])
    return [
        *["gpu for i in 0...n", "  a[i] = a[i] % 100 + 3", "  x[i] = i.to_f32", "end"],
        *["gpu for i in 0...n", f"  {step}", "  x[i] = x[i] + 1", f"  b[i] = a[i] * {r.choice(['3', '1_000_000_007'])}", "end"],
        *["for q in 0...n", "  b[q] = b[q] % 100", "end"],
        *r.choice([[], ["print(a, x)"]]),
    ]


def rows(r, n):
    """A loop on the rows with one on the columns inside, which the card may run
    together: some share what they read, some depend on the column before."""
    h, w, deep = r.choice([1, 3, 4, 5, 8, 33]), r.choice([1, 2, 4, 7, 32, 35]), r.choice([0, 1, 3, 16])
    f = r.random() < 0.5
    kind, zero = ("Float32", "0.to_f32") if f else ("Int", "0")
    one, two, out = f"one{n}", f"two{n}", f"out{n}"
    size = max(h, w, deep, 1) ** 2 + 40
    # Several elements for each column, as the colours of a pixel.
    wide = r.choice([1, 1, 3, 4])
    room = max(h * w * wide + r.choice([0, 0, 5]), 3)
    many = f"{r.randint(2, 9)}"
    lines = [
        *[f"let {xs}: {kind}[] = Array.new({n}, 0)" for xs, n in ((one, size), (two, size), (out, room))],
        f"for q in 0...{room}",
        f"  {out}[q] = (q * 3 % 31 - 9)" + (".to_f32 / 4" if f else ""),
        "end",
        f"for q in 0...{size}",
        *[f"  {xs}[q] = (q * {m} % 31 - 9)" + (".to_f32 / 4" if f else "") for xs, m in ((one, 7), (two, 11))],
        "end",
        f"h = {h}",
        f"w = {w}",
        f"deep = {deep}",
        f"more = {many}",
    ]
    first, to = r.choice([("0", "w"), ("0", "w"), ("0", "w"), ("1", "w"), ("0", "w - 1")])
    place = r.choice(["i * w + j", "i * w + j", "row + j", "j + w * i", "at"])
    a = r.choice([f"{one}[i * deep + kk]", f"{one}[i + kk]", f"{one}[kk * h + i]", f"{one}[kk]", f"{one}[i]"])
    b = r.choice([f"{two}[kk * w + j]", f"{two}[j + kk]", f"{two}[j * deep + kk]", f"{two}[i + j]", f"{two}[kk + more]"])
    number = lambda e: f"{e}.to_f32" if f else e
    body = []
    way = r.random()
    if way < 0.7:
        body += [f"let sum: {kind} = {number(r.choice(['0', 'j', 'more']))}"]
        body += r.choice([[], [f"let extra: {kind} = {number('i')}"]])
        body += [f"for kk in 0{r.choice(['...', '..'])}deep" if r.random() < 0.8 else "for kk in j...deep"]
        body += r.choice([
            [f"  sum += {a} * {b}"],
            [f"  part = {a}", f"  sum += part * {b} - part"],
            [f"  sum = [sum, {a} - {b}].max"],
            [f"  sum += {a}", f"  sum -= {b}"],
        ])  # fmt: skip
        body += ["  extra += sum" for _ in "1" if len(body) > 2 and body[1].startswith("let extra")]
        body += ["end"]
        body += ["sum += extra" for _ in "1" if body[1].startswith("let extra")]
        value = "sum"
    else:
        a, b = a.replace("kk", "2"), b.replace("kk", "1")
        value = r.choice([a, f"{a} + {b}", number("j"), f"{a} * {number('i')}"])
    if r.random() < 0.2:
        body = [f"next if (i + j) % {many} == 1", *body]
    if r.random() < 0.15:
        body += [f"if {value} > 3", f"  {out}[{place}] = 1", "end"]
    before = ["row = i * w"] if place == "row + j" else []
    if place == "at":
        body = ["at = i * w + j", *body]
    if wide > 1:
        place = f"({place}) * {wide}"
        if r.random() < 0.5:
            spot = r.choice([int(body[:1] == ["at = i * w + j"]), len(body)])
            body = [*body[:spot], f"to = {place}", *body[spot:]]
            place = "to"
        parts = r.sample(range(1, wide), r.randint(0, wide - 1))
        if r.random() < 0.3:
            body += [f"for c in 1...{wide}", f"  {out}[{place} + c] = {number('(j * c)')}", "end"]
        else:
            body += [f"{out}[{place} + {c}] = {r.choice([value, number('j'), number('i')])}" for c in parts]
    body += [f"{out}[{place}] {r.choice(['=', '=', '+='])} {value}"]
    after = []
    if r.random() < 0.15:
        # From one column to the next: they have to stay in order.
        before += ["last = 0"]
        body += [f"{out}[{place}] += {number('last')}", "last = last * 3 % 17 + j"]
    if r.random() < 0.1:
        after = [f"  {out}[i * w * {wide}] += 1"]
    return [
        *lines,
        "gpu for i in 0...h",
        *["  " + l for l in before],
        f"  for j in {first}...{to}",
        *["    " + l for l in body],
        "  end",
        *after,
        "end",
        f"print({out})",
        *r.choice([[], ["for q in 0...3", f"  {one}[q] = {out}[q]", "end"]]),
    ]


def tables(r, n):
    """A loop on tables, with their rows and their columns inside: the card may
    run all of it together, such as the heads of a language model."""
    g, h, w, deep = r.choice([1, 2, 3, 5]), r.choice([0, 1, 4, 31, 32, 33]), r.choice([1, 3, 32, 37]), r.choice([0, 1, 2, 9])
    f = r.random() < 0.7
    kind, number = ("Float32", lambda e: f"({e}).to_f32") if f else ("Int", lambda e: f"({e})")
    one, two, out = f"one{n}", f"two{n}", f"out{n}"
    more = r.choice([1, 1, 2, 3])
    room = max(g * h * w * more, 3) + r.choice([0, 0, 7])
    size = (g + h + w + 3) * max(deep, 1) * 2 + g * (h + 1) * w
    # Each table is a part of the array, or some of the columns of a large one.
    place = r.choice(["(g * h + t) * w + u", "(g * h + t) * w + u", "g * h * w + t * w + u", "(t * tables + g) * w + u", "t * (tables * w) + g * w + u"])
    if more > 1:
        place = r.choice(["((t * tables + g) * more + nth) * w + u", "((g * more + nth) * h + t) * w + u"])
    a = r.choice([f"{one}[t * deep + kk]", f"{one}[(t + g) * deep + kk]", f"{one}[kk + g]", f"{one}[t * w + kk]"])
    b = r.choice([f"{two}[u * deep + kk]", f"{two}[(u + g) * deep + kk]", f"{two}[kk + u]", f"{two}[kk * w + u]"])
    before = r.choice([[], [], ["base = g * 3"], ["base = g * 3 + more"]])
    value = "sum" if not before else f"sum + {number('base')}"
    body = [
        f"let sum: {kind} = {number(r.choice(['0', 'u', 'g']))}",
        "for kk in 0...deep",
        r.choice([f"  sum += {a} * {b}", f"  sum += {a} - {b}"]),
        "end",
        *r.choice([[], [f"sum = {number('t')} if u {r.choice(['<=', '>'])} t + nth"]]),
        f"{out}[{place}] = {value}",
    ]
    lines = [
        *[f"let {xs}: {kind}[] = Array.new({k}, 0)" for xs, k in ((one, size), (two, size), (out, room))],
        f"for q in 0...{size}",
        *[f"  {xs}[q] = {number(f'q * {m} % 31 - 9')}" + (" / 4" if f else "") for xs, m in ((one, 7), (two, 11))],
        "end",
        *[f"{name} = {v}" for name, v in (("tables", g), ("h", h), ("w", w), ("deep", deep), ("more", more))],
        "for nth in 0...more",
        "  gpu for g in 0...tables",
        *["    " + l for l in before],
        "    for t in 0...h",
        "      for u in 0...w",
        *["        " + l for l in body],
        "      end",
        "    end",
        "  end",
        "end",
    ]
    return [*lines, f"print({out})"]


def fours(r, n):
    """Products of small numbers, which a card may do four at a time."""
    h, w, deep = r.choice([1, 3, 4, 9]), r.choice([1, 2, 4, 7]), r.choice([0, 1, 3, 4, 8, 32, 33, 70])
    kinds = [r.choice(["Int8", "Int8", "Byte", "Int16"])] * 2
    if r.random() < 0.2:
        kinds[1] = r.choice(["Int8", "Byte", "Int32"])
    blocks = r.choice([1, 1, 2, 3])
    from_a, from_b = (r.choice([0, 0, 0, 1, 4]) for _ in "ab")
    size = max(h, w) * blocks * max(deep, 1) + 4
    one, two, out = f"one{n}", f"two{n}", f"out{n}"
    lines = [f"let {out}: Int[] = Array.new({h * w}, 0)"]
    for xs, kind in ((one, kinds[0]), (two, kinds[1])):
        low, high, to = {
            "Int8": (-128, 127, "to_i8"),
            "Byte": (0, 255, "to_byte"),
            "Int16": (-300, 32767, "to_i16"),
            "Int32": (-(2**31), 2**31 - 1, "to_i32"),
        }[kind]
        same = r.choice([low, high])
        some = f"q * {r.randint(3, 99)} % {high - low} + {low}" if kind != "Byte" else f"q * {r.randint(3, 99)} % 256"
        value = r.choice([some, some, f"[{same}, {some}].max", f"{same}"])
        lines += [f"let {xs}: {kind}[] = Array.new({size}, 0)", f"for q in 0...{size}", f"  {xs}[q] = ({value}).{to}", "end"]
    # Totals that start close to what 32 bits hold go back to the cores.
    start = r.choice(["0", "0", "0", "i - j", "-7", "2_147_483_000", "-2_147_483_600"])
    lines += [f"h = {h}", f"w = {w}", f"deep = {deep}", f"blocks = {blocks}"]
    size = r.choice(["deep", str(deep)])
    end = f"0...{size}" if r.random() < 0.8 or not deep else f"0..{size if size == 'deep' else deep - 1}"
    if end == "0..deep":
        lines += ["deep -= 1"]
        size = "(deep + 1)"
    a, b = (f"({v} * blocks + block) * {size}" for v in "ij")
    a, b = (e + (f" + {more}" if more else "") for e, more in ((a, from_a), (b, from_b)))
    if r.random() < 0.5:
        first, a, b = [f"at = {a}", f"to = {b}"], "at", "to"
    else:
        first = []
    x, y = f"{one}[{a} + kk]", f"{two}[{b} + kk]"
    sign = r.choice("++-")
    add = r.choice([
        [f"part {sign}= {x} * {y}"],
        [f"part {sign}= {x} * {y}"],
        [f"part {sign}= {y} * {x}"],
        [f"pp = {x}", f"qq = {y}", f"part {sign}= pp * qq"],
        [f"part {sign}= {x}", f"rest += {y}"],
        [f"part += {x} * {x}", f"rest -= {x} * {y}"],
    ])  # fmt: skip
    rest = any("rest" in l for l in add)
    place = r.choice(["i * w + j", "j * h + i"])
    turn = ["gpu for i in 0...h", "  for j in 0...w", "    sum = 0"]
    if r.random() < 0.2:
        turn = ["gpu for place in 0...h * w", "    i = place / w", "    j = place % w", "    sum = 0"]
        place = "place"
    return [
        *lines,
        *turn,
        "    for block in 0...blocks",
        *["      " + l for l in first],
        f"      part = {start}",
        *["      rest = 0"] * rest,
        f"      for kk in {end}",
        *["        " + l for l in add],
        "      end",
        f"      sum += part % 100_000{' - rest % 1000' if rest else ''}",
        "    end",
        f"    {out}[{place}] = sum",
        *["  end"] * (place != "place"),
        "end",
        f"print({out})",
    ]


def pieces(r, n):
    """Numbers of 16 bits that a card reads by two, from an even place or not, and
    numbers of 8 bits that it writes by four, with sizes that change."""
    kind = r.choice(["Float16", "Float16", "Int16"])
    f = kind == "Float16"
    wide, h = r.choice([1, 2, 3, 5, 8, 18, 33]), r.choice([1, 2, 7, 65])
    one, two, near, out = (f"{name}{n}" for name in ("one", "two", "near", "out"))
    small = r.choice(["Int8", "Byte"])
    block = r.choice([4, 8, 16, 32, 32, 6])
    size = (h + 2) * (wide + block) * 2 + 80
    room = (h + 1) * block + 4
    to = "to_i8" if small == "Int8" else "to_byte"
    number = lambda e: f"({e}).to_f32" if f else f"({e})"
    lines = [
        *[f"let {xs}: {kind}[] = Array.new({size}, {'0.to_f32.to_f16' if f else '0'})" for xs in (one, two)],
        f"let {near}: {small}[] = Array.new({room}, 7{'.to_byte' if small == 'Byte' else ''})",
        f"let {out}: {'Float32' if f else 'Int'}[] = Array.new({max(h * 2, 8)}, 0)",
        f"for q in 0...{size}",
        *[
            f"  {xs}[q] = " + (f"((q * {m} % 61 - 30).to_f32 / 4).to_f16" if f else f"(q * {m} % 601 - 300).to_i16")
            for xs, m in ((one, r.randint(3, 50)), (two, r.randint(3, 50)))
        ],
        "end",
        f"h = {h}",
        f"wide = {wide}",
        f"more = {r.choice([0, 0, 1, 2, 3])}",
    ]
    places = ["i * wide + kk", "kk + i", "i * 2 + kk", "kk + more", "i * wide * 2 + kk", "at + kk", "from + kk", "kk"]
    a, b = f"{one}[{r.choice(places)}]", f"{two}[{r.choice(places)}]"
    add = r.choice([
        [f"sum += {a} * {b}"],
        [f"sum += {a} * {a}"],
        [f"sum += {a} * {b}", f"rest = [rest, {b}].max"],
        [f"sum += {a} if kk != 2", f"rest -= {b}"],
        [f"part = {a}", f"sum += part * {b}"],
    ])  # fmt: skip
    first = r.choice(["0", "0", "0", "1", "more"])
    sums = [
        "gpu for i in 0...h",
        "  at = i * more",
        f"  let sum: {'Float32' if f else 'Int'} = 0",
        f"  let rest: {'Float32' if f else 'Int'} = 0",
        f"  for kk in {first}...wide",
        "    from = i + more * 2" if any("from" in l for l in add) else "    from = 0",
        *["    " + l for l in add],
        "  end",
        f"  {out}[i] = {'((sum + rest) * 16).round.to_f32' if f else 'sum + rest'}",
        "end",
    ]
    # One that also reads what it writes has to go one by one.
    x = f"{one}[i * {block} + kk]"
    x = f"({x} * 2).round" if f else x
    value = r.choice([f"{x} % 100", f"({x} + kk) % 100", f"{near}[i * {block} + kk] % 50 + {x} % 50", f"i + kk"])
    if small == "Byte":
        value = f"({value}).abs"
    target = r.choice([f"i * {block} + kk", f"i * {block} + kk", f"kk + i * {block}", f"i * {block} + kk + 1", f"at + kk"])
    middle = r.choice([[], [f"part = {value}"], [f"part = {value}", f"part = part % 40"]])
    fill = [
        "gpu for i in 0...h",
        f"  at = i * {block}",
        f"  for kk in {r.choice(['0', '0', '0', '1'])}...{block}",
        *["    " + l for l in middle],
        f"    {near}[{target}] = ({'part' if middle else value}).{to}",
        "  end",
        "end",
    ]
    both = r.choice([sums + fill, fill + sums, fill, sums])
    # The same loops with other sizes, and one that needs nothing of the others.
    turns = [
        f"for round in 0...{r.randint(1, 6)}",
        *["  " + l for l in both],
        *r.choice([[], [f"  wide = [wide - 1, 1].max"], [f"  h = h / 2 + 1"], [f"  more = 1 - more % 2"]]),
        *r.choice([[], ["  gpu for i in 0...n", "    x[i] = x[i] + round", "  end"]]),
        *r.choice([[], [f"  print({near}[0], {out}[0])"]]),
        "end",
    ]
    return [*lines, *turns, f"print({near}, {out})"]


def branches(r, n):
    """A loop in one branch and the cores in the other: each has its own arrays."""
    way = r.choice(["p > 5", "n > 17", "a[0] % 2 == 0", "round % 2 == 0"])
    one = r.choice([["work(a, b, x, n, p)"], ["gpu for i in 0...n", "  a[i] = i * p", "end"], ["b[0] += 1"]])
    two = r.choice([["work(b, a, y, n, p)"], ["gpu for i in 0...n", "  y[i] = x[i] + 1", "end"], ["print(a[0])"], []])
    return [
        f"for round in 0...{r.randint(1, 4)}",
        f"  if {way}",
        *["    " + l for l in one],
        *(["  else", *["    " + l for l in two]] if two else []),
        "  end",
        "  p += 1",
        "end",
    ]


def program(r):
    n = r.choice([1, 2, 5, 17, 64, 65, 200])
    some = {"a", "b", "x", "y"} | set(r.sample(sorted(KINDS), 4))
    lines = [
        "struct Place",
        "  x: Float32",
        "  y: Float32",
        "end",
        "",
        "def near(p: Place) -> Float32",
        "  q = p.with(x: p.x * 0.5)",
        "  return q.y if q.x > 3",
        "",
        "  q.x + q.y",
        "end",
        "",
        "def mix(a: Int, b: Int) -> Int",
        "  k = a",
        "  while k > b",
        "    k -= 7",
        "    return k * 2 if k % 11 == 3",
        "  end",
        "  k ^ b",
        "end",
        "",
        "def work(a: Int[], b: Int[], x: Float32[], n: Int, p: Int) -> Int",
        *["  " + l for l in loop(r, {"a", "b", "x"}, ["p"], False)[0]],
        "  p + 1",
        "end",
        "",
        *HELD.split("\n"),
        f"n = {n}",
        f"p = {r.randint(-5, 30)}",
        "let u: Float32 = 1.5",
        "spot = Place.new(x: 2.75, y: -6)",
        "let v: Float16 = -2.25",
        "let k: Byte = 200",
        "let m: Int16 = -300",
        "g = p > 5",
    ]
    for name in sorted(some):
        kind = KINDS[name]
        first = {"Bool": "false", "Float16": "0.0.to_f32.to_f16"}.get(kind, "0")
        lines.append(f"let {name}: {kind}[] = Array.new(n, {first})")
    lines += loop(r, some, ["p", "k", "m"], False)[0]
    for _ in range(r.randint(3, 9)):
        way = r.random()
        if way < 0.19:
            lines += cores(r, some)
        elif way < 0.25:
            lines += mixed(r, len(lines))
        elif way < 0.31:
            lines += held(r)
        elif way < 0.36:
            lines += blocks(r)
        elif way < 0.42:
            lines += large(r)
        elif way < 0.54:
            lines += (rows if r.random() < 0.6 else tables)(r, len(lines))
        elif way < 0.62:
            lines += fours(r, len(lines))
        elif way < 0.65:
            lines += total(r, some)
        elif way < 0.73:
            lines += pieces(r, len(lines))
        elif way < 0.76:
            lines += branches(r, len(lines))
        elif way < 0.86:
            body, writes = loop(r, some, ["p", "k", "m"], True)
            lines += ["try", *["  " + l for l in body], "catch wrong", "  print(wrong)"]
            # Which turns ran before the error is not always the same.
            lines += ["  for q in 0...n", *[f"    {w}[q] = {seven(w)}" for w in sorted(writes)], "  end", "end"]
        else:
            lines += loop(r, some, ["p", "k", "m"], False)[0]
    lines += [f"print({name})" for name in sorted(some)]
    return "\n".join(lines) + "\n"


def source(r, work: Work, name):
    """A program that the compiler takes."""
    while True:
        work.write(name, program(r))
        wrong = work.errors(name)
        if not wrong:
            return
        # A loop that it cannot prove safe is another question.
        if wrong[0]["code"] != "E0214":
            raise AssertionError(f"{name}, line {wrong[0]['span']['line']}: {wrong[0]['message']}")


def one(r, work: Work):
    source(r, work, "program.zs")
    # One that the processor plays is enough. "apart": as if it had its own memory.
    # "plain": without the products of four small numbers.
    ways = ("off", r.choice(["soft,say", "soft,apart,say", "soft,plain,say"]))
    if r.random() < 0.2:
        made = watched.build(work, "program.zs", watched.MEMORY, watched.kept(watched.MEMORY), "program")
        cores, card = (watched.run(work, made, ZEUS_CARD=how) for how in ways)
    else:
        made = work.build("program.zs", *r.choice(OPTIONS))
        cores, card = (work.run(made, env={"ZEUS_CARD": how}) for how in ways)
    said = re.search(r"^graphics card: (.*), loops: \d+, .*\n", card.stderr, re.M)
    if not said or said[1] == "none":
        raise Missing("a graphics card that Vulkan has")
    if "refused" in said[0]:
        raise AssertionError(said[0])
    same("the card and the cores", card.stdout + card.stderr.replace(said[0], ""), cores.stdout + cores.stderr)
