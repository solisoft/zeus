"""Ordinary programs: numbers, arrays, loops, functions, blocks.

The text is the same for Zeus and Soli. The C is made at the same time, one
operation on each line, so that it does them in the same order.
"""

from common import OPTIONS, Skip, Work, has, no_places, same

C = r"""
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef int64_t Int;
typedef struct { Int *at, len, room; } Ints;

static _Noreturn void fail(const char *why) {
  fflush(stdout);
  fprintf(stderr, "error: %s\n", why);
  exit(1);
}
#define OVERFLOW "integer overflow: the result does not fit in an Int"
#define CHECKED(NAME, CALL) \
  static Int NAME(Int a, Int b) { Int r; if (CALL(a, b, &r)) fail(OVERFLOW); return r; }
CHECKED(add, __builtin_add_overflow)
CHECKED(sub, __builtin_sub_overflow)
CHECKED(mul, __builtin_mul_overflow)
static Int over(Int a, Int b) { if (!b) fail("division by zero"); return b == -1 ? sub(0, a) : a / b; }
static Int rest(Int a, Int b) { if (!b) fail("division by zero"); return b == -1 ? 0 : a % b; }
// Only a negative index that is written as such counts from the end.
static Int *item(Ints *xs, Int i, int written) {
  Int at = i < 0 && written ? i + xs->len : i;
  if (at < 0 || at >= xs->len) {
    char why[99];
    snprintf(why, sizeof why, "index %lld is out of bounds (length %lld)", (long long)i, (long long)xs->len);
    fail(why);
  }
  return &xs->at[at];
}
static Ints *none(void) { return calloc(1, sizeof(Ints)); }
static void push(Ints *xs, Int x) {
  if (xs->len == xs->room) xs->at = realloc(xs->at, sizeof(Int) * (size_t)(xs->room = xs->room * 2 + 4));
  xs->at[xs->len++] = x;
}
static Ints *copy(Ints *xs) {
  Ints *all = none();
  for (Int i = 0; i < xs->len; i++) push(all, xs->at[i]);
  return all;
}
static Int whole(double x) { return fabs(x) < 1e12 ? (Int)(x * 1024.0) : -1; }
static void show(Ints *xs) {
  printf("[");
  for (Int i = 0; i < xs->len; i++) printf(i ? ", %lld" : "%lld", (long long)xs->at[i]);
  printf("]\n");
}
"""

# A float is printed as a whole number: how each language writes it is not the
# question here.
ZEUS = """def whole(x: Float) -> Int
  return -1 unless x.abs < 1000000000000.0

  (x * 1024.0).to_i
end
"""

INT, FLOAT, BOOL, INTS = "Int", "Float", "Bool", "Int[]"
IN_C = {INT: "Int", FLOAT: "double", BOOL: "int", INTS: "Ints *"}


def each(i, x):
    """The loop of `map` and the others in C: what a block adds to the array is not visited."""
    return f"for (Int {i} = 0, {i}n = {x}->len; {i} < {i}n && {i} < {x}->len; {i}++)"


