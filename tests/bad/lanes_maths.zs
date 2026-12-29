v = Float32x8.new(1)
print(Math.exp(v), Math.tanh(v).sum)
print(Math.sin(v))  #! E0202
print(Math.exp(Floatx4.new(1)))  #! E0202
print(Math.atan2(v, v))  #! E0202
bytes = "abc".bytes
print(bytes.to_str)  #! E0204 `to_s`
