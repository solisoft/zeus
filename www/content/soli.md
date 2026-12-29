# Calling Zeus from Soli

> `Zeus.load` is not in a released version of Soli yet. Its details may still change.

`Zeus.load` opens a library built with `zeus build --lib`, and gives a class with one method for each exported function.

```soli
stats = Zeus.load("stats")          # native/libstats.so
samples = [2, 4, 4, 4, 5, 5, 7, 9]
out = [0.0, 0.0]
stats.summary(samples, out)
print(out)                          # [5.0, 2.0]
```

## Where the library goes

A bare name is looked up in the `native` folder of the application: `Zeus.load("stats")` opens `native/libstats.so`. Anything with a slash or a dot is a path, which has to stay inside the application.

```bash
zeus build native/stats.zs --lib
```

A library is loaded once for the whole server and is never unloaded. Restart the server after building it again.

Loading a library runs native code with the rights of the application. Never build the path from a request.

## What crosses

| Zeus | Soli gives | Soli receives |
|---|---|---|
| `Int` | an integer | an integer |
| `Float` | a float or an integer | a float |
| `Float32` | the same, rounded to 32 bits | a float |
| `Bool` | a boolean | a boolean |
| `Byte` | an integer from 0 to 255 | an integer |
| `String` | a string | a string |
| `Int[]`, `Bool[]` | an array | an array |
| `Float[]`, `Float32[]` | an array, or a [`Floats`](#floats) | an array |
| `Byte[]` | an array, or a string or `Bytes` that the function only reads | `Bytes` |

`Int8`, `Int16`, `Int32` and `Float16` do not cross: Soli has no array of them to give.

An array that a function returns is a new one, even when it returns one of its arguments. Structs, hashes, arrays of arrays and values that may be `nil` do not cross.

An argument of the wrong type is an error that names it, such as `` Stats.summary: `xs[1]` must be a Float, got string ``.

## Arrays are copied

A Soli array holds values of any type, and a Zeus array is a flat block of memory. So each call copies the arrays in, and copies back the ones the function may change. The compiler knows which: they are the ones with `"writes": true` in [the manifest](/docs/c#the-manifest).

Copying five million values in and out takes about 12 ms, and a call by itself 100 ns. So keep scratch arrays inside the function, and make one call over an array instead of one for each element.

### Floats

A `Floats` of Soli is a flat block of memory too. A function that takes a `Float[]` reads and writes it in place, so it is the type for numbers that stay between calls, such as samples or the weights of a model:

```soli
samples = Floats.new(5_000_000)      # as many zeros
Signal.filter(samples, 0.5)          # def filter(xs: Float[], by: Float)
print(samples[0], samples.length)
```

To change five million numbers, a call takes 1.3 ms with a `Floats` and 13 ms with an array. [The page of Soli](https://soli.solisoft.net/docs/language/zeus#floats) lists its methods.

To pass a lot of binary data, use a string or `Bytes`: neither is converted element by element. [Performance](/docs/performance#against-soli) compares both languages.

## When the function fails

An index out of bounds, a division by zero, an overflow or a `throw` becomes an error that Soli can catch. The arrays keep the values they had before the call. A `Floats` keeps what the function wrote before it failed.

```soli
try
  stats.summary(samples, [0.0])
catch e
  print(e)      # Stats.summary: index 1 is out of bounds (length 1) at native/stats.zs:17:7
end
```

A call that fails leaves nothing behind for the next one, even when memory runs out in the middle: the test suite makes each allocation of a call fail in turn, and uses the library again on the same thread.

## With data from outside

A function that reads what a visitor sent, such as a parser, cannot read or write outside its arrays: every index is checked, with `--wrap` too. Three limits are yours to set:

- Size. Zeus has no memory limit, so refuse a length that is too large before you allocate for it.
- Time. Nothing interrupts a call that takes too long.
- Depth. A recursion that goes too deep crashes the whole server, not only the request. Count the depth and stop with `throw`.

```zeus stops
def depth(text: String, at: Int, level: Int) -> Int
  throw "nested too deep" if level > 100
  return level if at == text.bytesize or text.byte(at) != 91

  depth(text, at + 1, level + 1)
end

let deep: Byte[] = Array.new(5000, 91)
print(depth(deep.to_s, 0, 0))
```

```error
error: nested too deep
  --> main.zs:2:3
```
