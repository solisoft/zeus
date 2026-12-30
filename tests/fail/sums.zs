# fails: integer overflow: the result does not fit in an Int at 5:5
def products(a: Int8[], b: Int8[], start: Int) -> Int
  total = start
  for i in 0...a.length
    total += a[i] * b[i]
  end
  total
end

let low: Int8[] = Array.new(1000, -128)
assert(products(low, low, 9_223_372_036_854_775_807 - 16_384_000) == 9_223_372_036_854_775_807)
products(low, low, 9_223_372_036_854_775_807 - 16_383_999)
