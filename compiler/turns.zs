# What a loop checks once, before its first turn.
#
#     i = 0
#     while i + 2 <= xs.length
#       out.push(xs[i] * xs[i + 1])
#       n += 1
#       i += 2
#     end
#
# The number that the loop counts goes from its first value to its last one, and
# always by the same step. So an index made of it by additions is right at each
# turn if it is at the first one and at the last one. The number of turns is known
# too: `n` has room for as many additions, and `out` can be given its place at
# once.
#
# The numbers on the way have bounds as well: `i * 7` fits when `i` is small, and
# `(x * 31 + 7) % 1000` when `x` was less than 1000 before the loop. In the same
# way, `count[byte]` is right at each turn if `count` has more than 255 elements.
#
# When all of it is right, a copy of the loop runs that checks nothing more, and
# LLVM can use vectors. When it is not, the other copy does, and stops at the right
# turn. So this may give up on any loop, and may hope too much.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./bits.zs"
import "./gen.zs"
import "./bounds.zs"
import "./sums.zs"
import "./emit.zs"
import "./lines.zs"
import "./calls_card.zs"

# The most elements that a loop asks for before it starts. A loop that wants more
# may well stop before.
const _MANY = 0x10000000

# The most elements that a loop hopes to find in an array because of the bound of
# an index. Beyond, the bound tells little about the numbers.
const _TABLE = 0x100000

# A loop that goes on while a number has not reached another one.
struct Goal
  var: Int
  up: Bool
  # The side of the condition with the number, and the other one.
  near: Int
  far: Int
  # The number cannot be equal to the other side.
  strict: Bool
  # By how much it moves, the operation that does it, and its line in the body.
  step: Int
  moves: Int
  line: Int
end

# An array, and an index in it.
struct ItemAt
  arr: Int
  at: Int
end

# The same, with the most that the index can be.
struct TableAt
  arr: Int
  at: Int
  most: Int
end

# The indexes of some lines that go up or down with a number.
struct Steady
  m: Module
  # The number that the loop counts, or -1.
  var: Int
  # No array changes its length, but these ones.
  lengths: Bool
  grown: Int[]
  # The variables that a turn sets once, and to what.
  defs: Hash<Int, Int>
  items: ItemAt[]
end

# All that a loop can check once.
struct Once
  m: Module
  # The indexes, before the number moves and after that. A `for` moves it at the
  # end of a turn.
  before: Steady
  after: Steady
  # The variables that a turn only adds small numbers to, and these additions.
  totals: SmallSum[]
  added: Int[]
  tables: TableAt[]
  # Other additions and products that fit, when these variables are not larger than
  # that before the loop.
  fits: Int[]
  bounds: VarSize[]
  # Variables that always fit in 32 bits without a sign.
  narrow: VarSize[]
  # The elements that each turn adds to an array, and all the arrays that get one.
  pushes: Int[]
  lengths: Bool
  grown: Int[]
end

# The first and the last value of the number that a loop counts, and the distance
# between them.
struct Ends
  first: String
  last: String
  # The number of turns, less one.
  turns: String
end

# ---- what can be checked once -----------------------------------------------

# What the loop on `var` can check once, if it is worth another copy of it. `line`
# is the one of a `while` that moves the number, and `item` the variable that takes
# the elements in a `for x in xs`, or -1. Only for a short loop without another one
# in it.
def once_for(g: Gen, var: Int, item: Int, body: Int[], line: Int) -> Once?
  m = g.m
  return nil if not g.opts.fast or has_loop?(m, body)

  # `calls`: something that is not in these lines runs. `any`: it can make any
  # array longer.
  size = 0
  simple = true
  calls = false
  any = false
  leaves = exits?(m, body)
  skips = _next?(m, body)
  let sets: Hash<Int, Int> = {}
  sets[item] = 1 if item >= 0
  let values: VarValue[] = []
  let pushes: Int[] = []
  walk(m, body) do |n|
    size += 1
    match n
      Node.Sets(v, _) => begin
        sets[v] = sets.get(v, 0) + 1
      end
      Node.Value(v, e) => values.push(VarValue.new(v, e)),
      Node.Parallel(_) => begin
        simple = false
      end
      Node.Try(_) => begin
        simple = false
      end
      Node.Expr(e) => begin
        match m.exprs[e].form
          TForm.Builtin(op, _) => begin
            case op
            when Builtin.Pop, Builtin.SetLen then simple = false
            when Builtin.Push, Builtin.PushCopy then pushes.push(e)
            when Builtin.Append then any = true
            end
          end
          TForm.Block(_) => begin
            simple = false
          end
          TForm.CallBlock(_, _) => begin
            simple = false
          end
          TForm.Do(first, _) => begin
            simple = false if has_loop?(m, first)
            leaves = true if exits?(m, first)
            skips = true if _next?(m, first)
          end
          TForm.Call(f, _) => begin
            effects = m.fns[f].effects
            simple = false if effects.shortens
            any = true if effects.allocates
            calls = true
          end
          TForm.Var(_) => begin
            simple = false if fn_ty?(m.types, m.exprs[e].ty)
          end
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
  end
  return nil if not simple or size > 200

  lengths = not any and pushes.all? { |e| _stays?(m, first_of(m, e), sets) }
  let grown: Int[] = []
  grown = pushes.map { |e| first_of(m, e) } if lengths
  before = _steady(m, var, lengths, grown)
  after = _steady(m, var, lengths, grown)
  if line >= 0
    _read_steady(before, body.take(line), sets)
    _read_steady(after, body.drop(line + 1), sets)
  else
    _read_steady(before, body, sets)
  end
  bounds = read_bounds(m, var, sets, values)
  out = Once.new(m, before, after, [], [], [], [], [], [], [], lengths, grown)
  # A turn of a `while` that skips its last lines does not count.
  _once_totals(out, bounds, var, sets, values) if line < 0 or not skips
  _once_numbers(out, bounds, body)
  _once_tables(out, bounds, body, sets)
  narrow = narrow_ones(bounds)
  if narrow.length >= 1 and narrow.length <= 40
    for x in narrow
      out.narrow.push(x) if x.size.up
      out.bounds.push(x)
    end
  end
  out.bounds = _in_order(out.bounds)
  if lengths and not leaves
    # The arrays that every turn makes longer. A push that a turn may not reach has
    # its place too.
    let each: Int[] = []
    for s in body
      e = _value_line(m, s)
      each.push(first_of(m, e)) if e >= 0 and _push?(m, e)
    end
    out.pushes = pushes.filter { |e| each.any? { |a| alike?(m, a, first_of(m, e)) } }
  end
  items = not (out.before.items.empty? and out.after.items.empty? and out.tables.empty?)
  numbers = not (out.totals.empty? and out.fits.empty?)
  return out if items or not out.pushes.empty? or not calls and numbers

  nil
