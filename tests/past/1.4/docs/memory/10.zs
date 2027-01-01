struct Shelf
  names: String[]
  sold: Hash<String, Int>

  def sell(name: String, count: Int) -> Int
    @names.push_copy(name) unless @sold.has_key(name)
    @sold[name] = @sold.get(name, 0) + count
    @sold[name]
  end
end

keep shelf = Shelf.new(names: opened(), sold: {})
keep calls = 0

def opened -> String[]
  print("open the shop")
  []
end

export def sell(name: String, count: Int) -> Int
  calls += 1
  shelf.sell(name, count)
end

export def report -> String
  "#{calls} calls, #{shelf.names.join(" and ")}"
end

print(sell("figs", 3))
print(sell("pears", 1), sell("figs", 2))
print(report())
