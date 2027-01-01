export def average(prices: Int[]) -> Float
  assert(prices.length > 0, "No orders")
  prices.sum.to_f / prices.length
end
