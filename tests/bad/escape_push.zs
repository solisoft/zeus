def keep(names: String[], n: Int)
  names.push("line #{n}")  #! E0302
end

let out: String[] = []
keep(out, 1)
print(out[0])