end

# The expression that is a line, or -1.
def _value_line(m: Module, s: Int) -> Int
  match m.stmts[s]
    TStmtForm.Value(e) => e,
    _ => -1,
  end
end

def _push?(m: Module, e: Int) -> Bool
  match m.exprs[e].form
    TForm.Builtin(op, _) => op == Builtin.Push or op == Builtin.PushCopy,
    _ => false,
  end
end

def _once_totals(o: Once, bounds: Bounds, var: Int, sets: Hash<Int, Int>, values: VarValue[])
  for v in sets.keys.sort
    mine = values.filter { |x| x.var == v }
    next if v == var or mine.length != sets[v]

    most = 0
    let from: VarSize[] = []
    for x in mine
      added = addend(o.m, v, x.value)
      if added < 0
        most = -1
        break
      end
      size = bound_of(bounds, added, from)
      if size == nil or size.most > LARGEST - most
        most = -1
        break
      end
      most += size.most
    end
    # With larger numbers, there would not be room for many turns.
    next if most < 0 or most > 1 << 36

    o.totals.push(SmallSum.new(v, [most, 1].max))
    for x in mine
      o.added.push(x.value)
    end
    for x in from
      o.bounds.push(x)
    end
  end
end

# The other numbers of a turn that fit.
def _once_numbers(o: Once, bounds: Bounds, body: Int[])
  m = o.m
  # Those that are in an index have their own test.
  let indexed: Hash<Int, Bool> = {}
  for item in o.before.items + o.after.items
    walk_expr(m, item.at) do |n|
      match n
        Node.Expr(e) => begin
          indexed[e] = true
        end
        _ => begin
        end
      end
    end
  end
  for e in o.added
    indexed[e] = true
  end
  walk(m, body) do |n|
    match n
      Node.Expr(e) => begin
        s = sides_of(m, e)
        if s != nil and m.exprs[e].ty == INT
          if s.op == BinOp.Add or s.op == BinOp.Sub or s.op == BinOp.Mul
            let vars: VarSize[] = []
            if bound_of(bounds, e, vars) != nil and not vars.empty? and not indexed.has_key(e)
              o.fits.push(e)
              for x in vars
                o.bounds.push(x)
              end
            end
          end
        end
      end
      _ => begin
      end
    end
  end
end

def _once_tables(o: Once, bounds: Bounds, body: Int[], sets: Hash<Int, Int>)
  m = o.m
  for item in _indexes(m, body)
    next if not array_ty?(m.types, m.exprs[item.arr].ty) or not _stays?(m, item.arr, sets)
    next if whole_of(m, item.at) != nil or _steady_at?(o, item.at)

    let vars: VarSize[] = []
    size = bound_of(bounds, item.at, vars)
    next if size == nil or not size.up or size.most >= _TABLE

    o.tables.push(TableAt.new(item.arr, item.at, size.most))
    for x in vars
      o.bounds.push(x)
    end
  end
end

# The same without those that come twice, by variable, then by size.
def _in_order(all: VarSize[]) -> VarSize[]
  let out: VarSize[] = []
  for x in all
    i = out.length
    while i > 0 and _before?(x, out[i - 1])
      i -= 1
    end
    next if i > 0 and out[i - 1] == x

    out.push(x)
    k = out.length - 1
    while k > i
      out[k] = out[k - 1]
      k -= 1
    end
    out[i] = x
  end
  out
end

