# The same program in Soli prints the same.
let ages: Hash<String, Int> = {"ada": 36, "alan" => 41}
ages["grace"] = 85
ages["alan"] += 1
print(ages["alan"], ages.length, len(ages), ages.has_key("ada"), ages.has_key("bob"))
print(ages.get("bob", 0), ages.get("ada", 0))
ages.delete("ada")
ages.delete("nobody")
ages["ada"] = 37
ages.each do |name, age|
  next if age > 80

  print("#{name} is #{age}")
end
for name in ages
  print(name, ages[name])
end
let names: Hash<Int, String> = {1 => "one", 2 => "two"}
names[-5] = "minus five"
print(names[-5], names.keys.length, names.values[0], names.keys[2])
let groups: Hash<String, Int[]> = {}
for n in 1..5
  key = "even"
  key = "odd" if n % 2 == 1
  groups[key] = [] unless groups.has_key(key)
  groups[key].push(n)
end
print(groups["odd"].length, groups["even"][1])
total = 0
[1, 2, 3, 4].each do |x|
  break if x == 4

  total += x
end
print(total)
let nested: Hash<String, Hash<String, Int>> = {"a": {"b": 1}}
nested["a"]["c"] = 2
print(nested["a"]["b"] + nested["a"]["c"])
