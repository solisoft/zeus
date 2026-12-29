# fails: 8 elements from index 3 are out of bounds (length 10) at 4:15
let xs: Float32[] = Array.new(10, 1)
print(xs.load(2).sum)
print(xs.load(xs.load(0).sum.to_i - 5))
