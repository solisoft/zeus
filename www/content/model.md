# A language model

A program that learns to write, in 800 lines of Zeus and nothing from a library. It is a transformer, like the large language models, and very small: 4 layers and 1,867,776 weights. It reads characters, and learns which one comes next.

It is in [`examples/writer`](https://github.com/solisoft/zeus/tree/main/examples/writer). To teach it the documentation of Zeus:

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

It has read 120 KB of text, 50 times, and nothing else in its life. So it knows our words, headings and links by heart, and what they mean not at all. A model that answers questions has hundreds of times as many weights and has read a hundred million times as much. Zeus can run [one of those](#a-model-that-answers) too, but not teach it.

## What each file does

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

## What makes it fast

[Rows](/docs/language#rows) let each core compute its part of a table. [Vectors](/docs/language#vectors) add up 64 products at once. An [arena](/docs/memory) around each step gives back the 350 MB that it used. And `Math.exp` on `Float32` is made for loops like this one, which turns scores into chances:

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

## Compared with C

`write.zs` and `write.c` do the same work in the same order, on one core. With 0 as the last argument they always take the likeliest character, and then they write the same text to the last letter. The best of 40 runs, in characters per second:

| | Zeus | C, clang | C, gcc |
|---|---:|---:|---:|
| for this processor (`--native`, `-march=native`) | 4,685 | 4,806 | 4,779 |
| for any processor of the last 20 years | 2,529 | 2,831 | 2,483 |

The model reads all its weights for each character, so the memory sets the pace more than the language does. The machine was also doing other work, and the medians are closer: 2,003, 2,028 and 1,950 in the second row. The checks of the indexes are there in Zeus, once before each loop.

Learning goes through 13,000 characters a second with 16 threads, and 3,400 with one.

## A model that answers

[`examples/qwen`](https://github.com/solisoft/zeus/tree/main/examples/qwen) runs an open model that others have taught: Qwen3 0.6B, with 600 million weights of 8 bits. It takes the file `Qwen3-0.6B-Q8_0.gguf`, of 639 MB, from [its authors](https://huggingface.co/Qwen/Qwen3-0.6B-GGUF):

```bash
zeus build examples/qwen/write.zs --native -o write
./write Qwen3-0.6B-Q8_0.gguf "What is the capital of France?" 200
```

```text
open: 0.6 s
The capital of France is **Paris**.
read 19 pieces, 467 a second; wrote 9, 83 a second
```

A piece is a word, or a part of one. The program is 1,900 lines of Zeus, and an executable of 1.2 MB, and takes 1.2 GB of memory. With a graphics card the model runs there, and on the cores without one.

| File | |
|---|---|
| `gguf.zs` | reads the file of the model |
| `words.zs` | cuts a text in pieces, and back |
| `model.zs` | the steps of the model, and all of them on the cores |
| `card.zs`, `one.zs` | the steps on the card: for many pieces at once, and for one |
| `talk.zs` | what a question looks like for the model, and which piece it draws |
| `write.zs` | answers a question |
| `vector.zs` | a text as a vector, with a model made for that, such as Qwen3-Embedding |

[Performance](/docs/performance#a-language-model) compares it with Ollama: this one reads a text faster, and writes a little slower. Take Ollama to run many models. This one is there to be read, and changed, and to go in a program of yours without anything beside it.

### In a web page

[`examples/chat`](https://github.com/solisoft/zeus/tree/main/examples/chat) is a [Soli](/docs/soli) application around the same model. You ask a question, and the answer appears while the model writes it, at the same speed as in the program above.

Its library is 160 lines. The model and what it has read [stay](/docs/language#what-a-library-keeps) from one call to the next, so that a call gives just the next piece of the answer:

```zeus from examples/chat/native/chat.zs
keep file = open_gguf(getenv("CHAT_MODEL") ?? "model/Qwen3-0.6B-Q8_0.gguf")
keep words = words_of(file)
keep model = model_of(file, ROOM)
```

Soli sends each piece to the page when it comes:

```soli
sse(req) do |out|
  piece = chat.more(ticket)
  while !piece.empty? && out.emit({"text": piece}.to_json)
    piece = chat.more(ticket)
  end
end
```

The model answers one visitor at a time, and the others wait for their turn. The conversation is only in the page, which sends it again with each question. The model reads just what is new.

## Training your own

[`examples/train`](https://github.com/solisoft/zeus/tree/main/examples/train) trains a model without a line of derivatives. Write what the model computes with the operations of a `Tape`, and `backward` finds the gradient of each weight. It is a small library in Zeus, to read and to change:

| File | |
|---|---|
| `tensor.zs` | the `Tape` and its operations: `add`, `add_bias`, `sub`, `mul`, `scale`, `matmul`, `transpose`, `slice_cols`, `concat_cols`, `relu`, `silu`, `tanh_op`, `rmsnorm`, `softmax_rows`, `causal_mask`, `causal_attention`, `multihead_causal_attention`, `embedding`, `sum_all`, `mean_all`, `mse_loss`, `cross_entropy_rows` |
| `optim.zs` | `SGD`, `AdamW`, `RMSprop`, `clip_grad_norm`, and `cosine_lr` with its warmup |
| `data.zs` | `DataLoader`, which shuffles pairs in the same way for the same seed, `TextLoader`, and the weights in a file: `save_arrays`, `load_arrays` |
| `train.zs` | a network of two layers that learns XOR |
| `transformer.zs`, `train_text.zs` | a small Transformer that learns to write |
| `test_train.zs` | the tests: the gradient of each operation is compared with what a small change of each input does |

```bash
zeus test examples/train
zeus run examples/train/train.zs
```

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

### A model that writes

`transformer.zs` has the parts of a language model, in 110 lines: attention with four heads, where each byte sees those before it, and a layer that works on each byte. Its 25,088 weights read 16 bytes and say which one comes next.

```bash
zeus run examples/train/train_text.zs
zeus run examples/train/train_text.zs README.md 4000 "Zeus "
```

The first line learns one sentence in half a second. The second one reads a file 4,000 times, 4 pieces at a time, in 5 seconds. Such a small model learns the words and the marks of the file, and not what they mean.

## On several machines

Each machine computes the gradients of its part of the texts. They add them up, and all make the same step. So the training gives the same model with one machine or with five.

They make a ring: each machine sends to the next and receives from the one before. No server carries the numbers of all, and a machine sends less than twice the gradients, however many machines there are.

| File in `examples/train/cluster` | |
|---|---|
| `training.zs` | the part of a machine, the step, and what to save |
| `model.zs` | the library for C, where the training [stays from one call to the next](/docs/language#what-a-library-keeps) |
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

This is a prototype. Three processes on one computer are not faster than one, since it already uses all its cores. The machines ask nobody who they are and nothing is encrypted, so their addresses should be on a private network.
