"""Random programs, to find what the tests written by hand do not think of.

    python3 tests/random/run.py                     every kind, 20 seconds each
    python3 tests/random/run.py programs --seconds 600
    python3 tests/random/run.py programs --seed 41  one program, again

Each kind makes programs from a number and compares them with something that is
not this compiler: C, Soli, Python, the same program without optimisation or
on one core. A program that differs is kept, with the command that makes it
again. It takes `target/release/zeus`, or the one that $ZEUS names.
"""

import argparse
import importlib
import os
import random
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from common import SECONDS, ZEUS, Missing, Skip, Work

KINDS = {
    "programs": "functions, loops, arrays and blocks, against C and Soli",
    "texts": "what texts and arrays can do, against Soli",
    "nil": "values that may be nil, against Soli",
    "errors": "try, catch, finally and rescue, against Python",
    "shown": "print, inspect and == on any type, against Python",
    "parsed": "JSON texts, right or damaged, read in any type, against Python",
    "small": "compact numbers and vectors, against Python",
    "indexes": "indexes near the ends, against the program that checks them all",
    "turns": "loops that check once for all their turns, against the same",
    "extreme": "every function with extreme values, with a sanitizer and without optimisation",
    "generic": "structs for any type, against one written for each",
    "cores": "parallel loops, against the same on one core",
    "card": "loops for the graphics card, against the same on the cores",
    "grids": "products of matrices on the graphics card, against the same on the cores",
    "page": "the same programs on the graphics card of a browser",
    "arenas": "memory given back, with an address sanitizer",
    "damaged": "files with a piece missing or added, which never stop the compiler",
}


def attempt(kind, seed, keep):
    """`None`, or why this seed is wrong."""
    folder = tempfile.mkdtemp(prefix=f"zeus-random-{kind}-")
    try:
        try:
            importlib.import_module(kind).one(random.Random(seed), Work(folder))
            return "good", None
        except Skip as why:
            return "skipped", str(why)
        except Missing as what:
            return "missing", str(what)
        except subprocess.TimeoutExpired as late:
            why = f"it takes more than {SECONDS} s: {' '.join(late.cmd)[-200:]}"
        except AssertionError as wrong:
            why = str(wrong)
        kept = Path(keep) / f"{kind}-{seed}"
        shutil.rmtree(kept, ignore_errors=True)
        # A browser leaves sockets in its folder, which cannot be copied.
        shutil.copytree(folder, kept, ignore=shutil.ignore_patterns("cache", "org.chromium.*"))
        return "bad", f"{why}\n  in {kept}\n  again: python3 tests/random/run.py {kind} --seed {seed}"
    finally:
        shutil.rmtree(folder, ignore_errors=True)


def main():
    ask = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ask.add_argument("kinds", nargs="*", metavar="KIND", help=", ".join(KINDS))
    ask.add_argument("--seconds", type=float, default=20, help="how long each kind goes on")
    ask.add_argument("--seed", type=int, help="only this one")
    ask.add_argument("--first", type=int, help="the seed to start from, instead of a new one each time")
    ask.add_argument("--count", type=int, help="stop after this many programs of a kind")
    ask.add_argument("--strict", action="store_true", help="a kind that cannot run here is an error")
    ask.add_argument("--jobs", type=int, default=os.cpu_count())
    ask.add_argument("--keep", default="target/random", help="where the programs that differ go")
    given = ask.parse_args()
    for kind in given.kinds:
        if kind not in KINDS:
            ask.error(f"there is no kind `{kind}`: {', '.join(KINDS)}")
    if not Path(ZEUS).exists():
        ask.error(f"{ZEUS} is not there: run `cargo build --release`")

    failed = 0
    for kind in given.kinds or KINDS:
        first = given.first if given.first is not None else random.SystemRandom().randrange(10**9)
        count = given.count or 10**9
        if given.seed is not None:
            first, count = given.seed, 1
        end = time.monotonic() + given.seconds
        said = {"good": 0, "skipped": 0, "bad": 0}
        shown, skipped, missing = 0, "", ""

        def work(n):
            # Each thread takes one seed in `jobs`.
            results = []
            for seed in range(first + n, first + count, given.jobs):
                if time.monotonic() > end and given.seed is None and results:
                    break
                results.append(attempt(kind, seed, given.keep))
                if results[-1][0] == "missing":
                    break
            return results

        with ThreadPoolExecutor(given.jobs) as threads:
            for results in threads.map(work, range(min(given.jobs, count))):
                for how, why in results:
                    if how == "missing":
                        missing = why
                        continue
                    said[how] += 1
                    if how == "skipped":
                        skipped = why
                    if how == "bad" and (shown := shown + 1) <= 5:
                        print(f"{kind}: {why}\n", flush=True)
        if missing:
            print(f"{kind:9} not run: {missing}", flush=True)
            failed += given.strict
            continue
        note = f", {said['skipped']} skipped ({skipped})" if said["skipped"] else ""
        print(f"{kind:9} from {first}: {said['good']} good, {said['bad']} bad{note}", flush=True)
        # A kind that compares nothing proves nothing.
        failed += said["bad"] + (said["good"] == 0)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
