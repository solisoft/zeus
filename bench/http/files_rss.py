"""Measure standalone HTML and Markdown folders on Linux, then add a template."""
import argparse
from contextlib import closing
import hashlib
import http.client
import json
import os
from pathlib import Path
import socket
from statistics import median
import subprocess as sp
import tempfile
import time

from run import WORK, memory


def measure(binary, suffix, sections=0):
    with tempfile.TemporaryDirectory() as tmp, socket.socket() as sock:
        root = Path(tmp)
        page = root / ("index." + suffix)
        source = "# Hello\n" if suffix == "md" else "<h1>Hello</h1>"
        if sections:
            paragraph = "Read [the guide](/guide) for **details** and `examples`.\n\n"
            source += "".join(f"\n## Section {i}\n\n" + paragraph * 8 for i in range(sections))
        page.write_text(source)
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
        sock.close()
        env = dict(os.environ, SOLI_HOST="127.0.0.1", SOLI_WORKER_IO="0")
        env.pop("SOLI_WORKERS", None)
        proc = sp.Popen([binary, "serve", ".", "--port", str(port), "--strict-port"],
                        env=env, cwd=root, stdout=sp.DEVNULL)
        try:
            with closing(http.client.HTTPConnection("127.0.0.1", port, timeout=5)) as client:
                for _ in range(200):
                    if proc.poll() is not None:
                        raise RuntimeError("Server exited during startup")
                    try:
                        client.connect()
                        break
                    except OSError:
                        time.sleep(0.025)
                else:
                    raise TimeoutError(binary)

                def sample(path, expected):
                    if path:
                        start = time.perf_counter_ns()
                        client.request("GET", path)
                        response = client.getresponse()
                        body = response.read()
                        elapsed_ms = (time.perf_counter_ns() - start) / 1e6
                        if response.status != 200 or expected not in body:
                            raise RuntimeError((path, response.status, body[:160]))
                    time.sleep(0.25)
                    counters = memory(proc.pid)
                    if path:
                        counters["latency_ms"] = elapsed_ms
                    if sections and path == "/":
                        # The surrounding page includes the temporary directory and file age.
                        article = body.split(b'<article class="prose">', 1)[1].split(b"</article>", 1)[0]
                        if article.count(b"<h2 ") != sections or article.count(b"<strong>details</strong>") != sections * 8:
                            raise RuntimeError("Incomplete Markdown article")
                        counters["source_bytes"] = page.stat().st_size
                        counters["article_sha256"] = hashlib.sha256(article).hexdigest()
                    return counters

                startup = sample(None, None)
                static = sample("/", b"Hello</h1>")
                (root / "sum.html.slv").write_text("sum=<%= 20 + 22 %>")
                dynamic = sample("/sum", b"sum=42")
                return dict(startup=startup, static=static, dynamic=dynamic)
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except sp.TimeoutExpired:
                proc.kill()
                proc.wait()
                raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binaries", type=Path, nargs="+")
    parser.add_argument("--rounds", type=int, default=4)
    parser.add_argument("--sections", type=int, default=0, help="benchmark a longer Markdown document")
    args = parser.parse_args()
    if args.rounds < 1:
        parser.error("rounds must be positive")
    if args.sections < 0:
        parser.error("sections must be nonnegative")
    suffixes = ("md",) if args.sections else ("html", "md")
    rows = []
    for i in range(args.rounds):
        for suffix in suffixes:
            for binary in args.binaries[::1 if i % 2 == 0 else -1]:
                rows.append(dict(binary=str(binary), suffix=suffix, round=i+1,
                                 **measure(binary.resolve(strict=True), suffix, args.sections)))
    WORK.mkdir(parents=True, exist_ok=True)
    if args.sections and len({r["static"]["article_sha256"] for r in rows}) != 1:
        raise RuntimeError("Rendered articles differ")
    output = "markdown-rss.json" if args.sections else "files-rss.json"
    (WORK / output).write_text(json.dumps(rows, indent=2) + "\n")
    print("Median RSS in MiB at startup, after the index and after a template")
    for suffix in suffixes:
        for binary in args.binaries:
            group = [r for r in rows if r["suffix"] == suffix and r["binary"] == str(binary)]
            print(suffix, binary, *(round(median(r[k]["VmRSS"] for r in group)/1024, 2)
                                   for k in ("startup", "static", "dynamic")))
            if args.sections:
                print("Peak through index (MiB)", round(median(r["static"]["VmHWM"] for r in group)/1024, 2),
                      "first GET (ms)", round(median(r["static"]["latency_ms"] for r in group), 2))


if __name__ == "__main__":
    main()
