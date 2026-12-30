# fails: `i * wide + from + j` goes out of the `wide` elements that each turn has: two turns would write the same element at 3:3
def fill(xs: Int[], wide: Int, from: Int, count: Int)
  parallel for i in 0...4
    for j in 0...count
      xs[i * wide + from + j] = i
    end
  end
end

xs = Array.new(40, 0)
fill(xs, 10, 7, 3)
fill(xs, 10, 50, 0)
fill(xs, 10, -1, 3)
