let xs: Int[] = [5, 3]
xs.push(9)
swap(xs, 0, 1)
grid = Array.new(3, 0.5)
print(xs[0], xs[-1], xs.length, grid.length)
print(xs.pop, xs.length)

same = xs
same[0] = 100
print(xs[0])
