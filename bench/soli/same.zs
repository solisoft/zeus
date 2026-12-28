# The three programs of this folder, in Zeus.

def sieve(flags: Bool[], n: Int) -> Int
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

def count_words(text: String) -> Int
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

n = 5000000
t = clock()
flags = Array.new(n + 1, true)
built = clock()
r = sieve(flags, n)
done = clock()
print("sieve, whole function:", (done - t) * 1000, "ms,", r)
print("array:", (built - t) * 1000, "ms")
print("sieve, loop only:", (done - built) * 1000, "ms,", r)

arena
  let parts: Byte[] = []
  line = "the bolt fell on the hill\n"
  for i in 0...100000
    for k in 0...line.bytesize
      parts.push(line.byte(k).to_byte)
    end
  end
  text = parts.to_s
  t = clock()
  r = count_words(text)
  print("words in text:", (clock() - t) * 1000, "ms,", r)
end
