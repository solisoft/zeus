# A library that uses the graphics card, for card.py.

# Arrays made in a loop, some gone, some of the host.
export def turns(xs: Float32[], rounds: Int) -> Float
  total = 0.0
  for round in 0...rounds
    let big: Float32[] = Array.new(xs.length * 3, 0)
    gpu for i in 0...big.length
      big[i] = (i + round).to_f32
    end
    gpu for i in 0...xs.length
      xs[i] += big[i * 3]
    end
    total += big[big.length - 1].to_f
  end
  total
end

export def twice(xs: Float32[])
  gpu for i in 0...xs.length
    xs[i] = xs[i] * 2
  end
end

# It stops after its loop, and the host has the answer of the loop.
export def then_stops(xs: Float32[], at: Int) -> Int
  gpu for i in 0...xs.length
    xs[i] = xs[i] * 2
  end
  [1, 2, 3][at]
end
