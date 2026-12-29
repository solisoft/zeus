struct Pair
  a: String[]
  b: String[][]
end

def mix(p: Pair)
  p.b[0] = p.a
end

let rows: String[][] = [[]]
arena
  mix(Pair.new(["a"], rows))  #! E0302
end
