"""How long iyi, Crystal with Kemal, Go and Zeus take to build the same programs.

    python3 bench/builds/run.py --iyi iyi --crystal crystal --kemal FOLDER

It follows `bench/build_speed.py` of iyi: the best of several runs, caches that
belong to this script, and a program generated in each language from one loop.
The compilers take turns, so a machine that slows down slows all of them.

Before each run one value of the program changes, so that no compiler can answer
that there is nothing to do. `--kemal` is a folder where `shards install` put
Kemal. A compiler that is missing has no column.
"""
import argparse
import json
import os
from pathlib import Path
import shutil
import statistics
import subprocess as sp
import tempfile
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
TYPES = 300


def widget(lang, i):
    x, y = 3 + i % 7, 5 + i % 11
    if lang == "go":
        return f"""
type Widget{i} struct {{
	a int32
	b int32
}}

func (w Widget{i}) Score() int32 {{
	return ((w.a * {x}) + (w.b * {y})) % 1000
}}

func (w Widget{i}) Blend(other Widget{i}) int32 {{
	return (w.Score() + other.Score()) % 1000
}}

func (w Widget{i}) Label() string {{
	return "widget-{i}"
}}
"""
    if lang == "zs":
        return f"""
struct Widget{i}
  a: Int32
  b: Int32

  def score -> Int
    (@a * {x} + @b * {y}) % 1000
  end

  def blend(other: Widget{i}) -> Int
    (score + other.score) % 1000
  end

  def label -> String
    "widget-{i}"
  end
end
""".replace("(score +", "(self.score +")
    pub = "pub " if lang == "iyi" else ""
    return f"""
{pub}struct Widget{i}
  @a : Int32
  @b : Int32

  def initialize(@a : Int32, @b : Int32)
  end

  def score : Int32
    ((@a * {x}) + (@b * {y})) % 1000
  end

  def blend(other : Widget{i}) : Int32
    (score + other.score) % 1000
  end

  def label : String
    "widget-{i}"
  end
end
"""


def generated(lang):
    """The program of iyi's `generate_pair.py`, in one more language."""
    out = {"iyi": "module bench/medium\n", "cr": "", "zs": "", "go": 'package main\n\nimport "fmt"\n'}[lang]
    out += "".join(widget(lang, i) for i in range(TYPES))
    tab, size = "", {"zs": "length"}.get(lang, "size")
    if lang == "go":
        out += "\nfunc main() {\n\tvar total int32 = 0\n\tvar names int = 0\n"
        tab = "\t"
    else:
        out += "\ntotal = 0\nnames = 0\n"
    for i in range(TYPES):
        a, b = i % 97, i % 89
        if lang == "go":
            out += f"\tw{i} := Widget{i}{{a: {a}, b: {b}}}\n"
            out += f"\ttotal = (total + w{i}.Score() + w{i}.Blend(w{i})) % 100000\n"
            out += f"\tnames = names + len(w{i}.Label())\n"
        else:
            out += f"w{i} = Widget{i}.new({a}, {b})\n"
            out += f"total = (total + w{i}.score + w{i}.blend(w{i})) % 100000\n"
            out += f"names = names + w{i}.label.{size}\n"
    say = {"go": "fmt.Println(%s)", "zs": "print(%s)"}.get(lang, "puts %s")
    for what in ["total", "names", '"edit 0"']:
        out += tab + say % what + "\n"
    return out + ("}\n" if lang == "go" else "")


HELLO = {
    "iyi": 'module bench/hello\n\nputs "edit 0"\n',
    "cr": 'puts "edit 0"\n',
    "go": 'package main\n\nimport "fmt"\n\nfunc main() {\n\tfmt.Println("edit 0")\n}\n',
    "zs": 'print("edit 0")\n',
}


