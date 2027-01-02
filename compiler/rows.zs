# Which elements of an array belong to one turn of a parallel loop: `xs[i]`, or a
# row, `xs[i * n + j]` where `j` is one of `0...n`. No other turn has them. A row
# can have rows itself, as in `xs[(i * n + j) * m + k]`. A turn can have a column
# too, `xs[j * n + i]`, when the loop is on `0...n`, or several of them side by
# side, `xs[(j * n + i) * m + k]` where `k` is one of `0...m`. All of them can go
# after a start that is the same for all the turns, as in `xs[start + i]`. A row
# can also be used from some place on, as in `xs[i * n + from + j]`: the program
# then checks that it stays in the row.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"

# A product: a number, times what the program does not write as a number.
struct Term
  times: Int
  by: Int[]
end

# Products that are added up, and a number.
struct Sum
  parts: Term[]
  number: Int
end

# A counter in an index: what it is multiplied by, and what it stays below.
struct Counter
  part: Term
  count: Int
end

# The elements of a row from the sum of `from` on: `last` more than the largest
# place of the counters has to stay in the `size` of the row.
struct Within
  at: Span
  from: Term[]
  counters: Counter[]
  last: Int
  size: Term
end

enum Need
  # It is not 0: the rows are that many times what a turn has.
  Some(value: Int)
  # What a turn uses stays in its row.
  Inside(row: Within)
end

enum OwnForm
  Item
  # A row of this many elements.
  Row(size: Term)
  # A column of a table with rows of this many elements.
  Column(wide: Term)
  # The same, when each element is itself this many.
  Band(wide: Term, size: Term)
end

# What a turn has of an array from outside. Two turns never have the same
# element, as long as all of them have equal ones.
struct Own
  form: OwnForm
  # What comes before the first turn, for all of them.
  start: Sum
  # What the program has to check for that to be right.
  needs: Need[]
end

struct Rows
  m: Module
  turn: Int
  # The variables of the turn: from the first to the one before the last. With
  # `own` at -1, they are its number and those that it sets.
  own: Int
  own_end: Int
  # The turns are those of `0...wide`, or some of them. -1 without one.
  wide: Int
  # How many statements set each variable.
  sets: Hash<Int, Int>
  # The value of the variables that one statement sets.
  values: Hash<Int, Int>
  # The loops that never count below 0, and the number they stop before.
  loops: Hash<Int, Int>
end

# `body` is what a turn does.
def new_rows(m: Module, turn: Int, own: Int, own_end: Int, wide: Int, body: Int[]) -> Rows
  r = Rows.new(m, turn, own, own_end, wide, {}, {}, {})
  let counts: Int[][] = []
  walk(m, body) do |n|
    match n
      Node.Sets(v, _) => begin
        r.sets[v] = (r.sets.get(v) ?? 0) + 1
      end
      Node.Value(v, e) => begin
        r.values[v] = e
      end
      Node.Counts(v, from, to) => counts.push([v, from, to]),
      _ => begin
      end
    end
  end
  let good: Int[][] = counts.filter { |one| _positive?(r, one[1], one[2]) }
  for one in good
    r.loops[one[0]] = one[2]
  end
  r
end

def own_var?(r: Rows, v: Int) -> Bool
  return v == r.turn or r.sets.has_key(v) if r.own < 0

  v >= r.own and v < r.own_end
end

# The place of the `count` elements that start at `idx`, if they are all of this
# turn.
def own_of(r: Rows, idx: Int, count: Int) -> Own?
  all = _terms(r, idx)
  return nil if all == nil

  let needs: Need[] = []
  let start: Term[] = []
  form = _shape_of(r, all, count, needs)
  return Own.new(form, Sum.new(start, 0), needs) if form != nil

  # What is the same for all the turns goes in the start, and a number only if it
  # has to: in `xs[i * 4 + 1]` it is a place in the row.
  numbers = all.filter { |t| t.by.empty? }
  named = all.filter { |t| not t.by.empty? }
  start = named.filter { |t| _all_stay?(r, t) }
  rest = named.filter { |t| not _all_stay?(r, t) }
  unless start.empty?
    form = _shape_of(r, rest + numbers, count, needs)
    return Own.new(form, Sum.new(start, 0), needs) if form != nil
  end
  number = 0
  for n in numbers
    more = add_fits(number, n.times)
    return nil if more == nil

    number = more
  end
  form = _shape_of(r, rest, count, needs)
  return Own.new(form, Sum.new(start, number), needs) if form != nil

  row = _within(r, rest + numbers, start, count, r.m.exprs[idx].at)
  return nil if row == nil

  Own.new(OwnForm.Row(row.size), Sum.new([], 0), [Need.Inside(row)])
