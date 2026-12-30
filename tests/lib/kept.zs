# What a library keeps from one call to the next.
struct Shelf
  names: String[]
  sizes: Hash<String, Int>
  last: String?

  def add(name: String) -> Int
    unless @sizes.has_key(name)
      @names.push_copy(name)
      @sizes[name] = 0
    end
    @sizes[name] = @sizes[name] + name.bytesize
    @names.length
  end
end

keep shelf = Shelf.new(names: [], sizes: {}, last: nil)
keep count = START
keep squares = made(count * 2)
keep steps: Float32[] = Array.new(5, 0.5)

const START = 2

def made(n: Int) -> Int[]
  let out: Int[] = []
  for i in 0...n
    out.push(i * i)
  end
  out
end

export def add(name: String) -> Int
  shelf.add(name)
end

export def names -> String
  shelf.names.map { |n| "#{n}=#{shelf.sizes[n]}" }.join(",")
end

export def next_one -> Int
  count += 1
  squares.push(count)
  squares.length
end

# It changes what is kept before it fails.
export def falls(at: Int) -> Int
  count += 10
  squares[at]
end

export def counted -> Int
  count
end

export def moved(by: Float32) -> Float32[]
  parallel for i in 0...steps.length
    steps[i] = steps[i] + by
  end
  steps
end

# A call that never ends by itself does not lose what is kept.
export def deep(n: Int) -> Int
  count = 1000
  down(n)
end

def down(n: Int) -> Int
  return 0 if n == 0

  down(n + 1) + n
end
