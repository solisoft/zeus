# Calling Zeus from Soli

`Zeus.load` is in Soli 3.12 and later. It opens a library built with `zeus build --lib`, and gives a class with one method for each exported function.

From the Zeus repository root on Linux, build the library in the directory Soli searches. Run the Soli example from that same directory level.

```bash
mkdir -p native
zeus build examples/stats.zs --lib -o native/libstats.so
```

```soli
stats = Zeus.load("stats")          # native/libstats.so
samples = [2, 4, 4, 4, 5, 5, 7, 9]
out = [0.0, 0.0]
stats.summary(samples, out)
print(out)                          # [5.0, 2.0]
```

## HTTP and Zeus

Soli owns the HTTP connection. For an incoming POST, a Soli controller can read `req["json"]["prices"]`, pass the array to a Zeus function and return the result with `render_json`. See the [price analysis server](https://github.com/solisoft/zeus/tree/main/bench/http/soli) and its [measurements](/docs/benchmarks#http-api).

For an outgoing request, use Soli's HTTP client. Suppose a service returns `{"prices":[120,240,90]}`. With the statistics library above, this prints 150. Replace the example URL with your endpoint.

```soli
data = HTTP.get_json("https://example.org/prices.json")
stats = Zeus.load("stats")
out = [0.0, 0.0]
stats.summary(data["prices"], out)
print(out[0])
```

Zeus has no built-in HTTP client or direct callback into Soli. If the calculation determines which data to fetch next, return an identifier to Soli, fetch the data there, then call Zeus again. Keep the service URL in the host application.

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

Copying five million values in and out takes about 13 ms. A call by itself takes 85 ns with Soli 3.13.0, and 50 ns with the version that comes after, as much as one of an empty Soli function. So keep scratch arrays inside the function, and make one call over an array instead of one for each element.

### Floats

A `Floats` of Soli is a flat block of memory too. A function that takes a `Float[]` reads and writes it in place, so it is the type for numbers that stay between calls, such as samples or the weights of a model:

```soli
samples = Floats.new(5_000_000)      # as many zeros
Signal.filter(samples, 0.5)          # def filter(xs: Float[], by: Float)
print(samples[0], samples.length)
```

To change five million numbers, a call takes 1.4 ms with a `Floats` and 13 ms with an array. [The page of Soli](https://soli.solisoft.net/docs/language/zeus#floats) lists its methods.

To pass a lot of binary data, use a string or `Bytes`: a function that only reads them gets them as they are, without a copy. With Soli 3.13.0 or older, `Bytes` are decoded at each call. [Performance](/docs/performance#against-soli) compares both languages.

## Values that stay

A value made with [`keep`](/docs/memory#what-a-library-keeps) lives as long as the server, for all its visitors and all its threads. The library opens a file or fills a table once, and the calls that follow use it:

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

## Examples to change

Change a value and press **Run**. Soli prepares the input, calls a native Zeus library and sends the same data to your browser. The browser runs the [same functions](https://github.com/solisoft/zeus/blob/main/examples/workshop.zs) in WebAssembly and checks the answers.

Each time covers one call, including copies across the language boundary. Preparing the data, sending it and drawing the result are outside the timer. Tiny calls can finish within one tick of the browser clock. For the visual examples, see [Demos](/docs/demos) and [From marble to ink](#from-marble-to-ink).

Run any Soli example below from the `www` folder after [building the libraries](#run-it-locally). Each one uses a small input so you can check the answer by hand.

### Slow requests

Which route keeps visitors waiting? Filter 10,000 synthetic log entries by route and hour. Each line holds the hour, route number, HTTP status and duration in milliseconds. Errors include every status from 400 up. The 95th percentile is the first duration that covers at least 95% of requests.

<!-- demo traffic -->

```soli
lib = Zeus.load("workshop")
log = "0 1 200 30\n1 2 503 90\n2 1 404 70\n"
# Route 1, first three hours. Count, errors, p50, p95, p99.
print(lib.traffic(log, 1, 3))  # [2, 1, 30, 70, 70]
```

<details class="demo-source"><summary>Zeus code · <code>examples/workshop.zs</code></summary>

```zeus from examples/workshop.zs
export def traffic(log: String, route: Int, hours: Int) -> Int[]
  let times: Int[] = []
  errors = 0
  for line in log.lines
    fields = line.split(" ")
    next if fields[0].to_i >= hours
    next if route != 0 and fields[1].to_i != route
    errors += 1 if fields[2].to_i >= 400
    times.push(fields[3].to_i)
  end
  n = times.length
  return [0, 0, 0, 0, 0] if n == 0
  sorted = times.sort
  [n, errors, sorted[(n - 1) / 2], sorted[(95 * n - 1) / 100], sorted[(99 * n - 1) / 100]]
end
```

</details>

### Sales by region

Six orders from a stationery shop feed the next three examples. The CSV reader counts commas and line breaks only outside quotes. One description contains a comma, one spans two lines and another is empty.

<!-- demo sales -->

```soli
lib = Zeus.load("workshop")
# Region, description, units, cents per unit. End each row with a newline.
csv = "0,\"Ink, blue\",2,350\n1,Pen,3,200\n2,Paper,5,120\n"
print(lib.sales(csv, 0))  # [2, 3, 5] units
print(lib.sales(csv, 1))  # [700, 600, 600] cents
```

<details class="demo-source"><summary>Zeus code · <code>examples/workshop.zs</code></summary>

```zeus from examples/workshop.zs
export def sales(csv: String, column: Int) -> Int[]
  totals = [0, 0, 0]
  quoted = false
  field = 0
  region = 0
  quantity = 0
  value = 0
  for byte in csv.bytes
    c = byte.to_i
    if c == 34
      quoted = !quoted
    elsif !quoted and (c == 44 or c == 10)
      if field == 0
        region = value
      elsif field == 2
        quantity = value
      end
      if c == 10
        assert(field == 3)
        if column == 0
          totals[region] += quantity
        else
          totals[region] += value * quantity
        end
        field = 0
      else
        field += 1
      end
      value = 0
    elsif !quoted and c >= 48 and c <= 57
      value = value * 10 + c - 48
    end
  end
  assert(!quoted and field == 0)
  totals
end
```

</details>

### A small spreadsheet

Edit the price and quantity of the first order, then change the discount for the whole sheet. Each line rounds to the nearest cent before the sheet adds it to the total.

<!-- demo sheet -->

```soli
lib = Zeus.load("workshop")
# Each pair holds a price in cents and a quantity.
rows = [1200, 5, 850, 12]
# Change the first pair to 1000 and 4, then take 10% off both lines.
print(lib.sheet(rows, 1000, 4, 10))  # [3600, 9180, 12780]
```

<details class="demo-source"><summary>Zeus code · <code>examples/workshop.zs</code></summary>

```zeus from examples/workshop.zs
export def sheet(rows: Int[], price: Int, units: Int, percent: Int) -> Int[]
  let amounts: Int[] = []
  total = 0
  for i in 0...rows.length / 2
    if i > 0
      price = rows[i * 2]
      units = rows[i * 2 + 1]
    end
    amount = (price * units * (100 - percent) + 50) / 100
    amounts.push(amount)
    total += amount
  end
  amounts.push(total)
  amounts
end
```

</details>

### Discount rules

The shop tries two rules in order. A large order gets 15% off. Of the orders left, those with enough units get 5% off. Move a threshold onto an order value to see whether it qualifies.

<!-- demo discounts -->

```soli
lib = Zeus.load("workshop")
orders = [1200, 10, 300, 10, 850, 2]
# One large order, one bulk order, one at full price, 1950 cents saved.
print(lib.discounts(orders, 9000, 10))  # [1, 1, 1, 1950]
```

<details class="demo-source"><summary>Zeus code · <code>examples/workshop.zs</code></summary>

```zeus from examples/workshop.zs
export def discounts(rows: Int[], minimum: Int, bulk: Int) -> Int[]
  counts = [0, 0, 0, 0]
  for i in 0...rows.length / 2
    units = rows[i * 2 + 1]
    gross = rows[i * 2] * units
    if gross >= minimum
      counts[0] += 1
      counts[3] += (gross * 15 + 50) / 100
    elsif units >= bulk
      counts[1] += 1
      counts[3] += (gross * 5 + 50) / 100
    else
      counts[2] += 1
    end
  end
  counts
end
```

</details>

### Find a page

Try `memory`, `graphics card` or `library`. Soli takes headings and the opening 800 characters of each documentation page. Zeus ranks the pages with BM25. A word that appears on fewer pages has more weight. The score also accounts for the length of the page sample.

<!-- demo search -->

```soli
lib = Zeus.load("workshop")
# One page per line, with the words already in lower case.
pages = "memory arena\narray memory memory\ncloud"
scores = lib.search(pages, "memory")
print(scores[1] > scores[0], scores[2])  # true 0
```

<details class="demo-source"><summary>Zeus code · <code>examples/workshop.zs</code></summary>

```zeus from examples/workshop.zs
export def search(corpus: String, query: String) -> Float[]
  pages = corpus.lines
  n = pages.length
  let scores: Float[] = Array.new(n, 0)
  words = pages.map { |page| page.split(" ") }
  total = 0
  for row in words
    total += row.length
  end
  mean = total.to_f / n.to_f
  for term in query.split(" ")
    let hits: Int[] = Array.new(n, 0)
    found = 0
    for i in 0...n
      hits[i] = words[i].count(term)
      found += 1 if hits[i] > 0
    end
    idf = Math.log((n.to_f + 1.0) / (found.to_f + 0.5))
    for i in 0...n
      freq = hits[i].to_f
      norm = 0.25 + 0.75 * words[i].length.to_f / mean
      scores[i] += idf * freq * 2.2 / (freq + 1.2 * norm)
    end
  end
  scores
end
```

</details>

### Related pages

Start with a page instead of a query. Soli counts [twenty words](https://github.com/solisoft/zeus/blob/main/www/app/services/workshop.sl) in each sample. Zeus computes the cosine between each pair of word counts. A score of one means the words occur in the same proportions. A page with none of the words scores zero.

<!-- demo similar -->

```soli
lib = Zeus.load("workshop")
# Three pages, two word counts per page. Compare with page zero.
matrix = [3, 4, 6, 8, 0, 0]
print(lib.similar(matrix, 2, 0))  # [1, 1, 0]
```

<details class="demo-source"><summary>Zeus code · <code>examples/workshop.zs</code></summary>

```zeus from examples/workshop.zs
export def similar(matrix: Int[], width: Int, selected: Int) -> Float[]
  n = matrix.length / width
  let scores: Float[] = Array.new(n, 0)
  for i in 0...n
    dot = 0
    a = 0
    b = 0
    for j in 0...width
      x = matrix[i * width + j]
      y = matrix[selected * width + j]
      dot += x * y
      a += x * x
      b += y * y
    end
    scores[i] = dot.to_f / (a.to_f * b.to_f).sqrt if a > 0 and b > 0
  end
  scores
end
```

</details>

### A bouncing ball

A step lasts 1/120 of a second. Each step applies gravity and drag to the velocity, then moves the ball. A bounce keeps 80% of the speed along the axis of impact. Reset to the starting point and advance one step at a time, or enter a step count to trace a longer flight.

<!-- demo flight -->

```soli
lib = Zeus.load("workshop")
# Gravity 420, drag 10%, two steps. The first pair is the starting point.
trail = lib.flight(420, 10, 2)
print(trail.length, trail[0], trail[1])  # 6 12 60
print(trail[4], trail[5])  # position after step two
```

<details class="demo-source"><summary>Zeus code · <code>examples/workshop.zs</code></summary>

```zeus from examples/workshop.zs
export def flight(gravity: Int, drag: Int, steps: Int) -> Float[]
  x = 12.0
  y = 60.0
  vx = 220.0
  vy = -130.0
  let trail: Float[] = [x, y]
  for i in 0...steps
    vx *= 1.0 - drag.to_f / 12000.0
    vy = (vy + gravity.to_f / 120.0) * (1.0 - drag.to_f / 12000.0)
    x += vx / 120.0
    y += vy / 120.0
    if y > 228.0
      y = 228.0
      vy = -vy * 0.8
    elsif y < 12.0
      y = 12.0
      vy = -vy * 0.8
    end
    if x > 588.0
      x = 588.0
      vx = -vx * 0.8
    end
    trail.push(x)
    trail.push(y)
  end
  trail
end
```

</details>

### Run it locally

Build the libraries from the repository root with Zeus on your path. The [Soli controller](https://github.com/solisoft/zeus/blob/main/www/app/controllers/comparisons_controller.sl) only accepts the examples on this page and limits each input. The [browser code](/js/compare.js) compares integers exactly and allows an absolute error of one millionth for floating point results.

```bash
www/deploy/build-demos
cd www
soli serve . --dev
```
