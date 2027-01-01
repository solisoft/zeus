# Numbers as their bits, and as texts that the language does not write by itself.

const _LOW = 0xffffffff

# The 64 bits of a number in base 16.
def hex64(n: Int) -> String
  high = (n >> 32) & _LOW
  digits = high.to_s(16).lpad(8, "0") + (n & _LOW).to_s(16).lpad(8, "0")
  "0x" + digits.upcase
end

def float_bits(x: Float) -> Int
  Int.from_bytes([x].to_bytes)[0]
end

# The bits of the `Float16` that is the nearest to a number.
def half_bits(x: Float) -> Int
  let one: Float16[] = [x.to_f16]
  bytes = one.to_bytes
  bytes[0] + bytes[1] * 256
end

# The 64 bits of a number without a sign, in base 10.
def unsigned(n: Int) -> String
  return n.to_s if n >= 0

  billion = 1_000_000_000
  high = (n >> 32) & _LOW
  rest = ((high % billion) << 32) + (n & _LOW)
  left = ((high / billion) << 32) + rest / billion
  "#{left}#{(rest % billion).to_s.lpad(9, "0")}"
end

# The low 64 bits of a product.
def _times(a: Int, b: Int) -> Int
  # Both in parts of 32 bits: what is above the 64 bits is left out.
  low = _half_times(a & _LOW, b & _LOW)
  across = _half_times((a >> 32) & _LOW, b & _LOW)
  other = _half_times(a & _LOW, (b >> 32) & _LOW)
  _plus(low, _plus(across, other) << 32)
end

# The low 64 bits of the product of two numbers of 32 bits.
def _half_times(a: Int, b: Int) -> Int
  # `b` in two parts, so that nothing is too large on the way.
  _plus((a * (b >> 16)) << 16, a * (b & 0xffff))
end

# The low 64 bits of a sum.
def _plus(a: Int, b: Int) -> Int
  low = (a & _LOW) + (b & _LOW)
  high = ((a >> 32) & _LOW) + ((b >> 32) & _LOW) + (low >> 32)
  (high << 32) | (low & _LOW)
end

# A number for a text, the same on every machine (FNV-1a).
def mix(from: Int, text: String) -> Int
  h = 0xcbf29ce484222325 ^ _times(from, 0x9e3779b97f4a7c15)
  for i in 0...text.bytesize
    h = _times(h ^ text.byte(i), 0x100000001b3)
  end
  # Its low bits are weaker.
  h ^ ((h >> 32) & _LOW)
end

# A text for LLVM, between quotes.
def quoted_bytes(text: String, zero: Bool) -> String
  let out: Byte[] = []
  for c in "c\"".bytes
    out.push(c)
  end
  for i in 0...text.bytesize
    _escaped(out, text.byte(i), text.byte(i) >= 127)
  end
  _escaped(out, 0, true) if zero
  out.push(34.to_byte)
  out.to_s
end

# A name for LLVM, between quotes.
def quoted_name(name: String) -> String
  quoted_bytes(name, false).byteslice(1, name.bytesize * 3 + 2)
end

const _DIGITS = "0123456789ABCDEF"

def _escaped(out: Byte[], b: Int, far: Bool)
  if b < 32 or far or b == 34 or b == 92
    out.push(92.to_byte)
    out.push(_DIGITS.byte(b >> 4).to_byte)
    out.push(_DIGITS.byte(b & 15).to_byte)
  else
    out.push(b.to_byte)
  end
end
