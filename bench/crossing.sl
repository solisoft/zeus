# When does a call to native code pay? Each function in Soli, then in Zeus, for
# more and more things to work on.
#
#     mkdir -p native
#     zeus build bench/crossing.zs --lib -o native/libcrossing.so
#     soli bench/crossing.sl
native = Zeus.load("crossing")

def total(xs: Array) -> Float
  sum = 0.0
  i = 0
  while i < len(xs)
    sum += xs[i]
    i += 1
  end
  sum
end

def total_typed(xs: Float[]) -> Float
  sum = 0.0
  i = 0
  n = xs.length
  while i < n
    sum = sum + xs[i]
    i = i + 1
  end
  sum
end

# Nanoseconds for one call: the median of 9 samples, each of 2 ms or more. The
# loop itself is taken away.
def time(work) -> Float
  calls = 1
  took = 0.0
  while true
    start = DateTime.microtime()
    i = 0
    while i < calls
      work()
      i += 1
    end
    took = DateTime.microtime() - start
    break if took > 2000
    calls = took < 200 ? calls * 10 : (calls * 2500.0 / took).ceil
  end
  samples = []
  for k in 0...9
    start = DateTime.microtime()
    i = 0
    while i < calls
      work()
      i += 1
    end
    samples.push((DateTime.microtime() - start) * 1000.0 / calls)
  end
  samples.sort[4]
end

def show(what: String, size, ns: Float)
  print(what.ljust(34) + str(size).rjust(8) + str(ns.round).rjust(12))
end

def random_floats(n: Int)
  out = []
  x = 12345
  for i in 0...n
    x = (x * 1103515245 + 12345) % 2147483648
    out.push(x / 2147483648.0)
  end
  out
end

empty = time(fn() { nil })
show("an empty function of Soli", "", empty)
show("DateTime.microtime", "", time(fn() { DateTime.microtime() }) - empty)
show("a call", "", time(fn() { native.nothing(1) }) - empty)
for n in [1, 16, 1024, 131072]
  xs = random_floats(n)
  flat = Floats.from_array(xs)
  ints = (0...n).map { |i| i % 256 }
  text = "a" * n
  marks = ints.map { |i| i }
  data = Bytes.from_array(ints)
  show("floats, an array", n, time(fn() { native.look(xs) }) - empty)
  show("floats, a Floats", n, time(fn() { native.look(flat) }) - empty)
  show("integers that change, an array", n, time(fn() { native.look_back(marks) }) - empty)
  show("bytes, a string", n, time(fn() { native.look_bytes(text) }) - empty)
  show("bytes, a Bytes", n, time(fn() { native.look_bytes(data) }) - empty)
  show("bytes, an array", n, time(fn() { native.look_bytes(ints) }) - empty)
  show("sum in Zeus, an array", n, time(fn() { native.total(xs) }) - empty)
  show("sum in Zeus, a Floats", n, time(fn() { native.total(flat) }) - empty)
  show("sum in Soli, a loop", n, time(fn() { total(xs) }) - empty)
  show("sum in Soli, typed", n, time(fn() { total_typed(xs) }) - empty)
  show("sum in Soli, xs.sum", n, time(fn() { xs.sum }) - empty)
end
