let ages: Hash<String, Int> = {"ada": 36}
ages["alan"] = 41
ages["ada"] += 1
ages.each do |name, age|
  print("#{name} is #{age}")
end
print(ages.get("bob", 0), ages.has_key("bob"), ages.length)