def _before?(a: VarSize, b: VarSize) -> Bool
  return a.var < b.var if a.var != b.var
  return a.size.most < b.size.most if a.size.most != b.size.most

  not a.size.up and b.size.up
end

# ---- the checks before a loop -----------------------------------------------

def _and(g: Gen, ok: String, more: String) -> String
  tmp(g, "and i1 #{ok}, #{more}")
end

# Computes whether all is right, for the numbers of the first and of the last turn,
# and the same two after the line of a `while` that moves it, unless they are "".
# `ok` gets it, and `sure` all that is sure then.
def all_right(g: Gen, o: Once, ends: Ends, second: String, past: String, ok: Int[], sure: Sure)
  _items_right(g, o.before, ends.first, ends.last, ok, sure)
  _items_right(g, o.after, second, past, ok, sure) if second != ""
  let seen: TableAt[] = []
  for t in o.tables
    sure.right[t.at] = true
    next if seen.any? { |s| s.most >= t.most and alike?(g.m, s.arr, t.arr) }

    seen.push(t)
    x = value(g, t.arr)
    len = header(g, x, 1)
    fits = tmp(g, "icmp ult i64 #{t.most}, #{len}")
    ok[0] = named(g, _and(g, g.names[ok[0]], fits))
  end
  for t in o.totals
    ok[0] = named(g, has_room(g, t, ends.turns, g.names[ok[0]]))
  end
  for b in o.bounds
    # A variable of the loop itself has no value yet, and needs none.
    before = tmp(g, "load i64, ptr #{where_is(g, b.var)}")
    ends_of = [tmp(g, "freeze i64 #{before}")]
    if b.var == o.before.var
      ends_of = [ends.first, ends.last]
      ends_of.push(past) if second != ""
    end
    for one in ends_of
      x = one
      range = b.size.most
      unless b.size.up
        x = tmp(g, "add i64 #{x}, #{range}")
        range *= 2
      end
      good = tmp(g, "icmp ule i64 #{x}, #{unsigned(range)}")
      ok[0] = named(g, _and(g, g.names[ok[0]], good))
    end
  end
  for x in o.narrow
    sure.narrow[x.var] = x.size.most
  end
  for e in o.added + o.fits
    sure.fits[e] = true
  end
  _pushes_right(g, o, ends, ok, sure) unless o.pushes.empty?
end

def _items_right(g: Gen, part: Steady, first: String, last: String, ok: Int[], sure: Sure)
  for item in part.items
    x = value(g, item.arr)
    len = header(g, x, 1)
    for turn in [first, last]
      i = _at_turn(g, item.at, part, turn, ok, sure)
      fits = tmp(g, "icmp ult i64 #{i}, #{len}")
      ok[0] = named(g, _and(g, g.names[ok[0]], fits))
    end
    sure.right[item.at] = true
  end
end

def _pushes_right(g: Gen, o: Once, ends: Ends, ok: Int[], sure: Sure)
  few = tmp(g, "icmp ult i64 #{ends.turns}, #{_MANY / o.pushes.length}")
  ok[0] = named(g, _and(g, g.names[ok[0]], few))
  # Two names of one array would share the place of one.
  let seen: Int[] = []
  for e in o.pushes
    sure.right[e] = true
    arr = first_of(g.m, e)
    next if seen.any? { |s| alike?(g.m, arr, s) }

    seen.push(arr)
    x = value(g, arr)
    ok[0] = named(g, apart_from(g, arr, x, o.grown, g.names[ok[0]]))
  end
end

# Is the array `a`, that `arr` gives, none of the others, but those of the same
# name?
def apart_from(g: Gen, arr: Int, a: String, others: Int[], ok: String) -> String
  out = ok
  seen = [arr]
  for o in others
    next if type_of(g, o) != type_of(g, arr) or seen.any? { |s| alike?(g.m, s, o) }

    b = value(g, o)
    two = tmp(g, "icmp ne ptr #{a}, #{b}")
    out = _and(g, out, two)
    seen.push(o)
  end
  out
end

# Gives the arrays the place of what all the turns push.
def make_room(g: Gen, o: Once, turns: String)
  let done: Int[] = []
  for e in o.pushes
    arr = first_of(g.m, e)
    next if done.any? { |d| alike?(g.m, d, arr) }

    done.push(arr)
    each = o.pushes.count { |p| alike?(g.m, arr, first_of(g.m, p)) }
    x = value(g, arr)
    count = tmp(g, "add nuw nsw i64 #{turns}, 1")
    more = tmp(g, "mul nuw nsw i64 #{count}, #{each}")
    _room_for(g, x, more, size_text(g, item_ty(g.m.types, type_of(g, arr))))
  end
end

# Makes an array longer inside, unless it has room for `more` elements.
def _room_for(g: Gen, x: String, more: String, size: String)
  len = header(g, x, 1)
  cap = header(g, x, 2)
  stop = tmp(g, "add nuw nsw i64 #{len}, #{more}")
  fits = tmp(g, "icmp ule i64 #{stop}, #{cap}")
  grow = label(g, "grow")
  go = label(g, "room")
  branch(g, fits, go, grow)
  open_label(g, grow)
  put(g, "call void @zs_array_room(ptr #{x}, i64 #{more}, i64 #{size}) cold")
  jump(g, go)
  open_label(g, go)
