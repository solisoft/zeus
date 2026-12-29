File.reed("a")  #! E0204 `read`
print(File.exists?("a"))  #! E0204 `exists`
print(File.read, File.read("a", "b"))  #! E0203 E0203
File.write("a", 5)  #! E0202 `5.to_s`
print(System.args.length)  #! E0204 `argv`
line = input  #! E0201
print(input().length)  #! E0215
print(getenv("HOME").length, getenv(), hasenv(1))  #! E0215 E0203 E0202
done = File.write("a", "b")  #! E0202
exit("a")  #! E0202
exit()  #! E0203
let f: File = 5  #! E0201

def input -> Int  #! E0207
  1
end
