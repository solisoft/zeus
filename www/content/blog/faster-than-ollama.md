# Reading a text faster than Ollama

Give a language model a text of 600 tokens, the pieces of words that it works with. Ollama reads it in 174 ms on the small graphics card inside a Ryzen 7 255. A program written in Zeus reads it in 117 ms: same card, same model, same file.

<!-- figure race -->

That program is 1,869 lines long. It calls no library, and has no line of C or of shader: its loops say `gpu for`, and the compiler writes what the card needs. This post says what we measured, how the program got there in one day, and where Ollama stays ahead of it.

## What we measured

The model is [Qwen3 0.6B](https://huggingface.co/Qwen/Qwen3-0.6B-GGUF) with weights of 8 bits, the file that its authors publish. Ollama is 0.40.26, the latest. It runs this model with a version of llama.cpp, so we also took llama.cpp itself, in its build of today. All three use the card through Vulkan.

| Tokens in the text | Zeus | Ollama | llama.cpp | Zeus against Ollama |
|---:|---:|---:|---:|---:|
| 30 | 2,222 | 1,664 | 2,015 | 1.34 × |
| 130 | 4,245 | 2,530 | 2,706 | 1.68 × |
| 600 | 5,131 | 3,440 | 3,602 | 1.49 × |
| 1,400 | 4,532 | 3,347 | 3,456 | 1.35 × |
| 3,500 | 3,053 | 2,675 | 2,765 | 1.14 × |

These are tokens read in a second, the medians of 5 rounds. In a round, each program reads the same texts one after the other, and another program begins at the next round. No text comes twice, because Ollama keeps what it has read. It gives its own times, without the trip of the question. We tried llama.cpp with other sizes of batch and without its fast attention: its own choices were the best ones.

A card that has rested takes a moment to reach its full speed again. With 1.2 seconds of rest before each text, as between two questions, all three are slower and the order stays: 3,650 tokens a second for Zeus on the text of 600, 2,792 for Ollama and 2,768 for llama.cpp.

## The same answers

It is easy to go faster by computing less well. So we cut 400 texts of 130 tokens out of our documentation, and asked both programs which token comes next.

They gave the same answer 393 times. Both found the token that is really there 155 times out of 400. The 7 others are close calls: the two best tokens were at most 0.15 apart there, and 1.15 on half of the texts or more, so the last digits decide.

## Two problems in one

A model does two things, and they have little in common.

**To write**, it makes one token at a time. Each one goes through all the weights, 634 MB here. The card spends its time waiting for its memory, and computes very little.

**To read**, it can take many tokens together. The weights come from memory once for 256 tokens, and the time goes into multiplying them. That is where a better program can win, and it is most of the work in practice: a page to sum up, the files of a project, a long conversation that comes back with each question.

Most of that work is one operation, a table of weights times a table of numbers. Here it is, from the program:

```zeus from examples/qwen/card.zs
  gpu for g in 0...groups
    for row in 0...rows
      for t in 0...count
        let sum: Float32 = 0
        for b in 0...blocks
          at = ((g * rows + row) * wide + b) * 32
          from = (t * blocks + b) * 32
          part = 0
          for i in 0...32
            part += small[at + i] * near[from + i]
          end
          sum += part.to_f32 * scales[(g * rows + row) * wide + b] * steps[t * blocks + b]
        end
        out[(g * room + start + t) * rows + row] = sum.to_f16
      end
    end
  end
end
```

The two inner loops multiply whole numbers of 8 bits. A block of 32 weights shares one step, and so do 32 of the numbers that they multiply. Four are enough to see that little is lost:

```zeus run
# What one step is worth, when the largest number becomes 127.
def step_of(xs: Float[]) -> Float
  (xs.map { |x| x.abs }.max ?? 0) / 127
end

def small(xs: Float[], step: Float) -> Int[]
  xs.map { |x| int((x / step).round) }
end

weights = [0.52, -1.27, 0.08, 0.91]
numbers = [2.0, 0.5, -1.5, 1.0]
a = small(weights, step_of(weights))
b = small(numbers, step_of(numbers))
total = 0
exact = 0.0
for i in 0...4
  total += a[i] * b[i]
  exact += weights[i] * numbers[i]
end
print("#{a} times #{b} is #{total}")
print("times the two steps: #{(total * step_of(weights) * step_of(numbers)).round(3)}")
print("exactly: #{exact.round(3)}")
```

```output
[52, -127, 8, 91] times [127, 32, -95, 64] is 7604
times the two steps: 1.197
exactly: 1.195
```

## One day

Shortly before 5 in the morning of December 30, this program read its first text, on the processor. At 2:34 in the afternoon our documentation said: "Ollama is faster at both." By 9 in the evening that was no longer true for reading.

We built the program and the compiler again as they were at each step of that day, and measured them all with one text:

<!-- figure day -->

Three of these steps taught us something that holds for any program on a graphics card.

**Do not wait for it.** To read that text, the program sends more than 3,000 loops to the card. Starting one and waiting for its end costs 0.05 ms, so the waiting alone would take longer than the whole text does now. But Zeus checks its indexes, and a loop that may fail has to be waited for. The compiler now looks at both ends of the loop before it leaves. If they are inside the arrays, nothing in between can fail, and the program sends the next loop 0.01 ms later. Every index is still checked, before the loop instead of inside it.

**Use the instruction that was made for it.** Recent cards multiply matrices of 16 by 16 in one instruction. Nothing in the language names it: the compiler recognizes the loops above, and writes a version that uses it beside the two others, for cards that lack it. On this text, the products of weights went from 146 to 96 ms that day, and those of the attention from 74 to 16. With the steps that need nothing from each other running side by side, that is the big jump of the evening.

**Look at where the rows are.** The rows of a table were 1,024 bytes apart. The memory of a card is in several parts that take turns, and rows that are so far apart all begin in the same one. The card was asking one part for everything, while the others had nothing to do. We left 128 bytes empty after each row, and the same product took 85 µs instead of 168. It is the cheapest change of that day, and the one that we would never have guessed.

## Where Ollama stays ahead

**It writes faster.** Ollama writes 102 tokens a second, llama.cpp 103, and Zeus 96. The memory sets the pace for all three.

**Its attention is better on long texts.** We asked llama.cpp and Zeus how long the card works on each part, in milliseconds for the whole text:

| | Zeus, 600 tokens | llama.cpp, 600 | Zeus, 3,500 tokens | llama.cpp, 3,500 |
|---|---:|---:|---:|---:|
| Products of weights | 66 | 133 | 350 | 680 |
| Attention | 23 | 21 | 643 | 430 |
| The rest | 18 | 28 | 73 | 146 |

Our products take half the time. Both programs use the matrix instructions of the card, and we have not looked for what makes the difference. In the attention, each token looks at all those before it, and that grows faster than the text. There we are half as slow again as llama.cpp, which is why the lead falls from 49 % to 14 %, and where we would work next.

**It runs what you have.** We measured one card, one model and one size of weights. Ollama runs hundreds of models on most cards, and this program runs the Qwen3 family. On another card the order may be another one.

So take Ollama to run models. Take this to put one inside a program of yours, where it takes 1.2 MB and the file of the model, or to read how such a model works: there is [a page for that](/docs/model).

## Try it

With [Zeus installed](/docs/getting-started) and the [file of the model](https://huggingface.co/Qwen/Qwen3-0.6B-GGUF):

```bash
git clone https://github.com/solisoft/zeus
cd zeus
zeus build examples/qwen/write.zs --native -o write
./write Qwen3-0.6B-Q8_0.gguf "Tell a long story about a fox who learns to sail." 300
```

`bench/ollama.py` makes the table of this post again, with Ollama running beside it. [The graphics card](/docs/graphics-card) says what `gpu for` accepts, and how to see what the card did with each loop.