end

# Only speculates on a pure reduction, after both ranges have been checked. No
# other line can see the numbers that it read too soon.
def try_dot(g: Gen, index: Int, n: String, body: Int[], stop: String)
  return if g.opts.wasm or g.opts.debug or not g.opts.overflow or g.held.there
  return if g.apart.length > 0 or body.length != 1

  match g.m.stmts[body[0]]
    TStmtForm.Set(var, path, e) => begin
      all = sides_of(g.m, e)
      return if not path.empty? or all == nil or all.op != BinOp.Add

      product = addend(g.m, var, e)
      return if product < 0

      s = sides_of(g.m, product)
      return if s == nil or s.op != BinOp.Mul

      a = _array_at(g, s.left, index)
      b = _array_at(g, s.right, index)
      return if a < 0 or b < 0

      _write_dot(g, var, a, b, n, stop)
    end
    _ => begin
    end
  end
end

# The variable of an array of `Int`, in `xs[i]` with the number of the loop, or -1.
def _array_at(g: Gen, e: Int, index: Int) -> Int
  match form(g, e)
    TForm.Index(arr, at) => begin
      return -1 if type_of(g, e) != INT or not array_ty?(g.m.types, type_of(g, arr))
      return -1 if var_of(g.m, at) != index or not right?(g, at)

      var_of(g.m, arr)
    end
    _ => -1,
  end
end

def _write_dot(g: Gen, var: Int, a: Int, b: Int, n: String, stop: String)
  x = header(g, tmp(g, "load ptr, ptr #{where_is(g, a)}"), 0)
  y = header(g, tmp(g, "load ptr, ptr #{where_is(g, b)}"), 0)
  where = where_is(g, var)
  first = tmp(g, "load i64, ptr #{where}")
  sum = tmp(g, "call i64 @zs_small_dot(ptr #{x}, ptr #{y}, i64 #{n}, i64 #{first})")
  ok = tmp(g, "icmp sge i64 #{sum}, 0")
  done = label(g, "dot")
  again = label(g, "retry")
  branch(g, ok, done, again)
  open_label(g, done)
  put(g, "store i64 #{sum}, ptr #{where}")
  jump(g, stop)
  open_label(g, again)
end

# ---- while ------------------------------------------------------------------

# A `while`, twice when it can check once for all its turns.
def write_while(g: Gen, cond: Int, body: Int[])
  stop = label(g, "end")
  c = _goal(g.m, cond, body)
  _quick_while(g, cond, body, c, stop) if c != nil
  # In `while i < limit and ...`, even an early exit leaves the unit step safe. Only
  # use the guard when evaluating the other operand cannot change `i`. `_goal`
  # checks for writes in the body.
  step = _proven_step(g, cond, body)
  step = -1 if step >= 0 and g.sure.fits.has_key(step)
  g.sure.fits[step] = true if step >= 0
  _turns_of_while(g, cond, body, stop)
  g.sure.fits.delete(step) if step >= 0
  open_label(g, stop)
end

def _proven_step(g: Gen, cond: Int, body: Int[]) -> Int
  return -1 unless g.opts.fast

  match form(g, cond)
    TForm.And(first, rest) => begin
      c = _goal(g.m, first, body)
      return -1 if c == nil
      return -1 if not c.strict or var_of(g.m, c.near) < 0 or whole_of(g.m, c.step) != 1

      pure_ = true
      walk_expr(g.m, rest) do |n|
        pure_ = false unless _plain_node?(g.m, n)
      end
      return -1 unless pure_

      c.moves
    end
    _ => -1,
  end
end

def _plain_node?(m: Module, n: Node) -> Bool
  match n
    Node.Expr(e) => begin
      match m.exprs[e].form
        TForm.Var(_) => true,
        TForm.Int(_) => true,
        TForm.Float(_) => true,
        TForm.Bool(_) => true,
        TForm.Bin(_, _, _) => true,
        _ => false,
      end
    end
    _ => false,
  end
end

