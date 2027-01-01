def names(j: Json) -> String[]
  match j
    Json.Hash(pairs) => pairs.keys
    Json.Array(items) => ["#{items.length} items"]
    Json.Null | Json.Bool(_) | Json.Int(_) | Json.Float(_) | Json.String(_) => []
  end
end

any = JSON.parse("{\"id\": 7, \"tags\": [\"a\", 2.5, null]}")
print(names(any))
print(any)
print(JSON.stringify(Json.Array([Json.Int(1), Json.Null])))
