struct Order
  cents: Int
end

let order: Order = JSON.parse("{\"cents\":450}")
print(order.cents)
