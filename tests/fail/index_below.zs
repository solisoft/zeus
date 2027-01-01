# fails: index -3 is out of bounds (length 16) at 7:8
# The difference of two numbers that are not negative can be. A loop that checks
# its indexes once has to know it.
def fill(xs: Int[], n: Int)
  for i in 0...n
    # only an index that is written as negative counts from the end
    xs[0 - 3] = i % 97
  end
end

xs = Array.new(16, 5)
fill(xs, 8)
print(xs)
