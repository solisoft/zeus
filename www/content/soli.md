# Calling Zeus from Soli

`Zeus.load` is in Soli 3.12 and later. It opens a library built with `zeus build --lib`, and gives a class with one method for each exported function.

```soli
stats = Zeus.load("stats")          # native/libstats.so
samples = [2, 4, 4, 4, 5, 5, 7, 9]
out = [0.0, 0.0]
stats.summary(samples, out)
print(out)                          # [5.0, 2.0]
```

## From marble to ink

<!-- demo engraving -->

Drag the yellow line across the portrait. On the right, Zeus draws an edge where neighbouring pixels differ and lays diagonal strokes across the shadows. Each of the 109,200 pixels reads the original picture, so they can all be drawn at once.

The browser and the server call the same [Zeus function](https://github.com/solisoft/zeus/blob/main/examples/engraving.zs). Here is the server side, from the root of the documentation site:

```bash
mkdir -p native
zeus build ../examples/engraving.zs --lib -o native/libengraving.so
```

```soli
plate = Zeus.load("engraving")
light = Bytes.from_base64(slurp("public/images/marble.b64"))
ink = plate.engrave(light, 420, false)
print(ink.length)  # 109200, one byte per pixel
```

<details class="demo-source"><summary>Zeus code · <code>examples/engraving.zs</code></summary>

```zeus from examples/engraving.zs
# A line of ink where the shade changes, and hatching in the shadows.
def _ink(light: Byte[], i: Int, width: Int) -> Byte
  x = i % width
  y = i / width
  left = [i - 1, i - x].max
  right = [i + 1, i - x + width - 1].min
  above = [i - width, x].max
  below = [i + width, light.length - width + x].min
  dx = (light[left].to_i - light[right].to_i).abs
  dy = (light[above].to_i - light[below].to_i).abs
  shade = light[i].to_i
  stroke = (x + y) % 6 * 42
  return 0 if shade < stroke or (shade < 80 and (x + width - y).abs % 6 == 0)
  [255 - (dx + dy) * 4, 0].max.to_byte
end

export def engrave(light: Byte[], width: Int, card: Bool) -> Byte[]
  assert(width > 0 and light.length % width == 0)
  let ink: Byte[] = Array.new(light.length, 0)
  if card
    gpu for i in 0...light.length
      ink[i] = _ink(light, i, width)
    end
  else
    for i in 0...light.length
      ink[i] = _ink(light, i, width)
    end
  end
  ink
end
```

</details>

The [browser](/docs/browser#the-graphics-card) calls `engrave(light, 420, false)` on one core and passes `true` for WebGPU when available. Each time covers one call, including array copies, excluding the network and drawing. The page checks every byte against WebAssembly before showing the other times. The server and your browser may run on different machines.

## Where the library goes

A bare name is looked up in the `native` folder of the application: `Zeus.load("stats")` opens `native/libstats.so`. Anything with a slash or a dot is a path, which has to stay inside the application.

```bash
zeus build native/stats.zs --lib
```

A library is loaded once for the whole server and is never unloaded. Restart the server after building it again.

With `soli serve --dev`, there is nothing to build or to restart. Soli compiles `native/stats.zs` when it needs it, and again when this file or one that it imports has changed. It needs `zeus` on the `PATH`.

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

Copying five million values in and out takes about 13 ms, and a call by itself 110 ns. So keep scratch arrays inside the function, and make one call over an array instead of one for each element.

### Floats

A `Floats` of Soli is a flat block of memory too. A function that takes a `Float[]` reads and writes it in place, so it is the type for numbers that stay between calls, such as samples or the weights of a model:

```soli
samples = Floats.new(5_000_000)      # as many zeros
Signal.filter(samples, 0.5)          # def filter(xs: Float[], by: Float)
print(samples[0], samples.length)
```

To change five million numbers, a call takes 1.4 ms with a `Floats` and 13 ms with an array. [The page of Soli](https://soli.solisoft.net/docs/language/zeus#floats) lists its methods.

To pass a lot of binary data, use a string or `Bytes`: neither is converted element by element. [Performance](/docs/performance#against-soli) compares both languages.

## Values that stay

A value made with [`keep`](/docs/language#what-a-library-keeps) lives as long as the server, for all its visitors and all its threads. The library opens a file or fills a table once, and the calls that follow use it:

```zeus
keep prices = read_prices("data/prices.csv")

def read_prices(path: String) -> Hash<String, Float>
  let all: Hash<String, Float> = {}
  for line in File.lines(path)
    fields = line.split(",")
    all[fields[0]] = float(fields[1])
  end
  all
end

export def price(name: String) -> Float
  prices.get(name, 0.0)
end
```

[`examples/chat`](https://github.com/solisoft/zeus/tree/main/examples/chat) is an application made this way: a page where you ask a question, and a [language model](/docs/model#in-a-web-page) whose answer you read while it is written.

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

A function that reads what a visitor sent, such as a parser, cannot read or write outside its arrays: every index is checked, with `--wrap` too. A recursion that goes too deep is an error like the others, which ends the request and not the server. Two limits are yours to set:

- Size. Zeus has no memory limit, so refuse a length that is too large before you allocate for it.
- Time. Nothing interrupts a call that takes too long.

On macOS, a recursion without end still stops a server in production: there Zeus does not find the end of the stack that Soli gives to a request. Count the depth and stop with `throw`, or start the server with `SOLI_COROUTINES=0`.
