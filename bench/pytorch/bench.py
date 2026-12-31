"""Mirror of bench/pytorch/bench.zs in PyTorch (CPU, float32, truly batched).

Runs the exact same 25,088-parameter 4-head causal Transformer LM
(VOCAB=256, DIM=32, HEADS=4, FFN=64, SEQ=16, RMSNorm eps=1e-5, SiLU FFN,
AdamW, cosine LR with 20-step warmup, clip_grad_norm 2.0, batch=4, 250 steps)
with all 4 sequences processed in ONE batched tensor, plus 512x512 float32
matmul forward+backward (median of 10 runs).
"""

import math
import os
import statistics
import time

t_import0 = time.perf_counter()
import torch
import torch.nn.functional as F

import_ms = (time.perf_counter() - t_import0) * 1000.0

threads = int(os.environ.get("THREADS", "1"))
torch.set_num_threads(threads)
torch.manual_seed(1)

VOCAB = 256
DIM = 32
HEADS = 4
FFN = 64
SEQ = 16
BATCH = 4
STEPS = 250


def rmsnorm(x: torch.Tensor, eps: float = 1e-5) -> torch.Tensor:
    return x * torch.rsqrt(x.pow(2).mean(dim=-1, keepdim=True) + eps)


def glorot(rows: int, cols: int, gen: torch.Generator) -> torch.Tensor:
    scale = (1.0 / math.sqrt(rows + cols)) * 2.0
    t = (torch.rand(rows, cols, generator=gen, dtype=torch.float32) - 0.5) * scale
    return t.requires_grad_(True)


def forward_lm(params, ids: torch.Tensor) -> torch.Tensor:
    # ids: [B, T]
    tok_e, pos_e, wq, wk, wv, wo, w1, w2, head = params
    bsz, seq = ids.shape
    pos_ids = torch.arange(seq).unsqueeze(0)
    x = tok_e[ids] + pos_e[pos_ids]  # [B, T, D]
    n = rmsnorm(x)
    hd = DIM // HEADS
    q = (n @ wq).view(bsz, seq, HEADS, hd).transpose(1, 2)
    k = (n @ wk).view(bsz, seq, HEADS, hd).transpose(1, 2)
    v = (n @ wv).view(bsz, seq, HEADS, hd).transpose(1, 2)
    scores = (q @ k.transpose(-2, -1)) / math.sqrt(hd)
    mask = torch.triu(torch.ones(seq, seq, dtype=torch.bool), diagonal=1)
    scores = scores.masked_fill(mask, -1e9)
    probs = F.softmax(scores, dim=-1)
    attn = (probs @ v).transpose(1, 2).contiguous().view(bsz, seq, DIM)
    x = x + attn @ wo
    n = rmsnorm(x)
    x = x + (F.silu(n @ w1) @ w2)
    return rmsnorm(x) @ head  # [B, T, VOCAB]


def cosine_lr(step: int, total: int, max_lr: float, min_lr: float, warmup: int) -> float:
    if warmup > 0 and step < warmup:
        return max_lr * (step + 1) / warmup
    if step >= total:
        return min_lr
    progress = (step - warmup) / (total - warmup)
    return min_lr + 0.5 * (max_lr - min_lr) * (1.0 + math.cos(math.pi * progress))


corpus = b"zeus builds fast native code with arenas and types. "
max_start = len(corpus) - SEQ - 1
gen = torch.Generator().manual_seed(42)
params = [
    glorot(VOCAB, DIM, gen),
    glorot(SEQ, DIM, gen),
    glorot(DIM, DIM, gen),
    glorot(DIM, DIM, gen),
    glorot(DIM, DIM, gen),
    glorot(DIM, DIM, gen),
    glorot(DIM, FFN, gen),
    glorot(FFN, DIM, gen),
    glorot(DIM, VOCAB, gen),
]
opt = torch.optim.AdamW(params, lr=0.02, weight_decay=0.01)

t0 = time.perf_counter()
last_loss = 0.0
for step in range(STEPS):
    lr = cosine_lr(step, STEPS, 0.02, 0.002, 20)
    for pg in opt.param_groups:
        pg["lr"] = lr
    opt.zero_grad()
    starts = torch.randint(0, max_start + 1, (BATCH,), generator=gen).tolist()
    inp = torch.tensor([list(corpus[st : st + SEQ]) for st in starts], dtype=torch.long)
    tgt = torch.tensor([list(corpus[st + 1 : st + SEQ + 1]) for st in starts], dtype=torch.long)
    logits = forward_lm(params, inp)
    loss = F.cross_entropy(logits.view(-1, VOCAB), tgt.view(-1))
    last_loss = float(loss.item())
    loss.backward()
    torch.nn.utils.clip_grad_norm_(params, 2.0)
    opt.step()
train_ms = (time.perf_counter() - t0) * 1000.0

t_gen0 = time.perf_counter()
text = list(b"zeus builds ")
with torch.no_grad():
    for _ in range(24):
        window = torch.tensor([text[-SEQ:]], dtype=torch.long)
        logits = forward_lm(params, window)
        text.append(int(logits[0, -1].argmax().item()))
gen_ms = (time.perf_counter() - t_gen0) * 1000.0

a = torch.randn(512, 512, dtype=torch.float32, requires_grad=True)
b = torch.randn(512, 512, dtype=torch.float32, requires_grad=True)
tg = torch.randn(512, 512, dtype=torch.float32)
mm_times = []
sink = 0.0
for _ in range(10):
    a.grad = None
    b.grad = None
    s = time.perf_counter()
    loss = F.mse_loss(a @ b, tg)
    loss.backward()
    sink += float(a.grad[0, 0].item() + b.grad[0, 0].item())
    mm_times.append((time.perf_counter() - s) * 1000.0)
med_mm = statistics.median(mm_times)

print(f"torch_version={torch.__version__}")
print(f"threads={threads}")
print(f"import_ms={import_ms:.2f}")
print(f"train_ms={train_ms:.2f}")
print(f"gen_ms={gen_ms:.2f}")
print(f"final_loss={last_loss:.4f}")
print(f"matmul512_ms={med_mm:.2f}")
print(f"sync_sink={sink:.8f}")
print(f"sample={bytes(text).decode('ascii', errors='replace')}")