end

# The row of a turn, used after `from` elements of it. Only the program knows if
# that stays in the row.
def _within(r: Rows, sum: Term[], from: Term[], count: Int, at: Span) -> Within?
  all = _counters(r, sum, count)
  return nil if all == nil or from.empty?

  let counters: Counter[] = []
  for one in all.counters
    last = value_in(r, one.count)
    return nil unless _stays?(r, last)

    counters.push(Counter.new(one.part, last))
  end
  Within.new(at, from, counters, all.stop - 1, all.row)
end

# ---- numbers that may not fit -----------------------------------------------

def add_fits(a: Int, b: Int) -> Int?
  try
    return a + b
  catch
    return nil
  end
end

def times_fits(a: Int, b: Int) -> Int?
  try
    return a * b
  catch
    return nil
  end
end

# ---- products ---------------------------------------------------------------

# Both products, as one.
def _times(a: Term, b: Term) -> Term?
  n = times_fits(a.times, b.times)
  return nil if n == nil

  Term.new(n, a.by + b.by)
end

# What is left of `all` without each of `some`, or nil when one is not there.
def _without(m: Module, all: Int[], some: Int[]) -> Int[]?
  left = all.slice(0)
  for e in some
    k = -1
    for i in 0...left.length
      k = i if k < 0 and same_value?(m, e, left[i])
    end
    return nil if k < 0

    left[k] = left[-1]
    left.pop
  end
  left
end

def _same_term?(m: Module, a: Term, b: Term) -> Bool
  return false if a.times != b.times

  left = _without(m, b.by, a.by)
  return false if left == nil

  left.empty?
end

# Is `a` some times `b`?
def _holds_term?(m: Module, a: Term, b: Term) -> Bool
  _without(m, a.by, b.by) != nil and b.times != 0 and a.times % b.times == 0
end

# Its value, when it is one number.
def _known(t: Term) -> Int?
  return nil unless t.by.empty?

  t.times
end

def _same_sum?(m: Module, a: Sum, b: Sum) -> Bool
  return false if a.number != b.number or a.parts.length != b.parts.length

  left = b.parts.slice(0)
  for t in a.parts
    k = -1
    for i in 0...left.length
      k = i if k < 0 and _same_term?(m, t, left[i])
    end
    return false if k < 0

    left[k] = left[-1]
    left.pop
  end
  true
end

def same_own?(m: Module, a: Own, b: Own) -> Bool
  alike = match a.form
    OwnForm.Item => b.form.variant == "Item",
    OwnForm.Row(n) => begin
      match b.form
        OwnForm.Row(k) => _same_term?(m, n, k),
        _ => false,
      end
    end
    OwnForm.Column(n) => begin
      match b.form
        OwnForm.Column(k) => _same_term?(m, n, k),
        _ => false,
      end
    end
    OwnForm.Band(n, size) => begin
      match b.form
        OwnForm.Band(k, other) => _same_term?(m, n, k) and _same_term?(m, size, other),
        _ => false,
      end
    end
  end
  alike and _same_sum?(m, a.start, b.start)
end

# Are they the same number, the same variable, or the same computation?
def same_value?(m: Module, a: Int, b: Int) -> Bool
  return true if a == b and _stable?(m, a)

  match m.exprs[a].form
    TForm.Int(x) => begin
      match m.exprs[b].form
        TForm.Int(y) => x == y,
        _ => false,
      end
    end
    TForm.Var(x) => begin
      match m.exprs[b].form
        TForm.Var(y) => x == y,
        _ => false,
      end
    end
    TForm.Field(x, i) => begin
      match m.exprs[b].form
        TForm.Field(y, j) => i == j and same_value?(m, x, y),
        _ => false,
      end
    end
    TForm.Bin(o, x, y) => begin
      match m.exprs[b].form
        TForm.Bin(p, z, t) => o == p and same_value?(m, x, z) and same_value?(m, y, t),
        _ => false,
      end
    end
    _ => false,
  end
