def gcd(a: Int, b: Int) -> Int
  while b != 0
    t = a % b
    a = b
    b = t
  end
  a
end

def collatz(n: Int) -> Int
  steps = 0
  while n != 1
    if n % 2 == 0
      n = n / 2
    else
      n = 3 * n + 1
    end
    steps += 1
  end
  steps
end

def power(x: Float, n: Int) -> Float
  r = 1.0
  for i in 0...n
    r = r * x
  end
  r
end

print(gcd(1071, 462), collatz(27))
print(7 / 2, -7 / 2, 7 % 3, -7 % 3, 7 % -3)
print(power(1.1, 10), power(2.0, 70), power(0.5, 40))
print(0.1 + 0.2, 1.0 / 3.0, 100.0, 1.5, 7.5 % 2.0)
print(2.7.floor, 2.2.ceil, 2.5.round, 4.0.sqrt, 2.5.to_i)
print(1 < 2, 2 <= 1, 1.5 > 1, "a" == "b", "a" < "b")
print(true && false, true || false, !true, not false and true)
