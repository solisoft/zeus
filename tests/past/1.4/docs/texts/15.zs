struct Item
  name: String
  count: Byte
end

struct Order
  items: Item[]
end

def order(text: String)
  try
    let o: Order = JSON.parse(text)
    print(o.items.length)
  catch e
    print(e)
  end
end

order("{\"items\": [{\"name\": \"pear\", \"count\": 300}]}")
order("{\"items\": [{\"name\": \"pear\"}]}")
order("{\"items\": [}")
