# Calling Zeus from JavaScript

`zeus build --wasm` compiles the exported functions of a file to WebAssembly, for a page or for Node. The same function can then run in the browser and, through [Soli](/docs/soli), on the server.

<!-- demo water -->

Move over the picture, or touch it. Zeus computes the height of 436,800 points and the colour of as many pixels, 60 times a second, on one core: [`examples/ripples.zs`](https://github.com/solisoft/zeus/blob/main/examples/ripples.zs) makes 5 KB of WebAssembly. JavaScript runs [the same loops](/js/plain/ripples.js), and the time is that of one frame. Explore [more demos](/docs/demos) or try the [playground](/docs/playground).

```zeus in stats.zs
export def mean(xs: Float[]) -> Float
  assert(xs.length > 0)
  xs.sum / xs.length
end

export def scale(xs: Float[], by: Float)
  for i in 0...xs.length
    xs[i] = xs[i] * by
  end
end

export def stars(count: Int) -> String
  text = ""
  for i in 0...count
    text = text + "★"
  end
  text
end
```

```bash
zeus build stats.zs --wasm      # stats.wasm, and stats.js that loads it
```

`stats.js` is a module with one function for each exported one:

```javascript
import { mean, scale, stars } from "./stats.js";

console.log(mean([2, 4, 9]));
console.log(stars(3));

const xs = new Float64Array([1, 2]);
scale(xs, 1.5);
console.log(xs.join(" "));
```

```output
5
★★★
1.5 3
```

Put the two files side by side, in `public/js` for a Soli application, and import `stats.js` from a `<script type="module">`. Nothing else is needed, not even a build step.

In a Vite project served at the site root, put both files in `public/js/` and load the module with `await import("/js/stats.js")` from a module script in the page. Verify that `/js/stats.wasm` returns the binary after deployment.

A version in the address goes on to the other file: `import("/js/stats.js?v=2")` loads `stats.wasm?v=2`, so a cache cannot give a new one with an old one. A page that sends a `Content-Security-Policy` needs `'wasm-unsafe-eval'` in its `script-src`.

A file of 50 lines builds in 0.16 s, and one of 10,000 lines in 2. clang does all the work, so there is no other tool to install. On macOS the clang of Xcode cannot do it: `brew install llvm`, and put its folder first in the `PATH`.

## What crosses

| Zeus | JavaScript gives | JavaScript receives |
|---|---|---|
| `Int` | a whole number or a `BigInt` | a number, or a `BigInt` beyond 2<sup>53</sup>, where a number would not be exact |
| `Float`, `Float32` | a number | a number |
| `Bool` | `true` or `false` | `true` or `false` |
| `Byte`, `Int8`, `Int16`, `Int32` | a whole number that fits | a number |
| `String` | a string | a string |
| `Float[]` | a `Float64Array` or an array of numbers | a `Float64Array` |
| `Float32[]` | a `Float32Array` or an array of numbers | a `Float32Array` |
| `Int[]` | a `BigInt64Array` or an array of whole numbers | a `BigInt64Array` |
| `Int32[]`, `Int16[]`, `Int8[]` | an `Int32Array`, `Int16Array` or `Int8Array`, or an array of numbers | the same typed array |
| `Byte[]` | a `Uint8Array`, a `Uint8ClampedArray` or an array of numbers | a `Uint8Array` |
| `Bool[]` | a `Uint8Array` or an array of booleans | an array of booleans |

An argument of the wrong type is a `TypeError` that names it, and a number that does not fit is a `RangeError`. The comments in `stats.js` give these types to an editor.

WebAssembly has a memory of its own, so arrays are copied on the way in, and again on the way out when the function writes in them. Copying 8 MB takes 0.2 ms.

An array that the function writes has to be a typed one: an ordinary array would be left as it was, so it is refused.

### What a call costs

A call takes about 20 ns, and 40 with a short array. So a function can be worth it from a hundred numbers or so. Here is the sum of an array of floats, in nanoseconds:

| Numbers | JavaScript | Zeus |
|---:|---:|---:|
| 1 | 5 | 44 |
| 16 | 14 | 59 |
| 128 | 75 | 75 |
| 1,024 | 630 | 170 |
| 16,384 | 10,100 | 2,900 |

What the loop does counts more than its length. Zeus adds several floats at once, and an engine of JavaScript does not. Both take 1.5 ms for the gravity between 1,024 points, which is square roots and divisions. On whole numbers, Zeus checks 64 bits where the engine often has 32 to look at: the longest Collatz sequence below 1,024 takes 56 µs in Zeus, and 42 in JavaScript.

Give typed arrays. An ordinary array of 1,024 numbers takes 1.4 µs to cross, because each one is checked, and a `Float64Array` takes 0.1.

These are medians in Node 26.7 on an AMD Ryzen 7 255, with the compiler that comes after Zeus 1.4.1. To repeat them:

```bash
zeus build bench/crossing.zs --wasm -o crossing.js && cp crossing.js crossing.mjs
node bench/crossing.mjs crossing.mjs
```

## Pixels of a canvas

A canvas gives its pixels as bytes, which is what a loop over `Byte[]` wants. [`examples/pixels.zs`](https://github.com/solisoft/zeus/blob/main/examples/pixels.zs) has a `blur` for them:

```text
import { blur } from "./pixels.js";

const image = context.getImageData(0, 0, canvas.width, canvas.height);
blur(image.data, image.width, 8);
context.putImageData(image, 0, 0);
```

## When the function fails

An index out of bounds, a division by zero, an overflow or a `throw` gives a `zeus.Error`, with the place in the source. `zeus` is the default export of the module.

```javascript
import zeus, { mean } from "./stats.js";

try {
  mean([]);
} catch (e) {
  if (!(e instanceof zeus.Error)) throw e;
  console.log(e.message);
  console.log(e.file, e.line, e.column);
}
console.log(mean([1, 2]));
```

```output
assertion failed at stats.zs:2:3
stats.zs 2 3
1.5
```

The memory of the call is given back, and the next call works. A function that calls itself without end throws one too, without a line: the browser is what stops it. An array that a function had begun to write is left as it was.

## Printing, and the rest of the file

`print` goes to the console. To send it elsewhere, replace `zeus.print`, which receives one line or more. `zeus.run()` runs what the file has outside its functions, if it has something: that is how a whole program runs in a page.

```zeus in hello.zs
export def greet(name: String)
  print("hello", name)
end

greet("world")
```

```javascript
import zeus, { greet } from "./hello.js";

const lines = [];
zeus.print = (text) => lines.push(text);
zeus.run();
greet("page");
console.log(lines.join(", "));
```

```output
hello world, hello page
```

## Several cores

[`parallel for`](/docs/cores) shares its turns between the cores in a page too. A browser allows it when no other site can be in the process of the page, and the server says so with two headers:

```text
Cross-Origin-Opener-Policy: same-origin
Cross-Origin-Embedder-Policy: require-corp
```

A Soli application gives them to `render`:

```soli
# GET /sky
def show
  render("sky/show", {}, {
    "headers": {
      "Cross-Origin-Opener-Policy": "same-origin",
      "Cross-Origin-Embedder-Policy": "require-corp"
    }
  })
end
```

Give them to all the pages that link to this one: Soli swaps the body when a link is followed, so the page that was opened first decides. With them, an image or a script from another site loads only if that site allows it.

Without the headers the loops run on one core, with the same answers and the same errors. Node needs none.

[The storm](/docs/demos#a-storm-on-every-core), 840 by 520 pixels, one frame, on 8 cores:

| Threads | Time |
|---:|---:|
| 1 | 50 ms |
| 2 | 25 ms |
| 4 | 13 ms |
| 8 | 7 ms |
| JavaScript, on one | 61 ms |

The threads are workers, which the module starts by itself with the first loops that are worth it: 4 ms of work in all. They come some hundredths of a second later, and a browser waits for your script to end before it starts them. So a page that computes only once asks for them first. `zeus.cores` is a promise, kept when they are there:

```zeus in squares.zs
export def squares(n: Int) -> Int[]
  out = Array.new(n, 0)
  parallel for i in 0...n
    out[i] = i * i
  end
  out
end
```

```javascript
import zeus, { squares } from "./squares.js";

const cores = await zeus.cores;
console.log(cores >= 1, squares(4).join(" "));
```

```output
true 0 1 4 9
```

Only a module with a `parallel for` has it. In Node, `ZEUS_THREADS` sets the number. A page that sends a `Content-Security-Policy` needs `blob:` in its `worker-src`, or the loops stay on one core.

## The graphics card

[`gpu for`](/docs/graphics-card) runs on the graphics card in a page, through WebGPU. The page needs the two headers of [several cores](#several-cores), and `blob:` in the `worker-src` of its `Content-Security-Policy` if it has one. Without the headers, without a card or in Node, the loops run on the cores, with the same answers.

Your functions stay plain functions: they return when the card has finished. The module has a worker that talks to the card, and the page waits for it.

The card takes some tenths of a second to be ready, as it translates the loops for itself. Until then they run on the cores. `zeus.card` is a promise, kept with `true` when it is ready, and with `false` when there is none:

```zeus in waves.zs
export def waves(n: Int, time: Float32) -> Float32[]
  let out: Float32[] = Array.new(n, 0)
  gpu for i in 0...n
    out[i] = Math.sin(i.to_f32 / 10 + time)
  end
  out
end
```

```javascript
import zeus, { waves } from "./waves.js";

const card = await zeus.card;
console.log(typeof card, waves(1000, 0)[0]);
```

```output
boolean 0
```

`zeus.on_card` says what became of the loops: `{ ran: 12, given_back: 1 }`. The card gives a loop back when a number needs more than 32 bits, when a turn fails, or when it is too small for the arrays. A loop that comes back each time is sent there less and less: `parallel for` suits it better.

An array that JavaScript gives to a function goes to the card and returns at each call. To do several steps, make one call that has the loop on the steps: [the arrays stay there](/docs/graphics-card) between them.

Chrome and Edge have WebGPU since version 113 on Windows and macOS, Safari since 26, and Firefox on Windows since 141. On Linux, Chrome has it since 144 with an Intel processor and 147 with an NVIDIA card. For the others it is behind a setting, `chrome://flags/#enable-unsafe-webgpu`.

## What is different there

- `Math.sin`, `x.pow(y)` and the others call those of JavaScript. The last digit of their answers can differ from the one of the C library.
- `extern def` reaches the mathematical functions of C that JavaScript has too, such as `expm1` or `fmod`. Another function of C is refused when you build.
- There are no files, no input, no arguments and no environment. The build refuses a program that uses them, and says where: let JavaScript read, and give the text to a function.
- A program has 4 GB of memory at most.
- `-g` keeps the names of the functions, for the profiler of the browser. The debugger does not know the lines.

The module uses vector instructions, which every browser has had since 2023.

## How fast it is

Milliseconds, best of 5 runs, in Node 26. `bench/web.sh` repeats them.

| Program | WebAssembly | with `--wrap` | JavaScript | Compiled for the processor |
|---|---|---|---|---|
| `fib`, calls | 152 | | 729 | 199 |
| `sieve`, a large array of booleans | 253 | 239 | 297 | 243 |
| `nbody`, floats in structs | 276 | 276 | 371 | 280 |
| `words`, small texts | 286 | 251 | 668 | 194 |
| `dot`, sums of whole numbers | 456 | 122 | 1,349 | 142 |
| `blur`, an image of 1920 by 1080 | 49 | 42 | 73 | 33 |

WebAssembly has no instruction that says that a sum overflowed, so the check costs more there than on a processor: that is what `dot` shows. The compiler removes the check where the bounds of a loop show that the number fits. `--wrap` leaves the checks out, for a function that you have tested without it.

### The first call

These are the times once the program is warm. Node and Chrome compile a function quickly when it is first called, then better while it runs, but a call that has begun ends in the first code. So a function that is called once, with a long loop in it, can take nearly twice as long. The one that the loop calls is replaced on the way. When a page computes only once, put what is inside its longest loop in a function that has a loop itself: one row of an image, for example.
