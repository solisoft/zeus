"""JSON texts, right or damaged, read in types made at random.

Python reads the same text and says which value the type has, or where the
first one that does not go is. What the program writes is read again too.
"""

import json
import math
import re
import struct

import watched
from common import OPTIONS, Missing, Work, no_places

WHOLE = {
    "Int": (-(2**63), 2**63 - 1),
    "Byte": (0, 255),
    "Int8": (-128, 127),
    "Int16": (-(2**15), 2**15 - 1),
    "Int32": (-(2**31), 2**31 - 1),
}
SIMPLE = [*WHOLE, "Int", "Float", "Float", "Float32", "String", "String", "Bool", "Json"]
PIECES = ["a", "b", "é", '"', "\\", "/", "\n", "\t", "\x01", "\x7f", "🎉", " ", "{", "]", ",", "null", "a longer piece of text"]
FIELDS = ["a", "b", "name", "names", "na", "x1", "long_name_of_a_field", "_z"]
BETWEEN = "\x1e"


class Num(str):
    """A number, as the text writes it."""


class Pairs(list):
    """An object, with the keys that come twice."""


class Wrong(Exception):
    """The value at this place does not go."""


# ---- types -----------------------------------------------------------------


def any_type(r, deep):
    k = r.choice(SIMPLE if deep == 0 else ["Int", "String", "Json", "array", "array", "hash", "struct", "struct", "nil", "enum"])
    if k == "array":
        return k, any_type(r, deep - 1)
    if k == "hash":
        return k, r.choice(["Int", "String", "String"]), any_type(r, deep - 1)
    if k == "struct":
        return k, tuple((n, any_type(r, deep - 1)) for n in r.sample(FIELDS, r.randint(0, 5)))
    if k == "enum":
        some = lambda: tuple((n, any_type(r, deep - 1)) for n in r.sample(FIELDS, r.randint(0, 2)))
        return k, tuple((n, some()) for n in r.sample(["One", "On", "Two", "Three"], r.randint(1, 3)))
    if k == "nil":
        t = any_type(r, deep - 1)
        return t if t[0] == "nil" else (k, t)
    return (k,)


class Names:
    def __init__(self):
        self.types, self.names = [], {}

    def of(self, t):
        k = t[0]
        if len(t) == 1:
            return k
        if k in ("array", "nil"):
            return self.of(t[1]) + ("[]" if k == "array" else "?")
        if k == "hash":
            return f"Hash<{t[1]}, {self.of(t[2])}>"
        if t not in self.names:
            self.names[t] = n = f"{'S' if k == 'struct' else 'E'}{len(self.names)}"
            if k == "struct":
                lines = [f"  {f}: {self.of(u)}" for f, u in t[1]]
            else:
                inside = [", ".join(f"{f}: {self.of(u)}" for f, u in fields) for _, fields in t[1]]
                lines = [f"  {v}({i})" if i else f"  {v}" for (v, _), i in zip(t[1], inside)]
            self.types.append("\n".join([f"{k} {n}", *lines, "end\n"]))
        return self.names[t]


# ---- texts -----------------------------------------------------------------


