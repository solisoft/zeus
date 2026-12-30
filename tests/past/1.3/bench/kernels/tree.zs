struct Node
  key: Int
  left: Int
  right: Int
end

def tree(n: Int) -> Int
  let t: Node[] = []
  x = 42
  r = 0
  for i in 0...n
    x = (x * 1103515245 + 12345) % 2147483648
    k = x >> 4
    at = 0
    v = Node.new(k, -1, -1)
    if t.empty?
      t.push(v)
      next
    end
    while true
      if k < t[at].key
        if t[at].left < 0
          t[at].left = t.length
          t.push(v)
          break
        end
        at = t[at].left
      elsif k > t[at].key
        if t[at].right < 0
          t[at].right = t.length
          t.push(v)
          break
        end
        at = t[at].right
      else
        break
      end
      r += 1
    end
  end
  r * 10 + t.length % 10
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = tree(300000)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
