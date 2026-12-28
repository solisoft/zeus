# The same loop over an array it is given: Soli compiles it (3.11.4).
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
n = 5000000
t = clock()
flags = (0..n).map { |i| true }
built = clock()
r = sieve(flags, n)
print("array:", ((built - t) * 1000).round, "ms")
print("sieve, loop only:", ((clock() - built) * 1000).round, "ms,", r)
