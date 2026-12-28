struct Pair
  a: String[]
  b: String[][]
end

def mix(p: Pair)
  p.b[0] = p.a  #! E0302
end

print(1)
