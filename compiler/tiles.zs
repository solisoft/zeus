# A loop inside the turn of a `gpu for`, whose own turns do not need each other
# either: a graphics card can then run a turn for each pair.
#
#     gpu for i in 0...n            # a row
#       for j in 0...n              # one of its elements
#         sum = 0.0.to_f32
#         for k in 0...n
#           sum += a[i * n + k] * b[k * n + j]
#         end
#         c[i * n + j] = sum
#       end
#     end
#
# When several pairs read the same elements, as here, one turn of the card takes a
# tile of four rows by four columns, and reads each element once.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./rows.zs"
import "./gen.zs"
import "./sums.zs"

# What a value depends on, as two bits: the row and the column.
const ON_ROW = 1
const ON_COLUMN = 2
const ON_BOTH = 3

struct Tiles
  # What comes before the loop inside: it only names values.
  before: Int[]
  var: Int
  from: Int
  to: Int
  inclusive: Bool
  body: Int[]
  shared: SharedTile?
end

# How a tile reads once what its pairs share.
struct SharedTile
  # On what each variable depends.
  on: Hash<Int, Int>
  # The lines that run for all its pairs side by side: the loops inside, and what
  # comes before.
  first: Int[]
  # The lines after, for one pair at a time.
  after: Int[]
end

# The loop inside and the one in it, when they are worth tiles by themselves: the
# turns of the first loop are then tables, such as the heads of a language model,
# each with a product of matrices. A small table would leave most of the card
# without work.
#
# Without tiles, the turns of the three loops run at the same time when each one
# has a loop of its own: a card waits long for each element, so it needs many
# turns that wait together.
def tiles_inside(m: Module, t: Tiles, own: TBlock, some: Int[]) -> Tiles?
  inner = find_tiles(m, t.var, own, some + [t.to], t.body)
  return nil if inner == nil or not _simple?(m, t.before)

  if inner.shared != nil
    return nil if _few?(m, t) or _few?(m, inner)
  else
    return nil if t.shared != nil or not inner.body.any? { |s| _range?(m, s) }
  end
  inner
end

def _few?(m: Module, t: Tiles) -> Bool
  n = whole_of(m, t.to)
  return false if n == nil

  n < 32
end

def _range?(m: Module, s: Int) -> Bool
  match m.stmts[s]
    TStmtForm.ForRange(_, _, _, _, _) => true,
    _ => false,
  end
end

# None of the numbers `some` is 0.
def find_tiles(m: Module, turn: Int, own: TBlock, some: Int[], lines: Int[]) -> Tiles?
  return nil if lines.empty?

  before = lines.slice(0, lines.length - 1)
  match m.stmts[lines[-1]]
    TStmtForm.ForRange(var, from, to, inclusive, body) => begin
      # The bounds are the same for all the rows, and the program knows them before
      # the loop.
      return nil if not _outside?(m, own, from) or not _outside?(m, own, to) or _breaks?(m, body)
      return nil unless before.all? { |s| _sets?(m, s) }

      t = Tiles.new(before, var, from, to, inclusive, body, nil)
      return nil unless _apart?(m, t, some)

      t.shared = _shared(m, turn, t)
      t
    end
    _ => nil,
  end
end

def _sets?(m: Module, s: Int) -> Bool
  match m.stmts[s]
    TStmtForm.Set(_, _, _) => true,
    _ => false,
  end
end

def _outside?(m: Module, own: TBlock, e: Int) -> Bool
  yes = true
  walk_expr(m, e) do |n|
    match n
      Node.Expr(one) => begin
        good = match m.exprs[one].form
          TForm.Var(v) => v < own.own or v >= own.own_end,
          TForm.Int(_) => true,
          TForm.Builtin(op, _) => op == Builtin.ArrayLen,
          TForm.Bin(op, _, _) => op != BinOp.Div and op != BinOp.Rem,
          _ => false,
        end
        yes = false unless good
      end
      _ => begin
      end
    end
  end
  yes
end

# Where a loop uses the arrays that it writes: for each of them, its indexes.
struct Places_
  all: Hash<Int, Int[]>
  good: Bool[]
