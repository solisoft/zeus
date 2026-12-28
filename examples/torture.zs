# Odd corners of the language, each with an answer that can be checked by hand.

struct Item
  name: String
  live: Bool
  tag: Byte
  sizes: Int[]
end

struct Box
  item: Item
  next: Int
end

def bump(calls: Int[]) -> Int
  calls[0] += 1
  0
end

# Leaves two arenas and two loops from the middle.
def find(limit: Int) -> Int
  for i in 0..limit
    arena
      a = "outer #{i}"
      for j in 0..limit
        arena
          b = "#{a} inner #{j}"
          next if j == 0
          break if j > i
          return i * 100 + j if b.bytesize > 14 and i * j == 6
        end
      end
    end
  end
  -1
end

def build(n: Int) -> Item[]
  let out: Item[] = []
  for i in 0...n
    let sizes: Int[] = []
    for k in 0..i
      sizes.push(k * k)
    end
    out.push(Item.new("item #{i}", i % 2 == 0, i.to_byte, sizes))
  end
  out
end

def longest(xs: String[]) -> String
  best = ""
  for x in xs
    best = x if x.length > best.length
  end
  best
end

# The index of `+=` runs once.
calls = [0]
xs = [10, 20]
xs[bump(calls)] += 5
print(xs[0], calls[0])

print(find(12))

# An array made outside grows while an inner arena is open.
let grown: Int[] = []
for i in 0...1000
  arena
    noise = Array.new(300, i)
    grown.push(noise[-1])
  end
end
sum = 0
for g in grown
  sum += g
end
print(sum, grown.length)

items = build(5)
items[1].sizes.push(99)
items[2].live = false
items[3] = items[3].with(name: "renamed", tag: 255)
swap(items, 0, 4)
for it in items
  last = it.sizes[-1]
  print(it.name, it.live, it.tag, it.sizes.length, last)
end
boxes = [Box.new(item: items[0], next: 3)]
boxes[0].item.sizes[0] = 77
print(items[0].sizes[0], boxes[0].item.live, boxes[0].next)

# Growing while it is being read: `for` sees the new elements.
ys = [1, 2, 3]
for y in ys
  ys.push(y * 10) if y < 100 and ys.length < 9
end
print(ys.length, ys[-1])

# The ends of the integers.
top = 9223372036854775807
n = 0
for i in top - 2..top
  n += 1
end
print(n, -top - 1, 0xffffffffffffffff)
print(1 << 63 == -top - 1, -8 >> 1, 7 & -2, 1 | 6)

let words: String[] = []
arena
  let inner: String[] = ["aa", "bbbb", "c"]
  pick = longest(inner)
  words.push_copy(pick)
  arena
    words.push_copy(pick + "!")
  end
end
print(words[0], words[1], longest(words))

arena
  # 40 000 allocations of all sizes, then an array larger than a block.
  for i in 0...40000
    s = "x#{i}"
    words.push_copy(s) if i % 10000 == 9999
  end
  big = Array.new(3000000, 1.5)
  print(big[-1], words[-1], words.length)
end

yes = 3 > 2 and (1 > 2 or not false) and !(1 == 2)
print(yes, "a#{"b#{1 + 1}c"}d", "é".bytesize, "héllo".byteslice(0, 3).length)
print("" == "", "ab" < "abc", "b" > "abc", "".length)

let zeros: Byte[] = Array.new(3, 200)
let halves: Float[] = Array.new(2, 1)
halves[0] = 0.5
print(zeros[2] + 100, halves[0] + halves[1])
