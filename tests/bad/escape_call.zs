def pick(a: String[], b: String[]) -> String[]
  return a if a.length > b.length

  b
end

let outer: String[] = ["a"]
arena
  let inner: String[] = ["b"]
  best = pick(outer, inner)
  best[0] = "fresh #{1}"  #! E0302
end
print(outer[0])
