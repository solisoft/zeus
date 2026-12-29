# fails: 32768 does not fit in Int16 at 4:7
let xs: Int16[] = [32767]
n = xs[0] + 1
print(n.to_i16)
