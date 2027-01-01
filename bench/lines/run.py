"""How long a very long program takes to compile, in Zeus and in Rust.

    python3 bench/lines/run.py --lines 500000

It writes the same kind of program in both languages: thousands of types, each
with methods, an array, a hash, loops and texts, in files of about 1,200 lines. In
Rust it is one crate, then 16 of them. Each compiler has a cache of its own in the
work folder, which `--work` chooses: 500,000 lines need about 10 GB there.

`--also NAME=PATH` adds another Zeus, such as an older one or the compiler written
in Zeus:

    zeus build compiler/main.zs -o zeus-in-zeus
    python3 bench/lines/run.py --also in-zeus=./zeus-in-zeus
"""
import argparse
import json
import os
import re
from pathlib import Path
import shutil
import subprocess as sp
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent.parent
PER_FILE = 20
CRATES = 16


def zs(i):
    a, b, c = 3 + i % 7, 5 + i % 11, 100 + i % 97
    return f"""struct Account{i}
  id: Int
  name: String
  balance: Int

  def fee(rate: Int) -> Int
    return 0 if @balance < {c}

    (@balance * rate + {a}) % 1000
  end

  def label -> String
    "#{{@name}}-{i}:#{{@id}}"
  end
end

def load_{i}(count: Int) -> Account{i}[]
  let out: Account{i}[] = []
  for n in 0...count
    out.push(Account{i}.new(n, "user#{{n % {a}}}", n * {b} % 977))
  end
  out
end

def total_{i}(all: Account{i}[], rate: Int) -> Int
  sum = 0
  for one in all
    if one.balance % 2 == 0
      sum += one.fee(rate)
    else
      sum -= one.fee(rate + 1) / 2
    end
  end
  sum
end

def by_name_{i}(all: Account{i}[]) -> Hash<String, Int>
  let out: Hash<String, Int> = {{}}
  for one in all
    out[one.name] = out.get(one.name, 0) + one.balance
  end
  out
end

def largest_{i}(all: Account{i}[]) -> Int
  best = 0
  for i in 0...all.length
    best = i if all[i].balance > all[best].balance
  end
  best
end

def report_{i} -> Int
  all = load_{i}({10 + i % 5})
  names = by_name_{i}(all)
  rich = all[largest_{i}(all)]
  total_{i}(all, {b}) + names.length + rich.label.bytesize
end

"""


def rs(i):
    a, b, c = 3 + i % 7, 5 + i % 11, 100 + i % 97
    return f"""pub struct Account{i} {{
    pub id: i64,
    pub name: String,
    pub balance: i64,
}}

impl Account{i} {{
    pub fn fee(&self, rate: i64) -> i64 {{
        if self.balance < {c} {{
            return 0;
        }}
        (self.balance * rate + {a}) % 1000
    }}
    pub fn label(&self) -> String {{
        format!("{{}}-{i}:{{}}", self.name, self.id)
    }}
}}

pub fn load_{i}(count: i64) -> Vec<Account{i}> {{
    let mut out = Vec::new();
    for n in 0..count {{
        out.push(Account{i} {{ id: n, name: format!("user{{}}", n % {a}), balance: n * {b} % 977 }});
    }}
    out
}}

pub fn total_{i}(all: &[Account{i}], rate: i64) -> i64 {{
    let mut sum = 0;
    for one in all {{
        if one.balance % 2 == 0 {{
            sum += one.fee(rate);
        }} else {{
            sum -= one.fee(rate + 1) / 2;
        }}
    }}
    sum
}}

pub fn by_name_{i}(all: &[Account{i}]) -> HashMap<String, i64> {{
    let mut out: HashMap<String, i64> = HashMap::new();
    for one in all {{
        *out.entry(one.name.clone()).or_insert(0) += one.balance;
    }}
    out
}}

pub fn largest_{i}(all: &[Account{i}]) -> usize {{
    let mut best = 0;
    for i in 0..all.len() {{
        if all[i].balance > all[best].balance {{
            best = i;
        }}
    }}
    best
}}

pub fn report_{i}() -> i64 {{
    let all = load_{i}({10 + i % 5});
    let names = by_name_{i}(&all);
    let rich = &all[largest_{i}(&all)];
    total_{i}(&all, {b}) + names.len() as i64 + rich.label().len() as i64
}}

"""


