n = 3
x = 0.5
print(Math.sqrt(x + 1.0))  #! E0204 `(x + 1.0).sqrt`
print(Math.max(n, 4))  #! E0204 `[n, 4].max`
print(Math.pow(x, 2))  #! E0204 `x.pow(2)`
print(x.exp)  #! E0204 `Math.exp(x)`
print(Math.sine(x))  #! E0204
print(Math.tau)  #! E0204
print(Math.sin)  #! E0203
print(Math.sin(x, x))  #! E0203
print(Math.sin("a"))  #! E0202
print(Math.pi(3))  #! E0203
print(x.even?)  #! E0204
print(n.nan?)  #! E0204
print(n.gcd(x))  #! E0202
print(n.pow("a"))  #! E0202
print(n.between?(1))  #! E0203
print(n.between?("a", "b"))  #! E0202 E0202
