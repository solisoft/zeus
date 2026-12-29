"""Variables that may be nil, tested in every way, against Soli.

The compiler has to know where a variable is not nil any more. Where it does
not, the use is taken out of the program; where it is wrong, the answer is.
"""

from common import OPTIONS, Missing, Work, has, same

HEAD = """def maybe(n: Int) -> Int?
  return nil if n % 3 == 0

  n
end

def run(f: Fn(Int) -> Void)
  f(1)
  f(2)
end

h = {1: 5, 2: 6}
n = 1
let x: Int? = nil
let y: Int? = 2
let z: Int? = maybe(4)
"""
NAMES = ["x", "y", "z"]


def condition(r, deep=0):
    v, w = r.choice(NAMES), r.choice(NAMES)
    how = r.randrange(9 if deep < 2 else 5)
    if how >= 5:
        a, b = condition(r, deep + 1), condition(r, deep + 1)
        return [f"({a} and {b})", f"({a} or {b})", f"not ({a})", f"({a} and {v} != {r.randrange(4)})"][how - 5]
    return [f"{v} != nil", f"{v} == nil", f"{v}.nil?", f"n % {r.randrange(2, 4)} == {r.randrange(2)}", f"{v} == {w}"][how]


def value(r):
    v = r.choice(NAMES)
    return r.choice([
        "nil",
        "nil",
        str(r.randrange(9)),
        v,
        "maybe(n)",
        f"{v} ?? {r.randrange(5)}",
        f"{v} ?? {r.choice(NAMES)}",
        "[1, 2, 3].find { |q| q > n % 4 }",
        "h.get(n % 3)",
    ])  # fmt: skip


def block(r, depth, loop, out):
    p = "  " * depth
    for _ in range(r.randrange(1, 5)):
        how, v, k = r.randrange(15), r.choice(NAMES), len(out)
        if how < 4:
            out.append(f"{p}print({v} + 1)")
        elif how < 7:
            out.append(f"{p}{v} = {value(r)}")
        elif how == 7 and depth < 4:
            out.append(f"{p}if {condition(r)}")
            block(r, depth + 1, loop, out)
            if r.random() < 0.6:
                out.append(f"{p}else")
                block(r, depth + 1, loop, out)
            out.append(f"{p}end")
        elif how == 8 and depth < 3:
            out += [f"{p}for i{k} in 0..2", f"{p}  n += 1"]
            block(r, depth + 1, True, out)
            out.append(f"{p}end")
        elif how == 9 and depth < 3:
            out += [f"{p}while {v} != nil and n < 60", f"{p}  n += 5"]
            block(r, depth + 1, True, out)
            out.append(f"{p}end")
        elif how == 10 and loop:
            out.append(f"{p}{r.choice(['next', 'break'])} if {condition(r)}")
        elif how == 11 and depth < 3:
            out.append(f"{p}run() {{ |q| {v} = {value(r)} }}")
        elif how == 12 and depth < 3:
            out += [f"{p}[4, 5].each do |e{k}|", f"{p}  n += 1"]
            block(r, depth + 1, False, out)
            out.append(f"{p}end")
        elif how == 13:
            out.append(f"{p}{v} ??= {r.choice(['3', value(r)])}")
        elif how == 14:
            out.append(f"{p}print({v} ?? -1)")


def one(r, work: Work):
    if not has("soli"):
        raise Missing("soli is not installed")
    out = []
    for _ in range(4):
        block(r, 0, False, out)
    lines = HEAD.split("\n")[:-1] + out + ["print(x ?? -1, y ?? -1, z ?? -1, n)"]
    for _ in range(60):
        text = "\n".join(lines) + "\n"
        wrong = work.errors(work.write("program.zs", text))
        if not wrong:
            break
        for d in wrong:
            at = d["span"]["line"] - 1
            line = lines[at]
            # The one error to expect: a use of what may be nil.
            if d["code"] != "E0215" or " + 1)" not in line or "print" not in line:
                raise AssertionError(f"line {at + 1}, `{line.strip()}`: {d['message']}")
            lines[at] = line[: len(line) - len(line.lstrip())] + "print(0)"
    else:
        raise AssertionError("there is always one more error")
    want = work.in_soli(text)
    got = work.run(work.build("program.zs", *r.choice(OPTIONS)))
    same("Zeus and Soli", got.stdout + got.stderr, want.stdout + want.stderr)
