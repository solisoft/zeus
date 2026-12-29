# The shortest digits that read back as the same number.
x = 1.0
y = 1.0
for i in 1..1074
  x = x * 0.5
  y = y * 1.9333333
  print(x) if i % 97 == 0
  print(y) if i % 97 == 0
end
print(x)
z = 1.0
for i in 1..40
  z = z * 3.99 * 0.7
  print(z, z / 7.0, 0.0 - z / 1000000.0)
end
print(0.1 + 0.2, 1.0 / 3.0, 123456789012345680.0, 999999999999999.9, 0.000001)
