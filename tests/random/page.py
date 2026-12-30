"""Loops for the graphics card in a browser, through WebGPU, against the same on
the cores. The programs are those of `card.py`."""

import threading

from card import source
from common import ROOT, Missing, Work, has, has_webassembly, same

# Each seed is several programs, as a browser takes time to start.
PROGRAMS = 8
_browser = threading.Semaphore(2)


def one(r, work: Work):
    if not has_webassembly() or not any(has(b) for b in ("chromium", "google-chrome", "chromium-browser")):
        raise Missing("chromium, with node and clang")
    made, wants = [], []
    for n in range(PROGRAMS):
        name = f"p{n}.zs"
        source(r, work, name)
        done = work.zeus("run", name)
        done_js = work.zeus("build", name, "--wasm", "-o", f"p{n}.js")
        if done_js.returncode:
            raise AssertionError(f"{name} does not build:\n{done_js.stderr[:900]}")
        made.append(work.folder / f"p{n}.js")
        wants.append(done.stdout + done.stderr)
    with _browser:
        soft = ["--soft"] if r.random() < 0.3 else []
        # It ends its browser itself, so this lets it finish.
        limits = {"limit": False, "seconds": 60, "env": {"TMPDIR": str(work.folder)}}
        done = work.run("node", ROOT / "tests/wasm/card.mjs", "--seconds=20", *soft, *made, **limits)
    if done.returncode == 3:
        raise Missing("a graphics card in the browser")
    if done.returncode:
        raise AssertionError(f"card.mjs: {done.stderr[:900]}")
    for n, (js, want) in enumerate(zip(made, wants)):
        same(f"p{n}.zs, the card and the cores", js.with_suffix(".js.out").read_text(encoding="utf-8"), want)
