const LAST = 9223372036854775807

def advance(i: Int, limit: Int, x: Float)
  while i < limit and x * x <= 4.0
    x = x * x + 1.0
    i += 1
  end
  print(i)
end

def retreat(i: Int, limit: Int, active: Bool)
  while i > limit and active
    i -= 1
  end
  print(i)
end

def twice(i: Int)
  try
    while i < LAST and i > 0
      i += 1
      i += 1
    end
  catch e
    print(i, e)
  end
end

advance(LAST - 1, LAST, 0.0)
advance(0, LAST, 0.0)
retreat(-LAST, -LAST - 1, true)
twice(LAST - 1)
