"""What the makers of random programs share."""

import atexit
import functools
import json
import os
import re
import subprocess
import tempfile
import threading
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ZEUS = os.environ.get("ZEUS", str(ROOT / "target/release/zeus"))
# A program that asks for more than this has lost its way.
MEMORY = 4_000_000
SECONDS = 20
# How a program is built. The answer never depends on it.
OPTIONS = ([], ["-O0"], ["-g"], ["--native"])


class Skip(Exception):
    """This seed makes nothing that can be compared."""


class Missing(Exception):
    """This kind needs a program that is not here."""


def has(program):
    try:
        return subprocess.run([program, "--version"], capture_output=True).returncode == 0
    except OSError:
        return False


@functools.cache
def has_webassembly():
    if not has("node") or not has("clang"):
        return False
    return "wasm32" in subprocess.run(["clang", "--print-targets"], capture_output=True, text=True).stdout


@functools.cache
def _parts():
    """What the compiler keeps for every program: the runtime, for each option."""
    folder = tempfile.TemporaryDirectory(prefix="zeus-random-cache-")
    atexit.register(folder.cleanup)
    source = Path(folder.name) / "empty.zs"
    source.write_text("")
    commands = [[ZEUS, "build", source, *options, "-o", source.with_suffix(".out")] for options in OPTIONS]
    if has_webassembly():
        several = Path(folder.name) / "several.zs"
        several.write_text("xs = Array.new(2, 0)\nparallel for i in 0...2\n  xs[i] = i\nend\n")
        commands.append([ZEUS, "build", several, "--wasm"])
    for command in commands:
        subprocess.run(command, env={**os.environ, "XDG_CACHE_HOME": folder.name}, check=True, capture_output=True)
    return list((Path(folder.name) / "zeus").iterdir())


_one = threading.Lock()


class Work:
    """The folder of one program, and what to do with it."""

    def __init__(self, folder):
        self.folder = Path(folder)
        # A cache of its own: the user's would fill up with these programs.
        self.cache = self.folder / "cache"
        (self.cache / "zeus").mkdir(parents=True)
        with _one:
            parts = _parts()
        for part in parts:
            os.link(part, self.cache / "zeus" / part.name)

    def write(self, name, text):
        path = self.folder / name
        path.write_text(text, encoding="utf-8")
        return path

    def run(self, *command, limit=True, env=None, input=None, seconds=SECONDS):
        command = [str(c) for c in command]
        if limit:
            command = ["bash", "-c", f'ulimit -v {MEMORY} 2> /dev/null; exec "$@"', "bash", *command]
        done = subprocess.run(
            command,
            cwd=self.folder,
            env={**os.environ, **(env or {})},
            input=input,
            capture_output=True,
            text=True,
            errors="replace",
            timeout=seconds,
        )
        if "panicked at" in done.stderr:
            raise AssertionError(f"the compiler stops: {done.stderr[:600]}")
        return done

    def zeus(self, *command, **more):
        # The compiler is not limited: clang asks for much and uses little.
        return self.run(ZEUS, *command, limit=False, env={"XDG_CACHE_HOME": str(self.cache)}, **more)

    def build(self, source, *options, out=None):
        out = out or "program"
        done = self.zeus("build", source, *options, "-o", out)
        if done.returncode:
            raise AssertionError(f"{source} {' '.join(options)} does not build:\n{done.stderr[:900]}")
        return self.folder / out

    def errors(self, source):
        """The errors of `zeus check`, or none."""
        done = self.zeus("check", source, "--json")
        try:
            return json.loads(done.stdout)["diagnostics"]
        except ValueError:
            raise AssertionError(f"`zeus check` stops: {done.stderr[:600]}") from None

    def in_soli(self, text):
        """What Soli prints for the same program."""
        return self.run("soli", self.write("program.sl", text))


def no_places(text):
    """An error without the place it comes from, which only Zeus gives."""
    return re.sub(r"( at |\n  --> )\S*\.zs:\d+:\d+", "", text)


def same(what, got, want):
    """Stops at the first line that differs."""
    if got == want:
        return
    got, want = got.split("\n"), want.split("\n")
    for n, (a, b) in enumerate(zip(got + ["(nothing)"], want + ["(nothing)"]), 1):
        if a != b:
            raise AssertionError(f"{what}, line {n}:\n  got       {a[:300]}\n  expected  {b[:300]}")
    raise AssertionError(f"{what}: {len(got)} lines, and {len(want)} are expected")
