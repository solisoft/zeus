"""Parallel loops, against the same loop on one core."""

from common import ROOT, Skip, Work, has_webassembly, same


def totals(r):
    """Totals of every kind, in loops of every length. Returns the program with
    and without `parallel`, and which totals have to be the same to the last bit."""
    n = r.choice([0, 1, 2, 7, 100, 1023, 1024, 1025, 3000, 20000])
    start = r.choice([0, 0, 5, -7])
    closed = r.random() < 0.3
    kinds, first = [], []
    for k in range(r.randint(1, 4)):
        kind, how = r.choice(["Int", "Int", "Float", "Float32"]), r.choice(["add", "add", "times", "min", "max"])
        kinds.append((f"t{k}", kind, how))
        first.append(f"let t{k}: {kind} = {r.randint(-5, 5) if kind == 'Int' else round(r.uniform(-3, 3), 2)}")

    def value(kind, i):
        e = r.choice([
            i,
            f"{i} % 7",
            f"xs[{i} - {start}]" if i == "i" else i,
            f'"a#{{{i}}}".length',
            f'"x,y#{{{i}}}".split(",").length',
            f"[{i}, 3, {i} * 2].map {{ |q| q % 5 }}.sum",
        ])  # fmt: skip
        if kind == "Int":
            return f"({e}) % {r.randint(2, 50)}"
        f = f"(({e}) % 97).to_f * {round(r.uniform(-2, 2), 3)}"
        return f if kind == "Float" else f"({f}).to_f32"

    def line(depth, i, deep):
        v, kind, how = r.choice(kinds)
        x, p, one = value(kind, i), "  " * depth, "1.0" if kind == "Float" else "1.0.to_f32"
        if how == "add":
            s = r.choice([f"{v} += {x}", f"{v} -= {x}", f"{v} = {v} + {x}"])
        elif how == "times" and kind == "Int":
            s = f"{v} *= {r.choice(['-1', '1'])}"
        elif how == "times":
            s = f"{v} *= ({one}.to_f + ({x}).to_f * 0.0001)" + (".to_f32" if kind == "Float32" else "")
        else:
            s = f"{v} = [{v}, {x}].{how}"
        way = r.random()
        if way < 0.2:
            return [f"{p}{s} if {i} % 3 == {r.randint(0, 2)}"]
        if way < 0.35 and deep < 2:
            j = f"j{depth}{deep}"
            word = r.choice(["", "parallel "])
            return [f"{p}{word}for {j} in 0...{r.randint(0, 4)}", *line(depth + 1, j, deep + 1), p + "end"]
        if way < 0.45:
            e = f"e{depth}{deep}"
            return [f"{p}[1, 2, {i}].each do |{e}|", *line(depth + 1, e, deep + 1), p + "end"]
        if way < 0.5 and deep == 0:
            return [f"{p}if {i} % 5 == 1", f"{p}  next", p + "end", p + s]
        if way < 0.55:
            return [p + "try", f"{p}  {s}", p + "catch e", f"{p}  throw e", p + "end"]
        return [p + s]

    body = [l for _ in range(r.randint(1, 5)) for l in line(1, "i", 0)]
    if start == 0 and r.random() < 0.5:
        body.append("  out[i] = i * 2")
    lines = [
        f"xs = Array.new({n + 1}, 3)",
        f"out = Array.new({n + 1}, 0)",
        *first,
        f"for k in 0...{n + 1}",
        "  xs[k] = k * 7 % 11",
        "end",
        f"parallel for i in {start}{'..' if closed else '...'}{start + n}",
        *body,
        "end",
        *[f"print({v})" for v, _, _ in kinds],
        "print(out.sum)",
    ]
    text = "\n".join(lines) + "\n"
    # The order of the additions changes the last digits of a float.
    whole = [kind == "Int" or how in ("min", "max") for _, kind, how in kinds]
    return text, text.replace("parallel ", ""), [*whole, True]


def rows(r):
    """Rows of a table, that several cores write at the same time."""
    n, w = r.choice([1, 2, 3, 7, 40, 200]), r.choice([1, 2, 5, 16, 33])
    wide = r.choice(["n", "n", str(w)])
    x = r.choice([f"i * {wide} + j", f"{wide} * i + j", f"j + i * {wide}", "row + j", "at"])
    y = r.choice([x, f"i * {wide} + j"])
    value = r.choice([
        f"x + ys[i * {wide} + j]",
        f"xs[{x}] * 3 + j",
        "ys[j * m + i] - x",
        f"ys[(i * 7 + j) % ys.length] + xs[{y}]",
    ])  # fmt: skip
    at = ["      at = row + j"] if "at" in (x, y) else []

    def work(name, loop):
        return [
            f"def {name}(xs: Int[], ys: Int[], m: Int, n: Int) -> Int",
            "  sum = 0",
            f"  {loop} i in 0...m",
            f"    row = i * {wide}",
            "    x = i * i % 11",
            f"    for j in 0...{wide}",
            *at,
            f"      xs[{x}] = {value}",
            f"      xs[{y}] += x if j.even?",
            f"      sum += xs[{x}]",
            "    end",
            "  end",
            "  sum",
            "end",
            "",
        ]

    size = n * w
    text = "\n".join([
        *work("one", "for"),
        *work("all", "parallel for"),
        f"ys = Array.new({size}, 0)",
        f"for i in 0...{size}",
        "  ys[i] = i * 31 % 17",
        "end",
        f"a = Array.new({size}, 1)",
        f"b = Array.new({size}, 1)",
        f"print(one(a, ys, {n}, {w}) == all(b, ys, {n}, {w}), a == b)",
        "",
    ])  # fmt: skip
    return text


