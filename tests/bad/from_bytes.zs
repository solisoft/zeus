print(Float32.max)  #! E0204
print(Float32.new(3))  #! E0204
print(["a"].to_bytes)  #! E0204
print(Int16.from_bytes([1.5]))  #! E0202
print(Int16.from_bytes())  #! E0203
print("abc".to_bytes)  #! E0204
