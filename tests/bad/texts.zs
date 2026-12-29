name = "Ada"
print(name[0])  #! E0202
print(name.upper)  #! E0204 `upcase`
print(name.startsWith("A"))  #! E0204 `starts_with?`
print(name.split(1).length, name.replace("a").length)  #! E0202 E0203
print(name.substring.length, name.trim(1), name.to_i(2, 3))  #! E0203 E0203 E0203
print(name * "x", name + 1)  #! E0202 E0202
print(int(true), int(), int(1, 2), float(name) + name)  #! E0202 E0203 E0203 E0202
let age: Int = name  #! E0202 `int(name)`
let size: Float = name  #! E0202 `float(name)`

xs = [3, 1]
rows = [xs]
print(xs.min + 1)  #! E0215
print(rows.max == nil, rows.join(","), rows.includes?(xs), rows.count(xs))  #! E0202 E0202 E0202 E0202
print(xs.includes?("a"), xs.join(1), xs.take("a").length)  #! E0202 E0202 E0202
print((xs + ["a"]).length, xs.first(1, 2), xs.slice.length)  #! E0202 E0203 E0203
print([1, 2].max(3), [[1], [2]].min, xs.size)  #! E0203 E0202 E0204 `length`
print(min(1, 2), 5.clamp(1), 5.clamp(1.0, 2), 1.5.round(1, 2))  #! E0201 E0203 E0202 E0203
puts("a")  #! E0201 `print`
for x in 5  #! E0202
  print(x)
end

# What cuts a text gives parts of it, which end with it.
let words: String[] = []
last = ""
arena
  line = "a b" + name
  words.push(line.split(" ")[0])  #! E0302 `push_copy`
  last = line.trim  #! E0301
end
print(words.length, last)

def int(x: Int) -> Int  #! E0207
  x
end