def _quick_while(g: Gen, cond: Int, body: Int[], c: Goal, stop: String)
  o = once_for(g, c.var, -1, body, c.line)
  return if o == nil
  return if not _keeps_lengths?(o, c.far) or not _keeps_lengths?(o, c.near)

  ok = [named(g, "true")]
  sure = nothing_sure()
  first = tmp(g, "load i64, ptr #{where_is(g, c.var)}")
  # The other side of the condition, which stays the same.
  still = _steady(g.m, c.var, true, o.grown)
  far = _at_turn(g, c.far, still, first, ok, sure)
  # Where the number can go, from `i + k < far`.
  last = far
  s = sides_of(g.m, c.near)
  if s != nil
    k = s.left
    k = s.right if var_of(g.m, s.left) == c.var
    by = _at_turn(g, k, still, first, ok, sure)
    last = _careful(g, of_two(s.op == BinOp.Add, "sub", "add"), far, by, ok)
  end
  last = _careful(g, of_two(c.up, "sub", "add"), last, "1", ok) if c.strict
  step = _at_turn(g, c.step, still, first, ok, sure)
  far = _careful(g, "sub", of_two(c.up, last, first), of_two(c.up, first, last), ok)
  runs = tmp(g, "icmp sge i64 #{far}, 0")
  ok[0] = named(g, _and(g, g.names[ok[0]], runs))
  turns = far
  by = number_in(step)
  if by == nil
    moves = tmp(g, "icmp sgt i64 #{step}, 0")
    ok[0] = named(g, _and(g, g.names[ok[0]], moves))
  elsif by != 1
    # The last value that it takes is not always the last that it could.
    turns = tmp(g, "udiv i64 #{far}, #{by}")
    over = tmp(g, "urem i64 #{far}, #{by}")
    last = tmp(g, "#{of_two(c.up, "sub", "add")} i64 #{last}, #{over}")
  end
  go = of_two(c.up, "add", "sub")
  second = _careful(g, go, first, step, ok)
  past = _careful(g, go, last, step, ok)
  # The condition is computed once more after the last turn.
  _at_turn(g, c.near, still, first, ok, sure)
  _at_turn(g, c.near, still, past, ok, sure)
  sure.fits[c.moves] = true
  all_right(g, o, Ends.new(first, last, turns), second, past, ok, sure)
  quick = label(g, "quick")
  checked = label(g, "checked")
  branch(g, g.names[ok[0]], quick, checked)
  open_label(g, quick)
  make_room(g, o, turns)
  before = now_sure(g, sure)
  _turns_of_while(g, cond, body, stop)
  now_sure(g, before)
  open_label(g, checked)
end

# The number that a value is, when it is not in a register.
def number_in(text: String) -> Int?
  return nil if text == "" or text.byte(0) != 45 and (text.byte(0) < 48 or text.byte(0) > 57)

  text.to_i
end

def _turns_of_while(g: Gen, cond: Int, body: Int[], stop: String)
  try_it = label(g, "while")
  run_ = label(g, "do")
  jump(g, try_it)
  open_label(g, try_it)
  asks = ask_value(g, cond)
  write_test(g, cond, run_, stop)
  g.now[0].asks = asks
  open_label(g, run_)
  write_turn(g, body, try_it, stop)
  jump(g, try_it)
end

# The index `e` at the turn where the loop counts `turn`. `ok` becomes false if a
# number on the way does not fit.
def _at_turn(g: Gen, e: Int, s: Steady, turn: String, ok: Int[], sure: Sure) -> String
  match form(g, e)
    TForm.Var(v) => begin
      return turn if v == s.var

      def_ = s.defs.get(v, -1)
      return _at_turn(g, def_, s, turn, ok, sure) if def_ >= 0

      value(g, e)
    end
    TForm.Bin(op, l, r) => begin
      a = _at_turn(g, l, s, turn, ok, sure)
      if op == BinOp.Div
        by = value(g, r)
        return tmp(g, "sdiv i64 #{a}, #{by}")
      end
      b = _at_turn(g, r, s, turn, ok, sure)
      sure.fits[e] = true
      _careful(g, plain_op(op), a, b, ok)
    end
    TForm.Builtin(op, args) => begin
      return value(g, e) if op != Builtin.ArrayLen

      x = value(g, args[0])
      ok[0] = named(g, apart_from(g, args[0], x, s.grown, g.names[ok[0]]))
      header(g, x, 1)
    end
    _ => value(g, e),
  end
end

# The result of an operation. `ok` becomes false if it does not fit.
def _careful(g: Gen, op: String, a: String, b: String, ok: Int[]) -> String
  p = tmp(g, "call {i64, i1} @llvm.s#{op}.with.overflow.i64(i64 #{a}, i64 #{b})")
  o = tmp(g, "extractvalue {i64, i1} #{p}, 1")
  fits = tmp(g, "xor i1 #{o}, true")
  ok[0] = named(g, _and(g, g.names[ok[0]], fits))
  tmp(g, "extractvalue {i64, i1} #{p}, 0")
end

# Is there room for a total of small numbers, whatever they are? It then has no
# addition to check.
def has_room(g: Gen, t: SmallSum, turns: String, ok: String) -> String
  before = tmp(g, "load i64, ptr #{where_is(g, t.var)}")
  up = tmp(g, "add i64 #{before}, #{LARGEST}")
  small = tmp(g, "icmp ult i64 #{up}, -9223372036854775808")
  few = tmp(g, "icmp ult i64 #{turns}, #{LARGEST / t.most}")
  both = tmp(g, "and i1 #{small}, #{few}")
  _and(g, ok, both)
end

# Is this index right, or does this push have its place?
def right?(g: Gen, e: Int) -> Bool
  g.sure.right.has_key(e)
end

# Does the result of this operation have room?
def fits?(g: Gen, e: Int) -> Bool
  g.sure.fits.has_key(e)
end

# Is this index looked at for the first turn and the last one?
def _steady_at?(o: Once, at: Int) -> Bool
  o.before.items.any? { |i| i.at == at } or o.after.items.any? { |i| i.at == at }
end

# Can this array stay as long?
def keeps?(o: Once, arr: Int) -> Bool
  _keeps?(o.m, o.lengths, o.grown, arr)
end

