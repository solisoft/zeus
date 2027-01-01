prices = [12.5, 3.0, 8.0]
cheap = prices.filter { |p| p < 10.0 }
total = prices.reduce(fn(sum, p) sum + p, 0)
print(cheap.length, total, prices.any? { |p| p > 12.0 })

labels = prices.sort.map do |p|
  if p < 5.0
    "low"
  else
    "high"
  end
end
labels.each_with_index { |label, i| print(i, label) }
