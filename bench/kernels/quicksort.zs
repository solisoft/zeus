def qs(a: Int[], from: Int, to: Int)
  lo = from
  hi = to
  while lo < hi
    p = a[(lo + hi) / 2]
    i = lo
    j = hi
    while i <= j
      while a[i] < p
        i += 1
      end
      while a[j] > p
        j -= 1
      end
      if i <= j
        swap(a, i, j)
        i += 1
        j -= 1
      end
    end
    if j - lo < hi - i
      qs(a, lo, j)
      lo = i
    else
      qs(a, i, hi)
      hi = j
    end
  end
end

def quicksort(n: Int) -> Int
  a = Array.new(n, 0)
  x = 42
  for i in 0...n
    x = (x * 1103515245 + 12345) % 2147483648
    a[i] = x
  end
  qs(a, 0, n - 1)
  r = 0
  i = 0
  while i < n
    r = (r * 31 + a[i]) % 1000000007
    i += 1000
  end
  r
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = quicksort(1000000)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
