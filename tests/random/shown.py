"""How a value of any type is printed, and what it is equal to."""

from common import OPTIONS, Work, same

# How a number is written is tested elsewhere: these are enough here.
FLOATS = {0.5: "0.5", 1.5: "1.5", -2.25: "-2.25", 1e300: "1" + "0" * 300, 0.1: "0.1", 3.0: "3", -0.0: "-0"}
PIECES = ["a", "b", "é", '"', "\\", "\n", "#{", "\t", "{", "\x01", "🎉", " "]


def any_type(r, deep):
    simple = ["Int", "String", "Bool", "Float", "Byte"]
    k = r.choice(simple if deep == 0 else ["Int", "String", "Float", "array", "array", "hash", "struct", "nil", "enum"])
    if k == "array":
        return k, any_type(r, deep - 1)
    if k == "hash":
        return k, r.choice(["Int", "String"]), any_type(r, deep - 1)
    if k == "struct":
        return k, [any_type(r, deep - 1) for _ in range(r.randint(1, 3))]
    if k == "enum":
        return k, [[any_type(r, deep - 1) for _ in range(r.randint(0, 2))] for _ in range(r.randint(1, 3))]
    if k == "nil":
        t = any_type(r, deep - 1)
        return t if t[0] == "nil" else (k, t)
    return (k,)


def quoted(v):
    out = '"'
    for i, c in enumerate(v):
        if c == "#" and v[i + 1 : i + 2] == "{":
            c = "\\#"
        out += {'"': '\\"', "\\": "\\\\", "\n": "\\n", "\t": "\\t", "\x01": "\\u{1}"}.get(c, c)
    return out + '"'


class Maker:
    def __init__(self, r):
        self.r = r
        self.types = []
        self.names = {}

    def name(self, t):
        k = t[0]
        if len(t) == 1:
            return k
        if k == "array":
            return self.name(t[1]) + "[]"
        if k == "nil":
            return self.name(t[1]) + "?"
        if k == "hash":
            return f"Hash<{t[1]}, {self.name(t[2])}>"
        key = repr(t)
        if key in self.names:
            return self.names[key]
        n = self.names[key] = f"{'S' if k == 'struct' else 'E'}{len(self.names)}"
        if k == "struct":
            lines = [f"  f{i}: {self.name(f)}" for i, f in enumerate(t[1])]
        else:
            lines = []
            for i, fields in enumerate(t[1]):
                inside = ", ".join(f"f{j}: {self.name(f)}" for j, f in enumerate(fields))
                lines.append(f"  V{i}({inside})" if fields else f"  V{i}")
        self.types.append("\n".join([f"{k} {n}", *lines, "end\n"]))
        return n

    def value(self, t):
        r, k = self.r, t[0]
        if k == "Int":
            return r.choice([0, 1, -1, 2, r.randint(-(10**12), 10**12)])
        if k == "Byte":
            return r.randint(0, 255)
        if k == "Bool":
            return r.random() < 0.5
        if k == "Float":
            return r.choice(list(FLOATS))
        if k == "String":
            return "".join(r.choice(PIECES) for _ in range(r.choice([0, 1, 1, 2, 5, 40])))
        if k == "array":
            return [self.value(t[1]) for _ in range(r.choice([0, 1, 2, 3]))]
        if k == "nil":
            return None if r.random() < 0.4 else ("some", self.value(t[1]))
        if k == "hash":
            return {self.value((t[1],)): self.value(t[2]) for _ in range(r.choice([0, 1, 2, 3]))}
        if k == "struct":
            return tuple(self.value(f) for f in t[1])
        i = r.randrange(len(t[1]))
        return i, tuple(self.value(f) for f in t[1][i])

    def made(self, t, v):
        """How the program writes this value."""
        k = t[0]
        if k in ("Int", "Byte"):
            return str(v)
        if k == "Bool":
            return str(v).lower()
        if k == "Float":
            return "1.0e300" if v == 1e300 else repr(v)
        if k == "String":
            return quoted(v)
        if k == "array":
            return f"[{', '.join(self.made(t[1], x) for x in v)}]"
        if k == "nil":
            return "nil" if v is None else self.made(t[1], v[1])
        if k == "hash":
            return "{" + ", ".join(f"{self.made((t[1],), a)}: {self.made(t[2], b)}" for a, b in v.items()) + "}"
        if k == "struct":
            return f"{self.name(t)}.new({', '.join(self.made(f, x) for f, x in zip(t[1], v))})"
        i, xs = v
        inside = ", ".join(self.made(f, x) for f, x in zip(t[1][i], xs))
        return f"{self.name(t)}.V{i}" + (f"({inside})" if xs else "")

    def shown(self, t, v, inspect):
        """What it prints. `inspect` puts texts in quotes."""
        k = t[0]
        if k in ("Int", "Byte"):
            return str(v)
        if k == "Bool":
            return str(v).lower()
        if k == "Float":
            return FLOATS[v]
        if k == "String":
            return quoted(v) if inspect else v
        if k == "array":
            return f"[{', '.join(self.shown(t[1], x, inspect) for x in v)}]"
        if k == "nil":
            return "null" if v is None else self.shown(t[1], v[1], inspect)
        if k == "hash":
            sign = ": " if inspect else " => "
            pairs = [f"{self.shown((t[1],), a, inspect)}{sign}{self.shown(t[2], b, inspect)}" for a, b in v.items()]
            return "{" + ", ".join(pairs) + "}"
        if k == "struct":
            inside = ", ".join(f"f{i}: {self.shown(f, x, True)}" for i, (f, x) in enumerate(zip(t[1], v)))
            return f"{self.name(t)}({inside})"
        i, xs = v
        inside = ", ".join(self.shown(f, x, True) for f, x in zip(t[1][i], xs))
        return f"{self.name(t)}.V{i}" + (f"({inside})" if xs else "")


def one(r, work: Work):
    m = Maker(r)
    body, want = [], []
    for i in range(12):
        t = any_type(r, r.choice([1, 2, 3]))
        name, a = m.name(t), m.value(t)
        b = a if r.random() < 0.5 else m.value(t)
        if t[0] == "hash" and len(a) > 1 and r.random() < 0.3:
            b = dict(reversed(a.items()))
        p = f"p{i}"
        body += [
            f"let a{i}: {name} = {m.made(t, a)}",
            f"let b{i}: {name} = {m.made(t, b)}",
            f"let {p}: {name}[] = [a{i}, b{i}]",
            f"print({p})",
            f"print({p}.inspect)",
            f"print({p} == [{p}[1], {p}[0]], {p}[0] == {p}[1], {p}[0] != {p}[1], {p}.index_of({p}[1]))",
        ]
        equal = a == b
        want += [m.shown(("array", t), [a, b], False), m.shown(("array", t), [a, b], True)]
        want.append("true true false 0" if equal else "false false true 1")
    text = "\n".join(m.types) + "\n" + "\n".join(body) + "\n"
    got = work.run(work.build(work.write("program.zs", text), *r.choice(OPTIONS)))
    same("Zeus and Python", got.stdout + got.stderr, "\n".join(want) + "\n")