def put(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    return text.count("\n")


def in_zeus(root, files):
    n = 0
    for k, blocks in files:
        calls = "".join(f"  sum += report_{i}()\n" for i in blocks)
        text = "".join(map(zs, blocks)) + f"def part_{k} -> Int\n  sum = 0\n{calls}  sum\nend\n"
        n += put(root / f"part{k}.zs", text)
    text = "".join(f'import "./part{k}.zs"\n' for k, _ in files) + "sum = 0\n"
    text += "".join(f"sum += part_{k}()\n" for k, _ in files)
    return n + put(root / "main.zs", text + "print(sum)\n")


PROFILES = "[profile.dev]\ndebug = 0\n[profile.release]\nopt-level = 2\n"


def package(name, more=""):
    return f'[package]\nname = "{name}"\nversion = "0.1.0"\nedition = "2024"\n{more}'


def modules(root, files):
    """The files of a crate, and the lines that add up what they give."""
    n = 0
    for k, blocks in files:
        calls = "".join(f"    sum += report_{i}();\n" for i in blocks)
        text = "use std::collections::HashMap;\n\n" + "".join(map(rs, blocks))
        text += f"pub fn part_{k}() -> i64 {{\n    let mut sum = 0;\n{calls}    sum\n}}\n"
        n += put(root / f"part{k}.rs", text)
    return n, "".join(f"mod part{k};\n" for k, _ in files), "".join(f"    sum += part{k}::part_{k}();\n" for k, _ in files)


def in_rust(root, files, crates):
    if crates == 1:
        n, mods, calls = modules(root / "src", files)
        put(root / "Cargo.toml", package("big", PROFILES))
        main = f'{mods}fn main() {{\n    let mut sum = 0;\n{calls}    println!("{{sum}}");\n}}\n'
        return n + put(root / "src/main.rs", main)
    n = 0
    for c in range(crates):
        more, mods, calls = modules(root / f"c{c}/src", files[c::crates])
        text = f"{mods}pub fn all_{c}() -> i64 {{\n    let mut sum = 0;\n{calls}    sum\n}}\n"
        n += more + put(root / f"c{c}/src/lib.rs", text)
        put(root / f"c{c}/Cargo.toml", package(f"c{c}"))
    needs = "".join(f'c{c} = {{ path = "c{c}" }}\n' for c in range(crates))
    put(root / "Cargo.toml", package("big", f"[dependencies]\n{needs}[workspace]\n{PROFILES}"))
    calls = " + ".join(f"c{c}::all_{c}()" for c in range(crates))
    return n + put(root / "src/main.rs", f'fn main() {{\n    println!("{{}}", {calls});\n}}\n')


class Tool:
    def __init__(self, name, root, edited, commands, caches, exe):
        self.name, self.root, self.edited, self.commands, self.caches, self.exe = name, root, edited, commands, caches, exe


def busy():
    """Seconds of work of all the processors since the machine started. Linux only."""
    try:
        user, nice, system, _, _, irq, soft = map(int, Path("/proc/stat").read_text().split()[1:8])
    except OSError:
        return 0
    return (user + nice + system + irq + soft) / os.sysconf("SC_CLK_TCK")


def calm(most, patience=600):
    """Waits until other programs keep fewer than `most` processors busy."""
    for _ in range(patience // 3):
        before = busy()
        time.sleep(3)
        if (busy() - before) / 3 < most:
            return


def run(tool, how, env):
    """Seconds on the clock, seconds of processor, and the memory of the largest
    process. `others` is how many processors other programs kept busy meanwhile."""
    with tempfile.TemporaryFile() as said:
        before, began = busy(), time.perf_counter()
        child = sp.Popen(tool.commands[how], cwd=tool.root, env=env, stdout=said, stderr=said)
        _, status, used = os.wait4(child.pid, 0)
        took, worked = time.perf_counter() - began, busy() - before
        child.returncode = os.waitstatus_to_exitcode(status)
        if child.returncode:
            said.seek(0)
            raise SystemExit(f"{tool.name} {how}:\n{said.read().decode(errors='replace')[-3000:]}")
    cpu = used.ru_utime + used.ru_stime
    row = {"tool": tool.name, "how": how, "seconds": round(took, 3), "cpu": round(cpu, 2),
           "megabytes": used.ru_maxrss // 1024, "others": round(max(0, worked - cpu) / took, 1)}
    print(f"{tool.name:12} {how:10} {took:8.2f} s {cpu:9.1f} s of processor {row['megabytes']:7} MB   others {row['others']}", flush=True)
    return row


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--lines", type=int, default=500000)
    p.add_argument("--runs", type=int, default=2, help="the best of them counts")
    p.add_argument("--zeus", default=str(ROOT / "target/release/zeus"))
    p.add_argument("--also", nargs="*", default=[], metavar="NAME=PATH", help="other compilers of Zeus")
    p.add_argument("--work", default=str(ROOT / "target/lines"))
    p.add_argument("--only", nargs="*", help="some of: zeus rust rust-16, and the names of --also")
    p.add_argument("--ways", nargs="*", default=["check", "debug", "edited", "optimised"])
    p.add_argument("--others", type=float, default=2, help="a run is done again when others keep more processors busy")
    p.add_argument("--json")
    args = p.parse_args()
    work = Path(args.work).resolve()
    shutil.rmtree(work, ignore_errors=True)
    (work / "tmp").mkdir(parents=True)

    def files(one, lines):
        blocks = round(lines / (one(0).count("\n") + 1.1))
        return list(enumerate(range(k, min(k + PER_FILE, blocks)) for k in range(0, blocks, PER_FILE)))

    lines = {"zeus": in_zeus(work / "zs", files(zs, args.lines))}
    lines["rust"] = in_rust(work / "rs", files(rs, args.lines), 1)
    lines["rust-16"] = in_rust(work / "ws", files(rs, args.lines), CRATES)
    env = dict(os.environ, ZEUS_OWN=str(ROOT / "src"), TMPDIR=str(work / "tmp"), CARGO_TERM_COLOR="never")
    for name in ("CARGO_TARGET_DIR", "RUSTFLAGS"):
        env.pop(name, None)

    tools = []
    for name, exe in (("zeus", args.zeus), *(one.split("=", 1) for one in args.also)):
        exe, debug = str(Path(exe).resolve()), ["build", "main.zs", "-O0", "-o", f"../{name}.out"]
        commands = {"check": [exe, "check", "main.zs"], "debug": [exe, *debug], "edited": [exe, *debug],
                    "optimised": [exe, "build", "main.zs", "-o", f"../{name}.out"]}
        tools.append(Tool(name, work / "zs", work / "zs/part7.zs", commands, [work / f"cache-{name}"], work / f"{name}.out"))
    for name, folder, file in (("rust", "rs", "src/part7.rs"), ("rust-16", "ws", "c7/src/part7.rs")):
        root = work / folder
        commands = {"check": ["cargo", "check", "--offline"], "debug": ["cargo", "build", "--offline"],
                    "edited": ["cargo", "build", "--offline"], "optimised": ["cargo", "build", "--offline", "--release"]}
        tools.append(Tool(name, root, root / file, commands, [root / "target"], root / "target/release/big"))
    tools = [t for t in tools if not args.only or t.name in args.only]
    print("lines:", lines, flush=True)

    log, turn = [], 0
    for how in args.ways:
        for _ in range(args.runs):
            # The compilers take turns, so a machine that slows down slows all of them.
            for tool in tools:
                for _ in range(5):
                    turn += 1
                    if how == "edited":
                        old = tool.edited.read_text()
                        tool.edited.write_text(re.sub(r"% 1\d{3}\b", f"% {1000 + turn}", old, count=1))
                    else:
                        for cache in tool.caches:
                            shutil.rmtree(cache, ignore_errors=True)
                    calm(args.others)
                    row = run(tool, how, dict(env, XDG_CACHE_HOME=str(tool.caches[0])))
                    if row["others"] <= args.others:
                        break
                log.append(row)
    if "optimised" in args.ways:
        for tool in tools:
            print(tool.name, "prints", sp.run([tool.exe], capture_output=True, text=True, check=True).stdout.strip())
    best = {}
    for row in log:
        now = best.setdefault(row["how"], {}).setdefault(row["tool"], row)
        if row["seconds"] < now["seconds"]:
            best[row["how"]][row["tool"]] = row
    print("\n| Build | " + " | ".join(t.name for t in tools) + " |\n|---|" + "---:|" * len(tools))
    for how, rows in best.items():
        print(f"| {how} | " + " | ".join(f"{rows[t.name]['seconds']:.2f}" for t in tools) + " |")
    if args.json:
        about = [sp.run([c, "--version"], capture_output=True, text=True).stdout.splitlines()[0] for c in (args.zeus, "rustc", "clang")]
        Path(args.json).write_text(json.dumps({"versions": about, "lines": lines, "runs": log}, indent=1) + "\n")


if __name__ == "__main__":
    main()
