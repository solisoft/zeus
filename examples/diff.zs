# The common parts of two sequences, as Python's difflib finds them: the longest
# run first, then the same on each side of it. Words are numbered from 0.

# The longest run common to a[alo...ahi] and b[blo...bhi], in `best`: where it
# starts in `a`, in `b`, and its length. The first one among the longest.
def longest(a: Int[], bounds: Int[], first: Int[], places: Int[], runs: Int[], rows: Int[], best: Int[])
  alo = bounds[0]
  ahi = bounds[1]
  blo = bounds[2]
  bhi = bounds[3]
  from_a = alo
  from_b = blo
  size = 0
  for i in alo...ahi
    # From the last place to the first, so runs[j - 1] is still the row before.
    k = first[a[i] + 1] - 1
    low = first[a[i]]
    while k >= low
      j = places[k]
      break if j < blo

      if j < bhi
        run = 1
        if j > blo and rows[j - 1] == i - 1
          run = runs[j - 1] + 1
        end
        runs[j] = run
        rows[j] = i
        if run > size or (run == size and from_a == i - run + 1)
          from_a = i - run + 1
          from_b = j - run + 1
          size = run
        end
      end
      k -= 1
    end
  end
  best[0] = from_a
  best[1] = from_b
  best[2] = size
end

# Writes the common runs in `out`, three numbers each: start in `a`, start in
# `b`, length. They are in no order. Returns how many there are; `out` has room
# for all of them when it is three times as long as the shorter sequence.
export def common(a: Int[], b: Int[], words: Int, out: Int[]) -> Int
  arena
    # The places of each word in `b`, in order: places[first[w]...first[w + 1]].
    first = Array.new(words + 2, 0)
    for w in b
      first[w + 2] += 1
    end
    for w in 0...words
      first[w + 2] += first[w + 1]
    end
    places = Array.new(b.length, 0)
    for j in 0...b.length
      places[first[b[j] + 1]] = j
      first[b[j] + 1] += 1
    end

    runs = Array.new(b.length, 0)
    rows = Array.new(b.length, 0)
    best = [0, 0, 0]
    bounds = [0, 0, 0, 0]
    todo = [0, a.length, 0, b.length]
    found = 0
    while todo.length > 0
      bounds[3] = todo.pop
      bounds[2] = todo.pop
      bounds[1] = todo.pop
      bounds[0] = todo.pop
      # Rows of an earlier search would look like the row before this one.
      for j in bounds[2]...bounds[3]
        rows[j] = -2
      end
      longest(a, bounds, first, places, runs, rows, best)
      size = best[2]
      next if size == 0

      for i in 0..2
        out[3 * found + i] = best[i]
      end
      found += 1
      if bounds[0] < best[0] and bounds[2] < best[1]
        todo.push(bounds[0])
        todo.push(best[0])
        todo.push(bounds[2])
        todo.push(best[1])
      end
      if best[0] + size < bounds[1] and best[1] + size < bounds[3]
        todo.push(best[0] + size)
        todo.push(bounds[1])
        todo.push(best[1] + size)
        todo.push(bounds[3])
      end
    end
    return found
  end
end
