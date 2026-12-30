# Soli workshop

Change a value and press **Run**. Soli prepares the input, calls a native Zeus library and sends the same data to your browser. The browser runs the [same functions](https://github.com/solisoft/zeus/blob/main/examples/workshop.zs) in WebAssembly and checks the answers.

Each time covers one call, including copies across the language boundary. Preparing the data, sending it and drawing the result are outside the timer. Tiny calls can finish within one tick of the browser clock. For the visual examples, see [Demos](/docs/demos) and [From marble to ink](/docs/soli#from-marble-to-ink).

Run any Soli example below from the `www` folder after [building the libraries](#run-it-locally). Each one uses a small input so you can check the answer by hand.

## Slow requests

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

## Sales by region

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

## A small spreadsheet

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

## Discount rules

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

## Find a page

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

## Related pages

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

## A bouncing ball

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

## Run it locally

Build the libraries from the repository root with Zeus on your path. The [Soli controller](https://github.com/solisoft/zeus/blob/main/www/app/controllers/comparisons_controller.sl) only accepts the examples on this page and limits each input. The [browser code](/js/compare.js) compares integers exactly and allows an absolute error of one millionth for floating point results.

```bash
www/deploy/build-demos
cd www
soli serve . --dev
```
