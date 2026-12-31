# Training a model in Zeus

A small library: a tape that finds the gradients, optimizers, loaders, and Transformers to train, on one machine (CPU, Vulkan `gpu for`, or WebAssembly) or on several.

```bash
zeus test examples/train                                                  # the tests (CPU or Vulkan)
ZEUS_CARD=off zeus test examples/train/test_train.zs                      # force the CPU fallback
zeus run examples/train/train.zs                                          # XOR
zeus run examples/train/train_text.zs                                     # a Transformer that learns a sentence
zeus run examples/train/modern_lm.zs                                      # RoPE, weighted RMSNorm, SwiGLU, LoRA, sampling
zeus run examples/train/train_bpe_lm.zs                                   # a Transformer on the tokens of a text, with a part kept aside
zeus run examples/train/train_bpe_lm.zs README.md 300 "Zeus " run.bin      # the same, saved in run.bin, and going on from there
zeus build examples/train/wasm_lm.zs --wasm -o target/wasm_lm.js          # build the Transformer for WebAssembly
node examples/train/test_wasm_lm.mjs target/wasm_lm.js                    # train and sample inside Node.js
MACHINES=3 examples/train/cluster/run.sh                                  # three machines that are processes
```

`tensor.zs` also includes `mul_row`, `rmsnorm_weighted`, `layernorm`, `layernorm_weighted`, `gelu`, `rope`, `multihead_causal_attention_rope`, `dropout`, `swiglu`, `lora_linear`, `cross_entropy_masked`, `sample_logits` (with a linear-time fast path when `top_k <= 0`), and `sample_top_p`. `matmul` dispatches forward, `dA`, and `dB` to `gpu for` when `m * k * n >= 16_777_216` and `GPU.ready?`. `optim.zs` adds `GradAccum` and atomic `AdamW.save_state` / validated `load_state`. `bpe.zs` provides a deterministic byte-level BPE tokenizer with atomic `save` / validated `load_bpe`; it merges in place, so its memory is that of the text, and `data.zs` adds `TokenLoader` and `split_text`.

`bpe_lm.zs` is the training that `train_bpe_lm.zs` runs. The tokenizer learns only from the part to train on. The loss is that of the whole part kept aside, next to the loss of a table that only knows how often each token comes: a model that does not beat it has learned nothing. `save` writes the tokenizer, the weights, the state of AdamW, the best weights and the place in the text in one file, and a training that goes on from it gives the same weights as one that never stopped.

The documentation says what each file does, and how to use several machines: [Train your own](https://zeus.solisoft.net/docs/train).
