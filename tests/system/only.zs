# What Soli does otherwise, or cannot do.
bytes = [104, 0, 255].map { |b| b.to_byte }
File.write("b", bytes)
File.append("b", bytes)
print(File.size("b"), File.read("b").byte(5), File.read("b").bytes.length)
for path in File.glob("[ab]*")
  print(path)
end
print(File.glob("nope*").length)

# A part of a file, or what there is of it.
File.write("part", "0123456789")
print(File.read_part("part", 3, 4), File.read_part("part", 8, 100), File.read_part("part", 10, 1).length)
print(File.read_part("part", 0, 0) == "", File.read_part("part", 99999999999, 5) == "")

# A whole character, a set, its opposite, folders, and names that hide.
mkdir_p("names/sub/deep")
for name in ["é.csv", "ab.csv", ".hid.csv", "sub/z.csv", "sub/deep/x.csv", "[1].csv"]
  File.write("names/" + name, "")
end
for pattern in ["?.csv", "[!a]*.csv", ".*", "*", "*/*.csv", "*/", "s*/*/*", "[[]*", "names", "a*b*.csv*"]
  print(pattern, File.glob("names/" + pattern).map { |p| p.delete_prefix("names/") })
end

# Copied to itself, a file stays.
File.copy("b", "./b")
print(File.size("b"))

def attempt(f: Fn() -> Void)
  try
    f()
  catch e
    print(e)
  end
end

attempt() { File.read("nope") }
attempt() { File.read(".") }
attempt() { File.read_part("part", -1, 2) }
attempt() { File.read_part("part", 1, -2) }
attempt() { File.read_part("nope", 0, 1) }
attempt() { File.read_part(".", 0, 1) }
attempt() { File.read("a\0b") }
attempt() { File.read("x" * 5000) }
attempt() { File.write("nope/a", "x") }
attempt() { File.append(".", "x") }
attempt() { File.delete("nope") }
attempt() { File.rename("nope", "a") }
attempt() { File.copy("nope", "a") }
attempt() { File.copy("b", "nope/a") }
attempt() { print(File.size("nope")) }
attempt() { mkdir_p("b") }
attempt() { mkdir_p("b/c") }
attempt() { mkdir_p("") }

# A text lives as long as the arena where it is read.
let first: String[] = []
for i in 0...3
  arena
    line = input()
    if line != nil
      first.push_copy(line)
    end
  end
end
print(first.join("|"))

# The rest of the input, all at once.
print(File.read("/dev/stdin").lines.length, input() == nil)

# Four turns that read at the same time.
sizes = Array.new(4, 0)
parallel for i in 0...sizes.length
  sizes[i] = File.read("b").bytesize + File.lines("b").length
end
print(sizes.join(" "))

def leave(code: Int) -> Int
  if code > 0
    exit(code)
  end
  code
end

try
  print(leave(0))
  leave(7)
finally
  print("never written")
end
