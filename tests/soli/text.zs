def grade(n: Int) -> String
  if n >= 90
    "A"
  elsif n >= 80
    "B"
  else
    "C"
  end
end

def join(xs: String[], sep: String) -> String
  out = ""
  first = true
  for x in xs
    out = out + sep unless first
    out = out + x
    first = false
  end
  out
end

print(grade(95), grade(85), grade(5))
print(join(["un", "deux", "trois"], ", "))
name = "Zoé"
print("#{name} a #{name.length} lettres, #{1 + 1} yeux")
print("tab\tquote\" #{"in" + "ner"}")
print(5.to_s + "x", 2.5.to_s)
i = 10
while true
  i -= 3
  next if i == 4
  break if i < 2
end
print(i)
