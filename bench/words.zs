# Text work: build a line, cut it into words and add up the numbers in it.
# Every round allocates, and its arena frees everything at once.
def number(s: String) -> Int
  n = 0
  for i in 0...s.bytesize
    c = s.byte(i)
    return 0 if c < 48 or c > 57
    n = n * 10 + c - 48
  end
  n
end

def split(s: String) -> String[]
  let out: String[] = []
  start = 0
  for i in 0..s.bytesize
    if i == s.bytesize or s.byte(i) == 32
      out.push(s.byteslice(start, i - start))
      start = i + 1
    end
  end
  out
end

total = 0
for i in 0...3000000
  arena
    line = "id #{i} qty #{i % 97} ok"
    for w in split(line)
      total += number(w)
    end
  end
end
print(total)
