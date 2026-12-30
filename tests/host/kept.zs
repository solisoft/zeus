# What a library keeps from one call to the next, for kept.py.

struct Net
  weights: Float32[]
  memory: Float32[]
  seen: Int

  # Both loops can run on the card, which then has the last numbers.
  def step(given: Float32[]) -> Int
    weights = @weights
    memory = @memory
    count = given.length
    gpu for i in 0...memory.length
      memory[i] = memory[i] * 0.5 + weights[i] * given[i % count]
    end
    gpu for i in 0...count
      given[i] = memory[i]
    end
    @seen += 1
    @seen
  end
end

def made(size: Int) -> Net
  print("made #{size}")
  let weights: Float32[] = Array.new(size, 0)
  gpu for i in 0...size
    weights[i] = (i % 7).to_f32
  end
  Net.new(weights: weights, memory: Array.new(size, 0), seen: 0)
end

def opened(name: String) -> Int
  text = getenv(name) ?? throw "it needs a #{name}"
  text.to_i
end

keep size = 20000
keep net = made(size)
keep total = 0.0
keep words: String[] = []
keep counts: Hash<String, Int> = {}
keep level = opened("ZEUS_TEST_LEVEL")

export def step(given: Float32[]) -> Int
  net.step(given)
end

# The cores read what the card has, or write in it.
export def look(i: Int) -> Float32
  net.memory[i]
end

export def change(i: Int, x: Float32)
  net.memory[i] = x
end

export def memory -> Float32[]
  net.memory
end

# It fails after its loop: what the library keeps is as the loop left it.
export def stops(given: Float32[], at: Int) -> Int
  net.step(given)
  [1, 2, 3][at]
end

# This one uses nothing that the library keeps, and does not wait for the others.
export def twice(xs: Float32[])
  gpu for i in 0...xs.length
    xs[i] = xs[i] * 2
  end
end

export def add(word: String, x: Float) -> Int
  total += x
  words.push_copy(word) unless words.includes?(word)
  counts[word] = counts.get(word, 0) + 1
  words.length
end

export def said -> String
  "#{total} #{words.join(" ")} #{words.map { |w| counts[w].to_s }.join(" ")}"
end

export def level_up -> Int
  level += 1
  level
end
