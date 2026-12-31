# Cookbook

Each recipe runs as a standalone program with `zeus run`. For a project that builds on one example, follow the [CSV tutorial](/docs/tutorial).

## Count repeated words

Use a hash for counts. A missing key starts at zero.

```zeus run
let counts: Hash<String, Int> = {}
for word in "rain sun rain".split(" ")
  counts[word] = counts.get(word, 0) + 1
end
print(counts["rain"])
```

```output
2
```

[Hash operations](/docs/arrays#hashes) · [Working with strings](/docs/texts#strings)

## Keep the largest values

`sort` returns a copy. Reverse the order and take the first three elements. This sorts the entire input, even if you only need a few values.

```zeus run
scores = [14, 89, 42, 17, 91]
print(scores.sort.reverse.take(3))
print(scores[0])
```

```output
[91, 89, 42]
14
```

[Change the input](/docs/playground#highest-scores) · [Array.sort](/docs/api#array-sort)

## Count the bytes in an image

For an 8-bit grayscale image, each byte is a brightness between 0 and 255. Count the darkest and lightest pixels.

```zeus run
let pixels: Byte[] = [0, 80, 255, 0, 255, 0]
counts = Array.new(256, 0)
for pixel in pixels
  counts[pixel] += 1
end
print(counts[0], counts[255])
```

```output
3 2
```

Two pixels can update the same counter. To distribute work across cores, use a separate histogram per chunk and merge them afterwards. [Concurrent writes](/docs/errors#e0214) · [Calling this loop from Ruby](/docs/ruby#counting-bytes)

## Read typed JSON

Choose the result type before parsing. A malformed field raises an error at the conversion boundary.

```zeus run
struct Order
  cents: Int
end

let order: Order = JSON.parse("{\"cents\":450}")
print(order.cents)
```

```output
450
```

[JSON and optional fields](/docs/texts#json) · [Catching failures](/docs/tests#errors)
