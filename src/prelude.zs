# What the checker calls for values that hold others: `==`, and their texts. A
# version is compiled for each type that needs one. No program can write these
# names: they are between parentheses once read.

def same_items<T>(a: T[], b: T[]) -> Bool
  return false if a.length != b.length
  for i in 0...a.length
    return false if a[i] != b[i]
  end
  true
end

def same_pairs<K, V>(a: Hash<K, V>, b: Hash<K, V>) -> Bool
  return false if a.length != b.length
  arena
    for k in a.keys
      return false unless b.has_key(k)
      return false if a[k] != b[k]
    end
  end
  true
end

# The turns of a parallel loop that adds up are cut in parts, the same ones on
# every machine: how many, and where each one starts and ends.
def parts<T>(from: T, to: T, closed: Bool) -> T
  return 0 if to < from or to == from and not closed

  turns = to - from
  turns += 1 if closed
  [turns, 1024].min
end

def part_start<T>(from: T, to: T, closed: Bool, part: T) -> T
  turns = to - from
  turns += 1 if closed
  count = [turns, 1024].min
  from + part * (turns / count) + [part, turns % count].min
end

def part_end<T>(from: T, to: T, closed: Bool, part: T) -> T
  turns = to - from
  turns += 1 if closed
  count = [turns, 1024].min
  from + (part + 1) * (turns / count) + [part + 1, turns % count].min - 1
end

# `xs.join(by)`, and what `print` shows of an array.
def join<T>(xs: T[], by: String) -> String
  let parts: String[] = []
  for x in xs
    arena
      parts.push_copy("#{x}")
    end
  end
  parts.join(by)
end

# `[1, "a"]`, for `inspect`.
def items_inside<T>(xs: T[]) -> String
  let parts: String[] = []
  for x in xs
    arena
      parts.push_copy(x.inspect)
    end
  end
  "[" + parts.join(", ") + "]"
end

def pairs<K, V>(h: Hash<K, V>) -> String
  let parts: String[] = []
  for k in h.keys
    arena
      parts.push_copy("#{k} => #{h[k]}")
    end
  end
  "{" + parts.join(", ") + "}"
end

def pairs_inside<K, V>(h: Hash<K, V>) -> String
  let parts: String[] = []
  for k in h.keys
    arena
      parts.push_copy("#{k.inspect}: #{h[k].inspect}")
    end
  end
  "{" + parts.join(", ") + "}"
end

def perhaps<T>(x: T?) -> String
  if x == nil
    "null"
  else
    "#{x}"
  end
end

def perhaps_inside<T>(x: T?) -> String
  if x == nil
    "null"
  else
    x.inspect
  end
end

# A struct or an enum: `x.inspect` is written out here, and calls this elsewhere.
def whole<T>(x: T) -> String
  x.inspect
end
