struct User
  name: String
  age: Int
  mail: String?
end

text = "[{\"name\": \"Ada\", \"age\": 36, \"id\": 7}, {\"name\": \"Bob\", \"age\": 41, \"mail\": \"bob@example.org\"}]"
let users: User[] = JSON.parse(text)
for u in users
  print(u.name, u.age, u.mail ?? "no mail")
end
print(JSON.stringify(users))
