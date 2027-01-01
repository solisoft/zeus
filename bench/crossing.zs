# What `bench/crossing.rb` calls from Ruby: zeus build bench/crossing.zs --lib
# Four functions that do more and more work with each thing that crosses.

export def nothing(n: Int) -> Int
  n
end

# The same with something to hand over, to know what that costs.
export def look(xs: Float[]) -> Int
  xs.length
end

export def look_bytes(data: Byte[]) -> Int
  data.length
end

# This one changes, so it comes back.
export def look_back(counts: Int[])
  counts[0] = counts.length
end

# One addition for each number.
export def total(xs: Float[]) -> Float
  xs.sum
end

# The same numbers as they are in memory: a Ruby string, from `pack` or a file.
export def total_packed(data: Byte[]) -> Float
  Float.from_bytes(data).sum
end

# The same numbers again, given once and kept in the library.
keep points: Float[] = []

export def give(xs: Float[])
  points.clear
  for x in xs
    points.push(x)
  end
end

export def total_kept -> Float
  points.sum
end

# One addition for each byte, in an array.
export def histogram(data: Byte[], counts: Int[])
  for b in data
    counts[b] += 1
  end
end

# The gravity between points: each one is compared with all the others.
export def energy(xs: Float[], ys: Float[]) -> Float
  sum = 0.0
  for i in 0...xs.length
    for j in i + 1...xs.length
      dx = xs[i] - xs[j]
      dy = ys[i] - ys[j]
      sum -= 1.0 / (dx * dx + dy * dy + 0.01).sqrt
    end
  end
  sum
end

# Two numbers cross, and the work is as long as one likes.
export def longest(low: Int, high: Int) -> Int
  best = 0
  for first in low..high
    n = first
    steps = 0
    while n != 1
      if n % 2 == 0
        n = n / 2
      else
        n = n * 3 + 1
      end
      steps += 1
    end
    best = steps if steps > best
  end
  best
end