def places(r):
    """Turns that write near each other. Returns the program, and the places
    that each turn writes and reads."""
    turns = r.randint(2, 5)
    named = {"w": r.randint(1, 6), "h": r.randint(1, 4), "s": r.choice([0, 0, 1, 2, 5, 9])}
    loops = [("j", r.choice(["w", "h", str(r.randint(1, 6))]))]
    # Some leave the ends of a row alone.
    first = r.choice(["0", "0", "0", "1", "s"])
    last = r.choice(["", "", "", " - 1", " + 1"])
    if r.random() < 0.4:
        loops.append(("k", r.choice(["w", "h", str(r.randint(1, 4))])))

    def index():
        # Most are what a program means: a row of `size` places for each turn.
        size = loops[0][1]
        text = r.choice([f"i * {size}", f"{size} * i"])
        inside = " + j"
        if len(loops) > 1:
            size = f"{size} * {loops[1][1]}"
            text = r.choice([f"i * {size}", f"i * ({size})", f"{size} * i"])
            inside = r.choice([f" + j * {loops[1][1]} + k", f" + (j * {loops[1][1]} + k)", f" + k * {loops[0][1]} + j"])
        if r.random() < 0.3:
            text = f"i * {r.choice(['w', 'h', str(r.randint(1, 9))])}"
        if r.random() < 0.15:
            inside = " + j"
        if r.random() < 0.3:
            # A turn has one of several rows, or none when that is 0.
            many = r.choice(["s", "2", "h", "w", "s * h"])
            row = r.choice([f"i * {many}", f"i * {many} + 1", f"(s + i) * {many}", f"{many} * i + s", f"i * {many} + h"])
            text = r.choice([f"({row}) * ({size})", f"i * ({size}) * {many}"])
        if r.random() < 0.3:
            inside += f" + {r.randint(0, 2)}"
        text += inside
        if r.random() < 0.25:
            # A row of each turn, used from some place on.
            many = r.choice(["w", "h", "w * h", "s", "7", "20", size])
            start = r.choice(["s", "s", "s * w", "h", "(w - h)", "s - 1", "1 + s", "s * 2 - h"])
            wide = loops[-1][1]
            text = r.choice([f"i * {many} + {start} + j", f"{start} + {many} * i + j", f"i * {many} + j + {start} + 1"])
            if len(loops) > 1:
                text = r.choice([
                    f"({text}) * {wide} + k",
                    f"({text}) * {wide} + k",
                    f"k + {wide} * ({text})",
                    f"i * {many} * {wide} + {start} * {wide} + j * {wide} + k",
                    f"i * {many} * {wide} + {start} + j * {wide} + k",
                    f"({text}) * {wide} + k + {start}",
                    f"({text}) * h + k",
                    f"{text} + k",
                ])  # fmt: skip
        return r.choice(["i", "i", text]) if alone else text

    def after(text):
        """After a start that is the same for all the turns, or not."""
        same = r.choice(["s", "s * w", "(w + h)", "3", "s + 2"])
        return r.choice([f"{same} + {text}", f"{text} + {same}", f"{text} - s", f"{text} - 1", f"i % 2 + {text}", f"s - {text}"])

    alone = r.random() < 0.2
    write = index()
    end = "turns"
    if r.random() < 0.3:
        # A column of a table with rows of `end` places.
        end = r.choice(["w", "h", "w * h", "6"])
        count = r.choice([end, end, end, "w", "h", "5"])
        write = r.choice([f"j * {count} + i", f"i + {count} * j", f"j * 2 * {count} + i", f"j * {count} + i + 1", f"j * {count} + i * 2"])
        if r.random() < 0.6:
            # Several columns side by side for each turn.
            size, row, one = r.choice([(loops[-1][1], "j", loops[-1][0]), (loops[0][1], loops[-1][0], "j")])
            size = r.choice([size, size, size, "w", "3", f"{size} * s"])
            row = r.choice([row, row, "(j + 1)", "2", f"s * {row}"])
            inside = r.choice([f" + {one}", f" + {one}", "", " + 1", f" + {one} + 1", f" + {one} * 2"])
            write = r.choice([
                f"({row} * {count} + i) * {size}{inside}",
                f"(i + {count} * {row}) * ({size}){inside}",
                f"{row} * {count} * {size} + i * {size}{inside}",
                f"({row} * ({size}) * {count}) + ({size}) * i{inside}",
                f"(({row} * {count} + i) * {size} + s) * 2{inside}",
            ])  # fmt: skip
        turns = eval(end, {}, named)
    if r.random() < 0.4:
        write = after(write)
    read = r.choice([write, write, index()])
    if r.random() < 0.15:
        read = after(read)
    lines = ["def work(xs: Int[], w: Int, h: Int, s: Int, turns: Int)", f"  parallel for i in 0...{end}"]
    for depth, (name, count) in enumerate(loops):
        ends = f"{first}...{count}{last}" if name == "j" else f"0...{count}"
        lines.append("  " * (depth + 2) + f"for {name} in {ends}")
    lines.append("  " * (len(loops) + 2) + f"xs[{write}] = xs[{read}] + 1")
    lines += ["  " * (depth + 2) + "end" for depth in reversed(range(len(loops)))]
    lines += ["  end", "end", "", "xs = Array.new(2000, 0)", f"work(xs, {named['w']}, {named['h']}, {named['s']}, {turns})", "print(xs.sum)", ""]

    def touched(text, i):
        all = [{**named, "i": i}]
        for name, count in loops:
            low, high = (first, count + last) if name == "j" else ("0", count)
            all = [{**names, name: n} for names in all for n in range(eval(low, {}, named), eval(high, {}, named))]
        return {eval(text.replace("/", "//"), {}, names) for names in all}

    return "\n".join(lines), [(touched(write, i), touched(read, i)) for i in range(turns)]


