"""The grammar of `www/content/specification.md`, tried on real programs.

    python3 tests/spec/grammar.py                               the programs of the repository, and 800 others
    python3 tests/spec/grammar.py --seconds 60 --first 5000     others, for a minute

- It recognises every program that the compiler accepts.
- The compiler can read every program that it makes.
- They agree on programs that are damaged by one word.
"""

import argparse
import json
import os
import random
import re
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ZEUS = os.environ.get("ZEUS", str(ROOT / "target/release/zeus"))
PAGE = ROOT / "www/content/specification.md"
SYNTAX = {"E0101", "E0102", "E0103"}
# These have the code of a mistake in the syntax, and are not one of the grammar.
MEANING = re.compile("only `Struct.new` and `with` take named|takes a name, and what it holds|takes no argument|stands at the top|a text or a variable")

# ---- the words of a program --------------------------------------------------

WORDS = """def end return if elsif else unless while for in break next let const struct arena import export extern
true false nil and or not do self enum match case when try catch finally rescue throw""".split()
SIGNS = """??= ... <<= >>= -> => .. ?? == != <= >= && || += -= *= /= %= &= |= ^= << >> + - * / % < > = ! & | ^ ( ) [ ] { } , : . ?""".split()
NUMBER = re.compile(r"0[xb][0-9A-Za-z_]+|[0-9][0-9_]*(\.[0-9][0-9_]*)?([eE][+-]?[0-9][0-9_]*)?")
NAME = re.compile(r"@?[A-Za-z_][A-Za-z0-9_]*")
VALUE = ("NAME", "INT", "FLOAT", "STRING", ")", "]", "}", "true", "false", "nil", "self", "return", "break", "next", "end")


class Unreadable(Exception):
    pass


def text_end(text, i):
    """After the last quote of the text that starts at `i`, and the code in it."""
    codes, i = [], i + 1
    while True:
        if i >= len(text):
            raise Unreadable("a text without an end")
        if text[i] == '"':
            return i + 1, codes
        if text[i] == "\\":
            found = re.compile(r'\\([ntr0"\\#]|u\{[0-9A-Fa-f]+\})').match(text, i)
            if not found:
                raise Unreadable("an unknown escape")
            i = found.end()
        elif text.startswith("#{", i):
            start, deep, i = i + 2, 0, i + 2
            while i < len(text) and (deep or text[i] != "}"):
                if text[i] == '"':
                    i, _ = text_end(text, i)
                    continue
                deep += (text[i] == "{") - (text[i] == "}")
                i += 1
            codes.append(text[start:i])
            i += 1
        else:
            i += 1


def words(text, inside=False):
    """The words, as (kind, text). `inside`: between the brackets of a text."""
    out, i = [], 0
    # The brackets that are open, and how many `end` each `do` between them waits for.
    around = ["("] if inside else []

    def counts():
        """Does a new line count here? Not right inside brackets."""
        return not around or around[-1] not in ("(", "[", "{")

    while i < len(text):
        c = text[i]
        if c in " \t\r":
            i += 1
        elif c == "#":
            i = text.find("\n", i) if "\n" in text[i:] else len(text)
        elif c == "\n":
            i += 1
            follows = re.compile(r"\s*\.[A-Za-z]").match(text, i)
            if counts() and out and out[-1][0] != "NEWLINE" and not follows:
                out.append(("NEWLINE", "\n"))
        elif c == '"':
            end, codes = text_end(text, i)
            out.append(("STRING", text[i:end], codes))
            i = end
        elif c.isdigit() and c.isascii():
            found = NUMBER.match(text, i)
            i = found.end()
            whole = not (found[1] or found[2])
            if whole:
                digits = found[0].replace("_", "")
                try:
                    n = int(digits, 0 if digits[:2] in ("0x", "0b") else 10)
                except ValueError:
                    raise Unreadable("a number") from None
                if n >= 2 ** (64 if digits[:2] in ("0x", "0b") else 63):
                    raise Unreadable("a number that is too large")
            out.append(("INT" if whole else "FLOAT", found[0]))
        elif found := NAME.match(text, i):
            word, i = found[0], found.end()
            if text[i : i + 1] == "?" and text[i + 1 : i + 2] != "?" and not word[0].isupper():
                word, i = word + "?", i + 1
            after_dot = bool(out) and out[-1][1] == "."
            named = re.compile(r" *:").match(text, i)
            if around and not after_dot and not named:
                before = out[-1][0] if out else None
                opens = word in ("while", "for", "arena", "do", "match", "case", "try")
                opens |= word == "begin" and before == "=>"
                opens |= word in ("if", "unless") and before not in VALUE
                if opens:
                    around.append("end")
                elif word == "end" and around[-1] == "end":
                    around.pop()
            if word in WORDS and not after_dot:
                out.append((word, word))
            else:
                out.append(("FIELD" if word[0] == "@" else "NAME", word))
        else:
            sign = next((s for s in SIGNS if text.startswith(s, i)), None)
            if not sign:
                raise Unreadable(f"the character {c}")
            if sign == "{":
                rest = text[i + 1 :].lstrip()
                around.append("}" if rest[:1] == "|" or out and out[-1][0] == ")" else "{")
            elif sign in "([":
                around.append(sign)
            elif sign in (")", "]", "}") and around and around[-1] != "end":
                around.pop()
            i += len(sign)
            out.append((sign, sign))
    if not inside and out and out[-1][0] != "NEWLINE":
        out.append(("NEWLINE", "\n"))
    return out


