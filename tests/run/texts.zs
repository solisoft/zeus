# What Soli has no word for, or answers otherwise.

# Any bytes are a text. A character starts at each byte that does not continue
# another one, and at the start of the text.
def text_of(bytes: Int[]) -> String
  let out: Byte[] = []
  for b in bytes
    out.push(b.to_byte)
  end
  out.to_s
end

def sizes(text: String) -> String
  text.chars.map { |c| c.bytesize }.join(" ")
end

broken = text_of([0x80, 0x81, 97, 0xC3, 0xA9, 0xC3, 0xF0, 0x9F, 98, 0xE2, 0x82])
print(broken.length, sizes(broken), broken.substring(1, 3), broken.substring(-2).bytesize)
print(sizes(broken.reverse), broken.reverse.reverse == broken, broken.upcase.bytesize, broken.trim == broken)
n = 0
for c in broken
  n = n * 10 + c.bytesize
end
print(n, broken.ord rescue -1)
print(sizes(text_of([0xF0, 0x80, 0x80, 0x80, 0x80, 0x80]).downcase))

# Parts of a text are not copies, and they live as long as it does.
def last_word(text: String) -> String
  text.rstrip.split(" ").last ?? ""
end

print(last_word("the end of the line  "))
let kept: String[] = []
for i in 0...3
  arena
    line = "#{i}, #{i * i}"
    kept.push_copy(line.split(", ").last ?? "")
  end
end
print(kept.join(" "))

# Two texts with the same start and the same end, many times over.
almost = "a" * 1000 + "b"
print(("a" * 5000).index_of(almost), ("a" * 5000 + "b").index_of(almost), ("ab" * 500).count("ba"))
near = ("ab" * 40 + "b") * 60
print(near.index_of("b" + "ab" * 40 + "b"), near.index_of("ba" * 40 + "ab"), near.split("bb").length)

# The number that is written is the nearest one, however many digits it has.
print(float("9007199254740993"), float("9007199254740992.9999999999999999999999"))
print(float("9007199254740993.0000000000000000000000000000001"))
print(float("2.4703282292062327e-324") == 0.0, float("2.4703282292062328e-324") > 0.0)
print(float("2.2250738585072011e-308") < float("2.2250738585072014e-308"), float("1.7976931348623159e308"))
print(float("0." + "0" * 400 + "1"), float("1" + "0" * 400), float("1" + "0" * 400 + "e-400"))
for x in [0.1, 1.0 / 3.0, 1e300, 5e-324, 123456.789]
  print(float(x.to_s) == x, x.to_s.length)
end
print(1.005.to_f32.round(2), 2.675.round(2), 1e300.round(2) == 1e300, 1e-300.round(5), (0.0 - 0.001).round(2))

# Arrays of anything.
struct Point
  x: Int
  y: Int
end

points = [Point.new(x: 1, y: 2), Point.new(x: 3, y: 4)]
print(points.includes?(Point.new(x: 3, y: 4)), points.index_of(Point.new(x: 1, y: 1)), (points + points).length)
first = points.reverse.first
print(first.x, first.y) if first != nil
let none: Point[] = []
print(none.first == nil, none.empty?, points.take(1).length)
