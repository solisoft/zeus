# Starts itself, so that it needs no other program. Its argument is its own path,
# and the copies that it starts have more of them.
me = System.argv[0]
if System.argv.length > 1
  print("started with", System.argv.drop(2).inspect)
  System.warn("on the error output")
  exit(System.argv[1].to_i)
end

print("before")
print(System.status([me, "-", "0", "two words", "a \"quote\" and \\", "\\\\\"", "", "é*;$x"]))
print(System.status([me, "-", "3"]))
let none: String[] = []
for command in [["./nothing/here", "x"], [me, "a\0b"], none]
  try
    print(System.status(command))
  catch e
    print(e)
  end
end
System.warn("the end")
