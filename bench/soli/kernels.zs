# Called by calls.sl, from Soli.

export def sieve(flags: Bool[], n: Int) -> Int
  count = 0
  i = 2
  while i <= n
    if flags[i]
      count += 1
      j = i * i
      while j <= n
        flags[j] = false
        j += i
      end
    end
    i += 1
  end
  count
end

export def sieve_alone(n: Int) -> Int
  arena
    flags = Array.new(n + 1, true)
    return sieve(flags, n)
  end
end

export def count_words(text: Byte[]) -> Int
  n = 0
  inside = false
  for b in text
    space = b == 32 or b == 10
    n += 1 if not space and not inside
    inside = not space
  end
  n
end

export def words_in(text: String) -> Int
  n = 0
  inside = false
  for i in 0...text.bytesize
    b = text.byte(i)
    space = b == 32 or b == 10
    n += 1 if not space and not inside
    inside = not space
  end
  n
end

export def add(a: Int, b: Int) -> Int
  a + b
end
