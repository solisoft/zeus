# A dialogue with a language model

A web page where you ask a question and read the answer while it is written. The page is a [Soli](https://soli.solisoft.net) application. The model is a library made with Zeus, `native/chat.zs`, which runs Qwen3-0.6B on the graphics card when there is one, and on the processor otherwise.

## Start it

You need Soli 3.12 or later, `zeus`, clang 16 or later, and about 1.2 GB of memory.

1. Download `Qwen3-0.6B-Q8_0.gguf` (639 MB) from [Qwen's page on Hugging Face](https://huggingface.co/Qwen/Qwen3-0.6B-GGUF), and put it in `model/`. To keep it elsewhere, say where with `CHAT_MODEL=/path/to/the/file.gguf`.
2. Compile the library: `zeus build native/chat.zs --lib --native`
3. Start the application: `soli serve .`, and open http://localhost:5011

With `soli serve . --dev`, Soli compiles the library itself when `native/chat.zs` or a file that it imports has changed.

## How it works

- The model answers one question at a time. A visitor who asks during an answer waits for its end, and the page says so.
- What was said is only in the page. It sends the whole conversation with each question, and the model reads just what it has not read before.
- When a visitor leaves or presses Stop, the model is free for the next one.
- Each answer that is being written holds a worker of Soli, so start it with as many workers as you expect visitors at once: `soli serve . --workers 8`.

It is a small model: it writes well and is often wrong about facts.