class Program:
    def __init__(self, r):
        self.r = r
        self.zeus, self.c = [], []
        self.names = 0
        self.functions = []

    def new(self, letter="t"):
        self.names += 1
        return f"{letter}{self.names}"

    def out(self, depth, zeus):
        self.zeus.append("  " * depth + zeus)

    # ---- values: the text for Zeus, and the variable that has it in C --------

    def temp(self, kind, value):
        name = self.new()
        self.c.append(f"{IN_C[kind]} {name} = {value};")
        return name

    def value(self, kind, vs, deep=0):
        own = [v for v, k, _ in vs if k == kind]
        if own and self.r.random() < (0.35 if deep < 3 else 0.8):
            v = self.r.choice(own)
            return v, self.temp(kind, v)
        return {INT: self.an_int, FLOAT: self.a_float, BOOL: self.a_bool, INTS: self.some_ints}[kind](vs, deep)

    def number(self):
        n = self.r.choice([0, 1, 2, 3, 7, 10, 64, 1000, self.r.randrange(100), self.r.randrange(10**6)])
        if self.r.random() < 0.02:
            n = self.r.choice([2**63 - 1, 2**62, 2**31, 2**32 + 1])
        return n

    def often(self, n, vs, deep):
        """This number most of the time, as any other would be an error."""
        return (str(n), str(n)) if self.r.random() < 0.9 else self.value(INT, vs, deep)

    def an_int(self, vs, deep):
        r = self.r
        how = r.randrange(12) if deep < 3 else 0
        if how <= 2:
            n = self.number()
            return str(n), self.temp(INT, f"{n}LL")
        if how <= 6:
            sign, name = r.choice([("+", "add"), ("-", "sub"), ("*", "mul"), ("+", "add"), ("-", "sub")])
            (a, x), (b, y) = self.value(INT, vs, deep + 1), self.value(INT, vs, deep + 1)
            return f"({a} {sign} {b})", self.temp(INT, f"{name}({x}, {y})")
        if how == 7:
            sign, name = r.choice([("/", "over"), ("%", "rest")])
            a, x = self.value(INT, vs, deep + 1)
            b, y = self.often(r.randrange(1, 50), vs, deep + 1)
            return f"({a} {sign} {b})", self.temp(INT, f"{name}({x}, {y})")
        if how == 8:
            a, x = self.value(INTS, vs, deep + 1)
            if r.random() < 0.4:
                return f"{a}.length", self.temp(INT, f"{x}->len")
            i, y = self.often(r.randrange(-1, 3), vs, deep + 2)
            return f"{a}[{i}]", self.temp(INT, f"*item({x}, {y}, {int(i == y)})")
        if how == 9:
            a, x = self.value(INTS, vs, deep + 1)
            return self.all_of(a, x, vs, deep)
        if how == 10:
            a, x = self.value(FLOAT, vs, deep + 1)
            return f"whole({a})", self.temp(INT, f"whole({x})")
        return self.call(INT, vs, deep) or self.an_int(vs, 3)

    def all_of(self, a, x, vs, deep):
        """One number from all those of an array."""
        t = self.temp(INT, "0")
        i = self.new("i")
        if self.r.random() < 0.4:
            self.c.append(f"{each(i, x)} {t} = add({t}, {x}->at[{i}]);")
            return f"{a}.sum", t
        s, e = self.new("s"), self.new("e")
        self.c.append(f"{each(i, x)} {{ Int {s} = {t}, {e} = {x}->at[{i}];")
        body, y = self.value(INT, [*vs, (s, INT, False), (e, INT, False)], deep + 2)
        self.c.append(f"{t} = {y}; }}")
        return f"{a}.reduce(fn({s}, {e}) {body}, 0)", t

    def a_float(self, vs, deep):
        r = self.r
        how = r.randrange(7) if deep < 3 else 0
        if how <= 1:
            n = r.choice([0.5, 0.1, 2.0, 1.5, 100.25, round(r.uniform(0, 50), 3)])
            return repr(n), self.temp(FLOAT, repr(n))
        if how <= 4:
            sign = r.choice("+-*/")
            (a, x), (b, y) = self.value(FLOAT, vs, deep + 1), self.value(FLOAT, vs, deep + 1)
            return f"({a} {sign} {b})", self.temp(FLOAT, f"{x} {sign} {y}")
        if how == 5:
            a, x = self.value(INT, vs, deep + 1)
            return f"({a}).to_f", self.temp(FLOAT, f"(double){x}")
        a, x = self.value(FLOAT, vs, deep + 1)
        name, c = r.choice([("abs", "fabs"), ("floor", "floor"), ("ceil", "ceil")])
        if name != "abs":
            # Soli makes an Int of these.
            return f"whole({a}).to_f", self.temp(FLOAT, f"(double)whole({x})")
        return f"({a}).{name}", self.temp(FLOAT, f"{c}({x})")

    def a_bool(self, vs, deep):
        r = self.r
        how = r.randrange(8) if deep < 3 else 0
        if how <= 3:
            kind = r.choice([INT, INT, FLOAT])
            sign = r.choice(["<", "<=", ">", ">="] + (["==", "!="] if kind == INT else []))
            (a, x), (b, y) = self.value(kind, vs, deep + 1), self.value(kind, vs, deep + 1)
            return f"({a} {sign} {b})", self.temp(BOOL, f"{x} {sign} {y}")
        if how == 4:
            a, x = self.value(BOOL, vs, deep + 1)
            return f"(not {a})", self.temp(BOOL, f"!{x}")
        if how == 5:
            a, x = self.value(INT, vs, deep + 1)
            word, c = r.choice([("even?", "%2 == 0"), ("odd?", "%2 != 0")])
            # `break if (a).even?` is not read by Soli.
            return f"(({a}).{word})", self.temp(BOOL, f"{x} {c}")
        word = r.choice(["and", "or"])
        a, x = self.value(BOOL, vs, deep + 1)
        t = self.temp(BOOL, x)
        self.c.append(f"if ({'!' if word == 'or' else ''}{t}) {{")
        b, y = self.value(BOOL, vs, deep + 1)
        self.c.append(f"{t} = {y}; }}")
        return f"({a} {word} {b})", t

    def some_ints(self, vs, deep):
        r = self.r
        if deep >= 2 or r.random() < 0.4:
            items = [self.value(INT, vs, 3) for _ in range(r.randrange(1, 5))]
            t = self.temp(INTS, "none()")
            for _, x in items:
                self.c.append(f"push({t}, {x});")
            return f"[{', '.join(a for a, _ in items)}]", t
        if r.random() < 0.2 and (call := self.call(INTS, vs, deep)):
            return call
        a, x = self.value(INTS, vs, deep + 1)
        t, i, e = self.temp(INTS, "none()"), self.new("i"), self.new("e")
        self.c.append(f"{each(i, x)} {{ Int {e} = {x}->at[{i}];")
        if r.random() < 0.5:
            body, y = self.value(INT, [*vs, (e, INT, False)], deep + 1)
            self.c.append(f"push({t}, {y}); }}")
            return f"{a}.map {{ |{e}| {body} }}", t
        body, y = self.value(BOOL, [*vs, (e, INT, False)], deep + 1)
        self.c.append(f"if ({y}) push({t}, {e}); }}")
        return f"{a}.filter {{ |{e}| {body} }}", t

    def call(self, kind, vs, deep):
        fit = [f for f in self.functions if f[2] == kind]
        if not fit:
            return None
        name, params, _ = self.r.choice(fit)
        args = [(n := str(self.r.randrange(6)), n)] if name.startswith("again") else []
        args += [self.value(k, vs, deep + 1) for k in params[len(args) :]]
        t = self.temp(kind, f"{name}({', '.join(x for _, x in args)})")
        return f"{name}({', '.join(a for a, _ in args)})", t

    # ---- statements ----------------------------------------------------------

    def small(self, vs):
        """An Int that does not grow from one turn to the next."""
        a, x = self.value(INT, vs)
        n = self.r.choice([97, 1009, 1000003])
        return f"{a} % {n}", self.temp(INT, f"rest({x}, {n})")

    def assigned(self, kind, vs):
        return self.small(vs) if kind == INT else self.value(kind, vs)

    def block(self, depth, vs, loop):
        vs = list(vs)
        for _ in range(self.r.randrange(1, 5)):
            self.statement(depth, vs, loop)

    def statement(self, depth, vs, loop):
        r = self.r
        how = r.randrange(16)
        mine = [v for v in vs if v[2]]
        if how <= 2:
            kind = r.choice([INT, INT, FLOAT, BOOL, INTS])
            a, x = self.assigned(kind, vs)
            v = self.new("v")
            self.out(depth, f"{v} = {a}")
            self.c.append(f"{IN_C[kind]} {v} = {x};")
            vs.append((v, kind, True))
        elif how <= 5 and mine:
            v, kind, _ = r.choice(mine)
            a, x = self.assigned(kind, vs)
            self.out(depth, f"{v} = {a}")
            self.c.append(f"{v} = {x};")
        elif how == 6:
            kind = r.choice([INT, BOOL, INTS])
            a, x = self.value(kind, vs)
            self.out(depth, f"print({a})")
            show = {INT: f'printf("%lld\\n", (long long){x});', BOOL: f'puts({x} ? "true" : "false");', INTS: f"show({x});"}
            self.c.append(show[kind])
        elif how == 7 and (xs := [v for v, k, _ in vs if k == INTS]):
            v = r.choice(xs)
            i, y = self.value(INT, vs, 2)
            if r.random() < 0.85:
                i, y = f"{i} % {v}.length", self.temp(INT, f"rest({y}, {v}->len)")
            a, x = self.small(vs)
            self.out(depth, f"{v}[{i}] = {a}")
            self.c.append(f"*item({v}, {y}, 0) = {x};")
        elif how == 8 and (xs := [v for v, k, _ in vs if k == INTS]):
            v = r.choice(xs)
            self.c.append(f"if ({v}->len < 40) {{")
            a, x = self.small(vs)
            self.out(depth, f"{v}.push({a}) if {v}.length < 40")
            self.c.append(f"push({v}, {x}); }}")
        elif how <= 10 and depth < 4:
            a, x = self.value(BOOL, vs, 1)
            self.out(depth, f"if {a}")
            self.c.append(f"if ({x}) {{")
            self.block(depth + 1, vs, loop)
            if r.random() < 0.5:
                self.out(depth, "else")
                self.c.append("} else {")
                self.block(depth + 1, vs, loop)
            self.out(depth, "end")
            self.c.append("}")
        elif how == 11 and depth < 3:
            i, n, start = self.new("i"), r.randrange(8), r.randrange(-2, 3)
            sign, c = r.choice([("..", "<="), ("...", "<")])
            self.out(depth, f"for {i} in {start}{sign}{n}")
            self.c.append(f"for (Int {i} = {start}; {i} {c} {n}; {i}++) {{")
            self.block(depth + 1, [*vs, (i, INT, False)], True)
            self.out(depth, "end")
            self.c.append("}")
        elif how == 12 and depth < 3:
            # A copy: what the loop does to the array is another question.
            a, x = self.value(INTS, vs, 1)
            e, i, all = self.new("e"), self.new("i"), self.new("all")
            self.out(depth, f"{all} = {a}.map {{ |q| q }}")
            self.out(depth, f"for {e} in {all}")
            self.c.append(f"Ints *{all} = copy({x});")
            self.c.append(f"for (Int {i} = 0; {i} < {all}->len; {i}++) {{ Int {e} = {all}->at[{i}];")
            self.block(depth + 1, [*vs, (e, INT, False)], True)
            self.out(depth, "end")
            self.c.append("}")
        elif how == 13 and depth < 3:
            n = self.new("n")
            self.out(depth, f"{n} = {(first := r.randrange(1, 9))}")
            self.c.append(f"Int {n} = {first}; for (;;) {{ if ({n} <= 0) break;")
            a, x = self.value(BOOL, vs, 2)
            self.out(depth, f"while {n} > 0 and {a}")
            self.out(depth + 1, f"{n} -= 1")
            self.c.append(f"if (!{x}) break; {n}--;")
            self.block(depth + 1, [*vs, (n, INT, False)], True)
            self.out(depth, "end")
            self.c.append("}")
        elif how == 14 and loop:
            word, c = r.choice([("break", "break"), ("next", "continue")])
            a, x = self.value(BOOL, vs, 1)
            self.out(depth, f"{word} if {a}")
            self.c.append(f"if ({x}) {c};")
        elif self.returns and depth < 4:
            a, x = self.value(BOOL, vs, 1)
            self.c.append(f"if ({x}) {{")
            b, y = self.value(self.returns, vs, 1)
            self.out(depth, f"return {b} if {a}")
            self.c.append(f"return {y}; }}")

    def function(self, n):
        r = self.r
        kind = r.choice([INT, INT, FLOAT, BOOL, INTS])
        again = r.random() < 0.3
        name = f"{'again' if again else 'f'}{n}"
        params = ([INT] if again else []) + [r.choice([INT, FLOAT, BOOL, INTS]) for _ in range(r.randrange(1, 4))]
        vs = [(f"p{i}", k, not (again and i == 0)) for i, k in enumerate(params)]
        self.returns = kind
        self.out(0, f"def {name}({', '.join(f'{v}: {k}' for v, k, _ in vs)}) -> {kind}")
        self.c.append(f"static {IN_C[kind]} {name}({', '.join(f'{IN_C[k]} {v}' for v, k, _ in vs)}) {{")
        if again:
            self.c.append("if (p0 <= 0) {")
            b, y = self.value(kind, vs, 2)
            self.out(1, f"return {b} if p0 <= 0\n")
            self.c.append(f"return {y}; }}")
        self.block(1, vs, False)
        if again:
            args = [self.assigned(k, vs) for k in params[1:]]
            t = self.temp(kind, f"{name}({', '.join(['p0 - 1', *(x for _, x in args)])})")
            self.out(1, f"below = {name}({', '.join(['p0 - 1', *(a for a, _ in args)])})")
            self.c.append(f"{IN_C[kind]} below = {t};")
            vs.append(("below", kind, True))
        a, x = self.value(kind, vs)
        self.out(1, a)
        self.out(0, "end\n")
        self.c.append(f"return {x}; }}")
        self.functions.append((name, params, kind))


