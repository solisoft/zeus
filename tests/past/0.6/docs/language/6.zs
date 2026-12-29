def clamp(x: Int, low: Int, high: Int) -> Int
  return low if x < low
  return high if x > high

  x
end

def report(label: String, x: Int)
  print("#{label}: #{x}")
end

report("clamped", clamp(300, 0, 255))
