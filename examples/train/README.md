# Training a model in Zeus

A small library: a tape that finds the gradients, optimizers, loaders, and a Transformer to train, on one machine or on several.

```bash
zeus test examples/train                          # the tests
zeus run examples/train/train.zs                  # XOR
zeus run examples/train/train_text.zs             # a Transformer that learns a sentence
MACHINES=3 examples/train/cluster/run.sh          # the same one, on three machines that are processes
```

The documentation says what each file does, and how to use several machines: [Train your own](https://zeus.solisoft.net/docs/train).