end

# Do no two columns of a row touch the same element, and does nothing go from one
# to the next?
def _apart?(m: Module, t: Tiles, some: Int[]) -> Bool
  # A variable that the lines before also name goes from one turn to the next.
  let named_: Hash<Int, Bool> = {}
  walk(m, t.before) do |n|
    match n
      Node.Sets(v, _) => begin
        named_[v] = true
      end
      Node.Expr(e) => begin
        v = var_of(m, e)
        named_[v] = true if v >= 0
      end
      _ => begin
      end
    end
  end
  values = values_of(m, t.body)
  return false if values.sets.keys.any? { |v| named_.has_key(v) }

  # Of an array that it writes, a turn only touches what no other one has:
  # `pixels[at]` to `pixels[at + 3]`, when `at` goes by 4.
  spots = Places_.new({}, [true])
  walk(m, t.body) do |n|
    match n
      Node.Store(arr, at) => begin
        a = var_of(m, arr)
        if a < 0
          spots.good[0] = false
        elsif spots.all.has_key(a)
          spots.all[a].push(at)
        else
          spots.all[a] = [at]
        end
      end
      _ => begin
      end
    end
  end
  walk(m, t.body) { |n| _look_at(m, spots, n) }
  return false if not spots.good[0] or spots.all.keys.empty?

  turns = _turns_between(m, t)
  for a in spots.all.keys
    return false if not _windows_apart?(values, t.var, turns, spots.all[a]) and not _columns?(m, t, some, spots.all[a])
  end
  true
end

def _look_at(m: Module, spots: Places_, n: Node)
  match n
    Node.Expr(e) => begin
      match m.exprs[e].form
        TForm.Index(arr, at) => begin
          a = var_of(m, arr)
          spots.all[a].push(at) if a >= 0 and spots.all.has_key(a)
        end
        TForm.Call(_, args) => begin
          spots.good[0] = false if args.any? { |x| _whole?(m, spots, x) }
        end
        _ => begin
        end
      end
    end
    Node.Each(_, arr) => begin
      spots.good[0] = false if _whole?(m, spots, arr)
    end
    _ => begin
    end
  end
end

# Is it one of these arrays, all of it?
def _whole?(m: Module, spots: Places_, e: Int) -> Bool
  v = var_of(m, e)
  v >= 0 and spots.all.has_key(v)
end

# How many turns the loop has, when the program says it.
def _turns_between(m: Module, t: Tiles) -> Int?
  from = whole_of(m, t.from)
  to = whole_of(m, t.to)
  return nil if from == nil or to == nil

  more = 0
  more = 1 if t.inclusive
  try
    return to - from + more
  catch
    return nil
  end
end

def _shared(m: Module, turn: Int, t: Tiles) -> SharedTile?
  return nil unless _simple?(m, t.before)

  last = -1
  for i in 0...t.body.length
    break unless _simple?(m, [t.body[i]])

    last = i if _range?(m, t.body[i])
  end
  return nil if last < 0

  on = _depend(m, turn, t)
  s = SharedTile.new(on, t.body.slice(0, last + 1), t.body.slice(last + 1))
  return nil unless _shares?(m, s.first, on)

  s
end

# In the turn of one row, does each column have places of its own, as each turn of
# a parallel loop does? The rows have theirs already.
def _columns?(m: Module, t: Tiles, some: Int[], all: Int[]) -> Bool
  wide = -1
  wide = t.to if not t.inclusive and (whole_of(m, t.from) ?? -1) >= 0
  rows = new_rows(m, t.var, -1, -1, wide, t.body)
  first = own_of(rows, all[0], 1)
  return false if first == nil

  for at in all
    place = own_of(rows, at, 1)
    return false if place == nil or not same_own?(m, place, first)

    for n in place.needs
      match n
        Need.Some(e) => begin
          return false unless some.any? { |x| same_value?(m, e, x) }
        end
        Need.Inside(_) => return false,
      end
    end
  end
  true
end

