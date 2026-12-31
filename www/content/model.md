# Use a model

Run inference with a pretrained language model on a GPU or CPU. The example uses a 639 MB model file and about 1.2 GB of memory. For training, see [Train your own](/docs/train).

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

The program calls each token a piece. A token can represent a word or part of a word. The program is 1,900 lines of Zeus, and an executable of 1.2 MB, and takes 1.2 GB of memory. With a graphics card the model runs there, and on the cores without one.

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

## In a web page

[`examples/chat`](https://github.com/solisoft/zeus/tree/main/examples/chat) is a [Soli](/docs/soli) application around the same model. You ask a question, and the answer appears while the model writes it, at the same speed as in the program above.

Its library is 160 lines. The model and what it has read [stay](/docs/memory#what-a-library-keeps) from one call to the next, so that a call gives just the next piece of the answer:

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
