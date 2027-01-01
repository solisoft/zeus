struct Batch
  prices: Int[]
end

original = Batch.new([120, 240])
copy = original
copy.prices[0] = 90
print(original.prices[0])
