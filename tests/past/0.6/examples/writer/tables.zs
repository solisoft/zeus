# Products of tables of numbers, on all the cores.

# `out` = `a` times `b`. `a` has rows of `k` numbers, and `b` has `k` rows of `m`,
# a multiple of 64: a turn computes a row of `out`, 64 numbers at a time.
def product(out: Float32[], a: Float32[], b: Float32[], k: Int, m: Int)
  rows = a.length / k
  assert(m % 64 == 0 and a.length == rows * k and b.length == k * m and out.length == rows * m)
  parallel for i in 0...rows
    for block in 0...m / 64
      j = block * 64
      s0 = Float32x8.new(0)
      s1 = s0
      s2 = s0
      s3 = s0
      s4 = s0
      s5 = s0
      s6 = s0
      s7 = s0
      for r in 0...k
        x = a[i * k + r]
        at = r * m + j
        s0 += b.load(at) * x
        s1 += b.load(at + 8) * x
        s2 += b.load(at + 16) * x
        s3 += b.load(at + 24) * x
        s4 += b.load(at + 32) * x
        s5 += b.load(at + 40) * x
        s6 += b.load(at + 48) * x
        s7 += b.load(at + 56) * x
      end
      out.store(i * m + j, s0)
      out.store(i * m + j + 8, s1)
      out.store(i * m + j + 16, s2)
      out.store(i * m + j + 24, s3)
      out.store(i * m + j + 32, s4)
      out.store(i * m + j + 40, s5)
      out.store(i * m + j + 48, s6)
      out.store(i * m + j + 56, s7)
    end
  end
end

# Adds to `out` the columns of `a` times `b`: what each weight between the two
# did to the error. `a` has rows of `k` numbers, and `b` as many rows of `m`.
def add_columns(out: Float32[], a: Float32[], b: Float32[], k: Int, m: Int)
  rows = a.length / k
  assert(m % 64 == 0 and b.length == rows * m and out.length == k * m)
  # 128 rows at a time, which stay close to the processor.
  for part in 0...(rows + 127) / 128
    first = part * 128
    last = [first + 128, rows].min
    parallel for i in 0...k
      for block in 0...m / 64
        j = block * 64
        s0 = out.load(i * m + j)
        s1 = out.load(i * m + j + 8)
        s2 = out.load(i * m + j + 16)
        s3 = out.load(i * m + j + 24)
        s4 = out.load(i * m + j + 32)
        s5 = out.load(i * m + j + 40)
        s6 = out.load(i * m + j + 48)
        s7 = out.load(i * m + j + 56)
        for r in first...last
          x = a[r * k + i]
          at = r * m + j
          s0 += b.load(at) * x
          s1 += b.load(at + 8) * x
          s2 += b.load(at + 16) * x
          s3 += b.load(at + 24) * x
          s4 += b.load(at + 32) * x
          s5 += b.load(at + 40) * x
          s6 += b.load(at + 48) * x
          s7 += b.load(at + 56) * x
        end
        out.store(i * m + j, s0)
        out.store(i * m + j + 8, s1)
        out.store(i * m + j + 16, s2)
        out.store(i * m + j + 24, s3)
        out.store(i * m + j + 32, s4)
        out.store(i * m + j + 40, s5)
        out.store(i * m + j + 48, s6)
        out.store(i * m + j + 56, s7)
      end
    end
  end
end

# The rows of `a` as columns.
def turned(a: Float32[], columns: Int) -> Float32[]
  rows = a.length / columns
  let out: Float32[] = Array.new(a.length, 0)
  parallel for c in 0...columns
    for r in 0...rows
      out[c * rows + r] = a[r * columns + c]
    end
  end
  out
end
