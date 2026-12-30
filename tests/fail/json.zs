# fails: JSON: users[1].age is "x", and an Int is needed at 11:16
struct User
  age: Int
end

struct Doc
  users: User[]
end

text = "{\"users\": [{\"age\": 1}, {\"age\": \"x\"}]}"
let doc: Doc = JSON.parse(text)
print(doc)
