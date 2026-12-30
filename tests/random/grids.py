"""Products of matrices on the graphics card, against the same on the cores.

Some cards multiply 16 rows by 16 columns at once: these programs have the loops
that become that, with sizes around the ones of a tile, arrays in one order or the
other, a place to start from, and lines before and after the sum. All the numbers
are small and whole, or such a number divided by a power of 2. The sums are exact,
but not the matrices of 16 bits of some cards, so the cores round what they print.
"""

import re

import watched
from common import OPTIONS, Missing, Work, same

DEEP = [1, 2, 7, 15, 16, 16, 17, 24, 31, 32, 32, 33, 48, 64, 80, 100]


def sizes(r):
    """Rows and columns. With less than 1024 tiles of 4 by 4, a loop is not cut in
    tiles, nor in matrices."""
    a, b = r.choice([(15, 1100), (16, 1024), (17, 1000), (31, 540), (32, 512), (33, 511), (48, 400), (64, 256),
                     (65, 255), (100, 170), (127, 130), (128, 128), (129, 144), (1, 40), (16, 16), (40, 60)])  # fmt: skip
    return (a, b) if r.random() < 0.5 else (b, a)


def index(r, at, by, table=False):
    """`at` and `by` are the row and the column in the matrix, each with how many
    there are. In one order or the other, or with a place to start from."""
    (row, rows), (column, columns) = (at, by) if r.random() < 0.6 else (by, at)
    more = r.choice(["", "", "", "", "", " + from", " + 16"])
    if table:
        flat = f"g * {rows} * {columns} + {row} * {columns} + {column}"
        return r.choice([f"(g * {rows} + {row}) * {columns} + {column}"] * 4 + [flat]) + more
    return r.choice([f"{row} * {columns} + {column}", f"{column} + {row} * {columns}"]) + more


def end(r, out, place, kind):
    """What a row and a column do of their sum."""
    value, before = "sum", []
    way = r.random()
    if way < 0.2:
        before, value = [f"half = sum * 0.5"], "half"
    elif way < 0.35:
        before = ["if row > column", "  sum = 0 - sum", "end"]
    elif way < 0.45:
        value = f"[sum, {r.randint(-9, 9)}].max"
    elif way < 0.55:
        value = "sum + row - column"
    if r.random() < 0.15:
        before.append(f"next if {r.choice(['row == 3', 'column == 17', '(row + column) % 5 == 0'])}")
    # What a number of 16 bits holds.
    value = f"[[{value}, -500].max, 500].min.to_f16" if kind == "Float16" else value
    sign = r.choice(["=", "=", "+="]) if kind == "Float32" else "="
    return [*before, f"{out}[{place}] {sign} {value}"]


def halves(r):
    (rows, columns), deep = sizes(r), r.choice(DEEP)
    tables = r.choice([0, 0, 1, 2, 3, 5])
    kind = r.choice(["Float16", "Float32"])
    a = index(r, ("row", "rows"), ("k", "deep"), tables)
    b = index(r, ("column", "columns"), ("k", "deep"), tables and r.random() < 0.7)
    place = index(r, ("row", "rows"), ("column", "columns"), tables)
    body = [
        "let sum: Float32 = 0",
        f"for k in {r.choice(['0', '0', '0', '1', 'from'])}...deep",
        *r.choice([
            [f"  sum += a[{a}] * b[{b}]"],
            [f"  sum += b[{b}] * a[{a}]"],
            [f"  x = a[{a}]", f"  y = b[{b}]", "  sum += x * y"],
        ]),
        "end",
    ]  # fmt: skip
    room = max(tables, 1) * rows * columns + 16 + 8
    need = max(tables, 1) * deep
    return {
        "kind": kind,
        "sizes": {"rows": rows, "columns": columns, "deep": deep, "tables": tables},
        "arrays": [("a", "Float16", need * rows + 24), ("b", "Float16", need * columns + 24)],
        "room": room,
        "turns": (tables, body + end(r, "out", place, kind)),
    }


def bytes_(r):
    rows, columns = sizes(r)
    blocks, side = r.choice([1, 2, 3, 4, 5, 8, 9, 16, 21]), r.choice([16, 32, 32, 48, 64])
    kind = r.choice(["Float16", "Float32"])
    scales, steps = r.random() < 0.8, r.random() < 0.8
    split = kind == "Float32" and r.random() < 0.3
    more = r.choice(["", "", " + from * 16", " + 16"])
    place = index(r, ("row", "rows"), ("column", "columns"))
    by = "".join([" * scales[row * blocks + n]" * scales, " * steps[column * blocks + n]" * steps])
    names = r.random() < 0.5
    left, right = f"(row * blocks + n) * {side}{more}", f"(column * blocks + n) * {side}"
    inner = [f"part += a[{left} + i] * b[{right} + i]"]
    first = []
    if names:
        first, inner = [f"x = {left}", f"y = {right}"], ["part += a[x + i] * b[y + i]"]
    body = [
        "let sum: Float32 = 0",
        "for n in 0...blocks",
        *["  " + l for l in first],
        "  part = 0",
        f"  for i in 0...{side}",
        *["    " + l for l in inner],
        "  end",
        f"  sum += part.to_f32{by}",
        "end",
    ]
    return {
        "kind": kind,
        "sizes": {"rows": rows, "columns": columns, "blocks": blocks, "tables": 0},
        "arrays": [
            ("a", "Int8", rows * blocks * side + 64),
            ("b", "Int8", columns * blocks * side),
            *[("scales", "Float16", rows * blocks)] * scales,
            *[("steps", "Float32", columns * blocks)] * steps,
        ],
        "room": rows * columns + 24,
        "turns": (2 if split else 0, body + end(r, "out", place, kind)),
        "split": split,
    }


