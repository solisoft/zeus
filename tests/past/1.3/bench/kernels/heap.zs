struct Node
  key: Float
  id: Int
end

def heap(n: Int) -> Int
  let h: Node[] = []
  x = 42
  r = 0
  for i in 0...n
    x = (x * 1103515245 + 12345) % 2147483648
    v = Node.new(x.to_f, i)
    c = h.length
    h.push(v)
    while c > 0
      p = (c - 1) / 2
      break if h[p].key <= v.key

      h[c] = h[p]
      c = p
    end
    h[c] = v
  end
  while h.length > 0
    top = h[0]
    r = (r * 31 + top.id) % 1000000007
    v = h.pop
    len = h.length
    c = 0
    while true
      k = 2 * c + 1
      break if k >= len

      k += 1 if k + 1 < len and h[k + 1].key < h[k].key
      break if h[k].key >= v.key

      h[c] = h[k]
      c = k
    end
    h[c] = v if len > 0
  end
  r
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = heap(500000)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
