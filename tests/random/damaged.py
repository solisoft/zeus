"""Files with a piece missing, doubled or added.

The compiler finds errors in most of them, or none: it never stops, and the
places it gives are in the file. What `zeus fmt` writes is the same program.
"""

import json

from common import ROOT, Work, same

FOLDERS = ["tests/run", "tests/bad", "tests/fail", "tests/units", "tests/fmt", "tests/lib", "examples"]
PIECES = (
    '( ) [ ] { } " #{ end do if def struct enum match => . @ :: $ x Int ? | fn( < > case when else try self nil 0x 1e '
    "\\ é 🎉 return ... arena export extern + - * / % == = -> , : ' _ 9999999999999999999 0b 1_ catch finally throw"
).split() + ["\n", "  ", "\nend\n", 'import "./a.zs"', 'import "', "parallel for i in ", 'test("a") do', "for i in 0..", "do |x|"]


def damage(r, text):
    for _ in range(r.randint(1, 4)):
        i, how = r.randint(0, len(text)), r.random()
        if how < 0.3:
            text = text[:i] + text[i + r.randint(1, 30) :]
        elif how < 0.7:
            text = text[:i] + r.choice(PIECES) + text[i:]
        elif how < 0.8:
            text = text[:i]
        else:
            j = r.randint(0, len(text))
            text = text[:i] + text[j : j + r.randint(1, 80)] + text[i:]
    return text


def one(r, work: Work):
    files = [f for folder in FOLDERS for f in sorted((ROOT / folder).glob("*.zs"))]
    text = damage(r, r.choice(files).read_text(encoding="utf-8"))
    path = work.write("program.zs", text)
    size = len(text.encode())
    for d in work.errors(path):
        span = d["span"]
        if not 0 <= span["start"] <= span["end"] <= size and span.get("file", "program.zs").endswith("program.zs"):
            raise AssertionError(f"this place is not in the file: {json.dumps(d)[:300]}")
    first = work.zeus("fmt", path)
    if first.returncode == 0:
        once = path.read_text(encoding="utf-8")
        again = work.zeus("fmt", path)
        same("zeus fmt, twice", again.stderr * (again.returncode != 0) + path.read_text(encoding="utf-8"), once)
    elif first.returncode != 1:
        raise AssertionError(f"`zeus fmt` stops: {first.returncode} {first.stderr[:300]}")
