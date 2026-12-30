# The lines of a program call what uses the values it keeps, as a host does.
keep total = 0
keep seen: Int[] = [first()]
keep label = "#{seen.length} seen"
keep far: Int? = nil

def first -> Int
  print("made once")
  7
end

export def add(n: Int) -> Int
  total += n
  seen.push(n)
  far = n if n > (far ?? 0)
  total
end

export def shown -> String
  "#{label}: #{seen} #{total} #{far ?? -1}"
end

export def start_again
  seen.clear
  total = 5
  far = nil
end

print("before")
print(shown())
print(add(3), add(40))
for n in 1..3
  add(n)
end
print(shown())
start_again()
print(shown())

# `keep` is a name everywhere else.
keeping = [1, 2]

def keep(x: Int) -> Int
  x + 1
end

print(keep(1), keep(keeping[1]))
