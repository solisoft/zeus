# The same work again, called from Soli with Zeus.load, copies included.
z = Zeus.load("kernels")
n = 5000000
flags = (0..n).map { |i| true }
t = clock()
r = z.sieve(flags, n)
print("array passed:", ((clock() - t) * 1000).round, r)
t = clock()
r = z.sieve_alone(n)
print("array kept in Zeus:", ((clock() - t) * 1000).round, r)
text = "the bolt fell on the hill\n" * 100000
t = clock()
r = z.words_in(text)
print("words, String:", (clock() - t) * 1000, r)
t = clock()
r = z.count_words(text)
print("words, Byte[]:", (clock() - t) * 1000, r)
t = clock()
total = 0
for i in 0...1000000
  total = z.add(total, i)
end
print("one million calls, ns each:", ((clock() - t) * 1000).round, total)