def lanes(r):
    """Tables of rows that a loop fills from some place on: no sum, but a loop of
    its own, or a few places of a row, that another turn may write too."""
    tables, count, wide = r.choice([1, 2, 5]), r.choice([1, 3, 8, 30]), r.choice([4, 8, 32])
    most = count + r.randint(0, 9)
    write = [f"out[to + i] = a[(t * tables + g) * wide * 2 + i] + g"]
    if r.random() < 0.3:
        write.append(f"out[to + wide + i] = a[(t * tables + g) * wide * 2 + wide + i] * 2 - t")
    elif r.random() < 0.8:
        # Parts of a row, each with its places at one or several spots. The last part
        # that writes a place wins.
        parts, wide = r.choice([2, 4, 8, 16]), r.choice([1, 4, 8])
        step = r.choice([wide, wide, wide, wide + 1, max(wide // 2, 1)])
        spots = [0, *[r.choice([parts * step, parts * step, step, 2 * step + 1, r.randint(0, 99)]) for _ in range(r.randint(0, 3))]]
        size = 256
        write = [f"out[to + part * {step} + i + {spot}] = a[t * {wide} + i] * {n + 1} + part" for n, spot in enumerate(spots)]
        write = [f"for i in 0...{wide}", *["  " + l for l in write], "end"]
        return {
            "kind": "Float32",
            "sizes": {"tables": tables, "count": count, "most": most, "after": most - count},
            "arrays": [("a", "Float16", count * wide)],
            "room": tables * most * size,
            "lanes": write,
            "row": (size, f"for part in 0...{parts}"),
        }
    return {
        "kind": "Float32",
        "sizes": {"tables": tables, "count": count, "wide": wide, "most": most, "after": most - count},
        "arrays": [("a", "Float16", tables * count * wide * 2)],
        "room": tables * most * wide * 2,
        "lanes": write,
    }


SMALL = {"Float16": "(({n} * {m}) % 23 - 11).to_f16", "Int8": "(({n} * {m}) % 255 - 127).to_i8"}


def program(r):
    lines, calls = [], []
    for n in range(r.randint(1, 4)):
        made = r.choice([halves, halves, bytes_, bytes_, lanes])(r)
        sizes, arrays = made["sizes"], made["arrays"]
        given = [*arrays, ("out", made["kind"], made["room"])]
        names = [f"{x}: {kind}[]" for x, kind, _ in given] + [f"{x}: Int" for x in sizes] + ["from: Int"]
        lines.append(f"def work{n}({', '.join(names)})")
        if "lanes" in made:
            lines += [
                "  gpu for g in 0...tables",
                "    for t in 0...count",
                f"      to = (g * most + after + t) * {made.get('row', ['wide * 2'])[0]}",
                f"      {made.get('row', [0, 'for i in 0...wide'])[1]}",
                *["        " + l for l in made["lanes"]],
                "      end",
                "    end",
                "  end",
            ]
        else:
            tables, body = made["turns"]
            sizes["tables"] = tables
            pad = "  "
            if tables and not made.get("split"):
                lines.append("  gpu for g in 0...tables")
                lines += ["    for row in 0...rows", "      for column in 0...columns"]
                lines += ["        " + l for l in body]
                lines += ["      end", "    end", "  end"]
            else:
                lines += [f"{pad}gpu for row in 0...rows", f"{pad}  for column in 0...columns"]
                lines += [pad + "    " + l for l in body]
                lines += [f"{pad}  end", f"{pad}end"]
        lines += ["end", ""]
        for name, kind, size in given:
            x = f"{name}{n}"
            calls.append(f"let {x}: {kind}[] = Array.new({size}, {'0' if kind == 'Int8' else '0.0.to_f32.to_f16' if kind == 'Float16' else '0'})")
            if name in ("scales", "steps"):
                value = f"(1.0 / (1 << (i * {r.randint(1, 9)} % 4))).to_f{16 if kind == 'Float16' else 32}"
            elif name == "out":
                value = f"(i % 7).to_f{16 if kind == 'Float16' else 32}"
            else:
                value = SMALL[kind].format(n="i", m=r.randint(3, 99))
            calls += [f"for i in 0...{x}.length", f"  {x}[i] = {value}", "end"]
        call = f"work{n}({', '.join([f'{x}{n}' for x, *_ in given] + [str(v) for v in sizes.values()] + [str(r.choice([0, 0, 1, 4]))])})"
        calls += [call] * r.choice([1, 1, 2])
        calls += [f"print(out{n}.map {{ |x| (x * 16).round }})"]
    return "\n".join([*lines, *calls]) + "\n"


def one(r, work: Work):
    while True:
        work.write("program.zs", program(r))
        wrong = work.errors("program.zs")
        if not wrong:
            break
        # A loop that it cannot prove safe is another question.
        if wrong[0]["code"] != "E0214":
            raise AssertionError(f"line {wrong[0]['span']['line']}: {wrong[0]['message']}")
    ways = ("off", r.choice(["soft,say", "soft,say", "soft,apart,say", "soft,tiles,say", "soft,plain,say"]))
    if r.random() < 0.1:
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
