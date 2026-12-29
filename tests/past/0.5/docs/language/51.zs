File.write("prices.csv", "pear,3\napple,12\nfig\n")
total = 0
for line in File.lines("prices.csv")
  fields = line.split(",")
  if fields.length == 2
    total += int(fields[1])
  end
end
print(total, File.exists("prices.csv"))

path = System.argv.first ?? "nothing.csv"
try
  print(File.read(path).length)
catch e
  print(e)
end
