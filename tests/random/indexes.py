"""Indexes that move with a loop, near the ends of arrays and of Int.

The compiler removes the checks that it can prove useless. The program without
optimisation keeps them all: both print the same, and stop at the same place.
"""

from common import Work, same

BIGGEST = 2**63 - 1


def index(r, vs, deep=0):
    how = r.random()
    if deep > 2 or how < 0.35:
        return "i" if r.random() < 0.55 else r.choice(vs)
    if how < 0.5:
        return str(r.choice([0, 1, 2, 3, 4, 7]))
    sign = r.choice("++--*")
    a, b = index(r, vs, deep + 1), index(r, vs, deep + 1)
    if sign == "*" and r.random() < 0.8:
        b = r.choice([str(r.randrange(0, 4)), "w", "k"])
    return f"({a} {sign} {b})"


def loop(r, out, depth, huge):
    p = "  " * depth
    q = p + "  "
    vs = ["w", "k", "h", "b.at", "o"]
    low = r.choice(["0", "1", "2", "k", "h - 1", "0 - 2"])
    high = r.choice(["n", "n - 1", "n - w", "w", "k + 5", "xs.length", "3", "n / 2"])
    if huge:
        low, high = r.choice([("big - 6", "big"), ("0 - big", "5 - big"), ("big - 6", "big - 1")])
    body = []
    for _ in range(r.randrange(1, 6)):
        how, a, e = r.random(), r.choice(["xs", "ys", "b.data", "us"]), index(r, vs)
        if huge and r.random() < 0.7:
            e = r.choice(["i - (big - 8)", "i + (big + 0)", "(i - big) + 9", "i * 2 - 4", "big - i", "i + 1", "(i + big) + 1"])
        if not huge and r.random() < 0.12:
            v = r.choice([v for v in vs if v[0] == "t"] + ["o", "b.at"])
            body.append(q + r.choice([f"{v} += 1", f"{v} = {e}", f"{v} = i * {v} % 9"]))
            body.append(f"{q}s += {a}[{r.choice([v, 'i + ' + v])}]")
        elif how < 0.27:
            v = f"t{len(out)}{len(body)}"
            body.append(f"{q}{v} = {e}")
            vs.append(v)
        elif how < 0.5:
            body.append(f"{q}s = (s * 31 + {a}[{e}]) % 1000003")
        elif how < 0.68:
            body.append(f"{q}{a}[{e}] = (s + i % 97) % 1009")
        elif how < 0.75:
            body.append(f"{q}s += 1 if i > 1 and {a}[{e}] > 3")
        elif how < 0.81:
            body += [f"{q}if s % 3 == 0", f"{q}  s += {a}[{e}]", f"{q}end"]
        elif how < 0.85:
            body.append(f"{q}{r.choice(['next', 'break'])} if s % 5 == {r.randrange(5)}")
        elif how < 0.88:
            body.append(f"{q}m = {e} % 5")
            vs.append("m")
        elif how < 0.89:
            body.append(f"{q}xs.push(s)")
        elif how < 0.985:
            moved = ["o += 1", "o -= 1", f"o = {e} % 7", "b.at += 1", f"b.at = {e} % 5", "us = b.data", "us = xs", "b.data = ys"]
            body.append(q + r.choice(moved))
        else:
            body.append(f"{q}s += m")
    out += [f"{p}for i in {low}{r.choice(['..', '...'])}{high}", *body, p + "end"]


def program(r):
    huge = r.random() < 0.12
    n = r.choice([0, 1, 2, 5, 9, 16, 40])
    out = []
    for _ in range(r.randrange(1, 4)):
        if r.random() < 0.35 and not huge:
            inner = []
            loop(r, inner, 2, huge)
            out.append(f"  for j in 0...{r.choice(['3', 'h', 'n / w'])}")
            # Some of the indexes follow the outer loop.
            for line in inner:
                moves = "[" in line and "xs.length" not in line and r.random() < 0.5
                out.append(line.replace("h", "j") if moves else line)
            out.append("  end")
        else:
            loop(r, out, 1, huge)
    size = r.choice([n, n + 1, n * 2, n * 3 + 4, 64])
    return f"""struct Bag
  at: Int
  data: Int[]
end

def work(xs: Int[], ys: Int[], p: Bag, w: Int, k: Int, h: Int, n: Int, big: Int) -> Int
  s = 1
  m = 0
  o = 1
  us = ys
  b = p
{chr(10).join(out)}
  print(s, m, o, b.at)
  s
end

def show(xs: Int[]) -> Int
  s = 7
  for x in xs
    s = (s * 131 + x) % 1000000007
  end
  s
end

def main(n: Int, w: Int, k: Int, h: Int, big: Int)
  let xs: Int[] = Array.new({size}, 3)
  let ys: Int[] = Array.new({r.choice([size, size + 3, n])}, 5)
  p = Bag.new(at: {r.randrange(0, 4)}, data: Array.new({size}, 7))
  print(work(xs, ys, p, w, k, h, n, big))
  print(show(xs), show(ys), show(p.data))
end

main({n}, {r.choice([1, 2, 3, 7])}, {r.randrange(0, 4)}, {r.randrange(0, 5)}, {BIGGEST})
"""


def one(r, work: Work):
    work.write("program.zs", program(r))
    if wrong := work.errors("program.zs"):
        raise AssertionError(f"refused, line {wrong[0]['span']['line']}: {wrong[0]['message']}")
    want = work.run(work.build("program.zs", "-O0"))
    got = work.run(work.build("program.zs"))
    same("with and without optimisation", got.stdout + got.stderr, want.stdout + want.stderr)