KINDS = ("NAME", "TYPE", "VARIABLE", "FIELD", "KEYWORD", "INT", "FLOAT", "STRING", "TEXT", "NEWLINE")

# ---- the grammar -------------------------------------------------------------


def read_grammar():
    """Each rule as a tree: ("or", …), ("then", …), ("many", x), ("maybe", x), ("rule", name), ("word", kind)."""
    source = re.search(r"^```grammar\n(.*?)^```$", PAGE.read_text(encoding="utf-8"), re.M | re.S)[1]
    parts = re.findall(r'"[^"]+"|[A-Za-z-]+|[=|()\[\]{}]', source)
    rules, i = {}, 0

    def either():
        nonlocal i
        ways = [both()]
        while i < len(parts) and parts[i] == "|":
            i += 1
            ways.append(both())
        return ways[0] if len(ways) == 1 else ("or", *ways)

    def both():
        nonlocal i
        out = []
        while i < len(parts) and parts[i] not in "|)]}" and parts[i + 1 : i + 2] != ["="]:
            p = parts[i]
            i += 1
            if p in "([{":
                inner = either()
                i += 1
                out.append({"(": inner, "[": ("maybe", inner), "{": ("many", inner)}[p])
            elif p[0] == '"':
                out.append(("word", p[1:-1]))
            else:
                out.append(("word" if p.isupper() else "rule", p))
        return ("then", *out)

    while i < len(parts):
        name = parts[i]
        i += 2
        rules[name] = either()
    for tree in rules.values():
        check_names(tree, rules)
    return rules


def check_names(tree, rules):
    if tree[0] == "rule" and tree[1] not in rules:
        raise SystemExit(f"the grammar has no rule `{tree[1]}`")
    if tree[0] == "word" and tree[1].isupper() and tree[1] not in KINDS:
        raise SystemExit(f"the grammar has no word `{tree[1]}`")
    for part in tree[1:]:
        if isinstance(part, tuple):
            check_names(part, rules)


# A statement that starts with one of these words is only that.
CHOICES = ("if", "unless", "case", "match", "try")
# A `return` without a value, and its condition.
CONDITIONS = (["return", "if"], ["return", "unless"])
# Names that mean something in some places only.
SPECIAL = ("fn", "then", "begin", "keep", "parallel", "gpu", "pure", "Fn")


class Reader:
    """Every way to read words by the grammar, one step at a time."""

    def __init__(self, rules, all):
        self.rules, self.all = rules, all
        self.known = {}
        self.furthest = 0

    def fits(self, kind, i):
        if i >= len(self.all):
            return False
        self.furthest = max(self.furthest, i)
        word = self.all[i]
        if kind == "KEYWORD":
            return word[0] in WORDS
        if kind == "NAME":
            return word[0] == "NAME" and word[1] != "fn"
        if kind == "TYPE":
            return word[0] == "NAME" and word[1][0].isupper()
        if kind == "VARIABLE":
            return word[0] == "NAME" and word[1] != "fn" and not word[1][0].isupper()
        if kind == "TEXT":
            return word[0] == "STRING" and not word[2]
        if kind == "STRING":
            return word[0] == "STRING" and all(self.code(c) for c in word[2])
        if kind in SPECIAL:
            return word[1] == kind and word[0] == "NAME"
        return word[0] == kind

    def code(self, text):
        return Reader(self.rules, words(text, inside=True)).reads("expression")

    def reads(self, rule):
        return len(self.all) in self.ends(("rule", rule), 0)

    def ends(self, tree, i):
        """The places where `tree` can end if it starts at `i`."""
        kind = tree[0]
        if kind == "word":
            return {i + 1} if self.fits(tree[1], i) else set()
        if kind == "rule":
            if tree[1] == "simple" and i < len(self.all) and self.all[i][0] in CHOICES:
                return set()
            if (tree[1], i) not in self.known:
                self.known[tree[1], i] = set()
                self.known[tree[1], i] = self.ends(self.rules[tree[1]], i)
            return self.known[tree[1], i]
        if kind == "or":
            return set().union(*(self.ends(t, i) for t in tree[1:]))
        if kind == "then":
            if tree[1] == ("word", "return") and [w[0] for w in self.all[i : i + 2]] in CONDITIONS:
                return {i + 1}
            here = {i}
            for t in tree[1:]:
                here = set().union(*(self.ends(t, j) for j in here)) if here else here
            return here
        if kind == "maybe":
            return {i} | self.ends(tree[1], i)
        all, new = {i}, {i}
        while new:
            new = set().union(*(self.ends(tree[1], j) for j in new)) - all
            all |= new
        return all


