# A JSON value of any shape, for a program that does not declare a `Json` itself.

enum Json
  Null
  Bool(value: Bool)
  Int(value: Int)
  Float(value: Float)
  String(value: String)
  Array(items: Json[])
  Hash(pairs: Hash<String, Json>)
end

def read_any(t: String, r: Int[]) -> Json
  c = JSON.peek(t, r)
  if c == 34
    r[0] += 1
    return Json.String(JSON.text_here(t, r))
  end
  if c == 45 or c >= 48 and c <= 57
    n = JSON.whole_number(t, r)
    return Json.Int(n) if n != nil

    return Json.Float(JSON.read(t, r))
  end
  return Json.Hash(JSON.read(t, r)) if c == 123
  return Json.Array(JSON.read(t, r)) if c == 91
  return Json.Bool(JSON.read(t, r)) if c == 116 or c == 102

  JSON.word(t, r, "null")
  Json.Null
end

def put_any(w: Byte[], x: Json)
  match x
    Json.Null => JSON.append(w, "null")
    Json.Bool(v) => JSON.write(w, v)
    Json.Int(v) => JSON.write(w, v)
    Json.Float(v) => JSON.write(w, v)
    Json.String(v) => JSON.write(w, v)
    Json.Array(items) => JSON.write(w, items)
    Json.Hash(pairs) => JSON.write(w, pairs)
  end
end
