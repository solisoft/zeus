"""One small program in five languages: how long it takes, and how much memory.

    python3 bench/memory/run.py [--rounds 7] [--json memory.json]

Three million times: make a line of text, cut it into words, add up the numbers
among them. Each program is written as one writes it in its language. What is
missing here (go, rustc, ruby) is left out.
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
ZEUS = os.environ.get("ZEUS", str(HERE.parents[1] / "target/release/zeus"))

ask = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
ask.add_argument("--rounds", type=int, default=7)
ask.add_argument("--json", type=Path)
given = ask.parse_args()

with tempfile.TemporaryDirectory() as folder:
    at = lambda name: str(Path(folder) / name)
    build = {
        "Zeus": ([ZEUS, "build", HERE / "words.zs", "-o", at("zeus")], [at("zeus")]),
        "Zeus without the arena": ([ZEUS, "build", HERE / "words_kept.zs", "-o", at("kept")], [at("kept")]),
        "C": (["clang", "-O2", HERE / "../words.c", "-o", at("c")], [at("c")]),
        "Rust": (["rustc", "-O", HERE / "words.rs", "-o", at("rust")], [at("rust")]),
        "Go": (["go", "build", "-o", at("go"), HERE / "words.go"], [at("go")]),
        "Ruby": (None, ["ruby", "--yjit", str(HERE / "words.rb")]),
    }
    subprocess.run(["clang", "-O2", HERE / "watch.c", "-o", at("watch")], check=True)
    programs = {}
    for name, (make, run) in build.items():
        if shutil.which(str(make[0] if make else run[0])):
            if make:
                subprocess.run(make, check=True, stdout=subprocess.DEVNULL)
            programs[name] = run
    found = {name: [] for name in programs}
    for r in range(given.rounds + 1):
        names = list(programs)
        for name in names[r % len(names) :] + names[: r % len(names)]:
            done = subprocess.run([at("watch"), *programs[name]], capture_output=True, text=True, check=True)
            found[name].append((done.stdout.strip(), *map(float, done.stderr.split())))
    answers = {f[0] for all in found.values() for f in all}
    if len(answers) != 1:
        raise SystemExit(f"they do not agree: {answers}")
    print(f"{'':24}{'ms':>9}{'of all cores':>14}{'MB at most':>12}")
    table = {}
    for name, all in found.items():
        # The first round only warms the files up.
        wall, cpu, memory = (statistics.median(f[i] for f in all[1:]) for i in (1, 2, 3))
        table[name] = {"ms": wall, "cpu": cpu, "mb": memory / 1024}
        print(f"{name:24}{wall:9.0f}{cpu:14.0f}{memory / 1024:12.1f}")
    if given.json:
        given.json.write_text(json.dumps(table, indent=1))
