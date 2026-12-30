# With a `Json` of its own, a program reads and writes in the types that it says.
struct Json
  a: Int
end

let one: Json = JSON.parse("{\"a\": 1}")
print(one, JSON.stringify([one]))
