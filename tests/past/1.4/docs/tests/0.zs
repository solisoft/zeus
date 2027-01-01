struct Person
  name: String
  age: Int?
end

def oldest(people: Person[]) -> Int?
  let best: Int? = nil
  for p in people
    age = p.age
    next if age == nil

    best = age if best == nil or age > best
  end
  best
end

people = [Person.new(name: "Ada", age: 36), Person.new(name: "Alan")]
age = oldest(people)
if age != nil
  print("the oldest is #{age}, and next year #{age + 1}")
end
print(oldest([]) ?? 0)

found = people.find { |p| p.name == "Bob" }
print(found == nil)
