def largest<T>(xs: T[]) -> T
  best = xs[0]
  for x in xs
    best = x if x > best
  end
  best
end

def group<T, K>(xs: T[], key: Fn(T) -> K) -> K[]
  let keys: K[] = []
  for x in xs
    k = key(x)
    keys.push(k) unless keys.any? { |other| other == k }
  end
  keys
end

print(largest([3, 9, 2]), largest(["fig", "pear"]))
print(group([1, 2, 3, 4]) { |n| n % 2 == 0 }.length)
