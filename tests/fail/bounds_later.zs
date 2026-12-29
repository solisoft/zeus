# fails: index 3 is out of bounds (length 3) at 6:13
# Checked before the loop, and still an error of its own turn.
def sum(xs: Int[], n: Int) -> Int
  t = 0
  for i in 0...n
    t += xs[i]
  end
  t
end

print(sum([1, 2, 3], 3))
print(sum([1, 2, 3], 4))