class Bench:
    def __init__(self, args, work):
        self.args, self.work, self.turn = args, work, 0
        self.env = dict(os.environ)
        self.env |= {"IYI_CACHE_DIR": f"{work}/cache/iyi", "CRYSTAL_CACHE_DIR": f"{work}/cache/cr",
                     "GOCACHE": f"{work}/cache/go", "XDG_CACHE_HOME": f"{work}/cache/zs", "GOFLAGS": "-mod=mod"}
        if args.crystal:
            # A part of Kemal runs `shards`, which is beside the compiler.
            self.env["PATH"] = f"{Path(shutil.which(args.crystal)).resolve().parent}:{self.env['PATH']}"

    def command(self, lang, how, source, out):
        """What a person would type."""
        a = self.args
        if lang == "iyi":
            extra = {"check": ["--no-codegen"], "best": ["--release", "-o", out]}.get(how, ["-o", out])
            return [a.iyi, "build", *extra, source]
        if lang == "cr":
            extra = {"check": ["--no-codegen"], "best": ["--release", "-o", out]}.get(how, ["-o", out])
            return [a.crystal, "build", *extra, source]
        if lang == "go":
            return None if how == "check" else ["go", "build", "-o", out, source]
        if how == "check":
            return [a.zeus, "check", source]
        return [a.zeus, "build", source, "-o", out] + ([] if how in ("best", "cold best") else ["-O0"])

    def sources(self, name):
        """The folder and the file of the program in each language."""
        found = {}
        for lang in ["iyi", "cr", "go", "zs"]:
            folder = self.work / name / lang
            folder.mkdir(parents=True)
            path = folder / f"main.{lang}"
            if name in ("hello", "generated"):
                path.write_text(HELLO[lang] if name == "hello" else generated(lang))
            elif name == "router" and lang == "iyi" and self.args.samples:
                shutil.copytree(Path(self.args.samples) / "kemal", folder / "kemal")
                text = (Path(self.args.samples) / "webapp.iyi").read_text()
                path.write_text(text.replace("samples/webapp", "main") + 'puts "edit 0"\n')
            elif (HERE / name / f"{name}.{lang}").exists():
                if lang == "cr":
                    if not self.args.kemal:
                        continue
                    (folder / "lib").symlink_to(Path(self.args.kemal).resolve() / "lib")
                shutil.copy(HERE / name / f"{name}.{lang}", path)
            else:
                continue
            tool = {"iyi": self.args.iyi, "cr": self.args.crystal, "go": "go", "zs": self.args.zeus}[lang]
            if tool and shutil.which(tool):
                found[lang] = path
        return found

    def once(self, lang, how, path):
        """One run, in seconds."""
        self.turn += 1
        old = path.read_text()
        start = old.index("edit ") + 5
        stop = old.index('"', start)
        path.write_text(f"{old[:start]}{self.turn}{old[stop:]}")
        if how.startswith("cold"):
            shutil.rmtree(f"{self.work}/cache/{lang}", ignore_errors=True)
        out = path.parent / "out"
        command = self.command(lang, how, path.name, str(out))
        began = time.perf_counter()
        done = sp.run(command, cwd=path.parent, env=self.env, capture_output=True, text=True)
        took = time.perf_counter() - began
        if done.returncode:
            raise SystemExit(f"{' '.join(command)}:\n{done.stdout}{done.stderr}")
        return took

    def measure(self, name, ways):
        sources = self.sources(name)
        printed, rows = {}, {}
        for lang, path in sources.items():
            # The first build fills the caches, and shows that the programs agree.
            self.once(lang, "edit", path)
            if name != "server":
                text = sp.run([path.parent / "out"], capture_output=True, text=True, check=True).stdout
                printed[lang] = text.splitlines()[:-1]
        if any(p != next(iter(printed.values())) for p in printed.values()):
            raise SystemExit(f"{name}: the programs do not print the same thing: {printed}")
        for how in ways:
            todo = [lang for lang, path in sources.items() if self.command(lang, how, "x", "y")]
            times = {lang: [] for lang in todo}
            # The slow ones run less often.
            for _ in range(self.args.runs):
                for lang in todo:
                    if len(times[lang]) < 2 or sum(times[lang]) < self.args.seconds:
                        times[lang].append(self.once(lang, how, sources[lang]))
            rows[how] = times
            show = [f"{lang} {min(t):.3f} (median {statistics.median(t):.3f}, {len(t)})" for lang, t in times.items()]
            print(f"{name:10} {how:9} " + "  ".join(show), flush=True)
        lines = {lang: len(path.read_text().splitlines()) for lang, path in sources.items()}
        return {"lines": lines, "seconds": rows}


def version(command):
    return sp.run(command, capture_output=True, text=True).stdout.splitlines()[0]


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--iyi")
    p.add_argument("--crystal")
    p.add_argument("--kemal", help="a folder with Kemal in lib/")
    p.add_argument("--samples", help="samples/iyi of the repository of iyi")
    p.add_argument("--zeus", default=str(ROOT / "target/release/zeus"))
    p.add_argument("--runs", type=int, default=15)
    p.add_argument("--seconds", type=float, default=5, help="for one compiler in one row")
    p.add_argument("--only", nargs="*", default=["hello", "router", "server", "generated"])
    p.add_argument("--ways", nargs="*", default=["check", "edit", "best", "cold"])
    p.add_argument("--work", help="where to build, in place of the temporary folder")
    p.add_argument("--json")
    args = p.parse_args()
    found = {"zs": version([args.zeus, "--version"]), "go": version(["go", "version"])}
    if args.iyi:
        found["iyi"] = version([args.iyi, "--version"])
    if args.crystal:
        found["cr"] = version([args.crystal, "--version"])
    with tempfile.TemporaryDirectory(dir=args.work) as work:
        bench = Bench(args, Path(work))
        result = {"versions": found, "load": os.getloadavg()[0]}
        result["programs"] = {name: bench.measure(name, args.ways) for name in args.only}
    if args.json:
        Path(args.json).write_text(json.dumps(result, indent=1) + "\n")


if __name__ == "__main__":
    main()
