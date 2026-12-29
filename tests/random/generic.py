"""Structs and enums for any type, against the same written for each type."""

import re

from common import OPTIONS, Work, same

SIMPLE = ["Int", "Float", "String", "Bool", "Counter", "Quiet"]
HEAD = """struct Counter
  n: Int

  def up
    @n += 1
  end

  def show -> String
    "c#{@n}"
  end
end

struct Quiet
  n: Int

  def up
    print("up")
  end

  def show -> String
    "q#{@n}"
  end
end
"""
# SELF is the name of the type. A method only has to be right for the types that
# it is called with: `lift` is for those that have an `up`, and only the type
# says whether it changes the box.
BODIES = {
    "Box": ("T", "struct", """
  value: T
  uses: Int

  def set(x: T)
    @value = x
    @uses += 1
  end

  def swap(x: T) -> T
    old = @value
    @set(x)
    old
  end

  def get -> T
    @value
  end

  def lift
    @value.up
  end
"""),
    "Pair": ("A, B", "struct", """
  a: A
  b: B

  def seta(x: A)
    @a = x
  end

  def setb(x: B) -> A
    @b = x
    @a
  end

  def other -> B
    @b
  end
"""),
    "Stack": ("T", "struct", """
  xs: T[]

  def push(x: T)
    @xs.push(x)
  end

  def top -> T
    @xs[-1]
  end

  def size -> Int
    @xs.length
  end

  def keep(x: T)
    @xs = [x, @xs[0]]
  end
"""),
    "May": ("T", "enum", """
  Some(value: T)
  None(why: Int)

  def or(x: T) -> T
    match self
      SELF.Some(v) => v
      SELF.None(_) => x
    end
  end
"""),
}  # fmt: skip


def split(t):
    """`Pair<Int, Box<Int>>` as its name and its types."""
    name, inside = re.match(r"(\w+)<(.*)>$", t).groups()
    parts, deep, part = [], 0, ""
    for c in inside:
        if c == "," and deep == 0:
            parts.append(part.strip())
            part = ""
            continue
        deep += (c == "<") - (c == ">")
        part += c
    return name, [*parts, part.strip()]


def is_own(t):
    return "<" in t and not t.endswith("[]")


def any_type(r, deep=2):
    how = r.random()
    if deep == 0 or how < 0.3:
        return r.choice(SIMPLE)
    inside = any_type(r, deep - 1)
    if how < 0.5:
        return f"Box<{inside}>"
    if how < 0.65:
        return f"Pair<{inside}, {any_type(r, deep - 1)}>"
    if how < 0.82:
        return f"Stack<{inside}>"
    return f"May<{inside}>" if how < 0.93 else inside + "[]"


def made(r, t):
    """A value of this type, as the program writes it."""
    if t.endswith("[]"):
        return f"[{', '.join(made(r, t[:-2]) for _ in range(r.randint(1, 3)))}]"
    if "<" not in t:
        n = r.randint(0, 99)
        return {"Int": f"{n}", "Float": f"{n}.5", "String": f'"s{n}"', "Bool": r.choice(["true", "false"])}.get(
            t, f"{t}.new({n % 10})"
        )
    name, of = split(t)
    if name == "Box":
        return f"{t}.new({made(r, of[0])}, {r.randint(0, 9)})"
    if name == "Pair":
        return f"{t}.new({made(r, of[0])}, {made(r, of[1])})"
    if name == "Stack":
        return f"{t}.new({made(r, of[0] + '[]')})"
    return r.choice([f"{t}.Some({made(r, of[0])})", f"{t}.None(3)"])


def shown(e, t):
    """An expression that makes a text of `e`."""
    if t in ("Int", "Float", "Bool"):
        return f'"#{{{e}}}"'
    if t == "String":
        return e
    if t in ("Counter", "Quiet"):
        return f"{e}.show"
    if t.endswith("[]"):
        return f'"n#{{{e}.length}}" + {shown(e + "[0]", t[:-2])}'
    name, of = split(t)
    if name == "Box":
        return f'"b#{{{e}.uses}}" + {shown(e + ".value", of[0])}'
    if name == "Pair":
        return f'{shown(e + ".a", of[0])} + "," + {shown(e + ".b", of[1])}'
    if name == "Stack":
        return f'"s#{{{e}.size}}" + {shown(e + ".top", of[0])}'
    return f'"m#{{{e}.variant}}"'


