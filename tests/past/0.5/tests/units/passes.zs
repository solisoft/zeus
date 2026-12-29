# Every test here passes, in Zeus and in Soli.
struct Point
  x: Int
  name: String?
end

def add(a: Int, b: Int) -> Int
  a + b
end

def half(n: Int) -> Int
  throw "#{n} is odd" if n % 2 == 1

  n / 2
end

def positive(n: Int)
  assert_gt(n, 0, "a function can assert too")
end

describe("numbers and values") do
  test("adds two numbers") do
    assert_eq(add(1, 2), 3)
    assert_ne(add(1, 2), 4)
  end

  describe("half") do
    test("of an even number") do
      assert_eq(half(4), 2)
    end

    it("refuses an odd number") do
      message = assert_raises("is odd") do
        half(3)
      end
      assert_contains(message, "3 is odd")
      assert_raises() do
        half(5)
      end
    end

    describe("again") do
      test("of zero") do
        assert_eq(half(0), 0, "nothing")
      end
    end
  end

  test("the other assertions") do
    assert(1 < 2)
    assert(1 < 2, "less")
    assert_not(2 < 1)
    let name: String? = "a"
    let none: String? = nil
    assert_not_null(name)
    assert_null(none)
    assert_null(Point.new(x: 1, name: nil).name)
    assert_lt(1, 2)
    assert_contains([1, 2], 2)
    assert_contains("abc", "bc")
    assert_hash_has_key({"a": 1}, "a")
    positive(3)
  end

  test("values that hold others") do
    assert_eq([1, 2], [1, 2])
    assert_eq({"a": [1]}, {"a": [1]})
    assert_eq(Point.new(x: 1, name: "a"), Point.new(x: 1, name: "a"))
    assert_ne([1, 2], [2, 1])
  end
end
