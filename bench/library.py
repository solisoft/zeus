"""How long a library of 10,000 lines takes to compile, and an editor to answer.

    python3 bench/library.py          both tables, on all the cores and on fewer (Linux)
    python3 bench/library.py --show   the library itself

The library is written here: 400 functions with loops, a struct, texts and an
arena, most of which call the one before them.
"""

import json
import os
import queue
import shutil
import statistics
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

ZEUS = Path(os.environ.get("ZEUS") or Path(__file__).resolve().parent.parent / "target/release/zeus").resolve()

FUNCTION = """
{export}def work{n}(xs: Float[], ks: Int[], text: String) -> Float
  total = 0.0
  for i in 0...xs.length
    next if ks[i] % {step} == 0

    total += xs[i] * ks[i] + {n}.5
  end
  words = 0
  i = 0
  while i < text.bytesize
    words += 1 if text.byte(i) == {byte}
    i += 1
  end
  arena
    let items: Item[] = []
    for x in xs
      items.push(Item.new(weight: x, count: words, name: "n#{{words}}"))
    end
    for it in items
      total += it.weight * it.count
    end
  end
  total{before}
end
"""


def library():
    parts = ["struct Item\n  weight: Float\n  count: Int\n  name: String\nend\n"]
    for n in range(400):
        parts.append(
            FUNCTION.format(
                n=n,
                export="export " if n % 10 == 0 else "",
                step=n % 7 + 2,
                byte=n % 90 + 32,
                before=f" + work{n - 2 if n % 5 == 4 else n - 1}(xs, ks, text) / 2.0" if n % 3 and n > 1 else "",
            )
        )
    return "".join(parts)


def builds(text, folder, cores):
    """The best of a few builds after each change, in milliseconds."""
    file, cache = folder / "library.zs", folder / "cache"
    env = {**os.environ, "XDG_CACHE_HOME": str(cache)}

    def build(source):
        file.write_text(source, encoding="utf-8")
        start = time.perf_counter()
        subprocess.run([ZEUS, "build", file, "--lib"], env=env, check=True, stdout=subprocess.DEVNULL)
        return (time.perf_counter() - start) * 1000

    def best(change, before=lambda: build(text)):
        times = []
        for n in range(5):
            before()
            times.append(build(change(n)))  # never the same twice: it would be kept
        return min(times)

    def empty():
        # The runtime stays: it is compiled once for each machine.
        shutil.rmtree(cache, ignore_errors=True)
        file.write_text('print("one")\n', encoding="utf-8")
        subprocess.run([ZEUS, "build", file, "--lib"], env=env, check=True, stdout=subprocess.DEVNULL)

    mine = os.sched_getaffinity(0)
    os.sched_setaffinity(0, cores)
    try:
        middle = text.index("def work200(")
        middle = text.rindex("\n\n", 0, middle) + 2
        line = "  words = 0\n"
        at = text.index(line, middle) + len(line)
        return {
            "All: the first build": best(lambda n: text, empty),
            "One function": best(lambda n: f"{text[:at]}  words += {n + 7}\n{text[at:]}"),
            "A new function in the middle": best(
                lambda n: f"{text[:middle]}def new(x: Int) -> Int\n  x * {n + 3}\nend\n\n{text[middle:]}"
            ),
            "A comment at the top": best(lambda n: f"# hello {n}\n{text}"),
            "Nothing": best(lambda n: text),
        }
    finally:
        os.sched_setaffinity(0, mine)


class Server:
    """`zeus lsp`, with one file open."""

    def __init__(self, folder, text):
        self.p = subprocess.Popen([ZEUS, "lsp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.uri, self.text, self.number, self.got = (folder / "library.zs").as_uri(), text, 0, queue.Queue()
        threading.Thread(target=self.read, daemon=True).start()
        self.ask("initialize", {"processId": None, "rootUri": folder.as_uri(), "capabilities": {}})
        self.tell("initialized", {})
        document = {"uri": self.uri, "languageId": "zeus", "version": 1, "text": text}
        self.tell("textDocument/didOpen", {"textDocument": document})

    def read(self):
        while line := self.p.stdout.readline():
            if line.lower().startswith(b"content-length:"):
                self.p.stdout.readline()
                self.got.put(json.loads(self.p.stdout.read(int(line.split(b":")[1]))))

    def send(self, message):
        body = json.dumps({"jsonrpc": "2.0", **message}).encode()
        self.p.stdin.write(b"Content-Length: %d\r\n\r\n" % len(body) + body)
        self.p.stdin.flush()

    def tell(self, method, params):
        self.send({"method": method, "params": params})

    def ask(self, method, params):
        self.number += 1
        self.send({"id": self.number, "method": method, "params": params})
        while (m := self.got.get(timeout=30)).get("id") != self.number:
            pass
        return m["result"]

    def errors(self):
        while self.got.get(timeout=30).get("method") != "textDocument/publishDiagnostics":
            pass

    def time(self, question):
        """The median time from a change to the answer, in milliseconds."""
        times = []
        for n in range(15):
            self.settle()
            change = [{"text": self.text + "\n" * (n % 2 + 1)}]
            start = time.perf_counter()
            self.tell("textDocument/didChange", {"textDocument": {"uri": self.uri, "version": n + 2}, "contentChanges": change})
            question()
            times.append((time.perf_counter() - start) * 1000)
        return statistics.median(times)

    def settle(self):
        try:
            while True:
                self.got.get(timeout=0.15)
        except queue.Empty:
            pass


def answers(text, folder):
    server = Server(folder, text)
    line = text[: text.index("def work200(")].count("\n")
    place = {"textDocument": {"uri": server.uri}, "position": {"line": line, "character": text.splitlines()[line].index("work") + 1}}
    end = {"textDocument": {"uri": server.uri}, "position": {"line": text.count("\n"), "character": 0}}
    found = {
        "Errors": server.time(server.errors),
        "What is this name": server.time(lambda: server.ask("textDocument/hover", place)),
        "What can come next": server.time(lambda: server.ask("textDocument/completion", end)),
        "Everywhere it is used": server.time(lambda: server.ask("textDocument/references", {**place, "context": {"includeDeclaration": True}})),
        "Another name": server.time(lambda: server.ask("textDocument/rename", {**place, "newName": "another"})),
    }
    server.p.kill()
    return found


def main():
    text = library()
    if sys.argv[1:] == ["--show"]:
        return print(text, end="")
    print(f"{text.count(chr(10)):,} lines, {text.count('def ')} functions\n")
    mine = sorted(os.sched_getaffinity(0))
    # The second thread of each core comes after all the first ones.
    sets = {"all cores": mine, "4 cores": mine[:4], "2 cores": mine[:2]}
    with tempfile.TemporaryDirectory(prefix="zeus-library-") as top:
        folder = Path(top)
        times = {name: builds(text, folder, cores) for name, cores in sets.items()}
        print(f"{'What changed, ms':30}" + "".join(f"{name:>12}" for name in sets))
        for what in next(iter(times.values())):
            print(f"{what:30}" + "".join(f"{t[what]:12,.0f}" for t in times.values()))
        print(f"\n{'What an editor asks, ms':30}")
        for what, ms in answers(text, folder).items():
            print(f"{what:30}{ms:12.0f}")


if __name__ == "__main__":
    main()
