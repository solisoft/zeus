let outer: String[][] = [["a"]]
arena
  let inner: String[] = ["x#{1}"]
  view = outer
  view = [inner]
  view[0] = inner  #! E0302
  outer[0] = inner  #! E0302
end
print(outer[0][0])
