"""Programs built with a sanitizer of clang.

    python3 tests/random/watched.py          the programs of the tests and the examples

The runtime puts a gap after each piece of memory when it is compiled so.
"""

import atexit
import functools
import os
import re
import sys
import tempfile
import threading
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from common import ROOT, Missing, Work

RUNTIME = ROOT / "src/runtime"
MEMORY = "address,undefined"
THREADS = "thread"
# What stops the program is for the sanitizer to say, not for the memory limit.
SAYS = re.compile(r"ERROR: \w+Sanitizer|WARNING: ThreadSanitizer|runtime error:")
NAMES = {MEMORY: "sanitize_address", THREADS: "sanitize_thread"}


def runtime(kind, folder):
    """The runtime, compiled once for many programs."""
    work, out = Work(Path(folder) / f"runtime-{kind}"), "runtime.o"
    # Some systems have it in a package of its own.
    work.write("empty.c", "int main(void) { return 0; }")
    if work.run("clang", f"-fsanitize={kind}", "empty.c", "-o", "empty", limit=False).returncode:
        raise Missing(f"clang has no -fsanitize={kind}")
    done = work.run(
        "clang", "-O1", "-g", "-std=c11", f"-fsanitize={kind}", "-c", RUNTIME / "native.c", "-o", out, limit=False
    )
    if done.returncode:
        raise SystemExit(f"the runtime does not compile with -fsanitize={kind}:\n{done.stderr[:900]}")
    return work.folder / out


_one = threading.Lock()


@functools.cache
def _kept(kind):
    folder = tempfile.TemporaryDirectory(prefix="zeus-watched-")
    atexit.register(folder.cleanup)
    return runtime(kind, folder.name)


def kept(kind):
    """The same, for the makers of random programs."""
    with _one:
        return _kept(kind)


def build(work: Work, source, kind, compiled, out):
    done = work.zeus("build", source, "--emit-ir")
    if done.returncode:
        raise AssertionError(f"{source} does not build:\n{done.stderr[:900]}")
    # Only the functions that ask for it are watched.
    ir = re.sub(r"^(define .*?)( personality.*)?\{$", lambda m: f"{m[1]}{NAMES[kind]}{m[2] or ''} {{", done.stdout, flags=re.M)
    code = work.write(f"{out}.ll", ir)
    done = work.run(
        "clang", "-O1", f"-fsanitize={kind}", "-Wno-override-module", code, compiled, "-lm", "-lpthread", "-o", out, limit=False
    )
    if done.returncode:
        raise AssertionError(f"{source} does not compile with -fsanitize={kind}:\n{done.stderr[:900]}")
    return work.folder / out


def run(work: Work, program, **env):
    """What the program prints. Stops if the sanitizer finds something."""
    env["ASAN_OPTIONS"] = "detect_leaks=0:allocator_may_return_null=1:max_allocation_size_mb=1000"
    done = work.run(program, limit=False, env=env)
    if SAYS.search(done.stderr):
        at = SAYS.search(done.stderr).start()
        raise AssertionError(done.stderr[max(0, at - 60) : at + 1500])
    return done


def main():
    jobs = []
    for path in sorted([*(ROOT / "tests/run").glob("*.zs"), *(ROOT / "examples").glob("*.zs")]):
        jobs.append((path, MEMORY))
        if re.search(r"^\s*parallel for", path.read_text(encoding="utf-8"), re.M):
            jobs.append((path, THREADS))
    with tempfile.TemporaryDirectory(prefix="zeus-watched-") as top:
        compiled = {kind: runtime(kind, top) for kind in NAMES}

        def one(job):
            path, kind = job
            with tempfile.TemporaryDirectory(dir=top) as folder:
                try:
                    work = Work(folder)
                    run(work, build(work, path, kind, compiled[kind], "program"))
                except AssertionError as wrong:
                    return f"{path.relative_to(ROOT)}, {kind}: {wrong}\n"

        with ThreadPoolExecutor(os.cpu_count()) as threads:
            bad = [b for b in threads.map(one, jobs) if b]
    print(*bad, sep="\n", end="")
    print(f"{len(jobs)} programs watched, {len(bad)} bad")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
