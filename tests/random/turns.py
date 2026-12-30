"""Loops that check once for all their turns: the numbers that count up or down,
the totals, the elements that they push, and the bounds of what they compute.

The program without optimisation checks everything at each turn. Both print the
same, stop at the same place, and leave the same in the arrays.
"""

from common import Work, same

BIGGEST = 2**63 - 1
ENDS = [BIGGEST, BIGGEST - 5, -BIGGEST - 1, 6 - BIGGEST, 2**62, 2**62 - 1, -(2**62), 2**31, 2**31 - 1, 2**32, 3037000499]


def literal(n):
    # The smallest number has no literal of its own.
    return f"(0 - {BIGGEST} - 1)" if n < -BIGGEST else f"(0 - {-n})" if n < 0 else str(n)


class Maker:
    def __init__(self, r):
        self.r, self.count = r, 0
        self.far = r.random() < 0.2  # numbers near the limits of Int
        self.names = ["w", "k"]

    def number(self):
        """A number that the turn can compute."""
        r = self.r
        return r.choice(
            ["i", "i", "i * 3", "i + k", "w", "h", "h & 255", "h % 1000", "i >> 2", "i * i", "(i * w) / 4", "0 - i"]
            + ["i * 7 + (i >> 8)", "h * 31", "h ^ i", "xs.length", "s", "s & 7", "(s >> 3) + i", "h << 2", "i % w", "0 - h"]
            + ["bs[0] * i", "t.byte(0) + i", "(i | k) * 5", "i / 3", "h * h", "acc & 1023", "i * i * w"]
        )

    def small(self):
        return self.r.choice(["1", "3", "i & 7", "k", "bs[0]", "h & 15", "acc", "h", "i % 5"])

    def choice(self):
        return self.r.choice(["h % 2 == 0", "h > acc", "s % 3 == 1", "i > 3", "xs[0] > s and h < 9", "acc < 0"]
            + ["h >= 0 and h < xs.length and xs[h] > 3", "i < 0 or i >= ys.length or ys[i] % 2 == 0", "i > 0 and i <= xs.length and xs[i - 1] > i"]
            + ["h & 1 == 0 and xs[h & 3] > 2", "s > 9 or bs[s] > 7"])

    def turned(self, x):
        """A number of 32 bits that turns, or that does not when it is larger."""
        r = self.r
        by, rest = r.choice([("7", "25"), ("31", "1"), ("16", "16"), ("5", "26"), ("0", "32"), ("k", "32 - k"), ("(i & 31)", "32 - (i & 31)"), ("w", "32 - w")])
        parts = [f"{x} >> {by}", f"{x} << {rest}" if rest[:2] != "32" or rest == "32" else f"{x} << ({rest})"]
        if r.random() < 0.5:
            parts.reverse()
        return f"(({parts[0]} {r.choice('||^+')} {parts[1]}) & 0xffffffff)"

    def index(self):
        r = self.r
        if r.random() < 0.6:
            return r.choice(["i", "i", "i", "i + 1", "i - 1", "i + k", "i - k", "i * 2", "n - i", "n - 1 - i", "i * w + k", "i / 2"])
        if r.random() < 0.5:
            return r.choice(["at", "at + i", "at - 1", "k", "i + 2", "i + 3", "xs.length - 1 - i", "xs.length - i"])
        return r.choice(["h & 7", "s & 3", "i % 5", "(i + w) % 9", "bs[k]", "(h ^ i) & 15", "s % 6", "(s >> 2) & 7", "h % 4", "t.byte(k) & 9"])

    def line(self, p):
        r, a = self.r, self.r.choice(["xs", "xs", "ys", "us", "bag.data"])
        e, i = self.number(), self.index()
        if self.far and r.random() < 0.6:
            # No index is right so far away, but the rest can be.
            return [r.choice(["acc += 1", "out.push(w)", "acc -= bs[0]", "same.push(k)", "h = (h * 7 + 1) & 4095"])]
        return r.choice(
            [
                [f"s = (s * 31 + {a}[{i}]) % 1000003"],
                [f"s = (s * 31 + {a}[{i}]) % 1000003"],
                [f"{a}[{i}] = {e}"],
                [f"{a}[{i}] = {a}[{i}] + 1"],
                [f"{a}[{i}] += {e}"],
                [f"acc += {self.r.choice(['1', '3', 'bs[i]', 'i & 7', 'i', 'w', 'bs[0]', e])}"],
                [f"acc -= {self.r.choice(['1', '2', 'bs[k]', 'i % 5', 'k', e])}"],
                [f"acc += 1 if {a}[{i}] > 3"],
                [f"acc += 1 if {self.r.choice(['i > 2', 's % 3 == 0', 'h & 1 == 0'])}"],
                [f"h = {self.r.choice(['(h * 31 + i) % 1000', 'h * 3 & 1023', '(h ^ i) & 65535', '(h >> 1) + i', 'h + 1', e + ' & 4095'])}"],
                [f"at = {self.r.choice(['i', 'i + 1', 'i * 2', 'i - k', 'k', e])}"],
                [f"out.push({e})"],
                [f"out.push({a}[{i}])"],
                [f"out.push({e})", f"out.push({a}[{i}])"],
                [f"same.push({e})"],
                [f"out.push({e}) if s % 2 == 0"],
                [f"same.push(i) if h % 3 == 0"],
                [f"us.push({e})"],
                [f"bs[{i}] = ({e}).to_byte"],
                [f"s += bs[{i}]"],
                [f"swap({a}, {i}, {self.index()})"],
                [f"if i > {r.randrange(4)}", f"  s += {a}[{i}] % 100", "end"],
                [f"if s % 2 == 0 and {a}[{i}] % 2 == 0", f"  {a}[{self.index()}] = s", "else", f"  h = i & 31", "end"],
                [f"v = if {a}[{i}] % 2 == 0", f"  {a}[{i}] / 2", "else", f"  {e}", "end", "s = (s ^ v) & 65535"],
                [f"m = {e}", "s = (s + m % 7) % 1009"],
                [f"us = {self.r.choice(['xs', 'ys', 'out'])}"],
                ["h = if s % 2 == 0", "  h / 2", "else", "  3 * h + 1", "end"],
                [f"if {self.choice()}", f"  acc += {self.small()}", "else", f"  {r.choice(['acc', 'at', 's'])} {r.choice('+-')}= {self.small()}", "end"],
                [f"if {self.choice()}", f"  h = {r.choice(['i + k', 'h * 3', 'h - i', 'acc + h'])}", "else", f"  {r.choice(['h', 'at'])} = {r.choice(['h * w', 'at + acc', 'k', 'h + 7'])}", "end"],
                [f"h = {r.choice(['h + 1', 'h * 5 - 2', 'acc - h'])} if {self.choice()}"],
                [f"h = h + k if h + k {r.choice('<>')} acc"],
                [f"{a}[{i}] = h if h {r.choice(['<', '>', '<=', '>='])} {a}[{i}]"],
                [f"{a}[{i}] = i if {a}[{i}] {r.choice(['<', '>', '<=', '>='])} i"],
                [f"if h % {r.choice('2248')} {r.choice(['==', '!='])} 0", f"  h = h / {r.choice('224')}", "else", f"  h = {r.choice(['h / 2', '3 * h + 1', 'h - 1', 'h / 4'])}", "end"],
                [f"h = {self.turned('h')}"],
                [f"h = ({self.turned('h')} + {self.turned('s')} + i) & 0xffffffff"],
                [f"acc = acc ^ {self.turned(r.choice(['h', 's', 'i', 'acc', 'at']))}"],
            ]
        )

    def loop(self, p):
        r, out = self.r, []
        body = [line for _ in range(r.randrange(1, 5)) for line in self.line(p)]
        if r.random() < 0.12:
            body.insert(0, r.choice(["break if s % 11 == 5", "next if s % 11 == 5", "break if xs[k] == 77"]))
        # An array can get longer as fast as a loop goes through it.
        body.append('throw "long" if xs.length + out.length + ys.length > 400')
        low = r.choice(["0", "0", "0", "1", "k", "2", "0 - 1", "w"])
        high = r.choice(["n", "n", "n - 1", "xs.length", "xs.length - 1", "n / 2", "ys.length", "bs.length", "t.bytesize", "us.length"])
        if self.far:
            low = literal(r.choice(ENDS))
            high = f"({low} + {r.randrange(1, 9)})" if low[0] != "(" and int(low) < BIGGEST - 9 else low
            if r.random() < 0.5:
                low, high = r.choice([(literal(BIGGEST - 6), literal(BIGGEST)), (literal(-BIGGEST - 1), literal(7 - BIGGEST))])
        how = r.random()
        if how < 0.22:
            out += [f"{p}for i in {low}{r.choice(['..', '...'])}{high}", *[p + "  " + line for line in body], p + "end"]
            return out
        if how < 0.34 and not self.far:
            a = r.choice(["xs", "ys", "us", "out"])
            head = r.choice([f"{a}.each_with_index do |x, i|"] * 2 + [f"for x in {a}"])
            if head.startswith("for"):
                body = [line.replace("i ", "x ") for line in ["i = 1"][:0]] + ["i = x & 7", *body]
            body.append("s = (s + x) & 1048575")
            if " do" in head:
                body = [line for line in body if not line.startswith("us = ")]
            return [p + head, *[p + "  " + line for line in body], p + "end"]
        step = r.choice(["1", "1", "1", "2", "3", "7", "w"])
        up = r.random() < 0.6
        # A `next` before the line that moves the number would never end.
        body = [line for line in body if not line.startswith("next")]
        tops, deep = [0], 0
        for j, line in enumerate(body):
            deep += line.startswith(("if ", "v = if", "h = if"))
            deep -= line == "end"
            if not deep:
                tops.append(j + 1)
        if up:
            near, far = r.choice([("i", high)] * 4 + [("i + 1", high), ("i + 3", high), ("i - 1", high), ("2 + i", high)])
            cond = r.choice([f"{near} < {far}", f"{near} <= {far}", f"{far} > {near}", f"{far} >= {near}"])
            start, move = low, r.choice([f"i += {step}", f"i = i + {step}", f"i = {step} + i"])
        else:
            near, far = r.choice([("i", low)] * 4 + [("i - 1", low), ("i + 1", low), ("i - 2", low)])
            cond = r.choice([f"{near} > {far}", f"{near} >= {far}", f"{far} < {near}", f"{far} <= {near}"])
            start, move = high, r.choice([f"i -= {step}", f"i = i - {step}"])
        body.insert(r.choice([tops[-1], tops[-1], r.choice(tops), 0]), move)
        turns = f"c{self.count}"
        self.count += 1
        guard = [f"{turns} += 1", f'throw "endless" if {turns} > 5000'] if step == "w" or self.far or r.random() < 0.3 else []
        out = [f"{p}{turns} = 0", f"{p}i = {start}", f"{p}while {cond}", *[p + "  " + line for line in body + guard], p + "end"]
        return out


