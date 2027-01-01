export def total(prices: Int[]) -> Int
  prices.sum
end

export def risk(prices: Int[]) -> Int
  sum = 0
  for lag in 1...129
    for i in lag...prices.length
      diff = prices[i] - prices[i - lag]
      sum += diff * diff
    end
  end
  sum
end
