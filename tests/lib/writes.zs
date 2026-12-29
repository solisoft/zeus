# Which parameters a function may write. The name says what is expected: one
# letter for each array, w when it may be written and r when it is only read. The
# order of assignments is not followed: a variable may be all it ever was.

struct Pair
  a: Int[]
  n: Int
end

def set(xs: Int[], v: Int)
  xs[0] = v
end

def pick(a: Int[], b: Int[]) -> Int[]
  return a if a[0] > b[0]

  b
end

def total(xs: Int[]) -> Int
  sum = 0
  for x in xs
    sum += x
  end
  sum
end

export def direct_rw(a: Int[], b: Int[])
  b[0] = a[0]
end

export def through_a_variable_ww(a: Int[], b: Int[])
  c = b
  c = a
  c.push(b[0]) if b.length > 100
  c[0] = 1 if false
end

export def through_a_call_rw(a: Int[], b: Int[])
  set(b, total(a))
end

export def through_a_result_ww(a: Int[], b: Int[])
  pick(a, b)[0] = 7
end

export def through_a_struct_wr(a: Int[], b: Int[])
  p = Pair.new(a, b[0])
  q = p.with(n: 2)
  q.a[0] = q.n
end

export def stored_wr(a: Int[], b: Int[]) -> Int
  rows = [a]
  rows[0][0] = 3
  copy = [b[0]]
  copy[0] = 4
  copy[0]
end

export def in_a_loop_rrw(a: Int[], b: Int[], c: Int[])
  let x: Int[] = [0]
  let y: Int[] = [0]
  for i in 0...3
    x[0] = 5
    x = y
    y = c
  end
end

# With blocks: one that reads an array does not write it.
def times(n: Int, f: Fn(Int) -> Void)
  for i in 0...n
    f(i)
  end
end

def clear(f: Fn() -> Int[])
  xs = f()
  xs[0] = 0
end

export def in_a_block_rw(a: Int[], b: Int[])
  times(a.length) { |i| b[i] = a[i] }
end

export def in_methods_rw(a: Int[], b: Int[])
  a.sort.map { |x| x + 1 }.filter { |x| x > 1 }.each_with_index { |x, i| b[i] = x }
end

export def given_by_a_block_w(a: Int[])
  clear() { a }
end

export def left_alone_rr(a: Int[], b: Int[]) -> Int
  a.reduce(fn(s, x) s + x, 0) + b.sort_by { |x| -x }[0]
end

# What a function gives back can be one of its parameters, or a new array.
def _scaled(xs: Int[], by: Int) -> Int[]
  xs.map { |x| x * by }
end

def _either(xs: Int[], ys: Int[], first: Bool) -> Int[]
  return xs if first
  zs = ys
  zs
end

def _around(xs: Int[], n: Int) -> Int[]
  return xs if n == 0
  _around(xs, n - 1)
end

struct Sides
  left: Int[]
  right: Int[]
end

def _pair(a: Int[], b: Int[]) -> Sides
  Sides.new(left: _scaled(a, 1), right: b)
end

export def of_a_result_r(a: Int[]) -> Int
  out = _scaled(a, 2)
  out[0] = 1
  out.sum
end

export def of_a_choice_wwr(a: Int[], b: Int[], c: Int[])
  out = _either(a, b, c.length > 3)
  out[0] = c[0]
end

export def of_a_recursion_rw(a: Int[], b: Int[])
  _around(b, a.length)[0] = 7
end

export def of_a_struct_w(b: Int[])
  p = _pair(b, b)
  p.right[0] = 1
end

export def of_a_new_part_r(a: Int[]) -> Int
  p = _pair(a, [1])
  p.left[0] = 1
  p.left[0]
end
