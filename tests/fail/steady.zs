# fails: index 12 is out of bounds (length 12) at 6:17

def sum(xs: Int[], width: Int) -> Int
  total = 0
  for x in 0...width
    total += xs[2 * width + x]
    print(x) if x >= 3
  end
  total
end

let xs: Int[] = Array.new(12, 1)
print(sum(xs, 4))
print(sum(xs, 5))
