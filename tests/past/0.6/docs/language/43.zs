order = "  2 apples, 3 pears, 1 melon\n"
total = 0
for part in order.trim.split(", ")
  words = part.split(" ")
  total += int(words[0])
end
print(total, order.includes?("pears"), order.count(","), order.index_of("3"))

accents = 0
for c in "déjà vu"
  accents += 1 if c.bytesize > 1
end
print(accents, "déjà".substring(1, 3), "report.csv".delete_suffix(".csv"))
