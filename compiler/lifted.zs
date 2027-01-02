# What a loop of the graphics card computes again at each turn, and does not have
# to: the drivers leave it there. `xs[(t * heads + h) * part + i]` is one number for
# all the turns of a loop on `i`, and `i`.
#
# An index is a sum of products. Each one is computed before the largest loop that
# does not change it, and so is what multiplies a counter.

# The loops around a line, from the outside.
struct Lifted
  loops: LoopAround[]
  # How many names there are.
  names: Int[]
end

struct LoopAround
  # The variables that a turn sets.
  sets: Hash<Int, Bool>
  # What is computed before it.
  before: NamedValue[]
end

struct NamedValue
  name: String
  value: String
end

# A name, and how many loops around change it.
struct Factor
  level: Int
  name: String
end

# A product, and how many times it is there, on 32 bits. A sum is a list of them, in
# order.
struct Product
  by: Factor[]
  times: Int
end

def new_lifted -> Lifted
  Lifted.new([], [0])
end

def _before?(a: Factor[], b: Factor[]) -> Bool
  for i in 0...[a.length, b.length].min
    return a[i].level < b[i].level if a[i].level != b[i].level
    return a[i].name < b[i].name if a[i].name != b[i].name
  end
  a.length < b.length
end

# All of it goes around past 32 bits, as the numbers of a card do: only the answer
# has to fit.
def _round(n: Int) -> Int
  ((n + 0x80000000) & 0xffffffff) - 0x80000000
end

def _add_product(out: Product[], p: Product)
  at = out.length
  for i in 0...out.length
    if out[i].by == p.by
      out[i].times = _round(out[i].times + p.times)
      return
    end
    if _before?(p.by, out[i].by)
      at = i
      break
    end
  end
  out.push(p)
  for i in 1..out.length - 1 - at
    k = out.length - i
    out[k] = out[k - 1]
  end
  out[at] = p
end

def number_sum(n: Int) -> Product[]
  [Product.new([], n)]
end

def plus_sum(a: Product[], b: Product[], times: Int) -> Product[]
  out = a.slice(0)
  for p in b
    _add_product(out, Product.new(p.by, _round(p.times * times)))
  end
  out
end

# `nil` when that is longer than what it comes from.
def times_sum(a: Product[], b: Product[]) -> Product[]?
  let out: Product[] = []
  for x in a
    for y in b
      _add_product(out, Product.new(_in_order(x.by, y.by), _round(x.times * y.times)))
    end
  end
  return nil if out.length > 8

  out
end

def _in_order(a: Factor[], b: Factor[]) -> Factor[]
  let out: Factor[] = []
  i = 0
  for y in b
    while i < a.length and not _before?([y], [a[i]])
      out.push(a[i])
      i += 1
    end
    out.push(y)
  end
  while i < a.length
    out.push(a[i])
    i += 1
  end
  out
end

def enter_turns(l: Lifted, sets: Hash<Int, Bool>)
  l.loops.push(LoopAround.new(sets, []))
end

# What to compute before the loop that ends.
def leave_turns(l: Lifted) -> NamedValue[]
  l.loops.pop.before
end

# A name in a sum. `var` is the variable, or -1 when no loop sets it.
def name_sum(l: Lifted, var: Int, name: String) -> Product[]
  level = 0
  for i in 0...l.loops.length
    level = i + 1 if l.loops[i].sets.has_key(var)
  end
  [Product.new([Factor.new(level, name)], 1)]
end

def _no_products(l: Lifted) -> Product[]
  []
end

# How to write it inside all the loops.
def write_sum(l: Lifted, sum: Product[]) -> String
  # A number stays at the end: an instruction that reads can add it.
  number = 0
  rest = _no_products(l)
  for p in sum
    if p.by.empty?
      number = p.times
    else
      rest.push(p)
    end
  end
  text = _inside(l, rest, l.loops.length)
  return "#{number}" if text == "0"
  return text if number == 0

  "(#{text} + #{number})"
end

# What some factors are multiplied by.
struct PartOf
  by: Factor[]
  times: Product[]
end

# The same inside `depth` loops.
def _inside(l: Lifted, sum: Product[], depth: Int) -> String
  let parts: PartOf[] = []
  for p in sum
    next if p.times == 0

    here = p.by.filter { |f| f.level == depth }
    rest = Product.new(p.by.filter { |f| f.level != depth }, p.times)
    k = -1
    at = parts.length
    for i in 0...parts.length
      k = i if parts[i].by == here
      at = i if at == parts.length and _before?(here, parts[i].by)
    end
    if k >= 0
      _add_product(parts[k].times, rest)
      next
    end
    one = PartOf.new(here, [rest])
    parts.push(one)
    for i in 1..parts.length - 1 - at
      j = parts.length - i
      parts[j] = parts[j - 1]
    end
    parts[at] = one
  end
  let out: String[] = []
  for part in parts
    all = part.by.map { |f| f.name }
    # With no loop left, what remains is a number.
    times = ""
    if part.times.length == 1 and part.times[0].by.empty?
      times = "#{part.times[0].times}"
    else
      times = _lift(l, part.times, depth)
    end
    all.push(times) if times != "1" or all.empty?
    if all.length == 1
      out.push(all[0])
    else
      out.push("(#{all.join(" * ")})")
    end
  end
  return "0" if out.empty?
  return out[0] if out.length == 1

  "(#{out.join(" + ")})"
end

# The name of a value that is computed before the last of these loops.
def _lift(l: Lifted, sum: Product[], depth: Int) -> String
  text = _inside(l, sum, depth - 1)
  return text unless text.starts_with?("(")

  for known in l.loops[depth - 1].before
    return known.name if known.value == text
  end
  l.names[0] += 1
  name = "h#{l.names[0]}"
  l.loops[depth - 1].before.push(NamedValue.new(name, text))
  name
end
