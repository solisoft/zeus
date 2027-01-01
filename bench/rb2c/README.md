# Zeus and rb2c

[rb2c](https://github.com/thadeu/rb2c) finds the methods of a Ruby program that only calculate, and compiles them to C. One changes nothing in the Ruby. Zeus is a language with types, and a Ruby program [loads its library](https://zeus.solisoft.net/docs/ruby). `run.py` measures both on the programs of rb2c's own benchmark.

```sh
git clone https://github.com/thadeu/rb2c
python3 bench/rb2c/run.py --rb2c rb2c
```

The Ruby, the Rust and the Go are those of rb2c, as they are. `work.zs` is the same calculations in Zeus, and `from_ruby.rb` calls them from the same Ruby program. Every round prints its answer, and the script stops when two differ.

## Results

Milliseconds, the best round of five passes (`--passes 5`), where the programs take turns. Less is better.

| | Ruby | YJIT | rb2c | Zeus from Ruby | Rust | Go | Zeus |
|---|---:|---:|---:|---:|---:|---:|---:|
| `primes` | 1837 | 360 | 89.3 | 80.8 | 75.6 | 86.8 | 76.4 |
| `mandel` | 1109 | 758 | 19.1 | 19.1 | 18.6 | 19.0 | 18.8 |
| `fib` | 64.2 | 11.0 | 12.9 | 2.52 | 2.33 | 4.31 | 2.67 |
| `loudness` | 35.2 | 31.1 | 3.01 | 17.2 | 0.69 | 0.70 | 0.70 |
| `bytes` | 253 | 82.8 | 5.42 | 3.66 | 2.50 | 3.01 | 2.84 |
| `report` | 15.8 | 9.29 | 7.70 | 2.16 | | | 1.52 |

January 1, 2027, on x86-64 with 16 cores: Ruby 4.0.10, rb2c 0.1.2 (`f3fffe7`) as an extension with YJIT, Rust 1.99.1, Go 1.27.5, and the source after Zeus 1.4.0, without `--native`. Another program trained models on most of the cores at the same time, with a low priority, so a quiet machine is faster. Two numbers that are close can change places from one run to the next. `loudness` was measured again when the machine had less to do, after the binding had become faster: compare it only with its own line.

## What is behind the numbers

- **`loudness` from Ruby is mostly a copy.** The call hands over a million floats, and the binding converts and checks them with `pack` and `unpack`, which takes all but 0.7 ms. rb2c reads the array of Ruby where it is, and is faster here. Calling a library is for work that is larger than its data.
- rb2c adds the floats of `loudness` as Ruby does, with a correction that keeps more digits. Rust, Go and Zeus only add them.
- `fib` takes about the same time with rb2c and with YJIT: the medians are 13.6 and 15.4 ms. The authors of rb2c say that each call looks at the stack.
- `report` is JSON, a hash and strings. rb2c leaves it in Ruby, and its authors say so. Rust and Go have no version of it there.
- When an `Int` is too large, rb2c runs the Ruby method again, which has numbers of any size. Zeus stops with an error.
