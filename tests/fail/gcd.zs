# fails: integer overflow: the result does not fit in an Int at 3:7
low = -9223372036854775807 - 1
print(low.gcd(0))
