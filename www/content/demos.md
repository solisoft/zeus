# Demos

Zeus computes each picture here, in your browser, from a program compiled [to WebAssembly](/docs/browser). Choose JavaScript to run the same loops there. The time beside each name is measured on your machine.

**Compare with Soli** replays a fixed scene once here and once on the server. It times the Zeus call on each machine, including setup inside the function and array copies. Network time and display are excluded. This is separate from the live animation. The [comparison code](/js/compare.js) checks the results before showing both times.

Try the [Soli workshop](/docs/workshop) for seven more examples with editable inputs, or drag the line across [From marble to ink](/docs/soli#from-marble-to-ink).

The Soli examples below run from the `www` folder after you [build the libraries](/docs/workshop#run-it-locally). Each `sample()` starts from the same input every time.

## A temple in the sun

<!-- demo temple -->

Move over the picture: the sun goes there. There is no model of this temple and no image of its stone. A function says how far a point is from the marble, and rays of light follow it: from your eye to the stone, then from there to the sun, to know what is in the shade. A second pass sends three more rays where an edge shows.

The loop is `gpu for row in 0...height`, so [your graphics card](/docs/browser#the-graphics-card) computes the pixels, thousands at a time. Without one, all the cores do it with the same program. JavaScript has one core, and needs about a second for each picture.

[`examples/temple.zs`](https://github.com/solisoft/zeus/blob/main/examples/temple.zs), and [the same in JavaScript](/js/plain/temple.js).

```soli
lib = Zeus.load("temple")
pixels = lib.sample()
print(pixels.length)  # 21600 for 90 × 60 pixels with four bytes each
```

<details class="demo-source"><summary>Zeus code · <code>examples/temple.zs</code></summary>

```zeus from examples/temple.zs
export def sample() -> Byte[]
  let pixels: Byte[] = Array.new(90 * 60 * 4, 0)
  draw(pixels, 90, 0.6, 0.8, 0.45, 0.3)
  pixels
end
```

</details>

## A network that learns

<!-- demo network -->

A small neural network learns the picture while you watch. It gets the place of a pixel and answers its colour, compares with the right one for 256 pixels at each step, and corrects its 8,515 weights. After a second it knows the face, and after 12,000 steps it stops.

This is where Zeus gains the most, five times or more. Nearly all the work is `output[row + o] + value * net[weights + o]`: Zeus [checks these indexes once](/docs/internals#how-an-index-is-checked) for the whole loop, and then computes four numbers at a time. JavaScript computes them one by one.

[`examples/network.zs`](https://github.com/solisoft/zeus/blob/main/examples/network.zs) is the whole program, with nothing from a library. [The same in JavaScript](/js/plain/network.js).

```soli
lib = Zeus.load("network")
pixels = lib.sample()
print(pixels.length)  # 960 for 20 × 12 pixels after ten training steps
```

<details class="demo-source"><summary>Zeus code · <code>examples/network.zs</code></summary>

```zeus from examples/network.zs
export def sample() -> Byte[]
  waves = places(20, 12)
  net = fresh(5)
  let slope: Float32[] = Array.new(WEIGHTS, 0)
  let spread: Float32[] = Array.new(WEIGHTS, 0)
  let picture: Byte[] = Array.new(20 * 12 * 4, 0)
  for i in 0...picture.length
    picture[i] = (i % 80 * 3).to_byte
  end
  learn(net, slope, spread, waves, picture, 0, 10)
  paint(net, waves, picture, 0, 240)
  picture
end
```

</details>

## A storm on every core

<!-- demo storm -->

Touch the sky: lightning falls there. Each frame computes the colour of 436,800 pixels, and each pixel reads 18 layers of noise to know how thick the cloud is, and which side of it the moon lights.

This is one loop, `parallel for row in 0...height`, and Zeus gives its rows to [all the cores of your machine](/docs/browser#several-cores). JavaScript computes the same pixels, to the last bit, on one: sharing them would be another program.

[`examples/storm.zs`](https://github.com/solisoft/zeus/blob/main/examples/storm.zs), and [the same in JavaScript](/js/plain/storm.js).

```soli
lib = Zeus.load("storm")
pixels = lib.sample()
print(pixels.length)  # 21600 for 90 × 60 pixels at a fixed instant
```

<details class="demo-source"><summary>Zeus code · <code>examples/storm.zs</code></summary>

```zeus from examples/storm.zs
export def sample() -> Byte[]
  let table: Float[] = Array.new(SIDE * SIDE, 0)
  for i in 0...table.length
    table[i] = (i * 7919 % 9973).to_f / 9973.0
  end
  let pixels: Byte[] = Array.new(90 * 60 * 4, 0)
  sky(pixels, 90, table, 7.5, 40, 12, 1.5)
  pixels
end
```

</details>

## A model that writes

<!-- demo scribe -->

A language model of 1.9 million weights writes pages for this site, one character at a time. It learned from the real ones and from nothing else, so it has our words and no idea of what they mean. On the right are the characters that it hesitates between.

Its weights are [`Int8`](/docs/language#compact-numbers), so the file takes 1.9 MB in place of 7.5, and Zeus writes at least four times as fast as JavaScript. [A language model](/docs/model) tells how it learned, on a computer, in 8 minutes.

[`examples/writer/scribe.zs`](https://github.com/solisoft/zeus/blob/main/examples/writer/scribe.zs), and [the same in JavaScript](/js/plain/scribe.js).

```soli
lib = Zeus.load("letter")
chances = lib.sample()
print(chances.length)  # 128 for one probability per character after reading #
```

<details class="demo-source"><summary>Zeus code · <code>examples/writer/letter.zs</code></summary>

```zeus from examples/writer/letter.zs
import "predict.zs"

keep model_bytes = File.read("public/js/zeus/scribe.bin").bytes
keep weights = Int8.from_bytes(model_bytes.slice(0, 1867776))
keep scales = Float32.from_bytes(model_bytes.slice(1867776, model_bytes.length))

export def sample() -> Float32[]
  predict(weights, scales)
end
```

</details>

The [shared prediction function](https://github.com/solisoft/zeus/blob/main/examples/writer/predict.zs) keeps the signed eight-bit weights inside Zeus. Soli receives the 128 probabilities.

## Marble dust

<!-- demo dust -->

Move over the face. Each of the 150,000 grains has a home in it, and a spring that brings it back. Moving them is three times as fast in Zeus. Drawing them takes most of the time and is about the same in both, because grains fall on pixels in any order.

[`examples/dust.zs`](https://github.com/solisoft/zeus/blob/main/examples/dust.zs), and [the same in JavaScript](/js/plain/dust.js).

```soli
lib = Zeus.load("dust")
pixels = lib.sample()
print(pixels.length)  # 436800 for 420 × 260 pixels after moving 150,000 grains
```

<details class="demo-source"><summary>Zeus code · <code>examples/dust.zs</code></summary>

```zeus from examples/dust.zs
export def sample() -> Byte[]
  n = 150000
  let x: Float32[] = Array.new(n, 0)
  let y: Float32[] = Array.new(n, 0)
  let vx: Float32[] = Array.new(n, 0)
  let vy: Float32[] = Array.new(n, 0)
  let home_x: Float32[] = Array.new(n, 0)
  let home_y: Float32[] = Array.new(n, 0)
  for i in 0...n
    x[i] = (i * 7919 % 9973).to_f32 / 9973 * 420
    y[i] = (i * 3571 % 9967).to_f32 / 9967 * 260
    home_x[i] = x[i]
    home_y[i] = y[i]
  end
  move(x, y, vx, vy, home_x, home_y, 210, 130, 30000)
  let light: Float32[] = Array.new(420 * 260, 0)
  let pixels: Byte[] = Array.new(420 * 260 * 4, 0)
  draw(x, y, light, pixels, 420)
  pixels
end
```

</details>

## Water

<!-- demo water -->

Move over the picture, or touch it. Each frame computes the height of 436,800 points, then the colour of as many pixels, seen through the slope of the water.

[`examples/ripples.zs`](https://github.com/solisoft/zeus/blob/main/examples/ripples.zs), and [the same in JavaScript](/js/plain/ripples.js).

```soli
lib = Zeus.load("ripples")
pixels = lib.sample()
print(pixels.length)  # 21600 for 90 × 60 pixels after twenty steps
```

<details class="demo-source"><summary>Zeus code · <code>examples/ripples.zs</code></summary>

```zeus from examples/ripples.zs
export def sample() -> Byte[]
  let a: Float32[] = Array.new(5400, 0)
  let b: Float32[] = Array.new(5400, 0)
  let picture: Byte[] = Array.new(21600, 0)
  let pixels: Byte[] = Array.new(21600, 0)
  for i in 0...picture.length
    picture[i] = (i * 13 % 251).to_byte
  end
  a[2745] = 300
  for i in 0...10
    move(a, b, 90)
    move(b, a, 90)
  end
  draw(a, picture, pixels, 90)
  pixels
end
```

</details>

## How they are made

One command builds each of them, in about 0.2 s:

```bash
zeus build examples/network.zs --wasm    # network.wasm, 16 KB, and network.js
```

The page imports `network.js` and calls its functions with ordinary arrays. The scripts that do it are [short](/js/demos/network.js), and nothing in them is made for Zeus: they call the JavaScript programs in the same way.