end

# Is it made only of what `same_value?` can compare?
def _stable?(m: Module, e: Int) -> Bool
  match m.exprs[e].form
    TForm.Int(_) => true,
    TForm.Var(_) => true,
    TForm.Field(x, _) => _stable?(m, x),
    TForm.Bin(_, x, y) => _stable?(m, x) and _stable?(m, y),
    _ => false,
  end
end

# ---- sums -------------------------------------------------------------------

# The products of an index, where the last ones may be taken away.
def _terms(r: Rows, e: Int) -> Term[]?
  e = value_in(r, e)
  match r.m.exprs[e].form
    TForm.Bin(op, a, b) => begin
      if op == BinOp.Add
        left = _terms(r, a)
        right = _terms(r, b)
        return nil if left == nil or right == nil

        return left + right
      end
      if op == BinOp.Sub and _stays?(r, value_in(r, b))
        less = _sum(r, b)
        left = _terms(r, a)
        return nil if left == nil or less == nil

        let out: Term[] = left.slice(0)
        for t in less
          n = times_fits(t.times, -1)
          return nil if n == nil

          out.push(Term.new(n, t.by))
        end
        return out
      end
    end
    _ => begin
    end
  end
  _sum(r, e)
end

# The products that are added up in `e`.
def _sum(r: Rows, e: Int) -> Term[]?
  e = value_in(r, e)
  match r.m.exprs[e].form
    TForm.Int(n) => [Term.new(n, [])],
    TForm.Bin(op, a, b) => begin
      return [Term.new(1, [e])] if op != BinOp.Add and op != BinOp.Mul

      left = _sum(r, a)
      right = _sum(r, b)
      return nil if left == nil or right == nil

      out = left + right
      out = _products(left, right) ?? [] if op == BinOp.Mul
      return nil if out.empty? or out.length > 16

      out
    end
    _ => [Term.new(1, [e])],
  end
end

# Each part of a sum times each one of another, or nil when a number does not fit.
def _products(a: Term[], b: Term[]) -> Term[]?
  let out: Term[] = []
  for x in a
    for y in b
      t = _times(x, y)
      return nil if t == nil

      out.push(t)
    end
  end
  out
end

# `e` as one product.
def _product(r: Rows, e: Int) -> Term?
  all = _sum(r, e)
  return nil if all == nil

  if all.all? { |t| t.by.empty? }
    sum = 0
    for t in all
      more = add_fits(sum, t.times)
      return nil if more == nil

      sum = more
    end
    return Term.new(sum, [])
  end
  return nil if all.length != 1 or not _all_stay?(r, all[0])

  all[0]
end

# ---- what a turn has --------------------------------------------------------

def _only_turn?(r: Rows, t: Term) -> Bool
  t.times == 1 and t.by.length == 1 and _turn?(r, t.by[0])
end

# What the elements from this sum on are to the turn. A row starts at `i * n`, and
# what is added to that has to stay below `n`.
def _shape_of(r: Rows, sum: Term[], count: Int, needs: Need[]) -> OwnForm?
  needs.clear
  return OwnForm.Item if count == 1 and sum.length == 1 and _only_turn?(r, sum[0])

  if count == 1
    wide = _column(r, sum)
    return OwnForm.Column(wide) if wide != nil
  end
  row = _row_of(r, sum, count, needs)
  return OwnForm.Row(row) if row != nil

  needs.clear
  _band(r, sum, count, needs)
end

def _row_of(r: Rows, sum: Term[], count: Int, needs: Need[]) -> Term?
  all = _counters(r, sum, count)
  return nil if all == nil or not _fits?(r, all.row, all.counters, all.stop, needs)

  all.row
end

# What the turn is multiplied by, the counters, and the end of what a number adds.
struct Counted
  row: Term
  counters: Counter[]
  stop: Int
end

