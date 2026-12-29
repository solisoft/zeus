struct Range
  low: Int
  high: Int
end

def bounds(text: String) -> Range
  arena
    bytes = text.bytes
    low = 255
    high = 0
    for b in bytes
      low = b.to_i if b < low
      high = b.to_i if b > high
    end
    return Range.new(low, high)
  end
end

r = bounds("thunder")
print(r.low, r.high)
