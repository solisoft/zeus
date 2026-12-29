"""Numbers of 8, 16 and 32 bits, and vectors, against a model in Python."""

import math
import struct

from common import OPTIONS, Work, same

KINDS = {
    "Byte": (0, 255, "to_byte"),
    "Int8": (-128, 127, "to_i8"),
    "Int16": (-(2**15), 2**15 - 1, "to_i16"),
    "Int32": (-(2**31), 2**31 - 1, "to_i32"),
    "Int": (-(2**40), 2**40, "to_i"),
}


def listed(xs):
    return f"[{', '.join(map(str, xs))}]"


def compact(r, k, ask, line):
    """What an array of one kind of number answers."""
    kind = r.choice(list(KINDS))
    low, high, _ = KINDS[kind]
    n = r.choice([0, 1, 3, 15, 16, 17, 33, 70])

    def any_number():
        x = r.choice([low, high, 0, r.randint(low, high), r.randint(max(low, -9), 9)])
        return x % 2**29 if kind == "Int" else x

    a, b = [any_number() for _ in range(n)], [any_number() for _ in range(n)]
    A, B = f"a{k}", f"b{k}"
    line(f"let {A}: {kind}[] = {listed(a)}")
    line(f"let {B}: {kind}[] = {listed(b)}")
    ask(A, listed(a))
    ask(f"{A}.sum", sum(a))
    if abs(dot := sum(x * y for x, y in zip(a, b))) < 2**63:
        ask(f"{A}.dot({B})", dot)
    ask(f"{A}.sort", listed(sorted(a)))
    ask(f"{A}.sort_by {{ |x| -x }}", listed(sorted(a, key=lambda x: -x)))
    ask(f"{A}.min ?? 7", min(a, default=7))
    ask(f"{A}.max ?? 7", max(a, default=7))
    q = any_number()
    ask(f"{A}.includes?({q})", str(q in a).lower())
    ask(f"{A}.count({q})", a.count(q))
    ask(f"{A} == {B}", str(a == b).lower())
    c, d = r.randint(-300, 300), r.randint(1, 9)
    ask(f"{A}.map {{ |x| x * {d} + {c} }}", listed(x * d + c for x in a))
    lo, hi, to = KINDS[r.choice(list(KINDS)[:4])]
    ask(f"{A}.map {{ |x| (x * {d} + {c}).clamp({lo}, {hi}).{to} }}", listed(min(max(x * d + c, lo), hi) for x in a))
    ask(f"{A}.map {{ |x| (x * {d}).to_byte }}", listed(x * d & 255 for x in a))
    line(f"for i in 0...{A}.length")
    line(f"  swap({A}, i, {A}.length - 1 - i) if i < {A}.length / 2")
    line("end")
    ask(A, listed(a[::-1]))
    ask(f'{A}.join("")', "".join(map(str, a[::-1])))
    line(f"t{k} = 0")
    line(f"for x in {B}")
    line(f"  t{k} = t{k} ^ x")
    line("end")
    all_bits = 0
    for y in b:
        all_bits ^= y
    ask(f"t{k}", all_bits)
    halves = [r.randrange(0x7C00) | r.choice([0, 0x8000]) for _ in range(n)]
    f = [struct.unpack("<e", struct.pack("<H", h))[0] for h in halves]
    F = f"f{k}"
    line(f"let {F}: Float16[] = {listed(f)}")
    ask(f"{F}.sort == {listed(sorted(f))}", "true")
    ask(f"{F}.map {{ |x| x.to_f16 }} == {F}", "true")
    ask(f"({F}.sum - ({sum(f)!r})).abs < 0.5", "true")


def single(x):
    """`x` as a Float32."""
    if x != x or math.isinf(x):
        return x
    try:
        return struct.unpack("f", struct.pack("f", x))[0]
    except OverflowError:
        return math.copysign(math.inf, x)


def divided(a, b):
    if b == 0:
        return math.nan if a == 0 or a != a else math.copysign(math.inf, a) * math.copysign(1, b)
    return a / b


def least(p, q):
    return q if q < p else p


def most(p, q):
    return q if q > p else p


SIGNS = {"+": lambda x, y: x + y, "-": lambda x, y: x - y, "*": lambda x, y: x * y, "/": divided}