# Do the arrays whose length is in this number stay as long?
def _keeps_lengths?(o: Once, e: Int) -> Bool
  good = true
  walk_expr(o.m, e) do |n|
    match n
      Node.Expr(one) => begin
        arr = _length_of(o.m, one)
        good = false if arr >= 0 and not keeps?(o, arr)
      end
      _ => begin
      end
    end
  end
  good
end

# The array whose length this is, or -1.
def _length_of(m: Module, e: Int) -> Int
  match m.exprs[e].form
    TForm.Builtin(op, args) => begin
      return args[0] if op == Builtin.ArrayLen

      -1
    end
    _ => -1,
  end
end

# Can an array stay as long, when only `grown` get longer? Two names can still be
# those of one array: `apart_from` looks at that when the program runs.
def _keeps?(m: Module, lengths: Bool, grown: Int[], arr: Int) -> Bool
  lengths and not grown.any? { |one| alike?(m, one, arr) }
end

# ---- indexes ----------------------------------------------------------------

def _steady(m: Module, var: Int, lengths: Bool, grown: Int[]) -> Steady
  Steady.new(m, var, lengths, grown, {}, [])
end

# Finds the indexes of these lines that the loop can check before its first turn:
# the array stays the same one, nothing makes it shorter, and the index is the
# number that the loop counts, or advances with it.
def _read_steady(s: Steady, lines: Int[], sets: Hash<Int, Int>)
  m = s.m
  # The indexes that a turn may not reach, because of the number itself.
  let maybe: Hash<Int, Bool> = {}
  let skipped: ItemAt[] = []
  left = false
  for one in lines
    if left
      _note_all(m, [one], maybe)
    else
      left = _doubts(s, [one], maybe)
    end
    for item in _indexes(m, [one])
      next if not array_ty?(m.types, m.exprs[item.arr].ty) or not _stays?(m, item.arr, sets)
      next if _advance(s, item.at, sets) == nil

      if var_of(m, item.at) == s.var or not maybe.has_key(item.at)
        s.items.push(item)
      else
        skipped.push(item)
      end
    end
    # What a turn computes once, and uses after that.
    match m.stmts[one]
      TStmtForm.Set(var, path, e) => begin
        if path.empty? and sets[var] == 1 and var != s.var
          way = _advance(s, e, sets)
          if way != nil
            s.defs[var] = e if way.size < 20
          end
        end
      end
      _ => begin
      end
    end
  end
  again = skipped.filter do |x|
    s.items.any? { |y| alike?(m, x.arr, y.arr) and alike?(m, x.at, y.at) }
  end
  for item in again
    s.items.push(item)
  end
  s.items.clear unless s.items.any? { |item| _moves?(s, item.at, sets) }
end

def _moves?(s: Steady, e: Int, sets: Hash<Int, Int>) -> Bool
  way = _advance(s, e, sets)
  return false if way == nil

  way.moves
end

# How a number goes from a turn to the next: does it change? With how many numbers
# it is computed from.
struct Advance
  moves: Bool
  size: Int
end

# Nil for a number that can change in any way from a turn to the next. One that
# changes goes up or down by the same step, as every number that it is computed
# from.
def _advance(s: Steady, e: Int, sets: Hash<Int, Int>) -> Advance?
  m = s.m
  ty = m.exprs[e].ty
  still = Advance.new(false, 1)
  match m.exprs[e].form
    TForm.Int(_) => still,
    TForm.Var(v) => begin
      return Advance.new(true, 1) if v == s.var

      def_ = s.defs.get(v, -1)
      return _advance(s, def_, sets) if def_ >= 0
      return still if ty == INT and _stays?(m, e, sets)

      nil
    end
    TForm.Field(_, _) => begin
      return still if ty == INT and _stays?(m, e, sets)

      nil
    end
    TForm.Builtin(op, args) => begin
      if op == Builtin.ArrayLen
        return still if _stays?(m, args[0], sets) and _keeps?(m, s.lengths, s.grown, args[0])
      elsif op == Builtin.StrByteSize
        return still if _stays?(m, args[0], sets)
      end
      nil
    end
    TForm.Bin(op, l, r) => begin
      return nil if ty != INT

      if op == BinOp.Div
        return nil if (whole_of(m, r) ?? 0) < 1

        way = _advance(s, l, sets)
        return nil if way == nil or way.moves

        return way
      end
      return nil if op != BinOp.Add and op != BinOp.Sub and op != BinOp.Mul

      a = _advance(s, l, sets)
      return nil if a == nil

      b = _advance(s, r, sets)
      return nil if b == nil or op == BinOp.Mul and a.moves and b.moves

      Advance.new(a.moves or b.moves, a.size + b.size)
    end
    _ => nil,
  end
end

def _note_all(m: Module, lines: Int[], maybe: Hash<Int, Bool>)
  for item in _indexes(m, lines)
    maybe[item.at] = true
  end
end

