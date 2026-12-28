# fails: no such mode: 3 at 5:5
def mode(n: Int) -> String
  return "fast" if n == 1

    panic("no such mode: #{n}")
end

print(mode(1))
print(mode(3))
