# Zeus vs PyTorch (CPU and Vulkan benchmark)

Compares Zeus (`examples/train/`) and PyTorch on the same 25,088-parameter
4-head causal Transformer LM (`VOCAB=256`, `DIM=32`, `HEADS=4`, `FFN=64`,
`SEQ=16`, batched `[B, T]` with `batch=4`, `250 steps`, `AdamW`, cosine LR,
`clip_grad_norm=2.0`), plus `512×512` (median of 10) and `1024×1024` (median
of 7) `float32` `matmul` forward+backward.

To ensure GPU work is finished before stopping the clock, every `matmul`
iteration reads `dA[0]` and `dB[0]` (accumulated into `sync_sink`) inside the
timed region.

## Run

```bash
# Zeus only (works with no extra packages)
python3 bench/pytorch/run.py --threads 1
python3 bench/pytorch/run.py --threads 8
ZEUS_CARD=off python3 bench/pytorch/run.py --threads 1

# Side-by-side with batched PyTorch via uv
uv run --with torch python3 bench/pytorch/run.py --threads 1
uv run --with torch python3 bench/pytorch/run.py --threads 8

# 1024x1024 matmul forward+backward (median of 7 runs, synced)
target/release/zeus build bench/pytorch/bench_1024.zs --native -o target/bench_1024
./target/bench_1024
ZEUS_CARD=off ZEUS_THREADS=1 ./target/bench_1024
ZEUS_CARD=off ZEUS_THREADS=8 ./target/bench_1024
THREADS=1 uv run --with torch python3 bench/pytorch/bench_1024.py
THREADS=8 uv run --with torch python3 bench/pytorch/bench_1024.py
```

## Measured results on this machine

Zeus built with `target/release/zeus build ... --native` (with embedded Vulkan
`gpu for` shaders from [`examples/train/tensor.zs`](../../examples/train/tensor.zs))
vs PyTorch `2.16.0+cpu` via
`uv run --offline --index https://download.pytorch.org/whl/cpu --with torch`
on an AMD Radeon 780M iGPU (`RADV PHOENIX`, `load average: 2.63, 5.84, 5.54`).

### 1 thread (`batch=4`, `[B, T]` in PyTorch)

| Metric | Zeus (`--native`, Vulkan) | Zeus (`ZEUS_CARD=off`) | PyTorch `2.16.0+cpu` |
|---|---:|---:|---:|
| Deployable size | **306.8 KB** | **306.8 KB** | 212.7 MB wheel (+ Python) |
| `import torch` | **~0 ms** | **~0 ms** | 713.36 ms |
| Peak RSS | 44.8 MB | **15.8 MB** | 310.2 MB |
| Training (`250×4` steps) | 202.64 ms | **190.22 ms** | 241.25 ms |
| Generation (`24` bytes) | 1.13 ms | **0.99 ms** | 2.70 ms |
| Total wall time | **250.9 ms** | 464.0 ms | 2,201.9 ms |
| Final loss | 0.0659 | 0.0659 | 0.0834 |
| `512×512` `matmul` fwd+bwd (median of 10) | **3.34 ms** | 26.37 ms | 8.22 ms |

### 8 threads (`batch=4`, `[B, T]` in PyTorch)

| Metric | Zeus (`--native`, Vulkan) | Zeus (`ZEUS_CARD=off`) | PyTorch `2.16.0+cpu` |
|---|---:|---:|---:|
| Deployable size | **306.8 KB** | **306.8 KB** | 212.7 MB wheel (+ Python) |
| `import torch` | **~0 ms** | **~0 ms** | 737.58 ms |
| Peak RSS | 44.8 MB | **17.9 MB** | 312.1 MB |
| Training (`250×4` steps) | 236.29 ms | **226.57 ms** | 256.06 ms |
| Generation (`24` bytes) | **1.10 ms** | 1.18 ms | 3.40 ms |
| Total wall time | **286.3 ms** | 301.7 ms | 2,151.7 ms |
| Final loss | 0.0659 | 0.0659 | 0.0834 |
| `512×512` `matmul` fwd+bwd (median of 10) | 3.38 ms | 6.57 ms | **1.57 ms** |

All configurations generated `"zeus builds fast native code with ar"`. On this
small batched Transformer, Zeus and PyTorch have similar training step times
once Python startup is excluded; Zeus wins on total wall time (no `import torch`),
binary size, and memory footprint.

### Large `matmul` forward+backward (`GPU_MATMUL_MIN = 16,777,216` and `GPU.ready?`)

[`examples/train/tensor.zs`](../../examples/train/tensor.zs) dispatches `matmul`
(forward, `dA`, and `dB`, with no CPU transpose copies) to the graphics card
when `m * k * n >= 16_777_216` **and** `GPU.ready?`. Without a GPU
(`ZEUS_CARD=off`), it stays on the memory-ordered CPU loop (`_add_product`) with
no fallback regression.

| Shape (synced median) | Zeus CPU (1t) | Zeus CPU (8t) | Zeus Vulkan (`gpu for`) | PyTorch `2.16.0+cpu` (1t) | PyTorch `2.16.0+cpu` (8t) |
|---|---:|---:|---:|---:|---:|
| `512×512` fwd+bwd (of 10) | 26.37 ms | 6.57 ms | 3.34–3.38 ms | 8.22 ms | **1.57 ms** |
| `1024×1024` fwd+bwd (of 7) | 198.92 ms | 48.53 ms | 16.58 ms | 56.12 ms | **9.90 ms** |

On `1024×1024`, Zeus Vulkan, CPU 1t, and CPU 8t all printed the exact same
`sync_sink=0.00000127`. Zeus Vulkan beats **1-thread** PyTorch CPU on both
shapes, while **8-thread** PyTorch BLAS is faster than this integrated GPU
running 4×4 tiled Vulkan shaders (`1.57 ms` vs `3.38 ms` at `512×512`,
`9.90 ms` vs `16.58 ms` at `1024×1024`).

The scripts for the `1024×1024` row are
[`bench_1024.zs`](bench_1024.zs) and [`bench_1024.py`](bench_1024.py).

## WebAssembly build

The WebAssembly build of the same 4-head Transformer
([`examples/train/wasm_lm.zs`](../../examples/train/wasm_lm.zs)) compiles to
**73.4 KB** `.wasm` (`75,144` bytes) plus **68.8 KB** `.js` loader
(`70,479` bytes, including the GPU fallback code from `tensor.zs`). Running
[`examples/train/test_wasm_lm.mjs`](../../examples/train/test_wasm_lm.mjs) in
Node.js trained 200 steps in **251.8 ms** and generated 24 bytes in **2.92 ms**
(`loss: 5.6573 -> 1.1498`, `"zeus builds fast native code with ar"`).

## Caveats

- This compares **small models and pure-Zeus autograd** against PyTorch eager CPU mode.
- On large `matmul` and GPU training (Nvidia CUDA / cuBLAS / FlashAttention / `torch.compile`, or multi-threaded CPU BLAS), PyTorch is faster than an integrated GPU running tiled Vulkan shaders.
- Zeus's concrete advantages here are tiny deployable binaries (`306.8 KB` native, `73.4 KB` `.wasm`), instant startup, low RSS (`15.8–17.9 MB` CPU-only / `44.8 MB` with Vulkan), built-in Vulkan/WebGPU compute, and browser/Node.js WebAssembly execution.
