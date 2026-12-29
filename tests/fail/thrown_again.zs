# fails: twice: division by zero at tests/fail/thrown_again.zs:4:9 at 6:3
xs = [0]
try
  print(1 / xs[0])
catch e
  throw "twice: " + e
end
