# fails: a key was added to the hash during a loop over it at 3:1
h = {"a": 1}
h.each do |k, v|
  h["b"] = v
end
