rows = ["pear,120", "apple,240", "fig,90"]
total = 0
for row in rows
  fields = row.split(",")
  total += int(fields[1])
end
print(rows.length, total)
