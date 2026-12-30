# A program that had a `Json`, a `JSON` or a `json_items` before the language
# had some keeps them.
struct Json
  a: Int
end

const JSON = 3

def json_items<JSON>(xs: JSON[]) -> JSON
  xs[0]
end

print(Json.new(2), JSON + 1, JSON.pow(2), json_items([5]))
