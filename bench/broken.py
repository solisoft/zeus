"""Compilers broken on purpose: who notices, the tests written by hand or the
programs written at random?

    python3 bench/broken.py FOLDER [--json broken.json] [--only NAME]

Each one is this compiler with one line changed. It goes through the tests of
the repository without the random ones, then through random programs of every
kind that needs no graphics card, for a minute or until one differs, three times.
So it can take half an hour, and the builds before that.
"""

import argparse
import json
import os
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
# The name, the file, what is there, and what takes its place.
BROKEN = [
    ("loop", "src/check/absent.rs", "if self.known.is_empty() {", "if self.known.is_empty() || !body.is_empty() {"),
    ("either", "src/check/absent.rs", "(&yes & &yes2, &no | &no2)", "(&yes | &yes2, &no | &no2)"),
    ("arena", "src/check/keeps.rs", "if reg.lo >= self.level ||", "if reg.lo + 1 >= self.level ||"),
    ("first turn", "src/codegen/turns.rs", "for turn in [turns.0, turns.1] {", "for turn in [turns.1] {"),
    (
        "sign",
        "src/codegen/bounds.rs",
        "(BinOp::Sub, _) => Some(Size { most: a.most.checked_add(b.most)?, up: false }),",
        "(BinOp::Sub, _) => Some(Size { most: a.most.checked_add(b.most)?, up: both }),",
    ),
    ("short if", "src/codegen/choice.rs", "&& !stops && size <= SHORT", "&& size <= SHORT"),
    ("overlap", "src/runtime/core.c", "x < y + (uintptr_t)(b->len * size)", "x < y + (uintptr_t)b->len"),
    ("sort", "src/runtime/core.c", "int right = x[j].key < x[i].key;", "int right = x[j].key <= x[i].key;"),
    ("quotes", "src/runtime/text.c", "if (c > 15) *w++", "if (c >= 15) *w++"),
    ("count", "src/runtime/text.c", "at += what->len) n++;", "at++) n++;"),
]
# These need a card, and nothing here changes what they use.
CARD = {"card", "grids", "page"}
# What the suite itself writes at random.
SKIP = ["--skip", "survives_random_programs", "--skip", "follows_its_grammar"]
STARTS = (1, 1_000_001, 2_000_001)


def search(seconds, jobs):
    """Inside the folder of a compiler: how many programs until one differs."""
    sys.path.insert(0, "tests/random")
    import run

    kinds = [k for k in run.KINDS if k not in CARD]
    found = []
    for first in STARTS:
        done, start = 0, time.monotonic()
        answer = {"programs": None}

        def one(n):
            nonlocal done
            if answer["programs"] is not None or time.monotonic() - start > seconds:
                return
            kind = kinds[n % len(kinds)]
            how, why = run.attempt(kind, first + n // len(kinds), "target/random")
            done += how == "good" or how == "bad"
            if how == "bad" and answer["programs"] is None:
                answer.update(programs=done, seconds=round(time.monotonic() - start, 1), kind=kind, why=why[:600])

        with ThreadPoolExecutor(jobs) as threads:
            list(threads.map(one, range(200_000)))
        answer.setdefault("seconds", round(time.monotonic() - start, 1))
        found.append({**answer, "done": done})
    print(json.dumps(found))


def make(folder, name, file, old, new):
    at = folder / name.replace(" ", "-")
    if (at / "target/release/zeus").exists():
        return at
    at.mkdir(parents=True)
    files = subprocess.run(["git", "-C", ROOT, "archive", "HEAD"], check=True, capture_output=True).stdout
    subprocess.run(["tar", "x", "-C", at], input=files, check=True)
    text = (at / file).read_text()
    if text.count(old) != 1:
        raise SystemExit(f"{name}: {file} has {text.count(old)} times `{old}`")
    (at / file).write_text(text.replace(old, new))
    done = subprocess.run(
        ["cargo", "test", "--release", "--no-run"], cwd=at, env=env(at), capture_output=True, text=True
    )
    if done.returncode:
        raise SystemExit(f"{name} does not compile:\n{done.stderr[-1500:]}")
    subprocess.run(["cargo", "build", "--release"], cwd=at, env=env(at), check=True, capture_output=True)
    return at


def env(at):
    return {**os.environ, "CARGO_TARGET_DIR": str(at / "target"), "ZEUS": str(at / "target/release/zeus")}


def main():
    ask = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ask.add_argument("folder", type=Path)
    ask.add_argument("--json", type=Path)
    ask.add_argument("--only", nargs="*")
    ask.add_argument("--seconds", type=float, default=60, help="when to give up looking, for each of 3 starts")
    ask.add_argument("--jobs", type=int, default=os.cpu_count())
    ask.add_argument("--search", action="store_true", help=argparse.SUPPRESS)
    given = ask.parse_args()
    if given.search:
        return search(given.seconds, given.jobs)
    chosen = [b for b in BROKEN if not given.only or b[0] in given.only]
    with ThreadPoolExecutor(4) as threads:
        folders = list(threads.map(lambda b: make(given.folder.resolve(), *b), chosen))
    print("built", flush=True)
    # What an earlier run has found is not looked for again.
    results = json.loads(given.json.read_text()) if given.json and given.json.exists() else []
    for (name, file, _, new), at in zip(chosen, folders):
        if any(r["name"] == name for r in results):
            continue
        start = time.monotonic()
        suite = subprocess.run(
            ["cargo", "test", "--release", "--no-fail-fast", "--", *SKIP],
            cwd=at, env=env(at), capture_output=True, text=True,
        )
        failed = sorted({line[5:].split(" ... ")[0] for line in suite.stdout.splitlines() if line.endswith("FAILED") and line.startswith("test ")})
        took = time.monotonic() - start
        looked = subprocess.run(
            [sys.executable, __file__, "--search", "--seconds", str(given.seconds), "--jobs", str(given.jobs), "."],
            cwd=at, env=env(at), capture_output=True, text=True,
        )
        if looked.returncode:
            raise SystemExit(looked.stderr[-2000:])
        random = json.loads(looked.stdout.splitlines()[-1])
        results.append({"name": name, "file": file, "line": new, "suite": failed, "suite seconds": round(took, 1), "random": random})
        print(f"{name:10} by hand: {', '.join(failed) or 'nothing'}", flush=True)
        for r in random:
            print(f"{'':10} at random: {r['programs']} programs, {r['seconds']} s, {r.get('kind')}, {r['done']} done", flush=True)
        if given.json:
            given.json.write_text(json.dumps(results, indent=1))


if __name__ == "__main__":
    main()
