# A language model

A program that learns to write, in 670 lines of Zeus and nothing from a library. It is a transformer, like the large language models, and very small: 4 layers and 1,867,776 weights. It reads characters, and learns which one comes next.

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

It has read 120 KB of text, 50 times, and nothing else in its life. So it knows our words, headings and links by heart, and what they mean not at all. A model that answers questions has a thousand times as many weights and has read a hundred million times as much: for those, call one from [Soli](/docs/soli) or Python.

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
