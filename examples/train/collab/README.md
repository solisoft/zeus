# Collaborative training (Local SGD)

A single-process, pure-Zeus prototype of Local SGD (no network, no outer
DiLoCo momentum): contributors take multiple local steps and send back
symmetric `Int8` weight deltas, 4 times smaller than `Float32`. All validation runs on the coordinator side.

Defenses against noisy or malicious (Byzantine) contributors:

- **Coordinator-side decoding & validation** (`decode_delta_checked`): rejects mismatched lengths, negative/`NaN`/infinite scales, and non-finite decoded values.
- **Coordinator-side L2 norm clipping** after decoding bounds what one message can change, even from an attacker who writes its own `Q8Delta`.
- **Validation-loss gate** (`accepts_delta`) drops deltas that make the loss worse on a text kept for that or produce `NaN`.
- **Coordinate-wise trimmed mean** (`trimmed_mean_deltas`) discards the lowest and highest `trim` values per parameter.

## Files

| File | Purpose |
|---|---|
| `collab.zs` | `Q8Delta`, `encode_delta`, `decode_delta_checked`, `mean_deltas`, `trimmed_mean_deltas`, `accepts_delta`, and XOR simulation |
| `demo.zs` | 4 honest + 1 attacker crafting its own `Q8Delta` on XOR (80 rounds × 8 local SGD steps) |
| `collab_lm.zs` | 4 honest + 1 attacker on the 16,896-param 4-head Transformer LM with two texts kept apart and baselines (15 rounds × 4 local steps) |
| `test_collab.zs` | unit tests for `decode_delta_checked`, norm clipping, bad messages, outlier trimming, attack resilience, and `accepts_delta` |

## Run

```bash
zeus test examples/train/collab/test_collab.zs
zeus run examples/train/collab/demo.zs
zeus run examples/train/collab/collab_lm.zs
```

Measured results:

- `demo.zs` (XOR): the naive mean explodes to **8,073,523**, and the defended one gets to **0.0032**.
- `collab_lm.zs` (a small Transformer). The coordinator chooses the deltas with one text, and the loss is measured on another that nobody has seen:

| | Loss |
|---|---:|
| before training | 4.99 |
| a table of how often each byte comes | 3.50 |
| one machine, 60 steps in a row (mean of 3 starts) | 2.34 |
| 4 contributors and an attacker, 15 rounds of 4 steps | 2.36 |

A delta takes **16.5 KB** instead of 66. The gate accepted 51 of the 60 honest deltas and 1 of the 15 poisoned ones, which the trimmed mean then limits.

## Limits

- On this small text, training together is as good as one machine that takes as many steps in a row, not better.
- Trimming one value at each end withstands one attacker out of five. In the XOR simulation, a second one brings the loss from 0.0032 to 0.86: clipping only bounds the damage.
- A real network also needs to know who sends each message, and to wait for the slow ones.
