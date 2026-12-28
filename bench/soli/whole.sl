# A sieve that builds its own array: Soli runs it on the VM.
def sieve(n: Int) -> Int
  flags = (0..n).map { |i| true }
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
t = clock()
r = sieve(5000000)
print("sieve, whole function:", ((clock() - t) * 1000).round, "ms,", r)
