# Demos

Zeus computes each picture here, in your browser, from a program compiled [to WebAssembly](/docs/browser). Choose JavaScript to run the same loops there. The time beside each name is measured on your machine.

For a comparison with native code running on the server, try [From marble to ink](/docs/soli#from-marble-to-ink).

## A temple in the sun

<!-- demo temple -->

Move over the picture: the sun goes there. There is no model of this temple and no image of its stone. A function says how far a point is from the marble, and rays of light follow it: from your eye to the stone, then from there to the sun, to know what is in the shade. A second pass sends three more rays where an edge shows.

The loop is `gpu for row in 0...height`, so [your graphics card](/docs/browser#the-graphics-card) computes the pixels, thousands at a time. Without one, all the cores do it with the same program. JavaScript has one core, and needs about a second for each picture.

[`examples/temple.zs`](https://github.com/solisoft/zeus/blob/main/examples/temple.zs), and [the same in JavaScript](/js/plain/temple.js).

## A network that learns

<!-- demo network -->

A small neural network learns the picture while you watch. It gets the place of a pixel and answers its colour, compares with the right one for 256 pixels at each step, and corrects its 8,515 weights. After a second it knows the face, and after 12,000 steps it stops.

This is where Zeus gains the most, five times or more. Nearly all the work is `output[row + o] + value * net[weights + o]`: Zeus [checks these indexes once](/docs/internals#how-an-index-is-checked) for the whole loop, and then computes four numbers at a time. JavaScript computes them one by one.

[`examples/network.zs`](https://github.com/solisoft/zeus/blob/main/examples/network.zs) is the whole program, with nothing from a library. [The same in JavaScript](/js/plain/network.js).

## A storm on every core

<!-- demo storm -->

Touch the sky: lightning falls there. Each frame computes the colour of 436,800 pixels, and each pixel reads 18 layers of noise to know how thick the cloud is, and which side of it the moon lights.

This is one loop, `parallel for row in 0...height`, and Zeus gives its rows to [all the cores of your machine](/docs/browser#several-cores). JavaScript computes the same pixels, to the last bit, on one: sharing them would be another program.

[`examples/storm.zs`](https://github.com/solisoft/zeus/blob/main/examples/storm.zs), and [the same in JavaScript](/js/plain/storm.js).

## A model that writes

<!-- demo scribe -->

A language model of 1.9 million weights writes pages for this site, one character at a time. It learned from the real ones and from nothing else, so it has our words and no idea of what they mean. On the right are the characters that it hesitates between.

Its weights are [`Int8`](/docs/language#compact-numbers), so the file takes 1.9 MB in place of 7.5, and Zeus writes at least four times as fast as JavaScript. [A language model](/docs/model) tells how it learned, on a computer, in 8 minutes.

[`examples/writer/scribe.zs`](https://github.com/solisoft/zeus/blob/main/examples/writer/scribe.zs), and [the same in JavaScript](/js/plain/scribe.js).

## Marble dust

<!-- demo dust -->

Move over the face. Each of the 150,000 grains has a home in it, and a spring that brings it back. Moving them is three times as fast in Zeus. Drawing them takes most of the time and is about the same in both, because grains fall on pixels in any order.

[`examples/dust.zs`](https://github.com/solisoft/zeus/blob/main/examples/dust.zs), and [the same in JavaScript](/js/plain/dust.js).

## Water

<!-- demo water -->

Move over the picture, or touch it. Each frame computes the height of 436,800 points, then the colour of as many pixels, seen through the slope of the water.

[`examples/ripples.zs`](https://github.com/solisoft/zeus/blob/main/examples/ripples.zs), and [the same in JavaScript](/js/plain/ripples.js).

## How they are made

One command builds each of them, in about 0.2 s:

```bash
zeus build examples/network.zs --wasm    # network.wasm, 16 KB, and network.js
```

The page imports `network.js` and calls its functions with ordinary arrays. The scripts that do it are [short](/js/demos/network.js), and nothing in them is made for Zeus: they call the JavaScript programs in the same way.
