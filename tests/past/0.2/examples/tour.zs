# A tour of Zeus: zeus run examples/tour.zs

const COUNT = 5

struct Point
  x: Float
  y: Float
end

struct Person
  name: String
  age: Int
end

extern def cos(x: Float) -> Float

def fib(n: Int) -> Int
  return n if n < 2

  fib(n - 1) + fib(n - 2)
end

def grade(score: Int) -> String
  if score >= 90
    "A"
  elsif score >= 80
    "B"
  else
    "C"
  end
end

def length(points: Point[]) -> Float
  total = 0.0
  for i in 1...points.length
    dx = points[i].x - points[i - 1].x
    dy = points[i].y - points[i - 1].y
    total += (dx * dx + dy * dy).sqrt
  end
  total
end

# Lines that are not empty. The scratch memory of each line is freed at once.
def split_lines(text: String) -> String[]
  let out: String[] = []
  start = 0
  for i in 0..text.bytesize
    if i == text.bytesize or text.byte(i) == 10
      out.push(text.byteslice(start, i - start)) if i > start
      start = i + 1
    end
  end
  out
end

def sort(xs: Int[])
  for i in 1...xs.length
    j = i
    while j > 0 and xs[j - 1] > xs[j]
      swap(xs, j - 1, j)
      j -= 1
    end
  end
end

print("fib", fib(20))
print(grade(95), grade(85), grade(10))

points = [Point.new(0.0, 0.0), Point.new(x: 3.0, y: 4.0)]
print("length = #{length(points)}")
points[1].x = 6.0
points[1].y += 4.0
print("length = #{length(points)}")
moved = points[0].with(y: 1.5)
print(moved.x, moved.y, points[0].y)

for line in split_lines("alpha\n\nbeta\ngamma")
  print(line, line.length)
end

xs = [5, 3, 9, 1]
sort(xs)
xs.push(42)
for x in xs
  print(x)
end
print(xs[-1], xs.pop, xs.length)

people = [Person.new("Ada", 36), Person.new("Zoé", 7)]
people[0].age += 1
for p in people
  print("#{p.name}: #{p.age} (#{p.name.length} letters)")
end

let kept: String[] = []
for i in 0...3
  arena
    scratch = "line #{i}"
    kept.push_copy(scratch)
  end
end
print(kept[0], kept[2])

bytes = "abc".bytes
bytes[0] = 65
bytes.push((bytes[1] + 2).to_byte)
print(bytes.to_s, bytes[3])
print(7 / 2, -7 / 2, -7 % 3, 1 << 10, 0xff & 0x0f, 6 ^ 3)
print(1.0, 0.1 + 0.2, 1e21, 1.5e-7, 100.25, -0.5, 1.0 / 3.0)
print(2.5.round, 2.7.floor, 2.2.ceil, 9.7.to_i, 3.to_f / 2, (-3).abs)
print("a" == "a", "a" < "b", not true, COUNT * 2, cos(0.0))