def split_shifts(all):
    """`>>` as two `>`, where it closes types."""
    out = []
    for n, w in enumerate(all):
        if w[0] == ">>" and closes_types(all, n):
            out += [(">", ">"), (">", ">")]
        else:
            out.append(w)
    return out


def closes_types(all, n):
    deep = 0
    for w in reversed(all[:n]):
        if w[0] == "<":
            deep += 1
            if deep == 2:
                return True
        elif w[0] == ">":
            deep -= 1
        elif w[0] not in ("NAME", ",", "[", "]", "?", "(", ")", "->"):
            return False
    return False


def recognises(rules, text):
    """Is it a program? If not, the word where it stops being one."""
    try:
        all = split_shifts(words(text))
        r = Reader(rules, all)
        if r.reads("program"):
            return True, ""
        return False, " ".join(w[1] for w in all[max(0, r.furthest - 6) : r.furthest + 1]).replace("\n", "⏎")
    except Unreadable as why:
        return False, str(why)


# ---- make programs -----------------------------------------------------------


class Maker:
    def __init__(self, rules, r, like=None):
        self.rules, self.r = rules, r
        self.out = []
        # The shortest thing that each rule can make, to stop in time.
        self.size = like.size if like else {name: 99 for name in rules}
        for _ in range(0 if like else 30):
            self.size = {name: min(99, self.least(tree)) for name, tree in rules.items()}

    def least(self, tree):
        kind = tree[0]
        if kind == "word":
            return 1
        if kind == "rule":
            return self.size[tree[1]] + 1
        if kind == "or":
            return min(self.least(t) for t in tree[1:])
        return sum(self.least(t) for t in tree[1:]) if kind == "then" else 0

    def make(self, tree, room):
        kind, r = tree[0], self.r
        if len(self.out) > 120:
            room = 0
        if kind == "word":
            self.out.append(self.word(tree[1]))
        elif kind == "rule":
            start = len(self.out)
            self.make(self.rules[tree[1]], room - 1)
            if tree[1] == "simple" and self.out[start] in CHOICES:
                self.out[start:] = ["next"]
            if tree[1] == "simple" and self.out[start : start + 2] in CONDITIONS:
                self.out[start:] = ["return"]
        elif kind == "or":
            ways = [t for t in tree[1:] if self.least(t) <= max(room, min(map(self.least, tree[1:])))]
            self.make(r.choice(ways), room)
        elif kind == "then":
            for t in tree[1:]:
                self.make(t, room)
        elif self.least(tree[1]) < room:
            for _ in range(r.choice([0, 1] if kind == "maybe" else [0, 0, 1, 1, 2, 3])):
                self.make(tree[1], room - 2)

    def word(self, kind):
        r = self.r
        if kind in ("STRING", "TEXT"):
            if kind == "STRING" and r.random() < 0.3:
                inner = Maker(self.rules, r, self)
                inner.make(("rule", "expression"), 6)
                code = join(inner.out).replace("\n", " ")
                # Lines do not exist there.
                if "\n" not in join(inner.out):
                    return f'"a #{{{code}}}"'
            return r.choice(['"x"', '""', '"é \\n \\u{e9} \\" # {"'])
        return {
            "NAME": r.choice(["a", "b", "C", "ok?", "_x", "print", "Point"]),
            "TYPE": r.choice(["C", "Point"]),
            "VARIABLE": r.choice(["a", "_", "ok?"]),
            "FIELD": r.choice(["@a", "@b"]),
            "KEYWORD": r.choice(["next", "end", "in", "match"]),
            "INT": r.choice(["0", "12", "1_000", "0xff"]),
            "FLOAT": r.choice(["1.5", "2e3"]),
            "NEWLINE": "\n",
        }.get(kind, kind)


