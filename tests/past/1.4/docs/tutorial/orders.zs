struct Summary
  count: Int
  cents: Int
end

def read_orders(path: String) -> Summary
  count = 0
  total = 0
  for line in File.lines(path)
    arena
      fields = line.split(",")
      if fields.length != 2
        throw "Expected a name and a price on line #{count + 1}"
      end
      total += int(fields[1])
      count += 1
    end
  end
  Summary.new(count, total)
end

orders = read_orders("orders.csv")
if orders.count > 0
  print(orders.cents.to_f / orders.count)
else
  print("No orders")
end