def _counters(r: Rows, sum: Term[], count: Int) -> Counted?
  let row: Term? = nil
  let counters: Counter[] = []
  stop = count
  for term in sum
    k = -1
    counter = -1
    for i in 0...term.by.length
      v = _var_of(r.m, term.by[i])
      if k < 0 and v >= 0 and (v == r.turn or r.loops.has_key(v))
        k = i
        counter = v
      end
    end
    by = term.by.slice(0)
    if k >= 0
      by[k] = by[-1]
      by.pop
    end
    return nil unless by.all? { |e| _stays?(r, e) }

    left = Term.new(term.times, by)
    if counter == r.turn and k >= 0
      return nil if row != nil

      row = left
    elsif k >= 0
      counters.push(Counter.new(left, r.loops[counter]))
    else
      n = _known(left) ?? -1
      return nil if n < 0

      more = add_fits(stop, n)
      return nil if more == nil

      stop = more
    end
  end
  return nil if row == nil

  Counted.new(row, counters, stop)
end

# In `(j * n + i) * m + k`, what is left when the index is divided by `n * m` is a
# row of the table `i * m + k`.
def _band(r: Rows, sum: Term[], count: Int, needs: Need[]) -> OwnForm?
  return nil if r.wide < 0

  wide = _product(r, r.wide)
  return nil if wide == nil

  let size: Term? = nil
  for t in sum
    next if size != nil

    for i in 0...t.by.length
      if size == nil and _turn?(r, t.by[i])
        by = t.by.slice(0)
        by[i] = by[-1]
        by.pop
        size = Term.new(t.times, by)
      end
    end
  end
  return nil if size == nil

  whole = _times(wide, size)
  return nil if whole == nil

  let rest: Term[] = []
  for t in sum
    has_turn = t.by.any? { |e| _turn?(r, e) }
    rest.push(t) if has_turn or not _holds_term?(r.m, t, whole)
  end
  return nil if rest.length == sum.length

  row = _row_of(r, rest, count, needs)
  return nil if row == nil or not _same_term?(r.m, row, size)

  OwnForm.Band(wide, size)
end

# In `j * n + i`, the turn is the only part that is not a number of rows: it is
# what is left when the index is divided by `n`.
def _column(r: Rows, sum: Term[]) -> Term?
  return nil if r.wide < 0

  wide = _product(r, r.wide)
  return nil if wide == nil

  found = false
  let parts: Term[] = []
  for t in sum
    if not found and _only_turn?(r, t)
      found = true
    else
      parts.push(t)
    end
  end
  return nil if not found or parts.empty?
  return nil unless parts.all? { |t| _holds_term?(r.m, t, wide) }

  wide
end

# Are the counters and the numbers up to `stop` below `size`? One counter goes
# through its parts, and the others stay inside one of them.
def _fits?(r: Rows, size: Term, counters: Counter[], stop: Int, needs: Need[]) -> Bool
  known = _known(size)
  if counters.empty?
    # One element of each row, when they have some.
    if stop == 1 and size.times > 0
      for e in size.by
        needs.push(Need.Some(e))
      end
      return true
    end
    return false if known == nil

    return stop <= known
  end
  # With numbers only, the largest place says it.
  most = _most(r, counters, stop)
  return most <= known if known != nil and most != nil

  for i in 0...counters.length
    let others: Counter[] = []
    for k in 0...counters.length
      others.push(counters[k]) if k != i
    end
    before = needs.length
    one = counters[i]
    return true if _has?(r, size, one.part, one.count, needs) and _fits?(r, one.part, others, stop, needs)

    while needs.length > before
      needs.pop
    end
  end
  false
end

# The end of the places that these counters reach, when all of them are numbers.
def _most(r: Rows, counters: Counter[], stop: Int) -> Int?
  all = stop
  for one in counters
    last = _product(r, value_in(r, one.count))
    return nil if last == nil

    turns = _known(last)
    part = _known(one.part) ?? -1
    return nil if turns == nil or part < 0

    more = times_fits(part, [turns, 1].max - 1)
    return nil if more == nil

    sum = add_fits(all, more)
    return nil if sum == nil

    all = sum
  end
  all
end

