"""Build two Soli binaries from identical objects on Linux x86-64 with Rust LLD."""
import argparse
from collections import defaultdict
from contextlib import closing
import http.client
import json
import os
from pathlib import Path
import subprocess as sp
import tarfile
import tempfile
import time

from run import WORK, soli_server

TARGET = "x86_64-unknown-linux-gnu"
OUTPUT = WORK / "low-rss"


def train(binary, directory, files=False):
    port, cwd, command = soli_server(binary, workers=None if files else 2)
    if files:
        cwd = directory / "site"
        cwd.mkdir()
        (cwd / "index.html").write_text("<h1>Hello</h1>")
        (cwd / "notes.md").write_text("# Notes\n")
        (cwd / "sum.html.slv").write_text("sum=<%= 20 + 22 %>")
    raw = directory / "run.profraw"
    env = dict(os.environ, SOLI_HOST="127.0.0.1", LLVM_PROFILE_FILE=str(raw))
    env.pop("SOLI_WORKERS", None)
    process = sp.Popen(command, cwd=cwd, env=env)
    try:
        with closing(http.client.HTTPConnection("127.0.0.1", port, timeout=5)) as client:
            for _ in range(250):
                if process.poll() is not None:
                    raise RuntimeError("Training server exited during startup")
                try:
                    client.connect()
                    break
                except OSError:
                    time.sleep(0.025)
            else:
                raise TimeoutError("Training server did not start")
            cases = ([("/", b"Hello</h1>"), ("/notes", b"Notes</h1>"), ("/sum", b"sum=42")] if files else
                     [("/health", 1), ("/total", 450), ("/risk", 37800)])
            for path, expected in cases:
                body = None if files or path == "/health" else '{"prices":[120,240,90]}'
                client.request("POST" if body else "GET", path, body,
                               {"Content-Type": "application/json"})
                response = client.getresponse()
                payload = response.read()
                valid = expected in payload if files else json.loads(payload)["value"] == expected
                if response.status != 200 or not valid:
                    raise RuntimeError(f"Unexpected response from {path}")
    finally:
        process.terminate()
        try:
            process.wait(timeout=10)
        except sp.TimeoutExpired:
            process.kill()
            process.wait()
            raise
    profile = directory / "run.profdata"
    sp.run(["llvm-profdata", "merge", "-o", profile, raw], check=True)
    order = sp.check_output(["llvm-profdata", "order", profile], text=True)
    return [s for s in order.splitlines() if s and not s.startswith("#")]


def demangle(names):
    text = "\n".join(names) + "\n"
    return sp.check_output(["llvm-cxxfilt"], input=text, text=True).splitlines()


def link(objects, names, output, files=False):
    sysroot = sp.check_output(["rustc", "--print", "sysroot"], text=True).strip()
    linker = Path(sysroot) / "lib/rustlib" / TARGET / "bin/rust-lld"

    def replay(destination, *flags):
        sp.run([linker, "-flavor", "gnu", *flags, "-o", destination],
               cwd=objects, check=True)

    replay(output / "baseline", "@response.txt")
    lines = (objects / "response.txt").read_text().splitlines()
    (objects / "symbols.rsp").write_text(
        "\n".join(s for s in lines if s not in ("-s", "--strip-all")) + "\n")
    replay("symbols", "@symbols.rsp")
    nm = sp.check_output(["llvm-nm", "--defined-only", "symbols"], cwd=objects, text=True)
    symbols = [parts[2] for line in nm.splitlines()
               if len(parts := line.split()) == 3 and parts[1] in ("t", "T")]
    # Cargo crate hashes and LLVM suffixes can differ across the two builds.
    table = defaultdict(list)
    for symbol, name in zip(symbols, demangle(s.split(".llvm.")[0] for s in symbols), strict=True):
        table[name].append(symbol)
    ordered = dict.fromkeys(s for name in demangle(names) for s in table[name])
    if len(ordered) < 2:
        raise RuntimeError("No useful function order found")
    print(f"Ordering {len(ordered)} symbols from {len(names)} profiled functions")
    (objects / "hot").write_text("\n".join(ordered) + "\n")
    # LLD can also merge string suffixes in the folder-oriented build.
    flags = ["-O2"] if files else []
    replay(output / "soli", "@response.txt", "--symbol-ordering-file=hot",
           "--no-warn-symbol-ordering", "--strip-all", *flags)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("lang", type=Path, help="Soli source directory")
    parser.add_argument("--files", action="store_true", help="train on HTML and Markdown")
    args = parser.parse_args()
    if not args.files and not (WORK / "soli/native/libmarket.so").is_file():
        parser.error("Build the HTTP fixture with sh bench/http/build.sh first")
    output = WORK / "low-rss-files" if args.files else OUTPUT
    output.mkdir(parents=True, exist_ok=True)
    common = ["--manifest-path", args.lang.resolve() / "Cargo.toml", "--locked",
              "--release", "--no-default-features", "--bin", "soli"]
    with tempfile.TemporaryDirectory(dir=output) as tmp:
        directory = Path(tmp)
        # Instrument target crates only. Leave host build scripts untouched.
        wrapper = directory / "instrument"
        wrapper.write_text(f'''#!/bin/sh
case " $* " in
  *" --target {TARGET} "*) exec "$@" "-Cprofile-generate=$TRAIN" -Cllvm-args=-pgo-temporal-instrumentation ;;
  *) exec "$@" ;;
esac
''')
        wrapper.chmod(0o700)
        env = dict(os.environ, TRAIN=str(directory), RUSTC_WRAPPER=str(wrapper))
        sp.run(["cargo", "build", *common, "--target-dir", directory / "train",
                "--target", TARGET, "--config", 'profile.release.package.solilang.opt-level="s"'],
               env=env, check=True)
        names = train(directory / "train" / TARGET / "release/soli", directory, args.files)
        # Replay our own LLD link to change only the layout of the release build.
        archive = directory / "objects.tar"
        sp.run(["cargo", "rustc", *common, "--target-dir", directory / "normal",
                "--", "-C", f"link-arg=-Wl,--reproduce={archive}"], check=True)
        with tarfile.open(archive) as tar:
            tar.extractall(directory, filter="data")
        link(directory / "objects", names, output, args.files)


if __name__ == "__main__":
    main()
