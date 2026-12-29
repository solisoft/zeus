name = "Zoé"
print(name.length, name.bytesize)
print(name.byte(0), name.byteslice(0, 2))
print("a" + "b" == "ab", "a" < "b")
bytes = name.bytes
bytes[0] = 65
print(bytes.to_s)
