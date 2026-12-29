let x: Float32 = 1.5
y = 2.5
x = y  #! E0202 `y.to_f32`
let ys: Float32[] = [x, 1, y]  #! E0202
n = 1
n = x  #! E0202
print(x.to_f32, y.sum)  #! E0204
print([1.5].dot(ys))  #! E0202
print([true].sum, "a".dot("b"))  #! E0204 E0204
