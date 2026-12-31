# Calling Zeus from Python

A library built with `zeus build --lib` can be called from Python. One module does it, with nothing but the standard library: [`python/zeus.py`](https://github.com/solisoft/zeus/blob/main/python/zeus.py). It needs Python 3.10 or later.

From the repository root on Linux, activate a Python virtual environment and build the statistics example. Run the Python snippet from the same directory.

```bash
zeus build examples/stats.zs --lib -o libstats.so
python3 -m pip install ./python
```

```python
import zeus
from array import array

stats = zeus.load("libstats.so")
samples = array("d", [2, 4, 4, 4, 5, 5, 7, 9])
out = array("d", [0, 0])
stats.summary(samples, out)
print(list(out))
```

```output
[5.0, 2.0]
```

The library lists its functions and their types, so there is nothing to declare. `stats` has one method for each exported function.

Loading a library runs native code. Never build the path from a request.

## What crosses

| Zeus | Python gives | Python receives |
|---|---|---|
| `Int` | an `int` | an `int` |
| `Float`, `Float32` | a `float` or an `int` | a `float` |
| `Bool` | a `bool` | a `bool` |
| `Byte`, `Int8`, `Int16`, `Int32` | an `int` that fits | an `int` |
| `String` | a `str` | a `str` |
| `Float[]` | `array("d")` or a NumPy array of `float64` | an `array("d")` |
| `Float32[]` | `array("f")` or a NumPy array of `float32` | an `array("f")` |
| `Int[]` | `array("q")` or a NumPy array of `int64` | an `array("q")` |
| `Int32[]`, `Int16[]`, `Int8[]` | `array("i")`, `array("h")`, `array("b")`, or a NumPy array | the same `array` |
| `Byte[]` | `bytes`, `bytearray` or `array("B")` | `bytes` |
| `Bool[]` | a NumPy array of `bool` | a list of `bool` |

An argument of the wrong type is a `TypeError` that names it.

## Arrays are lent

Zeus works in the memory of the Python array, so a large one costs nothing to pass, and what the function writes is there after the call. A slice with a step is refused, because its items are not side by side.

A list is copied, so it is accepted only where the function does not write.

An array that a function returns is copied too. `numpy.frombuffer(result)` makes a NumPy array of it without another copy.

A call by itself takes about 2 µs. Make one call over an array instead of one for each element.

## When the function fails

An index out of bounds, a division by zero, an overflow or a `throw` raises `zeus.Error`. What the function had already written in the arrays stays.

```python
import zeus
from array import array

stats = zeus.load("libstats.so")
try:
    stats.summary([1.0], array("d", [0]))
except zeus.Error as e:
    print(e)
```

```output
stats.summary: index 1 is out of bounds (length 1) at examples/stats.zs:17:7
```

## Threads

Python's lock is released during a call, so other threads go on, and two calls can run at the same time. Do not let one write an array that the other uses.

Calls that use what the library [keeps](/docs/memory#what-a-library-keeps) take turns by themselves. After `os.fork`, the new process has its own copy of it.

## An example: comparing two texts

Python's `difflib` compares two sequences in pure Python, and its time grows with the square of their length. [`examples/diff.zs`](https://github.com/solisoft/zeus/blob/main/examples/diff.zs) does the same search and finds the same runs, which the test suite checks against `difflib`.

| Text, compared word by word | `difflib` | Zeus, called from Python |
|---|---|---|
| 300 words | 22 ms | 0.5 ms |
| 1,500 words | 421 ms | 10 ms |
| 3,000 words | 2,601 ms | 49 ms |

The texts use 400 different words and a tenth of them differ, spaces are compared too, and the times for Zeus include numbering the words in Python.

It pays for loops like this one, which Python runs itself. NumPy is already compiled: do not expect the same from what it does in one call.
