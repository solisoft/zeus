# fails: integer overflow: the result does not fit in an Int at 7:8
# A short `if` computes what it adds even when it does not add it. What is too
# large must still stop the program, and only when it is added.
def add(big: Int, go: Bool) -> Int
  n = 0

  n += big * 3 if go
  n
end

print(add(2, true))
print(add(4611686018427387904, false))
print(add(4611686018427387904, true))