# Can these lines leave the loop around them?
def _breaks?(m: Module, lines: Int[]) -> Bool
  for s in lines
    found = match m.stmts[s]
      TStmtForm.Break => true,
      TStmtForm.Return(_) => true,
      TStmtForm.If(_, yes, no) => _breaks?(m, yes) or _breaks?(m, no),
      TStmtForm.Arena(body) => _breaks?(m, body),
      _ => false,
    end
    return true if found
  end
  false
end

# ---- what the variables of a turn hold --------------------------------------

struct Values
  m: Module
  # How many statements set each one.
  sets: Hash<Int, Int>
  whole: Hash<Int, Int>
  # The loops that count between two numbers of the program.
  loops: Hash<Int, Int[]>
end

# A product of variables and lengths of arrays, and how many times it is there.
# The variable `v` is the number `2 * v`, and the length of the array `v` the one
# after it. The plain number is the product of nothing.
struct Times
  by: Int[]
  n: Int
end

def values_of(m: Module, body: Int[]) -> Values
  v = Values.new(m, {}, {}, {})
  walk(m, body) do |n|
    match n
      Node.Sets(x, _) => begin
        v.sets[x] = v.sets.get(x, 0) + 1
      end
      Node.Value(x, e) => begin
        v.whole[x] = e
      end
      Node.Counts(x, from, to) => begin
        a = whole_of(m, from)
        b = whole_of(m, to)
        v.loops[x] = [a, b] if a != nil and b != nil
      end
      _ => begin
      end
    end
  end
  v
end

# Adds a product to a sum. `false` when the number has no room.
def _add_times(out: Times[], by: Int[], n: Int) -> Bool
  for i in 0...out.length
    if out[i].by == by
      all = add_fits(out[i].n, n)
      return false if all == nil

      out[i].n = all
      return true
    end
  end
  out.push(Times.new(by, n))
  true
end

def _amount(v: Values, e: Int) -> Times[]?
  match v.m.exprs[e].form
    TForm.Int(n) => [Times.new([], n)],
    TForm.Var(x) => begin
      count = v.sets.get(x, 0)
      return [Times.new([2 * x], 1)] if count == 0
      return nil if count != 1

      value = v.whole.get(x)
      return _amount(v, value) if value != nil
      return nil unless v.loops.has_key(x)

      [Times.new([2 * x], 1)]
    end
    TForm.Builtin(op, args) => begin
      return nil if op != Builtin.ArrayLen

      a = var_of(v.m, args[0])
      return nil if a < 0 or v.sets.has_key(a)

      [Times.new([2 * a + 1], 1)]
    end
    TForm.Bin(op, l, r) => begin
      return nil if op != BinOp.Add and op != BinOp.Sub and op != BinOp.Mul

      a = _amount(v, l)
      b = _amount(v, r)
      return nil if a == nil or b == nil

      let out: Times[] = []
      if op == BinOp.Mul
        for x in a
          for y in b
            n = times_fits(x.n, y.n)
            return nil if n == nil or not _add_times(out, (x.by + y.by).sort, n)
          end
        end
      else
        sign = 1
        sign = -1 if op == BinOp.Sub
        for x in a
          return nil unless _add_times(out, x.by, x.n)
        end
        for y in b
          n = times_fits(y.n, sign)
          return nil if n == nil or not _add_times(out, y.by, n)
        end
      end
      return nil if out.length > 16

      out
    end
    _ => nil,
  end
end

# Takes a product out of a sum: how many times it was there.
def _take_times(out: Times[], by: Int[]) -> Int?
  for i in 0...out.length
    if out[i].by == by
      n = out[i].n
      out[i] = out[-1]
      out.pop
      return n
    end
  end
  nil
end

def _same_times?(a: Times[], b: Times[]) -> Bool
  return false if a.length != b.length

  a.all? { |x| b.any? { |y| x.n == y.n and x.by == y.by } }
end

# A place as what does not change, a step, and the smallest and the largest number
# to add.
struct Window
  rest: Times[]
  step: Int
  low: Int
  high: Int
end

