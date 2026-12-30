# The seven examples of /docs/workshop. All amounts are in cents.

# Each line gives the hour, route, HTTP status and elapsed milliseconds.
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

# Region, quoted description, quantity, unit price. Delimiters in the
# description belong to it. Two successive quotes stay in the same field.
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

# The first row can be edited. A discount applies to each line separately.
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

# A large order gets 15%, otherwise a bulk order gets 5%.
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

# BM25, k1 = 1.2 and b = 0.75. Soli gives one line of words per page.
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

# Cosines between rows of a term-count matrix. Empty rows score zero.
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

# A ball in a 600 by 240 box. Semi-implicit Euler at 120 steps a second.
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
