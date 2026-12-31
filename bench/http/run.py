"""Measure both servers on Linux. Build with sh bench/http/build.sh first."""
import argparse
import json
import os
from pathlib import Path
import socket
from statistics import median
import subprocess as sp
import time

WORK = Path(__file__).resolve().parents[2] / "target/http"
PATHS = ["/health", "/total", "/risk"]


def soli_server(binary, worker_io=False, workers=2):
    worker_args = [] if workers is None else ["--workers", str(workers)]
    return (18742, WORK / "soli", ["env", f"SOLI_WORKER_IO={int(worker_io)}",
                                  binary, "serve", ".", "--port", "18742",
                                  "--strict-port", *worker_args])


def memory(pid):
    # All counters are in KiB. File-backed code can be reclaimed and shared.
    # VmHWM is cumulative. The other fields describe the current instant.
    counters = {"VmRSS", "VmHWM", "RssAnon", "RssFile", "RssShmem", "VmSwap"}
    result = {}
    for line in Path(f"/proc/{pid}/status").read_text().splitlines():
        key, _, value = line.partition(":")
        if key in counters:
            result[key] = int(value.split()[0])
    return result


def measure(app, server, index, args):
    port, cwd, command = server
    addr = ("127.0.0.1", port)
    # Two consecutive rounds can start the same app back to back.
    for _ in range(40):
        with socket.socket() as check:
            if check.connect_ex(addr) != 0:
                break
        time.sleep(0.05)
    else:
        raise RuntimeError(f"Port {port} is already in use")
    rows = []
    with (WORK / f"{app}-{index}.log").open("w") as log:
        proc = sp.Popen(["taskset", "-c", args.server_cpus, *command], cwd=cwd,
                        env=dict(os.environ, SOLI_HOST=addr[0]), stdout=log, stderr=sp.STDOUT)
        try:
            for _ in range(200):
                if proc.poll() is not None:
                    raise RuntimeError(f"Startup failed. See {log.name}")
                try:
                    with socket.create_connection(addr, timeout=0.1):
                        break
                except OSError:
                    time.sleep(0.025)
            else:
                raise TimeoutError(app)
            time.sleep(0.5)
            startup = memory(proc.pid)
            for path in PATHS:
                output = sp.check_output([
                    "taskset", "-c", args.client_cpus, str(WORK / "load"),
                    f"http://{addr[0]}:{port}", path, str(args.clients), args.duration,
                ])
                row = dict(json.loads(output), app=app, path=path, round=index,
                           **memory(proc.pid))
                rows.append(row)
                print(index, app, path, round(row["rps"]), flush=True)
            # Sample only outside timed intervals. Store one pair per process.
            rows[0]["startup"] = startup
            time.sleep(0.5)
            rows[-1]["idle"] = memory(proc.pid)
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except sp.TimeoutExpired:
                proc.kill()
                proc.wait()
    time.sleep(0.5)
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--server-cpus", default="2,3")
    parser.add_argument("--client-cpus", default="0,1,4,5")
    parser.add_argument("--rounds", default=4, type=int)
    parser.add_argument("--clients", default=8, type=int)
    parser.add_argument("--duration", default="2s")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--soli-pair", nargs=2, metavar=("BEFORE", "AFTER"),
                      help="compare two Soli binaries with the same Zeus library")
    mode.add_argument("--compare-worker-io", action="store_true",
                      help="include Soli with SOLI_WORKER_IO=1 alongside Blood and standard Soli")
    args = parser.parse_args()
    if args.rounds < 1 or args.clients < 1:
        parser.error("rounds and clients must be positive")
    if args.soli_pair:
        args.soli_pair = [str(Path(p).resolve(strict=True)) for p in args.soli_pair]
        apps = {"Before": soli_server(args.soli_pair[0]),
                "After": soli_server(args.soli_pair[1])}
        output = WORK / "soli-pair.json"
    else:
        apps = {"Blood": (18741, WORK, ["./market"]),
                "Soli+Zeus": soli_server("soli")}
        output = WORK / "results.json"
        if args.compare_worker_io:
            apps["Soli+Zeus-IO"] = soli_server("soli", worker_io=True)
            output = WORK / "worker-io.json"
    rows = []
    for index in range(args.rounds):
        names = list(apps)
        first = index % len(names)
        for app in names[first:] + names[:first]:
            rows.extend(measure(app, apps[app], index + 1, args))
    print("Medians: req/s, p50, p95, p99 (ms), peak RSS, anonymous, file (MiB)")
    for path in PATHS:
        for app in apps:
            group = [r for r in rows if r["app"] == app and r["path"] == path]
            values = [median(r[k] for r in group) for k in
                      ("rps", "p50_ms", "p95_ms", "p99_ms")]
            values.extend(median(r[k] for r in group) / 1024
                          for k in ("VmHWM", "RssAnon", "RssFile"))
            print(path, app, *(round(x, 3) for x in values))
    output.write_text(json.dumps(
        {"settings": vars(args), "samples": rows}, indent=2) + "\n")


if __name__ == "__main__":
    main()
