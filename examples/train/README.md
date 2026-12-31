# Training a model in Zeus

A small library: a tape that finds the gradients, optimizers, loaders, and Transformers to train, on one machine (CPU, Vulkan `gpu for`, or WebAssembly) or on several.

```bash
zeus test examples/train                                                  # the tests (CPU or Vulkan)
ZEUS_CARD=off zeus test examples/train/test_train.zs                      # force the CPU fallback
zeus run examples/train/train.zs                                          # XOR
zeus run examples/train/train_text.zs                                     # a Transformer that learns a sentence
zeus run examples/train/modern_lm.zs                                      # RoPE, weighted RMSNorm, SwiGLU, LoRA, sampling
zeus build examples/train/wasm_lm.zs --wasm -o target/wasm_lm.js          # build the Transformer for WebAssembly
node examples/train/test_wasm_lm.mjs target/wasm_lm.js                    # train and sample inside Node.js
MACHINES=3 examples/train/cluster/run.sh                                  # three machines that are processes
```

`tensor.zs` also includes `mul_row`, `rmsnorm_weighted`, `gelu`, `rope`, `multihead_causal_attention_rope`, `dropout`, `swiglu`, `lora_linear`, and `sample_logits` (with a linear-time fast path when `top_k <= 0`). `matmul` dispatches forward, `dA`, and `dB` to `gpu for` when `m * k * n >= 16_777_216` and `GPU.ready?`. `AdamW` supports `save_state` and `load_state`, validating the header, tensor sizes, and file length before changing state.

The documentation says what each file does, and how to use several machines: [Train your own](https://zeus.solisoft.net/docs/train).