# Are there `count` parts, or more, in `size`? It can be many times them, by a
# number that then must not be 0.
def _has?(r: Rows, size: Term, part: Term, count: Int, needs: Need[]) -> Bool
  # `1...n - 1` stays below `n` too.
  count = value_in(r, count)
  more = true
  while more
    more = false
    match r.m.exprs[count].form
      TForm.Bin(op, n, less) => begin
        if op == BinOp.Sub and _number(r.m, less) >= 0
          count = value_in(r, n)
          more = true
        end
      end
      _ => begin
      end
    end
  end
  let whole: Term? = nil
  turns = _product(r, count)
  whole = _times(turns, part) if turns != nil
  known = _known(size)
  if whole != nil and known != nil
    all = _known(whole)
    return true if all != nil and all <= known
  end
  # `n / 8` parts of 8 elements.
  match r.m.exprs[count].form
    TForm.Bin(op, n, d) => begin
      if op == BinOp.Div
        each_ = _known(part)
        by = _product(r, d)
        every = _product(r, n)
        if each_ != nil and by != nil and every != nil
          most = _known(by)
          return true if most != nil and each_ <= most and _same_term?(r.m, every, size)
        end
      end
    end
    _ => begin
    end
  end
  return false if whole == nil
  return false if whole.times <= 0 or size.times < whole.times or size.times % whole.times != 0

  left = _without(r.m, size.by, whole.by)
  return false if left == nil

  for e in left
    needs.push(Need.Some(e))
  end
  true
end

# The number that an expression is, or -1 for any that is not one from 0 on.
def _number(m: Module, e: Int) -> Int
  match m.exprs[e].form
    TForm.Int(n) => [n, -1].max,
    _ => -1,
  end
end

# The two sides of an operation that an expression is, or nothing.
def _sides(r: Rows, e: Int, wanted: BinOp) -> Int[]
  match r.m.exprs[value_in(r, e)].form
    TForm.Bin(op, a, b) => begin
      return [value_in(r, a), value_in(r, b)] if op == wanted

      []
    end
    _ => [],
  end
end

# Is `from` 0 or more, when it is before `to`? It is for `n / 8 * 8...n` and
# `n - n % 8...n`: they come after `n` when it is negative.
def _positive?(r: Rows, from: Int, to: Int) -> Bool
  to = value_in(r, to)
  e = value_in(r, from)
  return true if _number(r.m, e) >= 0

  s = _sides(r, e, BinOp.Mul)
  if not s.empty? and _number(r.m, s[1]) > 0 and _stays?(r, to)
    d = _sides(r, s[0], BinOp.Div)
    return true if not d.empty? and same_value?(r.m, d[0], to) and same_value?(r.m, d[1], s[1])
  end
  s = _sides(r, e, BinOp.Sub)
  if not s.empty? and _stays?(r, to) and same_value?(r.m, s[0], to)
    d = _sides(r, s[1], BinOp.Rem)
    return true if not d.empty? and same_value?(r.m, d[0], to) and _number(r.m, d[1]) > 0
  end
  false
end

# ---- variables --------------------------------------------------------------

# The variable that an expression is, or -1.
def _var_of(m: Module, e: Int) -> Int
  match m.exprs[e].form
    TForm.Var(v) => v,
    _ => -1,
  end
end

# What is in a variable of the turn that gets its value once.
def value_in(r: Rows, e: Int) -> Int
  while true
    v = _var_of(r.m, e)
    return e if v < 0 or not own_var?(r, v) or (r.sets.get(v) ?? 0) != 1

    value = r.values.get(v)
    return e if value == nil

    e = value
  end
  e
end

def _turn?(r: Rows, e: Int) -> Bool
  _var_of(r.m, e) == r.turn
end

def _all_stay?(r: Rows, t: Term) -> Bool
  t.by.all? { |e| _stays?(r, e) }
end

# Is it the same number for all the turns?
def _stays?(r: Rows, e: Int) -> Bool
  match r.m.exprs[e].form
    TForm.Int(_) => true,
    TForm.Var(v) => not own_var?(r, v) and not r.sets.has_key(v),
    TForm.Field(of, _) => _stays?(r, of),
    TForm.Bin(_, a, b) => r.m.exprs[e].ty == INT and _stays?(r, a) and _stays?(r, b),
    _ => false,
  end
end
