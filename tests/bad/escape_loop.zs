let outer: String[] = ["a"]
arena
  let ys: String[] = ["b"]
  for i in 0..1
    ys[0] = "fresh #{i}"
    ys = outer  #! E0302
  end
end
print(outer[0])
