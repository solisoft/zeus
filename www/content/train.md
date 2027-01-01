# Train your own

[`examples/train`](https://github.com/solisoft/zeus/tree/main/examples/train) trains a model without a line of derivatives. Write what the model computes with the operations of a `Tape`, and `backward` finds the gradient of each weight. It is a small library in Zeus, to read and to change. The same work [by hand](#by-hand) comes after it. To see a model made from nothing, step by step, start with [How to train a model](/blog/train-a-model).

From the repository root, start with XOR. The example generates its own data.

```bash
zeus run examples/train/train.zs
zeus test examples/train
```

Watch the loss decrease. In one run it fell from 0.54188 at epoch 0 to 0.00007 at epoch 100. The final predictions should be close to 0 for equal inputs and 1 for different inputs.

| File | |
|---|---|
| `tensor.zs` | the `Tape` and its operations: `add`, `add_bias`, `sub`, `mul`, `mul_row`, `scale`, `matmul` (with Vulkan `gpu for` dispatch when `m * k * n >= 16_777_216` and `GPU.ready?`), `transpose`, `slice_cols`, `concat_cols`, `relu`, `silu`, `gelu`, `tanh_op`, `rmsnorm`, `rmsnorm_weighted`, `layernorm`, `layernorm_weighted`, `softmax_rows`, `causal_mask`, `rope`, `dropout`, `swiglu`, `lora_linear`, `causal_attention`, `multihead_causal_attention`, `multihead_causal_attention_rope`, `embedding`, `sum_all`, `mean_all`, `mse_loss`, `cross_entropy_rows`, `cross_entropy_masked`, plus `sample_logits` and `sample_top_p` |
| `optim.zs` | `SGD`, `AdamW` (with `save_state` / `load_state` validation), `RMSprop`, `clip_grad_norm`, `cosine_lr` with its warmup, and `GradAccum`, which adds up the gradients of several small batches for one step |
| `data.zs` | `DataLoader`, which shuffles pairs in the same way for the same seed, `TextLoader` for bytes, `TokenLoader` for tokens, `split_text`, and the weights in a file: `save_arrays`, `load_arrays` |
| `train.zs` | a network of two layers that learns XOR |
| `transformer.zs`, `train_text.zs` | a small Transformer that learns to write |
| `modern_lm.zs` | a 2-layer causal Transformer with per-head `rope`, `rmsnorm_weighted`, `swiglu`, `dropout`, temperature/top-k sampling, and frozen-base `lora_linear` fine-tuning |
| `bpe.zs` | finds the pieces that come often in a text, and turns texts into their numbers: `train_bpe`, `encode`, `decode`, `save`, `load_bpe` |
| `bpe_lm.zs`, `train_bpe_lm.zs` | a Transformer that reads those pieces, and a training that can stop and go on |
| `wasm_lm.zs`, `test_wasm_lm.mjs` | trains and samples the 4-head Transformer in WebAssembly (`keep` flat buffers, per-step `arena`) |
| `test_train.zs`, `test_bpe.zs`, `test_bpe_lm.zs` | the tests: gradient checks against finite differences, known values, sampling, `AdamW` state rollback, `250×300×260` `matmul`, and a training that goes on from its file |

The weights stay, and each step makes its own tape in an [`arena`](/docs/memory). All that the step computed goes away with it, so a long training takes no more memory than a short one:

```zeus from examples/train/train.zs
    arena
      batch = loader.next_batch
      tape = new_tape()
      pred = model.predict(tape, tape.value(batch.size, 2, batch.x))
      loss = tape.mse_loss(pred, tape.value(batch.size, 1, batch.y))
      tape.backward(loss)
      clip_grad_norm(tape, 5.0)
      opt.step(tape)
```

## A model that writes

`transformer.zs` has the parts of a language model, in 110 lines: attention with four heads, where each byte sees those before it, and a layer that works on each byte. Its 25,088 weights read 16 bytes and say which one comes next.

```bash
zeus run examples/train/train_text.zs
zeus run examples/train/train_text.zs README.md 4000 "Zeus "
```

The first line learns one sentence in half a second. The second one reads a file 4,000 times, 4 pieces at a time, in 5 seconds. Such a small model learns the words and the marks of the file, and not what they mean.

For the newer blocks (`rope` per head, learnable `rmsnorm_weighted`, `swiglu`, `dropout`, `sample_logits` with temperature and top-k, and `lora_linear` over frozen weights), run `modern_lm.zs`. Large `matmul` calls (`m * k * n >= 16_777_216`) run on the graphics card via `gpu for` when `GPU.ready?` is true, and fall back to the CPU cores otherwise (for example under `ZEUS_CARD=off`). The same 4-head Transformer also compiles to WebAssembly (`76.6 KB` `.wasm` plus `68.8 KB` JS loader, including the GPU fallback code from `tensor.zs`):

```bash
zeus run examples/train/modern_lm.zs
zeus build examples/train/wasm_lm.zs --wasm -o target/wasm_lm.js
node examples/train/test_wasm_lm.mjs target/wasm_lm.js
```

### Pieces of words

A model that reads bytes must learn each word letter by letter. `bpe.zs` finds the pieces that come most often, such as `the ` or `with`, and gives each a number, a token. The model then sees further in as many places.

```bash
zeus run examples/train/train_bpe_lm.zs
zeus run examples/train/train_bpe_lm.zs README.md 300 "Zeus " training.bin
```

The first line learns from the [specification](/docs/specification) in about 3 seconds. It keeps the end of the text aside, and neither the model nor the tokenizer learns from that part:

| On the part kept aside | Loss |
|---|---:|
| a table of how often each token comes | 4.60 |
| the model at its first step | 5.85 |
| the model after 600 steps | 3.20 |

Compare with the first row: a model that does no better has only learned which tokens are common. This one has 41,120 weights, so it writes pieces of our words and no sentences. The best weights are chosen on the part kept aside, so 3.20 is a little better than on a text that is really new.

With a file as the last argument, the program saves the training there every 100 steps, and goes on from there the next time. The weights are then the same as without the stop.

## On several machines

**Prototype.** Use only a trusted private network. The processes exchange data without authentication or encryption. Running three processes on a single machine gives no speedup when one process already uses all the cores.

Each machine computes the gradients of its part of the texts. They add them up, and all make the same step. So the training gives the same model with one machine or with five.

They make a ring: each machine sends to the next and receives from the one before. No server carries the numbers of all, and a machine sends less than twice the gradients, however many machines there are.

| File in `examples/train/cluster` | |
|---|---|
| `training.zs` | the part of a machine, the step, and what to save |
| `model.zs` | the library for C, where the training [stays from one call to the next](/docs/memory#what-a-library-keeps) |
| `ring.c`, `worker.c` | add up the gradients over TCP, and the program that each machine runs |
| `test_training.zs`, `test_ring.c` | the tests, with machines that stop, that say nothing, or that have another text |
| `run.sh` | builds the program, and trains with three machines that are processes of yours |

```bash
MACHINES=3 STEPS=1000 examples/train/cluster/run.sh --start "Zeus "
```

For real machines, copy the folder `target/train` and the text to each. They all get the same list of addresses, and each one its place in it:

```bash
all=10.0.0.10:19610,10.0.0.11:19610,10.0.0.12:19610
./worker $all 0 text.txt 5000 --file model.bin     # on the first one
./worker $all 1 text.txt 5000                      # on the second one
./worker $all 2 text.txt 5000                      # on the third one
```

With `--file`, the first machine writes the training to a file every 100 steps. A machine that stops, or that says nothing for a minute, ends the training for all: start the same lines again, and it goes on from the file. The model is then the same as without the stop.

With `--small` on all of them, a gradient crosses in one byte instead of four: 37 KB instead of 135 for each step of three machines. The sum loses precision. On three trainings of 1,000 steps, the loss was as good.

## By hand

[`examples/writer`](https://github.com/solisoft/zeus/tree/main/examples/writer) learns to write, in 800 lines of Zeus and without the tape. It is a transformer, like the large language models, and very small: 4 layers and 1,867,776 weights. It reads characters, and learns which one comes next.

To teach it the documentation of Zeus:

```bash
cat www/content/*.md > text.txt
zeus run examples/writer/train.zs --native text.txt weights.bin 3000
zeus run examples/writer/write.zs --native weights.bin "### How" 700 0.7
```

The first program takes about 8 minutes on 8 cores. The second one then writes things like this, as it does [in your browser](/docs/demos#a-model-that-writes):

```text
### How an arm that calls are compiled

An enum is a struct, because the value it has the arrays itself. The check
when it out they holds it it, in `, `zeus check.rs` is the arrays and here
arrays are added to a memtn;
```

It has read 120 KB of text, 50 times, and nothing else in its life. So it knows our words, headings and links by heart, and what they mean not at all. A model that answers questions has hundreds of times as many weights and has read a hundred million times as much. Zeus can run [one of those](/docs/model) too, but not teach it.

### What each file does

| File | |
|---|---|
| `model.zs` | the sizes, the tables of weights, how a file keeps them |
| `tables.zs` | the product of two tables, on all the cores |
| `look.zs` | what a character takes from those before it |
| `error.zs` | how wrong the model is, and what each weight does to that |
| `learn.zs` | the steps that make the error smaller |
| `train.zs`, `write.zs` | the two programs |
| `write.c` | the second one in C, to compare |
| `shrink.zs`, `scribe.zs` | the weights as `Int8`, and the model for a web page |

`error.zs` computes by hand what a library such as PyTorch finds by itself: how the error changes with each weight. Its test moves one weight of each table a little and looks at the error, which is how to find a mistake there:

```bash
zeus test examples/writer/error.zs
```

### What makes it fast

[Rows](/docs/cores#rows) let each core compute its part of a table. [Vectors](/docs/cores#vectors) add up 64 products at once. An [arena](/docs/memory) around each step gives back the 350 MB that it used. And `Math.exp` on `Float32` is made for loops like this one, which turns scores into chances:

```zeus run
def chances(scores: Float32[]) -> Float32[]
  best = scores.max ?? 0
  out = scores.map { |s| Math.exp(s - best) }
  all = out.sum
  out.map { |p| (p / all).to_f32 }
end

print(chances([1.0, 2.0, 4.0]).map { |p| p.round(3) })
```

```output
[0.042, 0.114, 0.844]
```

### Compared with C

`write.zs` and `write.c` do the same work in the same order, on one core. With 0 as the last argument they always take the likeliest character, and then they write the same text to the last letter. The best of 40 runs, in characters per second:

| | Zeus | C, clang | C, gcc |
|---|---:|---:|---:|
| for this processor (`--native`, `-march=native`) | 4,685 | 4,806 | 4,779 |
| for any processor of the last 20 years | 2,529 | 2,831 | 2,483 |

The model reads all its weights for each character, so the memory sets the pace more than the language does. The machine was also doing other work, and the medians are closer: 2,003, 2,028 and 1,950 in the second row. The checks of the indexes are there in Zeus, once before each loop.

Learning goes through 13,000 characters a second with 16 threads, and 3,400 with one.