class Writer:
    """Writes a value that a type has, in one of the ways that JSON allows."""

    def __init__(self, r):
        self.r = r
        self.spaces = r.choice([[""], ["", " "], ["", " ", "\n", "\t ", " \r\n  "]])
        # Escapes in the keys, whose place in an error is written as they are.
        self.escapes = r.random() < 0.3
        # How often a value of another type is put instead.
        self.wrong = r.choice([0, 0, 0.02, 0.1])

    def list(self, open, items, close):
        s = lambda: self.r.choice(self.spaces)
        return open + s() + (s() + "," + s()).join(items) + s() + close

    def text(self, v, plain=False):
        out = ""
        for c in v:
            short = {'"': '\\"', "\\": "\\\\", "\n": "\\n", "\t": "\\t", "/": "\\/"}.get(c)
            if c in '"\\' or c < " " or not plain and self.r.random() < 0.05:
                if short and self.r.random() < 0.7:
                    c = short
                else:
                    half = struct.unpack(f">{len(c.encode('utf-16-be')) // 2}H", c.encode("utf-16-be"))
                    c = "".join(self.r.choice(["\\u%04x", "\\u%04X"]) % h for h in half)
            out += c
        return f'"{out}"'

    def string(self):
        return "".join(self.r.choice(PIECES) for _ in range(self.r.choice([0, 1, 1, 2, 5, 30])))

    def number(self, k):
        r = self.r
        if k in WHOLE:
            low, high = WHOLE[k]
            return str(r.choice([0, 1, 7, low, high, r.randint(low, high), r.randint(low, high)]))
        if k == "Float32":
            return r.choice(["0.1", "-2.5", "3", "1e3", "0.015625", "123456.0", "-0.0", "1.5E-7"])
        x = r.choice([0.1, -0.0, 1e15, 1e16, 12345678901234567.0, 5e-324, 1.7976931348623157e308, 1e-5, 0.00012, 1e21])
        x = r.choice([x, r.uniform(-1000, 1000), float(r.randint(-99, 99)), r.random() * 10.0 ** r.randint(-300, 300)])
        return r.choice([repr(x), repr(x).replace("e+", "E"), "%.17e" % x, "%d" % x if abs(x) < 1e15 else repr(x)])

    def pairs(self, given):
        colon = lambda: self.r.choice(self.spaces) + ":" + self.r.choice(self.spaces)
        return self.list("{", [self.text(k, not self.escapes) + colon() + v for k, v in given], "}")

    def value(self, t):
        r, k = self.r, t[0]
        if r.random() < self.wrong:
            return r.choice(["null", "1", "-1", "300", "1.5", "1e2", "9223372036854775808", '"x"', "true", "[]", "{}", '{"One":1}'])
        if k == "Bool":
            return r.choice(["true", "false"])
        if k == "String":
            return self.text(self.string())
        if k in WHOLE or k in ("Float", "Float32"):
            return self.number(k)
        if k == "Json":
            return self.any(r.choice([0, 1, 1, 2]))
        few = r.choice([0, 1, 2, 3])
        if k == "array":
            return self.list("[", [self.value(t[1]) for _ in range(few)], "]")
        if k == "nil":
            return "null" if r.random() < 0.3 else self.value(t[1])
        if k == "hash":
            key = lambda: str(r.randint(-20, 20)) if t[1] == "Int" and r.random() > self.wrong else self.string()
            return self.pairs([(key(), self.value(t[2])) for _ in range(few)])
        if k == "struct":
            return self.fields(t[1])
        name, fields = r.choice(t[1])
        if r.random() < self.wrong:
            name = r.choice(["Four", "one", ""])
        if fields:
            return self.pairs([(name, self.fields(fields))])
        return self.pairs([(name, self.any(1))]) if r.random() < 0.2 else self.text(name, not self.escapes)

    def fields(self, fields):
        r = self.r
        given = [(n, self.value(t)) for n, t in fields if not (r.random() < 0.3 if t[0] == "nil" else r.random() < self.wrong)]
        if r.random() < 0.3:
            r.shuffle(given)
        if fields and r.random() < 0.1:
            n, t = r.choice(fields)
            given.append((n, self.value(t)))
        for _ in range(r.choice([0, 0, 0, 1, 2])):
            given.insert(r.randint(0, len(given)), (r.choice(["other", "nam", "namess", "", "é"]), self.any(2)))
        return self.pairs(given)

    def any(self, deep):
        k = self.r.choice(["Int", "Float", "String", "Bool", "null", "array", "hash"][: 7 if deep else 5])
        if k == "null":
            return k
        if k == "array":
            return self.list("[", [self.any(deep - 1) for _ in range(self.r.randint(0, 3))], "]")
        if k == "hash":
            return self.pairs([(self.string(), self.any(deep - 1)) for _ in range(self.r.randint(0, 3))])
        return self.value((k,)) if k != "Int" else self.r.choice([self.number(k), "123456789012345678901234567890"])


def damaged(r, text):
    """The same text with a piece missing, added or changed."""
    for _ in range(r.choice([1, 1, 2])):
        i = r.randint(0, len(text))
        piece = r.choice([*'{}[],:"\\-+.eE01 \n\tntf', "\\u", "\\ud83d", "null", "NaN", '""', "é"])
        text = text[:i] + r.choice(["", piece]) + text[i + r.choice([0, 1, 1, 3]) :]
    return text


