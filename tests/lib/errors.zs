# Errors that a function catches, for whoever calls it.
def check(x: Int, limit: Int)
  throw "#{x} is over #{limit}" if x > limit
end

export def count_over(xs: Int[], limit: Int) -> Int
  over = 0
  for x in xs
    try
      check(x, limit)
    catch
      over += 1
    end
  end
  throw "#{over} are over #{limit}" if over > 3

  over
end

def down(n: Int) -> Int
  return 0 if n == 0

  1 + down(n - 1)
end

export def depth(n: Int) -> String
  try
    "#{down(n)}"
  catch e
    "#{e}, and then #{down(3)}"
  end
end

# The host prints, and may fail: this is not an error of the program.
export def says(text: String) -> String
  try
    print(text)
    throw "said" if text != ""

    "silent"
  catch e
    e
  end
end

export def room(n: Int) -> Int
  try
    Array.new(n, 0).length
  catch
    -1
  end
end

# The host prints before the function writes.
export def writes_and_says(xs: Int[], text: String) -> Int
  print(text)
  xs[0] += 2
  xs[0]
end