def vectors(r, tell, line):
    """`tell` gets the numbers that a line has to print."""
    kind, n, fit = r.choice([("Float32", 8, single), ("Float", 4, lambda x: x)])
    vector = f"{kind}x{n}"
    size = r.choice([n, n + 1, 3 * n + 2, 40])
    xs = [fit(r.choice([0.0, -0.0, 1.0, r.uniform(-9, 9), r.uniform(-1e3, 1e3)])) for _ in range(size)]
    line(f"let xs: {kind}[] = {listed(map(repr, xs))}")
    known = {}

    def new(name, text, value):
        known[name] = value
        line(f"{name} = {text}")

    for k in range(3):
        i = r.randint(0, size - n)
        new(f"v{k}", f"xs.load({i})", xs[i : i + n])
    for k in range(3, 18):
        a, b = r.choice(list(known)), r.choice(list(known))
        p, q = known[a], known[b]
        how, name = r.randrange(9), f"v{k}"
        if how < 4:
            sign = r.choice(list(SIGNS))
            f = SIGNS[sign]
            x = r.choice([0, 1, 2, -3, 0.5, -0.25, 7.5])
            text = repr(x) if x >= 0 else f"({x!r})"
            side = r.randrange(4)
            if side == 0:
                new(name, f"{a} {sign} {text}", [fit(f(u, float(x))) for u in p])
            elif side == 1:
                new(name, f"{text} {sign} {a}", [fit(f(float(x), u)) for u in p])
            else:
                new(name, f"{a} {sign} {b}", [fit(f(u, v)) for u, v in zip(p, q)])
        elif how == 4:
            word, f = r.choice([("min", least), ("max", most)])
            new(name, f"[{a}, {b}].{word}", [f(u, v) for u, v in zip(p, q)])
        elif how == 5:
            new(name, f"{a}.abs.sqrt", [abs(u) if u != u or math.isinf(u) else fit(math.sqrt(abs(u))) for u in p])
        elif how == 6:
            new(name, f"-{a}", [-u for u in p])
        elif how == 7:
            i = r.randint(0, size - n)
            line(f"xs.store({i}, {a})")
            xs[i : i + n] = p
            i = r.randint(0, size - n)
            new(name, f"xs.load({i})", xs[i : i + n])
        else:
            i = r.randrange(n)
            new(name, f"{vector}.new({a}[{r.choice([i, i - n])}])", [p[i]] * n)
    for name, v in known.items():
        line(f'print({name}.to_a.map {{ |x| x.to_s }}.join(" "))')
        tell(kind, v)
        total = v[:]
        while len(total) > 1:
            half = len(total) // 2
            total = [total[i] + total[i + half] for i in range(half)]
        low = high = v[0]
        for x in v:
            low, high = least(low, x), most(high, x)
        line(f"print({name}.min, {name}.max)")
        tell(kind, [low, high])
        # The sum of any vector is a Float.
        line(f"print({name}.sum)")
        tell("Float", total)
        line(f"print({name} == {name})")
        tell("Bool", all(x == x for x in v))


def agree(kind, text, x):
    if kind == "Bool":
        return text == str(x).lower()
    try:
        got = float(text)
    except ValueError:
        return False
    if x != x:
        return got != got
    if kind == "Float32":
        got = single(got)
    return got == x and math.copysign(1, got) == math.copysign(1, x)


def one(r, work: Work):
    lines = []
    if r.random() < 0.5:
        want = []

        def ask(text, answer):
            lines.append(f"print({text})")
            want.append(str(answer))

        for k in range(6):
            compact(r, k, ask, lines.append)
        got = work.run(work.build(work.write("program.zs", "\n".join(lines) + "\n"), *r.choice(OPTIONS)))
        same("Zeus and Python", got.stdout + got.stderr, "\n".join(want) + "\n")
        return
    numbers = []
    vectors(r, lambda *said: numbers.append(said), lines.append)
    got = work.run(work.build(work.write("program.zs", "\n".join(lines) + "\n"), *r.choice(OPTIONS)))
    said = (got.stdout + got.stderr).split("\n")[:-1]
    if len(said) != len(numbers):
        raise AssertionError(f"{len(said)} lines, and {len(numbers)} are expected: {got.stderr[:300]}")
    for n, (text, (kind, xs)) in enumerate(zip(said, numbers), 1):
        xs = [xs] if kind == "Bool" else xs
        words = text.split(" ")
        if len(words) != len(xs) or not all(agree(kind, w, x) for w, x in zip(words, xs)):
            raise AssertionError(f"line {n}:\n  got       {text}\n  expected  {xs}")