# ---- what Python says -------------------------------------------------------


def halves(v):
    """Is there half of a character in a text of this value?"""
    if isinstance(v, list):
        return any(halves(x) for x in v)
    if isinstance(v, tuple):
        return halves(v[0]) or halves(v[1])
    return isinstance(v, str) and any("\ud800" <= c <= "\udfff" for c in v)


def read(text):
    """The value of a text, or nothing if it is not JSON."""

    def refuse(word):
        raise ValueError(word)

    try:
        v = json.loads(text, parse_int=Num, parse_float=Num, parse_constant=refuse, object_pairs_hook=Pairs)
    except ValueError:
        return None
    return None if halves(v) else (v,)


def step(way, key):
    """The way to a value, as a pattern."""
    if isinstance(key, int):
        return rf"{way}\[{key}\]"
    if re.fullmatch(r"[A-Za-z_\u0080-\U0010ffff][A-Za-z_0-9\u0080-\U0010ffff]*", key):
        return rf"{way}\.{key}" if way else key
    # The start of a long key only, and as the text writes it.
    return way + r'\[".*?"\]'


def fits(v, low, high):
    return type(v) is Num and re.fullmatch(r"-?\d+", v) and low <= int(v) <= high


def nearest(x):
    """The `Float32` that is the closest."""
    try:
        return struct.unpack("f", struct.pack("f", x))[0]
    except OverflowError:
        return math.copysign(math.inf, x)


def of_type(t, v, way):
    """The value in this type, in a form that `written` takes."""
    k = t[0]
    if k in WHOLE:
        if not fits(v, *WHOLE[k]):
            raise Wrong(way, "value")
        return int(v)
    if k in ("Float", "Float32"):
        if type(v) is not Num:
            raise Wrong(way, "value")
        return ("single", nearest(float(v))) if k == "Float32" else float(v)
    if k == "String":
        if type(v) is not str:
            raise Wrong(way, "value")
        return v
    if k == "Bool":
        if type(v) is not bool:
            raise Wrong(way, "value")
        return v
    if k == "Json":
        if type(v) is Num:
            return int(v) if fits(v, *WHOLE["Int"]) else float(v)
        if type(v) is Pairs:
            return {a: of_type(t, b, way) for a, b in v}
        return [of_type(t, x, way) for x in v] if type(v) is list else v
    if k == "nil":
        return None if v is None else of_type(t[1], v, way)
    if k == "array":
        if type(v) is not list:
            raise Wrong(way, "value")
        return [of_type(t[1], x, step(way, i)) for i, x in enumerate(v)]
    if k == "enum":
        return variant(t[1], v, way)
    if type(v) is not Pairs:
        raise Wrong(way, "value")
    if k == "struct":
        return of_fields(t[1], v, way)
    out = {}
    for a, b in v:
        if t[1] == "Int" and not re.fullmatch(r"-?\d+", a):
            raise Wrong(way, "object")
        out[str(int(a)) if t[1] == "Int" else a] = of_type(t[2], b, step(way, a))
    return out


def of_fields(fields, v, way):
    if type(v) is not Pairs:
        raise Wrong(way, "value")
    types, got = dict(fields), {}
    for a, b in v:
        if a in types:
            got[a] = of_type(types[a], b, step(way, a))
    for n, t in fields:
        if n not in got and t[0] != "nil":
            raise Wrong(way, "object")
    return {n: got.get(n) for n, _ in fields}


def variant(all, v, way):
    fields = dict(all)
    if type(v) is str and fields.get(v) == ():
        return v
    if type(v) is not Pairs or not v:
        raise Wrong(way, "value")
    name, inside = v[0]
    if name not in fields:
        raise Wrong(way, "object")
    if fields[name]:
        inside = of_fields(fields[name], inside, step(way, name))
    if len(v) > 1:
        raise Wrong(None, "")
    return {name: inside} if fields[name] else name