def act(r, e, t, n):
    """Lines that do something with `e`."""
    name, of = split(t)
    first, last, how, w = of[0], of[-1], r.randint(0, 3), f"w{n}"
    out = [f"print({shown(w, first)})"]
    if name == "May":
        return [f"{w} = {e}.or({made(r, first)})", *out]
    inside = {"Box": f"{e}.value", "Pair": f"{e}.b", "Stack": f"{e}.xs[0]"}[name]
    if how == 0:
        word = {"Box": "set", "Pair": "seta", "Stack": "push"}[name]
        return [f"{e}.{word}({made(r, first)})"]
    if how == 1 and name == "Box":
        return [f"print({shown(e + '.get', first)})"]
    if how == 1 and name == "Stack":
        return [f"{e}.keep({made(r, first)})"]
    if how <= 2 and name == "Box":
        return [f"{w} = {e}.swap({made(r, first)})", *out]
    if how == 1:
        return [f"{w} = {e}.setb({made(r, last)})", *out]
    if how == 2 and name == "Pair":
        return [f"print({shown(e + '.other', last)})"]
    if last in ("Counter", "Quiet"):
        return [f"{e}.lift" if name == "Box" and r.random() < 0.7 else f"{inside}.up"]
    return act(r, inside, last, n) if is_own(last) else []


def program(r):
    lines, known = [], []
    for i in range(r.randint(3, 6)):
        t = any_type(r)
        while not is_own(t):
            t = any_type(r)
        lines += [f"v{i} = {made(r, t)}", f"print({shown(f'v{i}', t)})"]
        known.append((f"v{i}", t))
    for n in range(r.randint(4, 12)):
        v, t = r.choice(known)
        if did := act(r, v, t, n):
            lines += [*did, f"print({shown(v, t)})"]
    main = "\n".join(lines) + "\n"
    whole = HEAD
    for name, (of, kind, body) in BODIES.items():
        whole += f"\n{kind} {name}<{of}>{body.replace('SELF', name)}end\n"

    # By hand: each type that the program names gets a struct of its own.
    names, todo = {}, []

    def name_of(t):
        if t.endswith("[]"):
            return name_of(t[:-2]) + "[]"
        if "<" not in t:
            return t
        if t not in names:
            names[t] = f"{t[: t.index('<')]}{len(names)}"
            todo.append(t)
        return names[t]

    def rewritten(text):
        out, i = "", 0
        while i < len(text):
            found = re.compile(r"\b(Box|Pair|Stack|May)<").match(text, i)
            if not found:
                out += text[i]
                i += 1
                continue
            deep, end = 1, found.end()
            while deep:
                deep += (text[end] == "<") - (text[end] == ">")
                end += 1
            out += name_of(text[i:end])
            i = end
        return out

    main_by_hand, by_hand = rewritten(main), HEAD
    while todo:
        t = todo.pop()
        name, of = split(t)
        letters, kind, body = BODIES[name]
        body = body.replace("SELF", names[t])
        if of[0] not in ("Counter", "Quiet"):
            body = body.replace("\n  def lift\n    @value.up\n  end\n", "")
        for letter, real in zip(letters.split(", "), of):
            body = re.sub(rf"\b{letter}\b", lambda _: name_of(real), body)
        by_hand += f"\n{kind} {names[t]}{body}end\n"
    return f"{whole}\n{main}", f"{by_hand}\n{main_by_hand}"


def one(r, work: Work):
    generic, by_hand = program(r)
    options = r.choice(OPTIONS)
    work.write("generic.zs", generic)
    work.write("by_hand.zs", by_hand)
    got = work.run(work.build("generic.zs", *options))
    want = work.run(work.build("by_hand.zs", *options))
    same("generic and by hand", got.stdout + got.stderr, want.stdout + want.stderr)
