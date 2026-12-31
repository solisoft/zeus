"""1024x1024 float32 matmul forward + backward benchmark in PyTorch (median of 7 runs)."""

import os
import statistics
import time

import torch
import torch.nn.functional as F

threads = int(os.environ.get("THREADS", "8"))
torch.set_num_threads(threads)
a = torch.randn(1024, 1024, dtype=torch.float32, requires_grad=True)
b = torch.randn(1024, 1024, dtype=torch.float32, requires_grad=True)
tg = torch.randn(1024, 1024, dtype=torch.float32)
times = []
sink = 0.0
for _ in range(7):
    a.grad = None
    b.grad = None
    s = time.perf_counter()
    F.mse_loss(a @ b, tg).backward()
    sink += float(a.grad[0, 0].item() + b.grad[0, 0].item())
    times.append((time.perf_counter() - s) * 1000.0)
print(f"torch_1024_{threads}t_ms={statistics.median(times):.2f}")
print(f"sync_sink={sink:.8f}")