def number(x, single):
    """As Soli writes a float: the shortest digits, always with a point or an exponent."""
    if x == 0:
        return "-0.0" if math.copysign(1, x) < 0 else "0.0"
    if math.isinf(x):
        return "null"
    short = repr(x)
    if single:
        short = next(s for s in (f"{x:.{n}e}" for n in range(9)) if struct.pack("f", float(s)) == struct.pack("f", x))
    m = re.fullmatch(r"(-?)(\d+)(?:\.(\d+))?(?:e([-+]\d+))?", short)
    digits, after = m[2] + (m[3] or ""), len(m[2]) + int(m[4] or 0)
    after -= len(digits) - len(digits.lstrip("0"))
    digits = digits.lstrip("0").rstrip("0")
    if after > 16 or after < -4:
        return m[1] + digits[0] + ("." + digits[1:] if digits[1:] else "") + f"e{after - 1}"
    if after <= 0:
        return m[1] + "0." + "0" * -after + digits
    return m[1] + digits[:after].ljust(after, "0") + "." + (digits[after:] or "0")


def written(v):
    if type(v) is tuple:
        return number(v[1], True)
    if type(v) is float:
        return number(v, False)
    if type(v) is list:
        return "[" + ",".join(map(written, v)) + "]"
    if type(v) is dict:
        return "{" + ",".join(f"{written(a)}:{written(b)}" for a, b in v.items()) + "}"
    return json.dumps(v, ensure_ascii=False)


def endless(v):
    if type(v) in (list, tuple, dict):
        return any(endless(x) for x in (v.values() if type(v) is dict else v))
    return type(v) is float and math.isinf(v)


def expected(t, text, escapes):
    """A test of what the program prints, and what it tests."""
    v = read(text)
    if v is None:
        return lambda got: got.startswith("error: JSON"), "an error"
    try:
        value = of_type(t, v[0], "")
        want = written(value)
    except Wrong as at:
        way, what = at.args
        if way is None:
            return lambda got: got.startswith("error: JSON, line "), "one variant only"
        if escapes and '"' in text and "\\" in text:
            return lambda got: got.startswith("error: JSON: "), "a value that does not go"
        start = f"error: JSON: {way or 'the ' + what} (is|has) "
        return lambda got: re.match(start, got, re.S), start
    if endless(value):
        # It is written as `null`, which is not read as the same value.
        return lambda got: got.startswith(want + "\n"), want
    return lambda got: got == want + "\ntrue true", want + "\ntrue true"


def one(r, work: Work):
    names, body, texts, tests = Names(), [], [], []
    for i in range(6):
        t = any_type(r, r.choice([0, 1, 2, 3]))
        body.append(
            f"def read{i}(text: String)\n  try\n    let x: {names.of(t)} = JSON.parse(text)\n    out = JSON.stringify(x)\n"
            f"    print(out)\n    let y: {names.of(t)} = JSON.parse(out)\n    print(x == y, JSON.stringify(y) == out)\n"
            '  catch e\n    print("error: " + e)\n  end\n  print("\\u{1e}")\nend\n'
        )
        for _ in range(25):
            w = Writer(r)
            text = w.text(w.string()) if r.random() < 0.02 else w.value(t)
            text = r.choice(w.spaces) + text + r.choice(w.spaces)
            if r.random() < 0.3:
                text = damaged(r, text)
            texts.append(text)
            tests.append((i, text, *expected(t, text, w.escapes)))
    work.write("texts", BETWEEN.join(texts))
    # A copy of each, so that the sanitizer sees what is read past its end.
    body.append('texts = File.read("texts").split("\\u{1e}")\nfor i in 0...texts.length\n  text = texts[i].bytes.to_s')
    body.append("  n = i / 25")
    body += [f"  read{i}(text) if n == {i}" for i in range(6)] + ["end"]
    source = work.write("program.zs", "\n".join([*names.types, *body]) + "\n")
    done = None
    if r.random() < 0.5:
        try:
            compiled = watched.kept(watched.MEMORY)
            done = watched.run(work, watched.build(work, source, watched.MEMORY, compiled, "program"))
        except Missing:
            pass
    done = done or work.run(work.build(source, *r.choice(OPTIONS)))
    got = no_places(done.stdout + done.stderr).split("\n" + BETWEEN + "\n")
    if len(got) != len(tests) + 1:
        raise AssertionError(f"{len(got) - 1} answers for {len(tests)} texts:\n{done.stderr[:600]}")
    for (i, text, right, want), answer in zip(tests, got):
        if not right(answer):
            raise AssertionError(f"read{i} of {text!r}:\n  got       {answer!r}\n  expected  {want!r}")
