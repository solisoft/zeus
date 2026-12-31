"""Runner comparing Zeus and PyTorch on bench/pytorch/bench.{zs,py}.

Measures separately: binary/package size, startup/import, training time,
greedy generation time, 512x512 matmul fwd+bwd, and peak RSS.

    python3 bench/pytorch/run.py --threads 1
    uv run --with torch python3 bench/pytorch/run.py --threads 1
"""

import argparse
import os
import resource
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ZEUS = Path(os.environ.get("ZEUS", ROOT / "target/release/zeus"))


def run_with_rss(cmd, env):
    t0 = time.perf_counter()
    proc = subprocess.Popen(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    _, status, rusage = os.wait4(proc.pid, 0)
    wall_ms = (time.perf_counter() - t0) * 1000.0
    out = proc.stdout.read()
    err = proc.stderr.read()
    if status != 0:
        raise RuntimeError(f"command failed: {cmd}\n{err}")
    rss_mb = rusage.ru_maxrss / (1024.0 if sys.platform != "darwin" else 1024.0 * 1024.0)
    kv = {}
    for line in out.strip().splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            kv[k] = v
    return kv, wall_ms, rss_mb


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--threads", type=int, default=1)
    args = parser.parse_args()

    out_bin = ROOT / "target/bench_zeus_train"
    subprocess.run([str(ZEUS), "build", str(ROOT / "bench/pytorch/bench.zs"), "--native", "-o", str(out_bin)], check=True)
    bin_kb = out_bin.stat().st_size / 1024.0

    env_z = dict(os.environ, ZEUS_THREADS=str(args.threads))
    z_kv, z_wall, z_rss = run_with_rss([str(out_bin)], env_z)

    print(f"=== Zeus (--native, ZEUS_THREADS={args.threads}) ===")
    print(f"  binary size:   {bin_kb:.1f} KB")
    print(f"  wall time:     {z_wall:.1f} ms")
    print(f"  peak RSS:      {z_rss:.1f} MB")
    for k in ("train_ms", "gen_ms", "final_loss", "matmul512_ms", "sample"):
        print(f"  {k}: {z_kv.get(k)}")

    try:
        import torch  # noqa: F401
    except ModuleNotFoundError:
        print("\nPyTorch is not installed in this Python environment.")
        print(f"To compare side-by-side: uv run --with torch python3 bench/pytorch/run.py --threads {args.threads}")
        return

    env_p = dict(os.environ, THREADS=str(args.threads))
    p_kv, p_wall, p_rss = run_with_rss([sys.executable, str(ROOT / "bench/pytorch/bench.py")], env_p)
    print(f"\n=== PyTorch ({p_kv.get('torch_version')}, THREADS={args.threads}) ===")
    print(f"  wall time:     {p_wall:.1f} ms")
    print(f"  peak RSS:      {p_rss:.1f} MB")
    for k in ("import_ms", "train_ms", "gen_ms", "final_loss", "matmul512_ms", "sample"):
        print(f"  {k}: {p_kv.get(k)}")


if __name__ == "__main__":
    main()
