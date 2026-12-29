# Mathematics, with the names and the answers of Soli.
def near(x: Float) -> Float
  (x * 1000000000.0).round / 1000000000.0
end

for i in -3..3
  x = i.to_f * 0.7
  print(near(Math.sin(x)), near(Math.cos(x)), near(Math.tan(x)), near(Math.exp(x)))
  print(i.even?, i.odd?, i.zero?, i.positive?, i.negative?, i.between?(-1, 2), i.gcd(12), i.lcm(4))
  print(x.zero?, x.positive?, x.negative?, x.between?(-1, 1), i.pow(3), 2.pow(i.abs))
end
print(near(Math.log(2)), near(Math.log(10.0)), near(Math.log10(1000)), Math.pi, Math.e, near(2 * Math.pi))
print(2.pow(10), 2.pow(62), (-2).pow(63), (-2).pow(3), 0.pow(0), 7.pow(1), near(2.pow(0.5)))
print(Math.log(-1.0).nan?, Math.log(0.0).infinite?, Math.log(0.0).finite?, 1.5.finite?, 1.5.nan?)
r = Math.random
print(r >= 0.0 and r < 1.0)
