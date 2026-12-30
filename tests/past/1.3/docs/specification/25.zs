enum Shape
  Circle(radius: Float)
  Empty
end

let shapes: Shape[] = JSON.parse("[{\"Circle\": {\"radius\": 2}}, \"Empty\", {\"Empty\": null}]")
print(JSON.stringify(shapes))
let last: Hash<Int, Int?> = JSON.parse("{\"7\": 1, \"8\": null, \"7\": 2}")
print(JSON.stringify(last), JSON.stringify([1.0, 1e16, 0.0 / 0.0]))