# Notes the indexes of these lines that a turn may not reach, when it depends on
# the number that the loop counts: `xs[i - 1] if i > 0`. A condition on the
# elements tells nothing about the indexes. Gives whether such a condition can also
# leave the turn, before the lines that follow.
def _doubts(s: Steady, lines: Int[], maybe: Hash<Int, Bool>) -> Bool
  m = s.m
  left = false
  for one in lines
    if left
      _note_all(m, [one], maybe)
      next
    end
    match m.stmts[one]
      TStmtForm.If(cond, yes, no) => begin
        if _looks?(s, cond)
          _note_all(m, yes, maybe)
          _note_all(m, no, maybe)
          left = true if exits?(m, [one])
        else
          left = true if _doubts(s, yes, maybe)
          left = true if _doubts(s, no, maybe)
        end
      end
      TStmtForm.Arena(body) => begin
        left = true if _doubts(s, body, maybe)
      end
      _ => begin
      end
    end
    let parts: Int[][] = []
    walk(m, [one]) do |n|
      match n
        Node.Expr(e) => begin
          match m.exprs[e].form
            TForm.And(a, b) => _doubt_side(s, a, b, maybe),
            TForm.Or(a, b) => _doubt_side(s, a, b, maybe),
            TForm.Do(first, _) => parts.push(first),
            _ => begin
            end
          end
        end
        _ => begin
        end
      end
    end
    for p in parts
      _doubts(s, p, maybe)
    end
  end
  left
end

def _doubt_side(s: Steady, a: Int, b: Int, maybe: Hash<Int, Bool>)
  return unless _looks?(s, a)

  for item in _indexes_in(s.m, b)
    maybe[item.at] = true
  end
end

# Does this condition depend on the number, and not only through elements?
def _looks?(s: Steady, cond: Int) -> Bool
  match s.m.exprs[cond].form
    TForm.Var(v) => begin
      return true if v == s.var

      def_ = s.defs.get(v, -1)
      def_ >= 0 and _looks?(s, def_)
    end
    TForm.Bin(_, a, b) => _looks?(s, a) or _looks?(s, b),
    TForm.And(a, b) => _looks?(s, a) or _looks?(s, b),
    TForm.Or(a, b) => _looks?(s, a) or _looks?(s, b),
    TForm.Not(a) => _looks?(s, a),
    TForm.Neg(a) => _looks?(s, a),
    TForm.Builtin(_, items) => items.any? { |e| _looks?(s, e) },
    _ => false,
  end
end

# The arrays and the indexes of the elements that these lines read or write.
def _indexes(m: Module, lines: Int[]) -> ItemAt[]
  let out: ItemAt[] = []
  walk(m, lines) do |n|
    _index_in(m, n, out)
  end
  out
end

def _indexes_in(m: Module, e: Int) -> ItemAt[]
  let out: ItemAt[] = []
  walk_expr(m, e) do |n|
    _index_in(m, n, out)
  end
  out
end

def _index_in(m: Module, n: Node, out: ItemAt[])
  match n
    Node.Store(arr, at) => out.push(ItemAt.new(arr, at)),
    Node.Expr(e) => begin
      match m.exprs[e].form
        TForm.Index(arr, at) => out.push(ItemAt.new(arr, at)),
        TForm.Builtin(op, args) => begin
          if op == Builtin.Swap
            out.push(ItemAt.new(args[0], args[1]))
            out.push(ItemAt.new(args[0], args[2]))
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

# ---- reading a loop ---------------------------------------------------------

# Reads `while i + k < n`, with a line of the body that moves `i`.
def _goal(m: Module, cond: Int, body: Int[]) -> Goal?
  s = sides_of(m, cond)
  return nil if s == nil
  return nil if s.op != BinOp.Lt and s.op != BinOp.Le and s.op != BinOp.Gt and s.op != BinOp.Ge
  return nil if m.exprs[s.left].ty != INT or m.exprs[s.right].ty != INT

  let sets: Hash<Int, Int> = {}
  walk(m, body) do |n|
    match n
      Node.Sets(v, _) => begin
        sets[v] = sets.get(v, 0) + 1
      end
      _ => begin
      end
    end
  end
  for first in [true, false]
    near = s.right
    near = s.left if first
    far = s.left
    far = s.right if first
    # The number, and what it is added to.
    v = var_of(m, near)
    other = -1
    near_sides = sides_of(m, near)
    if near_sides != nil
      a = var_of(m, near_sides.left)
      b = var_of(m, near_sides.right)
      if near_sides.op == BinOp.Add
        if a >= 0 and sets.has_key(a)
          v = a
          other = near_sides.right
        elsif b >= 0
          v = b
          other = near_sides.left
        end
      elsif near_sides.op == BinOp.Sub
        v = a
        other = near_sides.right
      end
    end
    next if v < 0

    # `_keeps_lengths?` tells later whether the arrays in it stay as long.
    still = _steady(m, v, true, [])
    next if sets.get(v, 0) != 1 or not _fixed?(still, far, sets)
    next if other >= 0 and not _fixed?(still, other, sets)

    up = first == (s.op == BinOp.Lt or s.op == BinOp.Le)
    return _goal_line(m, still, body, sets, Goal.new(v, up, near, far, s.op == BinOp.Lt or s.op == BinOp.Gt, -1, -1, -1))
  end
  nil
end

def _fixed?(still: Steady, e: Int, sets: Hash<Int, Int>) -> Bool
  way = _advance(still, e, sets)
  return false if way == nil

  not way.moves
