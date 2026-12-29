def keep(names: String[], n: Int)
  names.push("line #{n}")
end

let out: String[] = []
keep(out, 1)
arena
  keep(out, 2)  #! E0302 `push_copy`
end
print(out[0], out[1])
