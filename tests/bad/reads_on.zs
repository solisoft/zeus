# The rest of a line is read after a mistake that changes nothing to its shape,
# so that no other mistake comes from it.
def one(a: Int) -> Int
  a
end

while one(a: 1) [  #! E0101
  1
] == 2
  print("never")
end

let prices: Hash<String, Int> = {
  apple: 1,  #! E0101
  pear: 2  #! E0101
}
print(prices)

for x in one(fn() {
  3 ??= 4  #! E0207
  try
    print("a")
  finally
    print("b")
  end
})
  print(x)
end