def program(r):
    make = Maker(r)
    lines = []
    for _ in range(r.randrange(1, 4)):
        if r.random() < 0.3:
            lines += [f"    for z in 0...{r.choice(['2', '3', 'w'])}", *make.loop("      "), "    end"]
        else:
            lines += make.loop("    ")
    n = r.choice([0, 1, 2, 3, 5, 8, 13, 31])
    size = r.choice([n, n, n + 1, n + 3, n * 2, n * 3 + 4, 40])
    acc = r.choice([0, 0, 7, *ENDS])
    h = r.choice([0, 1, 999, 1000, 1023, *ENDS])
    return f"""struct Bag
  data: Int[]
end

def work(xs: Int[], ys: Int[], bag: Bag, bs: Byte[], t: String, out: Int[], n: Int, w: Int, k: Int, acc0: Int, h0: Int)
  s = 1
  acc = acc0
  h = h0
  at = 0
  us = {r.choice(['xs', 'ys'])}
  same = {r.choice(['out', 'xs', 'ys'])}
  try
{chr(10).join(lines)}
  catch e
    print(e)
  end
  print(s, acc, h, at, us.length, same.length)
end

def main(n: Int, w: Int, k: Int, acc: Int, h: Int)
  xs = Array.new({size}, 3)
  ys = Array.new({r.choice([size, n, size + 5])}, 8)
  bag = Bag.new({r.choice(['Array.new(' + str(size) + ', 5)', 'xs'])})
  bs = Array.new({r.choice([size + 1, n + 1])}, 250.to_byte)
  let out: Int[] = []
  for i in 0...xs.length
    xs[i] = i * 5 % 17
  end
  work(xs, ys, bag, bs, "a text that is not long", out, n, w, k, acc, h)
  print(xs)
  print(ys, bag.data)
  print(out)
  print(bs)
end

main({n}, {r.choice([1, 2, 3, 0, 5])}, {r.choice([0, 1, 2, 3])}, {literal(acc)}, {literal(h)})
"""


def one(r, work: Work):
    work.write("program.zs", program(r))
    if wrong := work.errors("program.zs"):
        raise AssertionError(f"refused, line {wrong[0]['span']['line']}: {wrong[0]['message']}")
    how = ["--wrap"] if r.random() < 0.2 else []
    want = work.run(work.build("program.zs", "-O0", *how))
    got = work.run(work.build("program.zs", *how))
    same("with and without optimisation", got.stdout + got.stderr, want.stdout + want.stderr)
