def kind(c: Int) -> String
  case c
  when 48..57 then "digit"
  when 9, 10, 32 then "space"
  when 97...123
    "letter"
  else "other"
  end
end

word = "a 7"
print(kind(word.byte(0)), kind(word.byte(1)), kind(word.byte(2)))

n = 12
size = if n > 10
  "large"
else
  "small"
end
print(size)