# Do two turns of a loop on `var` always have other places than each other? They do
# if all go by the same step, and stay in a window of that size. With a few
# `turns`, there can be several such windows, as for the two halves of a row.
def _windows_apart?(v: Values, var: Int, turns: Int?, places: Int[]) -> Bool
  all = _no_windows(v)
  for e in places
    w = _window(v, var, e)
    return false if w == nil
    return false if not all.empty? and (all[0].step != w.step or not _same_times?(all[0].rest, w.rest))

    all.push(w) unless all.any? { |x| x.low == w.low and x.high == w.high }
  end
  return false if all.empty?

  far = 0x10000000000
  step = all[0].step
  return false if step > far or step < 0 - far
  return false unless all.all? { |w| w.low < far and w.low > 0 - far and w.high < far and w.high > 0 - far }

  step = 0 - step if step < 0
  low = all[0].low
  high = all[0].high
  for w in all
    low = [low, w.low].min
    high = [high, w.high].max
  end
  return true if high - low < step
  return false if turns == nil or turns > 64 or all.length > 16

  step = all[0].step
  for n in 1...turns
    far = n * step
    for a in all
      for b in all
        return false unless a.high + far < b.low or b.high < a.low + far
      end
    end
  end
  true
end

def _no_windows(v: Values) -> Window[]
  []
end

def _window(v: Values, var: Int, e: Int) -> Window?
  sum = _amount(v, e)
  return nil if sum == nil

  rest = sum.slice(0)
  step = _take_times(rest, [2 * var])
  return nil if step == nil

  low = _take_times(rest, []) ?? 0
  high = low
  for x in v.loops.keys
    times = _take_times(rest, [2 * x])
    next if times == nil

    last = add_fits(v.loops[x][1], -1)
    return nil if last == nil

    a = times_fits(v.loops[x][0], times)
    b = times_fits(last, times)
    return nil if a == nil or b == nil

    less = add_fits(low, [a, b].min)
    more = add_fits(high, [a, b].max)
    return nil if less == nil or more == nil

    low = less
    high = more
  end
  rest = rest.filter { |t| t.n != 0 }
  for t in rest
    return nil if t.by.any? { |x| x % 2 == 0 and (x / 2 == var or v.loops.has_key(x / 2)) }
  end
  Window.new(rest, step, low, high)
end

def _no_amounts(v: Values) -> Times[][]
  []
end

# How many elements one after the other each turn writes for sure, given where it
# stores.
def filled_by(v: Values, places: Int[]) -> Int
  common = _no_amounts(v)
  let seen: Hash<Int, Bool> = {}
  for e in places
    sum = _amount(v, e)
    next if sum == nil

    rest = sum.slice(0)
    n = _take_times(rest, []) ?? 0
    common.push(rest) if common.empty?
    seen[n] = true if _same_times?(common[0], rest)
  end
  seen.keys.length
end

# ---- what a tile can share --------------------------------------------------

# Lines that a tile can do side by side: they all run, whatever the values, and
# only set variables.
def _simple?(m: Module, lines: Int[]) -> Bool
  for s in lines
    good = match m.stmts[s]
      TStmtForm.Set(_, path, _) => path.empty?,
      TStmtForm.ForRange(_, _, _, _, body) => _simple?(m, body),
      _ => false,
    end
    return false unless good
  end
  plain_ = true
  walk(m, lines) do |n|
    match n
      Node.Expr(e) => begin
        simple = match m.exprs[e].form
          TForm.And(_, _) => false,
          TForm.Or(_, _) => false,
          TForm.Do(_, _) => false,
          TForm.With(_, _) => false,
          _ => true,
        end
        plain_ = false unless simple
      end
      _ => begin
      end
    end
  end
  plain_
end

# On what each variable depends.
def _depend(m: Module, row: Int, t: Tiles) -> Hash<Int, Int>
  let on: Hash<Int, Int> = {row => ON_ROW}
  on[t.var] = ON_COLUMN
  more = true
  while more
    more = false
    walk(m, t.before + t.body) do |n|
      match n
        Node.Value(v, e) => begin
          old = on.get(v, 0)
          now = old | depends(m, e, on)
          more = true if now != old
          on[v] = now
        end
        _ => begin
        end
      end
    end
  end
  on
