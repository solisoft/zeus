struct Point
  x: Int
  y: Int
end

struct Doc
  title: String
  counts: Hash<String, Int>
end

# Deletes and adds until the pairs move: `p` is a copy.
def churn(h: Hash<Int, Point>, p: Point) -> Int
  for i in 0...6
    h.delete(i)
  end
  for i in 100...106
    h[i] = Point.new(x: i, y: i)
  end
  p.x
end

def count(text: String) -> Hash<String, Int>
  let counts: Hash<String, Int> = {}
  start = 0
  for i in 0..text.bytesize
    if i == text.bytesize or text.byte(i) == 32
      word = text.byteslice(start, i - start)
      counts[word] = counts.get(word, 0) + 1
      start = i + 1
    end
  end
  counts
end

let points: Hash<Int, Point> = {}
for i in 0...10
  points[i] = Point.new(x: i, y: 0)
end
print(churn(points, points[7]), points.length)
points[8].y = 5
points[8].y += 1
print(points[8].y, points[105].x, points.get(3, Point.new(x: -1, y: -1)).x)

# Texts made in an arena are copied to where the hash lives.
let seen: Hash<String, String> = {}
for n in 0...2000
  arena
    seen["key #{n % 700}"] = "value #{n}"
  end
end
print(seen.length, seen["key 0"], seen["key 699"], seen.has_key("key 700"))
sum = 0
seen.each do |k, v|
  sum += k.length + v.length
end
print(sum)

# Growing, deleting and adding again keep the order.
let big: Hash<Int, Int> = {}
for i in 0...100000
  big[i * 7919] = i
end
for i in 0...100000
  big.delete(i * 7919) if i % 3 > 0
end
for i in 0...50000
  big[-i - 1] = i
end
last = -1
right = 0
for k in big
  break if k < 0

  right += 1 if big[k] > last and k == big[k] * 7919
  last = big[k]
end
print(big.length, right, big.keys[33334], big.values.sum)

doc = Doc.new(title: "a", counts: count("to be or not to be"))
doc.counts["be"] *= 10
print(doc.counts.keys.length, doc.counts["be"], doc.counts["not"])

# A key can be deleted during a loop, and literals take the type that is needed.
let halves: Hash<String, Float32> = {"a": 1, "b": 0.5, "c": 2}
for k in halves
  halves.delete(k) if halves[k] > 0.7
end
print(halves.length, halves["b"], {"n": 1, "f": 2.5}["n"] / 2, {"": 3}[""])
let docs: Hash<String, Int>[] = [{"a": 1}, {}]
docs[1]["z"] = 4
print(docs[0]["a"] + docs[1]["z"])
