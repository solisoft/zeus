# Zeus in 15 minutes

Build a command-line tool that reads a file of orders and reports the average order value. Then expose the calculation to another language. You need [Zeus and Clang](/docs/getting-started). You can also [try a mean in the browser](/docs/playground#mean-of-a-sample).

## 1. Count the orders

Save this program as `orders.zs`. Each line holds a product name and an integer price in cents. This small CSV format has no header, quoted fields or commas inside product names.

```zeus run
rows = ["pear,120", "apple,240", "fig,90"]
total = 0
for row in rows
  fields = row.split(",")
  total += int(fields[1])
end
print(rows.length, total)
```

```output
3 450
```

Run `zeus run orders.zs`. The compiler infers `String[]` for the rows and `Int` for the total. The first field is at index zero. Change the price of an apple and check the new total.

## 2. Read a file and reject bad rows

Create `orders.csv` in the same directory.

```text
pear,120
apple,240
fig,90
```

Replace the program with this version. The `arena` releases the temporary fields after each row. Only the integer price leaves it.

```zeus in orders.zs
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
```

```bash
zeus check orders.zs
zeus build orders.zs
./orders
```

The mean is 150 cents. Remove the comma on the second line and run the executable again. The error should point to line 2 in the data. Restore the comma before continuing. A nonnumeric price fails at `int`. See [handling errors](/docs/tests#errors).

## 3. Share the calculation

Separate file handling from arithmetic. Save this function as `prices.zs`. An outside caller supplies a single array of prices and gets one number back.

```zeus in prices.zs
export def average(prices: Int[]) -> Float
  assert(prices.length > 0, "No orders")
  prices.sum.to_f / prices.length
end
```

```bash
zeus build prices.zs --lib -o libprices.so
```

With the [Ruby binding](/docs/ruby#install-the-gem-locally) installed, run the following command on Linux from the directory containing the library.

```bash
ruby -rzeus -e 'p Zeus.load("./libprices.so").average([120, 240, 90])'
```

Expect `150.0`. Try an empty array to see the assertion become a Ruby exception. When the data already lives in a file, the first tool avoids passing a whole array across the language boundary. When it lives in an application, the library lets the application keep control of input and output.

## Next steps

[Add a test](/docs/tests#tests), [use another host language](/docs/integrations) or [look up array operations](/docs/api#array-sum).
