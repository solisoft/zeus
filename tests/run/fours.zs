# Products of small numbers. A graphics card may do them four at a time: the
# answer is the same. `tests/suite.rs` runs this program on a card too.
def bytes(size: Int, by: Int) -> Byte[]
  let xs: Byte[] = Array.new(size, 0)
  for i in 0...size
    xs[i] = (i * by % 256).to_byte
  end
  xs
end

def signed(size: Int, by: Int) -> Int8[]
  let xs: Int8[] = Array.new(size, 0)
  for i in 0...size
    xs[i] = (i * by % 256 - 128).to_i8
  end
  xs
end

# Each row of `a` with each one of `b`. A row starts at a multiple of `width`,
# after `skip` others.
def product(a: Int8[], b: Int8[], rows: Int, columns: Int, width: Int, skip: Int) -> Int[]
  let out: Int[] = Array.new(rows * columns, 0)
  gpu for i in 0...rows
    for j in 0...columns
      sum = 0
      for k in 0...width
        sum += a[skip + i * width + k] * b[skip + j * width + k]
      end
      out[i * columns + j] = sum
    end
  end
  out
end

def product_of_bytes(a: Byte[], b: Byte[], rows: Int, columns: Int, width: Int, start: Int) -> Int[]
  let out: Int[] = Array.new(rows * columns, 0)
  gpu for i in 0...rows
    for j in 0...columns
      sum = start
      for k in 0..width - 1
        sum -= a[i * width + k] * b[j * width + k]
      end
      out[i * columns + j] = sum
    end
  end
  out
end

# Blocks of 32, each with its own scale: the rows of the answer are those of `b`.
def blocks(a: Int8[], s: Float32[], b: Int8[], rows: Int, columns: Int, count: Int) -> Float32[]
  let out: Float32[] = Array.new(rows * columns, 0)
  gpu for i in 0...rows
    for j in 0...columns
      let sum: Float32 = 0
      for block in 0...count
        at = (i * count + block) * 32
        to = (j * count + block) * 32
        part = 0
        for k in 0...32
          part += a[at + k] * b[to + k]
        end
        sum += part.to_f32 * s[i * count + block]
      end
      out[j * rows + i] = sum
    end
  end
  out
end

# Two totals, and one number at a time.
def spread(a: Int8[], rows: Int, width: Int) -> Int[]
  let out: Int[] = Array.new(rows, 0)
  gpu for i in 0...rows
    sum = 0
    squares = 0
    for k in 0...width
      x = a[i * width + k]
      sum += x
      squares += x * x
    end
    out[i] = squares * width - sum * sum
  end
  out
end

a = signed(400, 37)
b = signed(400, 91)
print(product(a, b, 3, 5, 32, 0))
# Rows that do not start at a multiple of four, and what is left after the fours.
print(product(a, b, 5, 3, 33, 0), product(a, b, 2, 2, 7, 1), product(a, b, 4, 9, 3, 4))
print(product(a, b, 2, 2, 0, 0), product(a, b, 0, 2, 9, 0))

c = bytes(400, 37)
d = bytes(400, 91)
print(product_of_bytes(c, d, 3, 5, 32, 0), product_of_bytes(c, d, 2, 2, 5, 9))
# More than 32 bits: the cores do it.
print(product_of_bytes(c, d, 2, 2, 32, -2_147_483_648))

let s: Float32[] = Array.new(12, 0.25)
s[3] = -2
print(blocks(a, s, b, 4, 3, 3))
print(spread(a, 6, 50))

# The two ends of a row are looked at before it, and an error is still one.
try
  print(product(a, b, 3, 5, 81, 0))
catch e
  print(e)
end
