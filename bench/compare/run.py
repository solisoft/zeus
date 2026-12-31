"""Compare native executables, checking every answer before reporting timings."""
import argparse
import json
import os
from pathlib import Path
import platform
import shutil
import statistics
import subprocess
import tempfile
import time

HERE = Path(__file__).resolve().parent
ANSWERS = {"fib": 102334155, "sieve": 3001134, "dot": 4134993658, "mandel": 18205384}


def build(case, tools, directory):
    base = HERE if case == "mandel" else HERE.parent
    package = directory / case
    package.mkdir()
    source = (HERE / f"{case}.blood").read_text()
    namespace = source.split()[1]
    (package / "main.blood").write_text(source)
    (package / "package.blood").write_text(
        f'Package {{\n    name: "{namespace}"\n    version: "0.1.0"\n'
        f'    entry: "{namespace}.main"\n}}\n'
    )
    commands = {
        "C": ["-O2", "-ffp-contract=off", base / f"{case}.c"],
        "Rust": ["-C", "opt-level=2", HERE / f"{case}.rs"],
        "Blood": ["build", "--release", "--opt", "2"],
        "Zeus": ["build", base / f"{case}.zs"],
    }
    programs = {}
    for lang, args in commands.items():
        exe = directory / f"{case}-{lang}"
        subprocess.run([tools[lang], *args, "-o", exe], cwd=package, check=True,
                       stdout=subprocess.DEVNULL)
        programs[lang] = exe
    return programs


def measure(case, programs, runs):
    samples = {lang: [] for lang in programs}
    order = list(programs)
    for i in range(runs + 1):
        for lang in order:
            start = time.perf_counter_ns()
            output = subprocess.check_output([programs[lang]])
            elapsed = time.perf_counter_ns() - start
            if output.strip() != str(ANSWERS[case]).encode():
                raise SystemExit(f"{case} {lang}: expected {ANSWERS[case]}, got {output!r}")
            if i:
                samples[lang].append(elapsed / 1e6)
        order.append(order.pop(0))
    return samples


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runs", type=int, default=8)
    parser.add_argument("--json", type=Path, help="save versions and raw times in ms")
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("--runs must be positive")
    tools = {
        "C": "clang", "Rust": "rustc", "Blood": os.getenv("BLOOD", "blood"),
        "Zeus": os.getenv("ZEUS", str(HERE.parents[1] / "target/release/zeus")),
    }
    versions = {}
    for lang, tool in tools.items():
        path = shutil.which(tool)
        if not path:
            parser.error(f"missing {tool}, see bench/compare/README.md")
        tools[lang] = os.path.abspath(path)
        versions[lang] = subprocess.check_output([path, "--version"], text=True).splitlines()[0]
        print(versions[lang], flush=True)

    results = {}
    with tempfile.TemporaryDirectory() as tmp:
        programs = {case: build(case, tools, Path(tmp)) for case in ANSWERS}
        print(f"Median of {args.runs} runs (ms, lower is better)")
        print(f"{'case':<10}" + "".join(f"{lang:>11}" for lang in tools))
        for case, binaries in programs.items():
            samples = measure(case, binaries, args.runs)
            results[case] = samples
            print(f"{case:<10}" + "".join(f"{statistics.median(s):11.2f}" for s in samples.values()),
                  flush=True)
    if args.json:
        report = {"platform": platform.platform(), "versions": versions, "samples_ms": results}
        args.json.write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
