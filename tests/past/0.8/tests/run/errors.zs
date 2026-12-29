# What a `try` stops, and what it leaves.

# An error that the program does not throw says where it is.
def fails(what: Int) -> String
  xs = [1, 2, 3]
  ages = {"Ada" => 36}
  try
    case what
    when 0
      print(xs[what + 3])
    when 1
      print(xs[0] / (xs[1] - 2))
    when 2
      print(xs[1] % (xs[0] - 1))
    when 3
      print(ages["Bob"])
    when 4
      assert(xs.length == 4)
    when 5
      print(Array.new(xs[0] - 9, 0).length)
    when 6
      throw "a text that the program chose"
    end
  catch e
    return e
  end
  "nothing"
end

for i in 0..7
  print(fails(i))
end

# The text is whole, whatever its length.
long = ""
for i in 0...10
  long = long + "déjà vu, " + long
end
try
  throw long
catch e
  print(e.length, e == long)
end

# A method that fails changes nothing.
struct Account
  name: String
  cents: Int

  def take(n: Int)
    @cents -= n
    throw "#{@name} has no money left" if @cents < 0
  end
end

account = Account.new(name: "Ada", cents: 100)
for n in [30, 90, 20]
  try
    account.take(n)
    print("took", n)
  catch e
    print(e)
  end
end
print(account.cents)

# What the body assigns may be assigned, or not.
def first_word(texts: String[], stop: Int) -> Int
  let word: String? = nil
  count = 0
  try
    for i in 0...texts.length
      throw "stop" if i == stop

      count += 1
      word = texts[i]
    end
  catch
    count += 10
  end
  return count if word == nil

  count + word.length
end

print(first_word(["one", "three"], 0), first_word(["one", "three"], 1), first_word(["one", "three"], 5))

# It leaves arenas and loops, with a value of the function.
def search(rows: Int[][], wanted: Int) -> String
  for row in rows
    for x in row
      arena
        text = "seen #{x}"
        try
          arena
            other = "#{text} and #{wanted / x}"
            print(other)
            return "found" if x == wanted
          end
        catch
          break
        finally
          print("after", text)
        end
      end
    end
  end
  "nothing"
end

print(search([[4, 0, 5], [2, 3]], 2))

# A turn of a parallel loop has its own, and one around the loop gets the first
# error, the same as without `parallel`.
squares = Array.new(1000, 0)
parallel for i in 0...1000
  squares[i] = try
    throw "no" if i % 10 == 3

    i * i
  catch e
    -e.length
  end
end
print(squares.sum)

def slow(xs: Int[], stop: Int)
  parallel for i in 0...xs.length
    x = i
    for k in 0...20_000
      x = (x * 31 + k) % 1_000_003
    end
    throw "turn #{i}" if i >= stop

    xs[i] = x / (i - 900)
  end
end

for stop in [700, 3, 1000]
  try
    slow(squares, stop)
  catch e
    print(e)
  end
end

# In a block, and around a call that takes one.
def twice(f: Fn(Int) -> Int) -> Int
  f(1) + f(2)
end

total = 0
both = twice() { |x|
  try
    total += x
    throw "two" if x == 2

    10
  catch
    20
  end
}
print(both, total, twice() { |x| 10 / (x - 1) } rescue -1)
print([3, 0, 5].map { |x| 15 / x rescue 0 }.sum)
