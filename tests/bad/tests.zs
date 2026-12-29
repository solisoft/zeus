def test_it(x: Int) -> Int
  x
end

test("asserts") do
  let o: Int? = 3
  assert_eq("a", 1)  #! E0202
  assert_eq(1)  #! E0203
  assert_eq(1, 2, "why", 3)  #! E0203
  assert_nul(1)  #! E0201 `assert_null`
  x = assert(true)  #! E0202
  assert_raises("a")  #! E0203
  assert_null(3)  #! E0215
  assert_null(o)
  assert_gt("a", 1)  #! E0202
  assert_contains(3, 1)  #! E0202
  assert_contains([3], "a")  #! E0202
  assert_hash_has_key([3], 3)  #! E0202
  assert_raises() do |x|  #! E0203
    1
  end
  for i in 0...3
    assert_raises() do
      break  #! E0206
    end
  end
  assert(1)  #! E0202
  1  #! E0208
end

test("asserts") do  #! E0207
  let o: Int? = nil
  print(o + 1)  #! E0215
  assert_not_null(o)
  print(o + 1)
  let p: Int? = 3
  assert(p != nil, "there")
  print(p + 1)
  assert(p != nil and p > 0)
  return
end

def inside
  test("in") do  #! E0201
    1
  end
end

def assert_eq(a: Int, b: Int)  #! E0207
end
