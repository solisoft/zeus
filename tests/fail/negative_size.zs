# fails: an array cannot have a negative length at 3:6
n = 0 - 4
xs = Array.new(n, 1)
print(xs.length)
