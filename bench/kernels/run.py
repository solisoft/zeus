#!/usr/bin/env python3
"""Small programs in C and in Zeus, side by side: the time of each, and the mean.

    python3 bench/kernels/run.py [--rounds N] [NAME ...]

The programs take turns, so what else the machine does counts for all of them.
Each one runs its work seven times and prints the best.
"""

import argparse
import math
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).parent
ZEUS = os.environ.get("ZEUS", HERE.parent.parent / "target/release/zeus")
KINDS = {"c": None, "zeus": [], "wrap": ["--wrap"]}


def build(job):
    name, kind, folder = job
    out = Path(folder) / f"{name}-{kind}"
    if kind == "c":
        command = ["clang", "-O2", HERE / f"{name}.c", "-o", out, "-lm"]
    else:
        command = [ZEUS, "build", HERE / f"{name}.zs", "-o", out, *KINDS[kind]]
    done = subprocess.run(command, capture_output=True, text=True)
    if done.returncode:
        sys.exit(f"{name} does not build:\n{done.stderr[:900]}")


def run(name, kind, folder):
    answer, ms = subprocess.run([Path(folder) / f"{name}-{kind}"], capture_output=True, text=True, check=True).stdout.split()
    return answer, float(ms)


def main():
    known = sorted(p.stem for p in HERE.glob("*.zs"))
    args = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    args.add_argument("--rounds", type=int, default=3)
    args.add_argument("names", nargs="*", metavar="NAME", help=", ".join(known))
    args = args.parse_args()
    names = args.names or known
    with tempfile.TemporaryDirectory(prefix="zeus-kernels-") as folder:
        with ThreadPoolExecutor(4) as pool:
            list(pool.map(build, [(n, k, folder) for n in names for k in KINDS]))
        print(f"{'':10} {'C ms':>8} {'Zeus ms':>8} {'ratio':>6} {'--wrap':>8} {'ratio':>6}")
        ratios = []
        for name in names:
            best, answers = dict.fromkeys(KINDS, math.inf), set()
            for _ in range(args.rounds):
                for kind in KINDS:
                    answer, ms = run(name, kind, folder)
                    answers.add(answer)
                    best[kind] = min(best[kind], ms)
            if len(answers) > 1:
                sys.exit(f"{name}: the answers differ: {', '.join(answers)}")
            c, z, w = best.values()
            ratios.append((z / c, w / c))
            print(f"{name:10} {c:8.1f} {z:8.1f} {z / c:6.2f} {w:8.1f} {w / c:6.2f}", flush=True)
        means = [math.exp(sum(math.log(r[i]) for r in ratios) / len(ratios)) for i in (0, 1)]
        middle = [sorted(r[i] for r in ratios)[len(ratios) // 2] for i in (0, 1)]
        print(f"{'mean':10} {'':8} {'':8} {means[0]:6.2f} {'':8} {means[1]:6.2f}")
        print(f"{'median':10} {'':8} {'':8} {middle[0]:6.2f} {'':8} {middle[1]:6.2f}")


if __name__ == "__main__":
    main()
