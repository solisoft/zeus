# Tests that fail, each in its own way, and what each one says.
import "../passes.zs"

struct Point3
  x: Int
  name: String?
end

def deep(n: Int) -> Int
  deep(n + 1) + 1
end

test("this one passes") do
  assert_eq(add(1, 2), 3)
end

test("this one passes and prints") do
  print("a line")
  print([1, 2])
end

test("eq") do
  print("before")
  assert_eq(add(1, 2), 4)
  print("never")
end

test("why") do
  assert_eq("a", "b", "the name")
end

test("structs") do
  assert_eq([Point3.new(1, nil)], [Point3.new(1, "a \"quote\"")])
end

test("ne") do
  assert_ne(1, 1)
end

test("assert") do
  assert(1 == 2)
end

test("assert why") do
  assert(1 == 2, "why #{1 + 1}")
end

test("not") do
  assert_not(true)
end

test("null") do
  let x: Int? = 1
  assert_null(x)
end

test("not null") do
  let x: String? = nil
  assert_not_null(x)
end

test("contains") do
  assert_contains("abc", "x")
end

test("array contains") do
  assert_contains([1], 2)
end

test("gt") do
  assert_gt(1, 2)
end

test("lt") do
  assert_lt(2, 1)
end

test("key") do
  assert_hash_has_key({"a": 1}, "b")
end

test("floats") do
  assert_eq(0.1 + 0.2, 0.3)
end

test("small floats") do
  assert_eq(0.5.to_f32 * 2.0, 1.5)
end

test("raises nothing") do
  assert_raises() do
    half(2)
  end
end

test("raises other") do
  assert_raises("boom") do
    throw "bang"
  end
end

test("in another file") do
  positive(-1)
end

test("throws \"\\\" é") do
  throw "two\nlines"
end

test("out of bounds") do
  xs = [1]
  xs[add(1, 1)] = 3
end

test("too deep") do
  print(deep(1))
end

test("leaves") do
  exit(3)
end

print("a program does not run with its tests")
