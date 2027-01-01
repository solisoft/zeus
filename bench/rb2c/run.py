"""The calculations of rb2c's benchmark, in Ruby, rb2c, Zeus, Rust and Go.

    git clone https://github.com/thadeu/rb2c
    python3 bench/rb2c/run.py --rb2c rb2c

The Ruby, the Rust and the Go are the ones of rb2c, as they are. Each round
prints its time and its answer, and this stops when two answers differ. The
programs take turns, so that what else the machine does is for all of them.
"""

import argparse
import json
import os
import shutil
import statistics
import subprocess
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
CASES = ["primes", "mandel", "fib", "loudness", "bytes", "report"]

parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
parser.add_argument("--rb2c", type=Path, required=True, help="a copy of its repository")
parser.add_argument("--zeus", type=Path, default=ROOT / "target/release/zeus")
parser.add_argument("--passes", type=int, default=2)
parser.add_argument("--only", nargs="+", default=CASES, choices=CASES, help="some of the programs")
parser.add_argument("--json", type=Path)
args = parser.parse_args()
args.rb2c = args.rb2c.resolve()
work = Path(tempfile.mkdtemp(prefix="zeus-rb2c-"))
app = args.rb2c / "bench/app.rb"


def build(*command):
    subprocess.run([str(c) for c in command], check=True, stdout=subprocess.DEVNULL, cwd=args.rb2c)


build("ruby", "-Ilib", "exe/rb2c", "ext", app, work / "ext")
build(args.zeus, "build", HERE / "main.zs", "-o", work / "zeus")
build(args.zeus, "build", HERE / "work.zs", "--lib", "-o", work / "libwork.so")
modes = {
    "Ruby": ["ruby", app],
    "YJIT": ["ruby", "--yjit", app],
    "rb2c": ["ruby", "--yjit", work / "ext/main.rb"],
    "Zeus from Ruby": ["ruby", "--yjit", HERE / "from_ruby.rb", work / "libwork.so", app],
}
if shutil.which("rustc"):
    build("rustc", "-C", "opt-level=3", "-C", "strip=symbols", "bench/work.rs", "-o", work / "rust")
    modes["Rust"] = [work / "rust"]
if shutil.which("go"):
    build("go", "build", "-ldflags=-s -w", "-o", work / "go", "bench/work.go")
    modes["Go"] = [work / "go"]
modes["Zeus"] = [work / "zeus"]

times = {case: {mode: [] for mode in modes} for case in args.only}
answers = {case: {} for case in args.only}
for turn in range(args.passes):
    for case in args.only:
        names = list(modes)
        for mode in names[turn % len(names):] + names[: turn % len(names)]:
            if case == "report" and mode in ("Rust", "Go"):
                continue
            # The first rounds are for the JIT.
            warm, rounds = (1, 2) if mode == "Ruby" else (4, 9)
            command = [str(c) for c in modes[mode]] + [case, str(warm + rounds)]
            out = subprocess.run(command, check=True, capture_output=True, text=True).stdout
            rows = [line.split() for line in out.splitlines()]
            times[case][mode] += [float(t) for t, _ in rows[warm:]]
            answers[case][mode] = float(rows[-1][1])
for case in args.only:
    if len(set(answers[case].values())) != 1:
        raise SystemExit(f"{case}: the answers are not the same: {answers[case]}")


def shown(values):
    return f"{min(values):.2f}" if values else ""


print("Milliseconds, the best round. Less is better.\n")
print("| | " + " | ".join(modes) + " |")
print("|---|" + "---:|" * len(modes))
for case in args.only:
    print(f"| {case} | " + " | ".join(shown(times[case][m]) for m in modes) + " |")
print("\nMedians:", {c: {m: round(statistics.median(t), 2) for m, t in times[c].items() if t} for c in args.only})
print("Load of the machine:", os.getloadavg()[0], "on", os.cpu_count(), "cores")
if args.json:
    args.json.write_text(json.dumps(times))
shutil.rmtree(work)
