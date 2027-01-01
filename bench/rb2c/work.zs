# The calculations of `bench/work.rb` in rb2c, line by line in Zeus.
const LIMIT = 800_000
const PIECES = 16
const SIDE = 512

def prime(number: Int) -> Bool
  return false if number < 2

  divisor = 2
  while divisor * divisor <= number
    return false if number % divisor == 0

    divisor += 1
  end
  true
end

export def primes(piece: Int) -> Int
  size = LIMIT / PIECES
  count = 0
  for number in piece * size...piece * size + size
    count += 1 if prime(number)
  end
  count
end

def steps(cr: Float, ci: Float) -> Int
  zr = 0.0
  zi = 0.0
  count = 0
  while count < 100 and zr * zr + zi * zi <= 4.0
    next_ = zr * zr - zi * zi + cr
    zi = 2.0 * zr * zi + ci
    zr = next_
    count += 1
  end
  count
end

export def mandel(piece: Int) -> Int
  rows = SIDE / PIECES
  total = 0
  for row in piece * rows...(piece + 1) * rows
    ci = row * 2.0 / SIDE - 1.0
    for column in 0...SIDE
      total += steps(column * 3.0 / SIDE - 2.0, ci)
    end
  end
  total
end

export def fib(number: Int) -> Int
  return number if number < 2

  fib(number - 1) + fib(number - 2)
end

# How loud a piece of sound is.
export def loudness(samples: Float[]) -> Float
  total = 0.0
  for sample in samples
    total += sample * sample
  end
  (total / samples.length).sqrt
end

def table -> Int[]
  let out: Int[] = []
  for index in 0...256
    value = index
    for _i in 0...8
      if value.odd?
        value = 0xedb88320 ^ (value >> 1)
      else
        value = value >> 1
      end
    end
    out.push(value)
  end
  out
end

# What a WebSocket does with each message.
def mask(text: Byte[]) -> Byte[]
  key = "key!".bytes
  let out: Byte[] = Array.new(text.length, 0)
  for i in 0...text.length
    out[i] = (text[i] ^ key[i % 4]).to_byte
  end
  out
end

def crc(text: Byte[], values: Int[]) -> Int
  crc = 0xffffffff
  for byte in text
    crc = values[(crc ^ byte) & 0xff] ^ (crc >> 8)
  end
  crc ^ 0xffffffff
end

export def bytes(text: Byte[]) -> Int
  crc(mask(text), table())
end

struct Order
  id: Int
  city: String
  price: Int
end

struct Total
  city: String
  price: Int
end

# Hashes, strings and JSON.
export def report(orders: String, piece: Int) -> Int
  let all: Order[] = JSON.parse(orders)
  let totals: Hash<String, Int> = {}
  for order in all
    city = order.city.upcase
    totals[city] = totals.get(city, 0) + order.price * (piece + 1)
  end
  let rows: Total[] = []
  totals.each do |city, price|
    rows.push(Total.new(city, price))
  end
  rows = rows.sort_by { |t| t.city }.sort_by { |t| -t.price }
  rows.map { |t| "#{t.city}: #{t.price}" }.join(", ").length
end
