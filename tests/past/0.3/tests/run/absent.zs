# Where a value that may be nil lives, and how long.
def longest(rows: String[][]) -> String[]?
  let best: String[]? = nil
  for row in rows
    best = row if best == nil or row.length > best.length
  end
  best
end

def named(n: Int) -> String?
  return nil if n == 0

  "n#{n}"
end

found = longest([["a"], ["b", "c"]])
print(found.length, found[1]) if found != nil
let list: String[]? = nil
list = []
list.push("x#{1}")
print(list[0], named(0) ?? "none", named(3) ?? "none")
let rows: Int[][]? = nil
if rows == nil
  rows = [[1], [2, 3]]
end
rows.push([4])
print(rows.length, rows[1].sum)
total = 0
for i in 0...1000
  arena
    let t: String? = nil
    t = "text#{i}" if i % 2 == 0
    total += t.length if t != nil
  end
end
print(total)
let texts: String?[] = []
h = {"a": "x"}
texts.push(h.get("a"))
texts.push(h.get("b"))
print(texts[0] ?? "-", texts[1] ?? "-")
let hs: Hash<String, Int?> = {"a": nil, "b": 2}
hs["c"] = 3
hs["d"] = nil
print(hs.length, hs["a"] == nil, hs.get("c") ?? 0, hs.get("zz") == nil, hs["c"] ?? 0)
out = Array.new(5000, 0)
let maybe: Int?[] = Array.new(5000, nil)
parallel for i in 0...5000
  maybe[i] = i if i % 3 == 0
  out[i] = maybe[i] ?? 1
end
print(out.sum)

struct Big
  a: Byte?
  b: Bool?
  c: Float?
  d: String?
  e: Float32?
end

let bs: Big[] = []
bs.push(Big.new(b: true, e: 1.5))
bs.push(Big.new(a: 7, c: 2.5, d: "dd"))
print(bs[0].b ?? false, bs[1].b ?? false, bs[0].a == nil, bs[1].a ?? 0, bs[1].c ?? 0.0, bs[1].d ?? "", bs[0].e ?? 0.0)
