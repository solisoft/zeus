nan = 0.0 / 0.0
print(-7 / 2, -7 % 2, 7 % -2, -7.5 % 2.0)
print(1 << 65, -8 >> 1, -2.pow(2), 6 & 3 == 2)
print(nan == nan, [1.0, nan].min, [nan, 1.0].min, [3.0, nan, 1.0].sort)
print(9223372036854775807 + 1 rescue 0)