end

# The line that moves the number.
def _goal_line(m: Module, still: Steady, body: Int[], sets: Hash<Int, Int>, goal: Goal) -> Goal?
  for i in 0...body.length
    match m.stmts[body[i]]
      TStmtForm.Set(w, path, e) => begin
        next if w != goal.var or not path.empty?

        s = sides_of(m, e)
        return nil if s == nil

        step = -1
        if goal.up and s.op == BinOp.Add
          step = s.left if var_of(m, s.right) == w
          step = s.right if var_of(m, s.left) == w
        elsif not goal.up and s.op == BinOp.Sub
          step = s.right if var_of(m, s.left) == w
        end
        return nil if step < 0

        n = whole_of(m, step)
        if n == nil
          return nil if var_of(m, step) < 0 or not _fixed?(still, step, sets)
        elsif n <= 0
          return nil
        end
        out = goal
        out.step = step
        out.moves = e
        out.line = i
        return out
      end
      _ => begin
      end
    end
  end
  nil
end

# Is it a variable, or a field in one, that no turn sets?
def _stays?(m: Module, e: Int, sets: Hash<Int, Int>) -> Bool
  match m.exprs[e].form
    TForm.Var(v) => not sets.has_key(v),
    TForm.Field(of, _) => _stays?(m, of, sets),
    _ => false,
  end
end

# Are they written the same way?
def alike?(m: Module, a: Int, b: Int) -> Bool
  match m.exprs[a].form
    TForm.Int(x) => whole_of(m, b) == x,
    TForm.Str(x) => begin
      match m.exprs[b].form
        TForm.Str(y) => x == y,
        _ => false,
      end
    end
    TForm.Var(x) => var_of(m, b) == x,
    TForm.Index(x, i) => begin
      match m.exprs[b].form
        TForm.Index(y, j) => alike?(m, x, y) and alike?(m, i, j),
        _ => false,
      end
    end
    TForm.Field(x, i) => begin
      match m.exprs[b].form
        TForm.Field(y, j) => i == j and alike?(m, x, y),
        _ => false,
      end
    end
    TForm.Bin(op, x, i) => begin
      s = sides_of(m, b)
      return false if s == nil

      op == s.op and alike?(m, x, s.left) and alike?(m, i, s.right)
    end
    TForm.Builtin(_, _) => begin
      x = _length_of(m, a)
      y = _length_of(m, b)
      x >= 0 and y >= 0 and alike?(m, x, y)
    end
    _ => false,
  end
end

# Can it leave the turn of a loop before its end?
def exits?(m: Module, body: Int[]) -> Bool
  for s in body
    found = false
    match m.stmts[s]
      TStmtForm.Return(_) => return true,
      TStmtForm.Break => return true,
      TStmtForm.Next => return true,
      TStmtForm.If(_, yes, no) => begin
        found = exits?(m, yes) or exits?(m, no)
      end
      TStmtForm.Arena(inside) => begin
        found = exits?(m, inside)
      end
      TStmtForm.Catch(inside, _, _, last, _) => begin
        found = exits?(m, inside) or exits?(m, last)
      end
      TStmtForm.Finally(inside, _, last, _) => begin
        found = exits?(m, inside) or exits?(m, last)
      end
      _ => begin
      end
    end
    return true if found
  end
  false
end

# Can it go to the next turn before its end?
def _next?(m: Module, body: Int[]) -> Bool
  for s in body
    found = false
    match m.stmts[s]
      TStmtForm.Next => return true,
      TStmtForm.If(_, yes, no) => begin
        found = _next?(m, yes) or _next?(m, no)
      end
      TStmtForm.Arena(inside) => begin
        found = _next?(m, inside)
      end
      TStmtForm.Catch(inside, _, _, last, _) => begin
        found = _next?(m, inside) or _next?(m, last)
      end
      TStmtForm.Finally(inside, _, last, _) => begin
        found = _next?(m, inside) or _next?(m, last)
      end
      _ => begin
      end
    end
    return true if found
  end
  false
end

def has_loop?(m: Module, body: Int[]) -> Bool
  for s in body
    found = false
    match m.stmts[s]
      TStmtForm.While(_, _, _) => return true,
      TStmtForm.ForRange(_, _, _, _, _) => return true,
      TStmtForm.ForEach(_, _, _, _) => return true,
      TStmtForm.ForHash(_, _, _, _) => return true,
      TStmtForm.If(_, yes, no) => begin
        found = has_loop?(m, yes) or has_loop?(m, no)
      end
      TStmtForm.Arena(inside) => begin
        found = has_loop?(m, inside)
      end
      TStmtForm.Catch(inside, _, _, last, _) => begin
        found = has_loop?(m, inside) or has_loop?(m, last)
      end
      TStmtForm.Finally(inside, _, last, _) => begin
        found = has_loop?(m, inside) or has_loop?(m, last)
      end
      _ => begin
      end
    end
    return true if found
  end
  false
end

def plain_op(op: BinOp) -> String
  return "sub" if op == BinOp.Sub
  return "mul" if op == BinOp.Mul

  "add"
end
