# An island and its rain

Press on the island and hold: lightning strikes there, and the land rises. Then watch the rain carve it.

<!-- demo island -->

Nobody drew these valleys. A drop starts anywhere and runs down the slope. Where it is fast it takes some earth, where it slows down it leaves it, and what reaches the sea becomes a beach. A few hundred thousand drops later there are ridges, gullies and rivers.

Zeus computes all of it in your browser, for each picture: about a thousand drops, the shadow of each square of land, then the 436,800 pixels, with the island upside down in the water. The drops fall one after the other, since each one runs on the land that the last one left. The pixels are shared between [all the cores of your machine](/docs/browser#several-cores).

```zeus from examples/island.zs
      # Downhill, and a little in the direction it had.
      goes_x = goes_x * 0.06 - ((b - a) * (1.0 - v) + (d - c) * v) * 0.94
      goes_y = goes_y * 0.06 - ((c - a) * (1.0 - u) + (d - b) * u) * 0.94
```

[`examples/island.zs`](https://github.com/solisoft/zeus/blob/main/examples/island.zs) is the whole program.

## What a quarter of a second does

<!-- demo rain -->

It is the same island twice, after the same quarter of a second on the server of this site. On the left the rain is [written in Soli](https://github.com/solisoft/zeus/blob/main/www/app/services/rain.sl). On the right Soli calls the rain above, which is the same line for line. Both use one core. Drag the yellow line to go from one to the other.

The server measures this once, and sends only how many drops fell. Your browser then lets as many fall on each side to draw them.

From Soli, the island is two calls:

```soli
island = Zeus.load("island")
land = Floats.new(400 * 400)
wet = Floats.new(400 * 400)
island.rise(land, 400, 8)
island.rain(land, wet, 400, 100_000, 1)
```

[`Floats`](/docs/soli#floats) keeps the numbers from one call to the next. An application that has a loop like this one moves that loop to Zeus, and the rest stays in Soli.