def one(r, work: Work):
    p = Program(r)
    for n in range(r.randrange(1, 5)):
        p.function(n)
    p.returns = None
    p.c.append("int main(void) {")
    vs = []
    for _ in range(r.randrange(4, 14)):
        p.statement(0, vs, False)
    p.out(0, "print(0)")
    p.c.append('puts("0"); return 0; }')
    text = ZEUS + "\n" + "\n".join(p.zeus) + "\n"
    work.write("program.zs", text)
    work.write("program.c", C + "\n".join(p.c) + "\n")
    wrong = work.errors("program.zs")
    if wrong:
        raise AssertionError(f"refused, line {wrong[0]['span']['line']}: {wrong[0]['message']}")
    made = work.run("clang", "-O1", "-w", "-ffp-contract=off", "program.c", "-lm", "-o", "in_c", limit=False)
    if made.returncode:
        raise AssertionError(f"the C is wrong: {made.stderr[:600]}")
    want = work.run(work.folder / "in_c")
    if len(want.stdout) > 300_000:
        raise Skip("it prints too much")
    for options in (OPTIONS[0], r.choice(OPTIONS[1:])):
        got = work.run(work.build("program.zs", *options))
        name = f"zeus {' '.join(options)}".strip() + " and C"
        same(name, got.stdout, want.stdout)
        same(name, no_places(got.stderr), want.stderr)
    if want.returncode == 0 and has("soli"):
        got = work.in_soli(text)
        said = got.stdout + got.stderr
        # They differ there, as the documentation says: of a Float.
        if "Division by zero" not in said:
            same("C and Soli", said, want.stdout)
