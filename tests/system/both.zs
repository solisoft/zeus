# Soli prints the same: files, the input, the arguments and the environment.
File.write("a.txt", "héllo\nworld\r\n\nlast")
print(File.read("a.txt").length, File.size("a.txt"))
print(File.exists("a.txt"), File.is_file("a.txt"), File.is_dir("a.txt"), File.is_dir("."))
for line in File.lines("a.txt")
  print("[#{line}]")
end
File.append("a.txt", "\nmore")
print(File.lines("a.txt").length, File.read("a.txt").ends_with?("last\nmore"))

mkdir_p("one/two")
mkdir_p("one/two")
File.copy("a.txt", "one/two/b.txt")
File.rename("one/two/b.txt", "one/c.txt")
print(File.exists("one/two/b.txt"), File.size("one/c.txt"), File.glob("one/*.txt").length)
File.delete("one/c.txt")
print(File.exists("one/c.txt"), File.glob("one/*.txt").length)
File.write("empty", "")
print(File.size("empty"), File.read("empty") == "", File.lines("empty").length)

n = 0
try
  n = File.read("one/c.txt").length
catch e
  print(e.includes?("No such file"))
end
for path in ["", "one", "one/c.txt/d", "a.txt/b"]
  print(File.exists(path), (File.read(path) rescue "cannot read"))
end
print((File.size("nope") rescue -1), n)

print(System.argv.join("|"))
print(getenv("ZEUS_TEST") ?? "none", getenv("ZEUS_NOPE") ?? "none", hasenv("ZEUS_TEST"), hasenv("ZEUS_NOPE"))
name = input("name? ") ?? "nobody"
print("<#{name}>")
print("<#{input() ?? "end"}>")
total = 0
for i in 0...3
  total += int(input() ?? "0")
end
print(total)