def join(all):
    return " ".join(all).replace(" \n ", "\n").replace("\n ", "\n")


# ---- compare with the compiler -----------------------------------------------


def syntax_errors(path):
    done = subprocess.run([ZEUS, "check", str(path), "--json"], capture_output=True, text=True, encoding="utf-8")
    try:
        found = json.loads(done.stdout)["diagnostics"]
    except ValueError:
        raise SystemExit(f"`zeus check {path}` stops: {done.stderr[:600]}") from None
    # What follows such a mistake may not have been read.
    return None if any(MEANING.search(d["message"]) for d in found) else [d for d in found if d["code"] in SYNTAX]


def main():
    ask = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ask.add_argument("--count", type=int, default=800, help="how many programs to write")
    ask.add_argument("--seconds", type=float, help="write programs for this time instead")
    ask.add_argument("--first", type=int, default=1)
    given = ask.parse_args()
    last = float("inf") if given.seconds else given.first + given.count
    sys.setrecursionlimit(100_000)
    rules = read_grammar()
    bad = []
    files = [
        f
        for folder in ("tests/run", "tests/soli", "tests/system", "tests/units", "tests/lib", "tests/fmt", "tests/fail", "examples", "bench")
        for f in sorted((ROOT / folder).rglob("*.zs"))
    ]
    for f in files:
        good, why = recognises(rules, f.read_text(encoding="utf-8"))
        if not good:
            bad.append(f"the grammar does not have {f.relative_to(ROOT)}: {why}")
    for f in sorted((ROOT / "tests/bad").glob("*.zs")):
        good, why = recognises(rules, f.read_text(encoding="utf-8"))
        errors = syntax_errors(f)
        if errors is not None and good != (not errors):
            bad.append(f"the grammar and the compiler do not agree on {f.relative_to(ROOT)}: {why or 'the grammar has it'}")

    made = 0
    model = Maker(rules, random.Random(0))
    short = [t for t in (f.read_text(encoding="utf-8") for f in files) if len(t) < 6000]
    with tempfile.TemporaryDirectory(prefix="zeus-grammar-") as folder:
        end = time.monotonic() + (given.seconds or 600)

        def one(seed):
            if time.monotonic() > end:
                return None
            r = random.Random(seed)
            path = Path(folder) / f"{seed}.zs"
            if seed % 2:
                m = Maker(rules, r, model)
                m.make(("rule", "program"), r.choice([12, 20, 30, 40]))
                text = join(m.out)
                good, why = recognises(rules, text)
                if not good:
                    return f"the grammar makes {text!r} and does not have it: {why}"
            else:
                # One word less, one more, or two exchanged.
                lines = r.choice(short).split("\n")
                at = r.randrange(len(lines))
                parts = re.findall(r'\s+|"(?:[^"\\]|\\.)*"|\w+|[^\w\s]', lines[at])
                if not parts or lines[at].lstrip().startswith("#"):
                    return ""
                i, how = r.randrange(len(parts)), r.randrange(3)
                if how == 0:
                    del parts[i]
                elif how == 1:
                    parts.insert(i, f" {r.choice([*WORDS, *SIGNS, 'x', '1', 'then', 'begin'])} ")
                else:
                    j = r.randrange(len(parts))
                    parts[i], parts[j] = parts[j], parts[i]
                lines[at] = "".join(parts)
                text = "\n".join(lines)
                good, why = recognises(rules, text)
            path.write_text(text, encoding="utf-8")
            errors = syntax_errors(path)
            path.unlink()
            if errors is None or good == (not errors):
                return ""
            said = f"{errors[0]['message']}, line {errors[0]['span']['line']}" if errors else f"it reads it, and the grammar stops at {why}"
            shown = text if seed % 2 else f"{lines[at]!r} (line {at + 1})"
            return f"seed {seed}: the compiler says: {said}\n{shown}"

        with ThreadPoolExecutor(os.cpu_count()) as threads:
            seed = given.first
            while time.monotonic() < end and seed < last:
                for why in threads.map(one, range(seed, min(seed + 400, last) if last < float("inf") else seed + 400)):
                    made += why is not None
                    if why:
                        bad.append(why)
                seed += 400
    print(*bad[:12], sep="\n\n")
    print(f"{len(files)} programs of the repository, {made} others, {len(bad)} that the grammar and the compiler do not read alike")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
