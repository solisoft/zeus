"""The programs of past versions, which still have to give the same answers.

    python3 tests/past/past.py                   checks them all
    python3 tests/past/past.py add 0.8 COMMIT    keeps those of a version

Each folder has the programs of a version as they were, without those that an
older folder has already. Nothing in them is ever corrected: when a program is
refused because the language changed, `changed.txt` says so, and `zeus fix` must
make it right when it can.
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
ZEUS = os.environ.get("ZEUS", str(ROOT / "target/release/zeus"))
KEPT = re.compile(
    r"(examples|bench|tests/(run|soli|units|lib))/.*\.(zs|out)"
    r"|tests/host/(host\.c|threads\.(c|zs))|python/(zeus|test_zeus)\.py"
)
END = ".exe" if os.name == "nt" else ""
LIBRARY = {"nt": ".dll", "posix": ".dylib" if sys.platform == "darwin" else ".so"}[os.name]


def versions():
    return sorted((d for d in HERE.iterdir() if d.is_dir() and d.name[0].isdigit()), key=lambda d: [int(n) for n in d.name.split(".")])


# ---- keep the programs of a version ------------------------------------------


def documented(top):
    """The programs of the documentation, each with what the page says it prints."""
    for page in sorted((top / "www/content").rglob("*.md")):
        folder = top / "docs" / page.stem
        blocks = re.findall(r"^```(.*)\n((?:.*\n)*?)^```$", page.read_text(encoding="utf-8"), re.M)
        for n, (kind, body) in enumerate(blocks):
            kind = kind.split()
            folder.mkdir(parents=True, exist_ok=True)
            if kind[:2] == ["zeus", "in"]:
                (folder / kind[2]).write_text(body, encoding="utf-8")
            if kind == ["zeus", "run"] and blocks[n + 1][0] == "output":
                path = folder / f"{n}.zs"
                path.write_text(body, encoding="utf-8")
                shown = path.relative_to(top).as_posix()
                path.with_suffix(".out").write_text(blocks[n + 1][1].replace("main.zs", shown), encoding="utf-8")
        if folder.is_dir() and not any(folder.iterdir()):
            folder.rmdir()


def add(version, commit):
    known = {}
    for old in versions():
        known.update({f.relative_to(old).as_posix(): f.read_bytes() for f in old.rglob("*") if f.is_file()})
    with tempfile.TemporaryDirectory() as folder:
        top = Path(folder)
        saved = subprocess.run(["git", "-C", ROOT, "archive", commit], check=True, capture_output=True).stdout
        subprocess.run(["tar", "-x", "-C", top], input=saved, check=True)
        documented(top)
        kept = 0
        for f in sorted(top.rglob("*")):
            name = f.relative_to(top).as_posix()
            if f.is_file() and (KEPT.fullmatch(name) or name.startswith("docs/")) and known.get(name) != f.read_bytes():
                to = HERE / version / name
                to.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(f, to)
                kept += 1
    print(f"{version}: {kept} files that no older version has")


# ---- check them --------------------------------------------------------------


def zeus(top, *command):
    env = {**os.environ, "XDG_CACHE_HOME": os.environ.get("XDG_CACHE_HOME", str(top / "cache"))}
    done = subprocess.run([ZEUS, *command], cwd=top, env=env, capture_output=True, text=True, encoding="utf-8")
    return done.returncode, done.stdout + done.stderr


def program(top, name, change):
    """What is wrong with this one, or nothing. `change`: its line in changed.txt."""
    out = (top / name).with_suffix(".out")
    if change:
        code, *how = change
        status, said = zeus(top, "check", name)
        if status == 0 or f"[{code}]" not in said:
            return f"it should give {code}, as changed.txt says:\n{said}"
        if how != ["fixed"]:
            return None
        zeus(top, "fix", name)
    if name.startswith("tests/units/") and "/more/" not in name:
        status, said = zeus(top, "test", name)
        return None if status == 0 else said
    if out.exists() and "/more/" not in name:
        status, said = zeus(top, "run", name)
        want = out.read_text(encoding="utf-8")
        return None if said == want else f"it prints\n{said}\nand it printed\n{want}"
    status, said = zeus(top, "check", name)
    return said if status else None


def python_host(top):
    """The zeus.py of a version and its tests, with libraries that are built today."""
    if os.name == "nt" and "win32" not in (top / "python/test_zeus.py").read_text(encoding="utf-8"):
        return None  # 0.7 is the first that knows Windows
    made = top / "made-python"
    made.mkdir()
    for name in ["examples/stats.zs", "examples/diff.zs", *(f"tests/lib/{f.name}" for f in (top / "tests/lib").glob("*.zs"))]:
        status, said = zeus(top, "build", name, "--lib", "-o", str(made / f"lib{Path(name).stem}{LIBRARY}"))
        if status:
            return said
    env = {**os.environ, "PYTHONPATH": str(top / "python"), "PYTHONDONTWRITEBYTECODE": "1"}
    done = subprocess.run([sys.executable, "test_zeus.py", str(made)], cwd=top / "python", env=env, capture_output=True, text=True)
    return done.stderr if done.returncode else None


def c_host(top):
    made = top / "made-c"
    made.mkdir()
    status, said = zeus(top, "build", "examples/stats.zs", "--lib", "-o", str(made / f"libstats{LIBRARY}"))
    if status:
        return said
    host = str(made / f"host{END}")
    link = [str(made / "libstats.lib")] if os.name == "nt" else [f"-L{made}", f"-Wl,-rpath,{made}", "-lstats", "-lm"]
    done = subprocess.run(["clang", "tests/host/host.c", f"-I{made}", *link, "-o", host], cwd=top, capture_output=True, text=True)
    if done.returncode == 0:
        done = subprocess.run([host], capture_output=True, text=True)
    return None if done.stdout + done.stderr == "host ok\n" else done.stdout + done.stderr


def check():
    changed = {}
    for line in (HERE / "changed.txt").read_text(encoding="utf-8").splitlines():
        if line and line[0] != "#":
            version, name, *change = line.split()
            changed[version, name] = change
    bad, jobs = [], []
    with tempfile.TemporaryDirectory(prefix="zeus-past-") as folder:
        older = None
        for version in versions():
            # What a version did not change is where an older one has it.
            top = Path(folder) / version.name
            if older:
                shutil.copytree(older, top)
            shutil.copytree(version, top, dirs_exist_ok=True)
            older = top
            for f in sorted(version.rglob("*")):
                name = f.relative_to(version).as_posix()
                # What is in `parts` is checked by the programs that import it.
                if f.suffix == ".zs" and "parts" not in f.parts:
                    jobs.append((f"{version.name}/{name}", program, top, name, changed.pop((version.name, name), None)))
                elif name == "python/test_zeus.py":
                    jobs.append((f"{version.name}/{name}", python_host, top))
                elif name == "tests/host/host.c":
                    jobs.append((f"{version.name}/{name}", c_host, top))
        with ThreadPoolExecutor(os.cpu_count()) as threads:
            # The longest first.
            jobs.sort(key=lambda job: job[1] is program)
            for job, why in zip(jobs, threads.map(lambda job: job[1](*job[2:]), jobs)):
                if why:
                    bad.append(f"{job[0]}: {why}")
    bad += [f"changed.txt names {'/'.join(name)}, which is not there" for name in changed]
    print(*bad, sep="\n\n")
    print(f"{len(jobs)} programs and hosts of past versions, {len(bad)} bad")
    return 1 if bad else 0


if __name__ == "__main__":
    if sys.argv[1:2] == ["add"]:
        add(*sys.argv[2:4])
    else:
        sys.exit(check())
