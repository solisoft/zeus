# Parallel loops for `threads.c`: short and long ones, one inside another, and
# errors.
def _go(n: Int, k: Int, bad: Int) -> Int
  xs = Array.new(n, 0)
  sum = 0
  parallel for i in 0...n
    throw "turn #{i}" if i == bad
    x = i
    for j in 0...k
      x = (x * 31 + j) % 1000003
    end
    xs[i] = x
    sum += x
  end
  assert(xs.sum == sum)
  sum
end

export def work(n: Int, k: Int, bad: Int) -> Int
  out = Array.new(n, 0)
  parallel for i in 0...n
    inner = Array.new(8, i)
    parallel for j in 0...8
      inner[j] += j
    end
    out[i] = inner.sum
  end
  a = _go(n, k, bad) rescue -1
  a + _go(n, k, -1) + _go(n / 2 + 1, k, -1) + out.sum
end

export def fails(n: Int) -> Int
  _go(n, 10, n / 2)
end
