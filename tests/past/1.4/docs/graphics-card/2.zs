def spread(heat: Float32[], steps: Int) -> Float32[]
  n = heat.length
  now = heat
  let after: Float32[] = Array.new(n, 0)
  for step in 0...steps
    gpu for i in 0...n
      left = now[[i - 1, 0].max]
      right = now[[i + 1, n - 1].min]
      after[i] = (left + now[i] * 2 + right) / 4
    end
    before = now
    now = after
    after = before
  end
  now
end

print(spread([0, 0, 64, 0, 0], 2))