end

def depends(m: Module, e: Int, on: Hash<Int, Int>) -> Int
  all = 0
  walk_expr(m, e) do |n|
    match n
      Node.Expr(one) => begin
        v = var_of(m, one)
        all = all | on.get(v, 0) if v >= 0
      end
      _ => begin
      end
    end
  end
  all
end

# What a loop inside may do for each pair, in parts of expressions: a tile has it
# 16 times, and a card takes long to prepare a large program.
const MOST_PARTS = 16

struct Sharing
  m: Module
  on: Hash<Int, Int>
  # The totals of small numbers are checked once for many turns.
  small: Hash<Int, Bool>
  now: SharingNow[]
end

struct SharingNow
  shares: Bool
  good: Bool
  parts: Int
end

# Does a loop inside read elements that several pairs need, and do little else? Its
# own bounds have to be the same for all of them.
def _shares?(m: Module, lines: Int[], on: Hash<Int, Int>) -> Bool
  s = Sharing.new(m, on, {}, [SharingNow.new(false, true, 0)])
  _small_totals(m, lines, s.small)
  even = _loops_even?(s, lines, false)
  s.now[0].shares and s.now[0].good and even and s.now[0].parts <= MOST_PARTS
end

def _see_shared(s: Sharing, line: Int)
  walk(s.m, [line]) do |n|
    match n
      Node.Expr(e) => begin
        both = depends(s.m, e, s.on) == ON_BOTH
        s.now[0].parts += 1 if both
        whole = whole_ty?(s.m.exprs[e].ty)
        match s.m.exprs[e].form
          TForm.Index(_, at) => begin
            s.now[0].shares = true if depends(s.m, at, s.on) != ON_BOTH
          end
          TForm.Call(_, _) => begin
            s.now[0].good = false
          end
          # Whole numbers have to be checked, one by one.
          TForm.Bin(_, _, _) => begin
            s.now[0].good = false if both and whole and not _small?(s, e)
          end
          TForm.Neg(_) => begin
            s.now[0].good = false if both and whole and not _small?(s, e)
          end
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
  end
end

def _small?(s: Sharing, e: Int) -> Bool
  return true if s.small.has_key(e)

  most = most_from_types(s.m, e)
  most >= 0 and most <= 0x7fffffff
end

# The additions to the totals of small numbers, if their indexes are good ones.
def _small_totals(m: Module, lines: Int[], out: Hash<Int, Bool>)
  for s in lines
    match m.stmts[s]
      TStmtForm.ForRange(_, _, _, _, body) => begin
        _small_totals(m, body, out)
        let sure: Hash<Int, Bool> = {}
        walk(m, body) do |n|
          match n
            Node.Expr(e) => begin
              match m.exprs[e].form
                TForm.Index(_, at) => begin
                  walk_expr(m, at) do |x|
                    match x
                      Node.Expr(one) => begin
                        sure[one] = true
                      end
                      _ => begin
                      end
                    end
                  end
                end
                _ => begin
                end
              end
            end
            _ => begin
            end
          end
        end
        found = find_sums(m, body, Sure.new(sure, sure, {}))
        for line in body
          match m.stmts[line]
            TStmtForm.Set(var, _, value) => begin
              out[value] = true if found.any? { |t| t.var == var and t.most <= SMALL }
            end
            _ => begin
            end
          end
        end
      end
      _ => begin
      end
    end
  end
end

# Looks at the lines that are in loops. Are the bounds the same for all the pairs?
def _loops_even?(s: Sharing, lines: Int[], inside: Bool) -> Bool
  even = true
  for line in lines
    match s.m.stmts[line]
      TStmtForm.ForRange(_, from, to, _, body) => begin
        same = depends(s.m, from, s.on) == 0 and depends(s.m, to, s.on) == 0
        even = false if not same or not _loops_even?(s, body, true)
      end
      _ => _see_shared(s, line) if inside,
    end
  end
  even
end
