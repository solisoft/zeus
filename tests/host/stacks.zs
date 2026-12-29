# A recursion without end, for `stacks.c`: alone, and in a parallel loop.
export def down(n: Int) -> Int
  return 0 if n == 0

  down(n - 1) + 1
end

export def each(n: Int) -> Int
  xs = Array.new(4, 0)
  parallel for i in 0...4
    xs[i] = down(n) rescue -1
  end
  xs.sum
end
