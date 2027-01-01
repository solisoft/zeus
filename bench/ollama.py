"""The language model of `examples/qwen` beside Ollama, and llama.cpp if wanted.

    ollama serve
    printf 'FROM ./Qwen3-0.6B-Q8_0.gguf\\nTEMPLATE {{ .Prompt }}\\n' > Modelfile
    ollama create bench -f Modelfile
    python3 bench/ollama.py Qwen3-0.6B-Q8_0.gguf [--ollama URL] [--llama URL]

Each program reads the same texts, one program after the other, and another one
begins at each round. The texts start at random places, as Ollama keeps those that
it has read. Ollama and llama.cpp
give their own times, without what the network takes; the time of Zeus goes from
the pieces to the next one.
"""

import argparse
import json
import pathlib
import random
import statistics
import subprocess
import tempfile
import time
import urllib.request

HERE = pathlib.Path(__file__).resolve().parent
SOURCE = HERE.parent / "www" / "content"


def ask(url, body):
    request = urllib.request.Request(url, json.dumps(body).encode(), {"Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=120) as answer:
        return json.load(answer)


class Zeus:
    def __init__(self, model, folder):
        program = folder / "reader"
        zeus = HERE.parent / "target" / "release" / "zeus"
        subprocess.run([zeus, "build", HERE / "reader.zs", "--native", "-o", program], check=True, stdout=subprocess.DEVNULL)
        self.program = subprocess.Popen([program, model], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
        assert self.line() == "ready"

    def line(self):
        return self.program.stdout.readline().strip()

    def say(self, line):
        self.program.stdin.write(line + "\n")
        return self.line()

    def length(self, path):
        return int(self.say(f"length {path}"))

    def cut(self, text, start, count, path):
        assert self.say(f"cut {text} {start} {count} {path}") == "done"

    def read(self, path):
        pieces, took, _ = self.say(f"read {path}").split()
        return int(pieces), float(took)

    def write(self, path, count):
        self.say(f"write {path} {count}")
        return count / float(self.line())


class Ollama:
    def __init__(self, url):
        self.url = url

    def answer(self, path, count):
        options = {"num_predict": count, "temperature": 0, "num_ctx": 4096}
        body = {"model": "bench", "prompt": path.read_text(), "raw": True, "stream": False, "options": options}
        return ask(self.url + "/api/generate", body)

    def read(self, path):
        told = self.answer(path, 1)
        kept = told.get("prompt_eval_cached_count", 0)
        assert kept < 4, f"Ollama had {kept} pieces of this text already"
        return told["prompt_eval_count"] - kept, told["prompt_eval_duration"] / 1e9

    def write(self, path, count):
        told = self.answer(path, count)
        return told["eval_count"] / (told["eval_duration"] / 1e9)


class Llama:
    def __init__(self, url):
        self.url = url

    def answer(self, path, count):
        return ask(self.url + "/completion", {"prompt": path.read_text(), "n_predict": count, "temperature": 0, "cache_prompt": False})["timings"]

    def read(self, path):
        told = self.answer(path, 1)
        return told["prompt_n"], told["prompt_ms"] / 1000

    def write(self, path, count):
        return self.answer(path, count)["predicted_per_second"]


def main():
    wanted = argparse.ArgumentParser()
    wanted.add_argument("model")
    wanted.add_argument("--ollama", default="http://127.0.0.1:11434")
    wanted.add_argument("--llama")
    wanted.add_argument("--rounds", type=int, default=5)
    wanted.add_argument("--rest", type=float, default=0, help="seconds without work before each text")
    wanted.add_argument("--sizes", default="30,130,600,1400,3500")
    wanted.add_argument("--json")
    wanted = wanted.parse_args()
    folder = pathlib.Path(tempfile.mkdtemp(prefix="zeus-bench-"))
    sizes = [int(size) for size in wanted.sizes.split(",")]
    programs = {"Zeus": Zeus(wanted.model, folder), "Ollama": Ollama(wanted.ollama)}
    if wanted.llama:
        programs["llama.cpp"] = Llama(wanted.llama)

    # One long text, cut into pieces that follow.
    whole = folder / "whole.txt"
    pages = sorted(page.stem for page in SOURCE.glob("*.md"))
    whole.write_text("\n".join((SOURCE / f"{page}.md").read_text() for page in pages))
    needed = (wanted.rounds + 1) * sum(sizes)
    texts, at = {}, random.randrange(programs["Zeus"].length(whole) - needed)
    for turn in range(wanted.rounds + 1):
        for size in sizes:
            texts[turn, size] = folder / f"{turn}-{size}.txt"
            programs["Zeus"].cut(whole, at, size, texts[turn, size])
            at += size

    speeds = {(name, size): [] for name in programs for size in sizes}
    writes = {name: [] for name in programs}
    names = list(programs)
    for turn in range(wanted.rounds + 1):
        for name in names[turn % len(names):] + names[:turn % len(names)]:
            for size in sizes:
                time.sleep(wanted.rest)
                pieces, took = programs[name].read(texts[turn, size])
                # The first round only wakes everyone up.
                if turn:
                    speeds[name, size].append((pieces, pieces / took))
            if turn:
                writes[name].append(programs[name].write(texts[turn, sizes[0]], 100))

    print("pieces  " + "".join(f"{name:>22}" for name in names))
    for size in sizes:
        row = ""
        for name in names:
            all_of = [speed for _, speed in speeds[name, size]]
            row += f"{statistics.median(all_of):8.0f} ({min(all_of):5.0f}-{max(all_of):5.0f})"
        print(f"{size:6}  {row}")
    print("writes  " + "".join(f"{statistics.median(w):8.1f} ({min(w):5.1f}-{max(w):5.1f})" for w in writes.values()))
    if wanted.json:
        pathlib.Path(wanted.json).write_text(json.dumps({"speeds": {f"{n} {s}": v for (n, s), v in speeds.items()}, "writes": writes}))


main()