def apart(turns):
    return all(
        not wrote & (others | read)
        for i, (wrote, _) in enumerate(turns)
        for j, (others, read) in enumerate(turns)
        if i != j
    )


def close(a, b):
    a, b = float(a), float(b)
    return a == b or abs(a - b) <= 5e-3 * max(1, abs(a))


def in_node(work, source, threads):
    """What the program prints and its error, in WebAssembly and on workers.

    Every other time an engine without the traps of the processor runs it, which
    refuses what is past the end of the memory that a thread knows.
    """
    done = work.zeus("build", source, "--wasm", "-o", "page.js")
    if done.returncode:
        raise AssertionError(f"{source} does not build for WebAssembly:\n{done.stderr[:900]}")
    how = ["--wasm-enforce-bounds-checks"] if threads in ("2", "7") else []
    page = [ROOT / "tests/wasm/run.mjs", work.folder / "page.js"]
    done = work.run("node", *how, *page, limit=False, env={"ZEUS_THREADS": threads})
    if done.returncode:
        raise AssertionError(f"node: {done.stderr[:900]}")
    return (work.folder / "page.js.out").read_text(encoding="utf-8")


def one(r, work: Work):
    if r.random() < 0.5:
        # Only the compiler is asked: a race does not always show.
        for n in range(20):
            text, turns = places(r)
            wrong = work.errors(work.write(f"places{n}.zs", text))
            if wrong and wrong[0]["code"] != "E0214":
                raise AssertionError(f"places{n}.zs, line {wrong[0]['span']['line']}: {wrong[0]['message']}")
            if not wrong and not apart(turns):
                # Before the loop, the program looks at the numbers that must not be 0,
                # and at the ends of a row that a turn uses from some place on.
                said = work.run(work.build(f"places{n}.zs"), limit=False).stderr
                if "two turns would write the same element" not in said:
                    raise AssertionError(f"places{n}.zs is accepted, and two turns use the same place")
        return
    if r.random() < 0.4:
        work.write("program.zs", rows(r))
        # Loops that the compiler cannot prove safe are refused: another question.
        wrong = work.errors("program.zs")
        if any(d["code"] != "E0214" for d in wrong):
            raise AssertionError(f"refused, line {wrong[0]['span']['line']}: {wrong[0]['message']}")
        if wrong:
            raise Skip("a loop that is refused")
        got = work.run(work.build("program.zs"), limit=False)
        same("one core and all", got.stdout + got.stderr, "true true\n")
        if has_webassembly():
            same("workers", in_node(work, "program.zs", r.choice(["2", "4", "7"])), "true true\n")
        return
    many, single, exact = totals(r)
    work.write("many.zs", many)
    work.write("single.zs", single)
    plain = work.build("many.zs")
    outs = [work.run(plain, limit=False)]
    outs.append(work.run(plain, limit=False, env={"ZEUS_THREADS": "1"}))
    options, threads = r.choice([("-O0", "5"), ("-g", "16"), ("--native", "3")])
    outs.append(work.run(work.build("many.zs", options), limit=False, env={"ZEUS_THREADS": threads}))
    for o in outs[1:]:
        same("the number of threads", o.stdout + o.stderr, outs[0].stdout + outs[0].stderr)
    if has_webassembly():
        same("workers", in_node(work, "many.zs", r.choice(["1", "2", "4", "7"])), outs[0].stdout + outs[0].stderr)
    want = work.run(work.build("single.zs"))
    got = outs[0].stdout.split("\n")
    for n, (a, b, e) in enumerate(zip(got, want.stdout.split("\n"), exact), 1):
        if a != b and (e or not close(a, b)):
            raise AssertionError(f"one core and all, line {n}:\n  got       {a}\n  expected  {b}")
    same("the errors", outs[0].stderr, want.stderr.replace("single.zs", "many.zs"))
