# `x = if c then a + 1 else b end` without a jump.
#
# LLVM computes both sides of a short `if` and keeps one, which is much faster
# than a jump that the processor cannot foresee. It does not when a side can stop
# the program. So this does it here, when all the numbers depend on one variable:
# they fit if it is small, and that is one test for both sides. When it is not,
# the lines run as they are written, and stop at the right place. With a test for
# each number, a jump that can be foreseen would be faster.
#
# A total is simpler: `n += x if c` always adds something, which is `x` or 0.
#
# `c == 3 or a[i] == 1` reads the element even when `c` is 3, if the loop knows
# that the index is right at each turn. LLVM cannot know that.
#
# `a[i] = x if x < a[i]` always writes the element, with what it had when `x` is
# not less. LLVM does not dare, as another thread could write it in between. Here
# none can: a loop on several cores is refused as soon as a turn may write what
# another one uses, whatever the condition.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./gen.zs"
import "./bounds.zs"
import "./sums.zs"
import "./turns.zs"
import "./emit.zs"
import "./lines.zs"
import "./calls_card.zs"

# The most operations of a side, as LLVM has it.
const _SHORT = 3

# What a side has: its operations, and the elements that it reads. Does one of
# them have something to check?
const _OPS = 0
const _READS = 1
const _STOPS = 2

# Generates an `if` that way. False when it has to be a jump.
def write_choice(g: Gen, cond: Int, yes: Int[], no: Int[]) -> Bool
  return false unless g.opts.fast

  if no.empty?
    place = _kept_place(g, cond, yes)
    if place != nil
      _keep(g, cond, place.var, place.value)
      return true
    end
  end
  return false if not g.opts.overflow or g.apart.length > 0

  let first: VarValue[] = []
  let second: VarValue[] = []
  return false unless _sets(g.m, yes, first) and _sets(g.m, no, second)

  let totals: Either[] = []
  if _totals(g.m, first, second, totals) and totals.all? { |t| _adds_easily?(g, t, cond) }
    _add_either(g, cond, totals)
    return true
  end
  stops = false
  for side in [first, second]
    count = [0, 0, 0]
    return false if side.length > 2
    return false unless side.all? { |one| _easy?(g, one.value, cond, count) }
    return false if count[_OPS] > _SHORT

    stops = true if count[_STOPS] > 0
  end
  # Without anything to check, LLVM does it by itself. It also does for what the
  # condition has checked, as in `x = y + 1 if y + 1 < x`.
  return false unless stops

  one = alone(g.m, (first + second).map { |x| x.value })
  return false if one == nil

  _both_sides(g, cond, yes, no, first, second, one)
  true
end

def _both_sides(g: Gen, cond: Int, yes: Int[], no: Int[], first: VarValue[], second: VarValue[], one: Alone)
  c = asked(g, cond)
  let sides: String[][] = []
  _multiple(g, cond, true)
  sides.push(first.map { |x| _both(g, x.value) })
  _multiple(g, cond, false)
  sides.push(second.map { |x| _both(g, x.value) })
  g.now[0].exact = -1
  # Hardly any number is not that small.
  x = tmp(g, "load i64, ptr #{where_is(g, one.var)}")
  up = tmp(g, "add i64 #{x}, #{1 << one.power}")
  small = tmp(g, "icmp ule i64 #{up}, #{1 << (one.power + 1)}")
  rare = label(g, "large")
  fine = label(g, "small")
  stop = label(g, "end")
  likely(g, small, fine, rare)
  open_label(g, rare)
  a = label(g, "then")
  b = label(g, "else")
  branch(g, c, a, b)
  for holds in [true, false]
    open_label(g, of_two(holds, a, b))
    # LLVM makes one of the two halves, and keeps what is true of both.
    _multiple(g, cond, holds)
    if holds
      write_block(g, yes)
    else
      write_block(g, no)
    end
    g.now[0].exact = -1
    jump(g, stop)
  end
  open_label(g, fine)
  let done: VarValue[] = []
  let chosen: String[] = []
  for v in first + second
    next if done.any? { |d| d.var == v.var }

    ty = var_ty(g, v.var)
    left = _side_value(g, v.var, ty, first, sides[0])
    right = _side_value(g, v.var, ty, second, sides[1])
    chosen.push(tmp(g, "select i1 #{c}, #{reg(g, ty)} #{left}, #{reg(g, ty)} #{right}"))
    done.push(v)
  end
  for i in 0...done.length
    write_mem(g, var_ty(g, done[i].var), chosen[i], where_is(g, done[i].var), "")
  end
  jump(g, stop)
  open_label(g, stop)
end

def _side_value(g: Gen, v: Int, ty: Int, side: VarValue[], texts: String[]) -> String
  for i in 0...side.length
    return texts[i] if side[i].var == v
  end
  read_mem(g, ty, where_is(g, v), "")
end

# Writes the least or the greatest of a number and an element there.
def _keep(g: Gen, cond: Int, at: Int, e: Int)
  c = value(g, cond)
  v = value(g, e)
  # LLVM sees that it is the element of the condition.
  p = address(g, at)
  return if p == nil

  ty = type_of(g, at)
  old = read_mem(g, ty, p.at, tag(ty))
  x = tmp(g, "select i1 #{c}, #{reg(g, ty)} #{v}, #{reg(g, ty)} #{old}")
  write_mem(g, ty, x, p.at, tag(ty))
end

# Can both numbers be computed, with nothing to check in them?
def _adds_easily?(g: Gen, t: Either, cond: Int) -> Bool
  for x in [t.yes, t.no]
    next if x < 0

    count = [0, 0, 0]
    return false if not _easy?(g, x, cond, count) or count[_STOPS] > 0 or count[_OPS] > _SHORT
  end
  true
end

def _both_or_zero(g: Gen, e: Int) -> String
  return "0" if e < 0

  _both(g, e)
end

def _place_or_zero(g: Gen, e: Int) -> String
  return "0" if e < 0

  place_number(g, g.m.exprs[e].at)
end

# Adds one number or the other to each total.
def _add_either(g: Gen, cond: Int, totals: Either[])
  c = asked(g, cond)
  for t in totals
    a = _both_or_zero(g, t.yes)
    b = _both_or_zero(g, t.no)
    x = tmp(g, "select i1 #{c}, i64 #{a}, i64 #{b}")
    where = where_is(g, t.var)
    before = tmp(g, "load i64, ptr #{where}")
    after = ""
    op = of_two(t.less, "sub", "add")
    if (t.yes < 0 or fits?(g, t.all_yes)) and (t.no < 0 or fits?(g, t.all_no))
      after = tmp(g, "#{op} nsw i64 #{before}, #{x}")
    else
      p = tmp(g, "call {i64, i1} @llvm.s#{op}.with.overflow.i64(i64 #{before}, i64 #{x})")
      o = tmp(g, "extractvalue {i64, i1} #{p}, 1")
      wrong = label(g, "bad")
      fine = label(g, "fits")
      branch(g, o, wrong, fine)
      open_label(g, wrong)
      first = _place_or_zero(g, t.all_yes)
      second = _place_or_zero(g, t.all_no)
      at = tmp(g, "select i1 #{c}, i64 #{first}, i64 #{second}")
      put(g, "call void @zs_fail_overflow(i64 #{at})")
      put(g, "unreachable")
      open_label(g, fine)
      after = tmp(g, "extractvalue {i64, i1} #{p}, 0")
    end
    put(g, "store i64 #{after}, ptr #{where}")
  end
end

# The value of `and` and `or` without a jump: all the parts are computed. Nil when
# one of them must not be, or would take long.
def at_once(g: Gen, cond: Int) -> String?
  left = -1
  right = -1
  op = "and"
  match form(g, cond)
    TForm.And(a, b) => begin
      left = a
      right = b
    end
    TForm.Or(a, b) => begin
      left = a
      right = b
      op = "or"
    end
    _ => return nil,
  end
  return nil if not g.opts.fast or not _flat?(g, cond)

  x = _part(g, left)
  y = _part(g, right)
  tmp(g, "#{op} i1 #{x}, #{y}")
end

def _part(g: Gen, e: Int) -> String
  c = at_once(g, e)
  return c if c != nil

  value(g, e)
end

# Is everything after the first part free?
def _flat?(g: Gen, cond: Int) -> Bool
  match form(g, cond)
    TForm.And(l, r) => _flat?(g, l) and _free?(g, r, [0, 0]),
    TForm.Or(l, r) => _flat?(g, l) and _free?(g, r, [0, 0]),
    _ => true,
  end
end

def _simple_ty?(t: Int) -> Bool
  whole_ty?(t) or t == FLOAT or t == BOOL
end

# Is it a short condition that cannot stop the program? With how many operations
# and elements it has.
def _free?(g: Gen, e: Int, count: Int[]) -> Bool
  ty = type_of(g, e)
  good = false
  match form(g, e)
    TForm.Int(_) => begin
      good = _simple_ty?(ty)
    end
    TForm.Bool(_) => begin
      good = _simple_ty?(ty)
    end
    TForm.Float(_) => begin
      good = _simple_ty?(ty)
    end
    TForm.Var(_) => begin
      good = _simple_ty?(ty)
    end
    TForm.Not(a) => begin
      good = _free?(g, a, count)
    end
    TForm.Builtin(op, args) => begin
      good = op == Builtin.Widen and _free?(g, args[0], count)
    end
    TForm.Index(arr, at) => begin
      count[_READS] += 1
      named = array_ty?(g.m.types, type_of(g, arr)) and var_of(g.m, arr) >= 0
      good = _simple_ty?(ty) and named and right?(g, at) and _free?(g, at, count)
    end
    TForm.And(a, b) => begin
      count[_OPS] += 1
      good = _free?(g, a, count) and _free?(g, b, count)
    end
    TForm.Or(a, b) => begin
      count[_OPS] += 1
      good = _free?(g, a, count) and _free?(g, b, count)
    end
    TForm.Bin(op, a, b) => begin
      count[_OPS] += 1
      known = case op
      when BinOp.Eq, BinOp.Ne, BinOp.Lt, BinOp.Le, BinOp.Gt, BinOp.Ge then true
      when BinOp.Add, BinOp.Sub, BinOp.Mul then ty == INT and (fits?(g, e) or most_of(g.m, e) >= 0)
      when BinOp.BitAnd, BinOp.BitOr, BinOp.BitXor then ty == INT
      else false
      end
      good = known and _simple_ty?(type_of(g, a)) and _free?(g, a, count) and _free?(g, b, count)
    end
    _ => begin
    end
  end
  good and count[_OPS] <= 2 * _SHORT and count[_READS] <= 1
end

# Can this be computed where it may not be needed? Counts its operations, and
# tells whether one of them can be too large.
def _easy?(g: Gen, e: Int, cond: Int, count: Int[]) -> Bool
  ty = type_of(g, e)
  match form(g, e)
    TForm.Int(_) => true,
    TForm.Bool(_) => true,
    TForm.Float(_) => ty == FLOAT,
    TForm.Var(_) => ty == INT or ty == FLOAT or ty == BOOL,
    TForm.Builtin(op, args) => begin
      op == Builtin.Widen and (var_of(g.m, args[0]) >= 0 or _easy?(g, args[0], cond, count))
    end
    TForm.Bin(op, l, r) => begin
      return false if ty != INT or type_of(g, l) != INT

      count[_OPS] += 1
      known = true
      case op
      when BinOp.Add, BinOp.Sub, BinOp.Mul
        count[_STOPS] = 1 if not fits?(g, e) and most_of(g.m, e) < 0 and not _has?(g, cond, e)
      when BinOp.BitAnd, BinOp.BitOr, BinOp.BitXor, BinOp.Shl, BinOp.Shr
        known = true
        # A quotient takes long, but for a power of two.
      when BinOp.Div, BinOp.Rem
        n = whole_of(g.m, r) ?? 0
        known = n > 1 and n & (n - 1) == 0
      else
        known = false
      end
      known and _easy?(g, l, cond, count) and _easy?(g, r, cond, count)
    end
    _ => false,
  end
end

# Without a rest, half of a number is one instruction, and not three.
def without_rest(g: Gen, l: Int, r: Int) -> String
  now = g.now[0]
  n = whole_of(g.m, r) ?? 0
  return "" if now.exact < 0 or n < 1 or var_of(g.m, l) != now.exact or now.by % n != 0

  " exact"
end

# The value of an easy expression, whose numbers fit when it is of use.
def _both(g: Gen, e: Int) -> String
  s = sides_of(g.m, e)
  return value(g, e) if s == nil

  a = _both(g, s.left)
  b = _both(g, s.right)
  case s.op
  when BinOp.Add, BinOp.Sub, BinOp.Mul
    tmp(g, "#{plain_op(s.op)} i64 #{a}, #{b}")
  when BinOp.BitAnd
    tmp(g, "and i64 #{a}, #{b}")
  when BinOp.BitOr
    tmp(g, "or i64 #{a}, #{b}")
  when BinOp.BitXor
    tmp(g, "xor i64 #{a}, #{b}")
  when BinOp.Shl, BinOp.Shr
    by = tmp(g, "and i64 #{b}, 63")
    tmp(g, "#{of_two(s.op == BinOp.Shl, "shl", "ashr")} i64 #{a}, #{by}")
  when BinOp.Div
    tmp(g, "sdiv#{without_rest(g, s.left, s.right)} i64 #{a}, #{b}")
  else
    tmp(g, "srem i64 #{a}, #{b}")
  end
end

# Notes the variable of `x % 4 == 0`, and 4, on the side of an `if` where it is so.
def _multiple(g: Gen, cond: Int, holds: Bool)
  g.now[0].exact = -1
  s = sides_of(g.m, cond)
  return if s == nil

  rest = sides_of(g.m, s.left)
  return if rest == nil or rest.op != BinOp.Rem or whole_of(g.m, s.right) != 0

  n = whole_of(g.m, rest.right) ?? 0
  wanted = BinOp.Ne
  wanted = BinOp.Eq if holds
  return if s.op != wanted or n < 1

  g.now[0].exact = var_of(g.m, rest.left)
  g.now[0].by = n
end

# The element and the variable of `a[i] = x if x < a[i]`, with any comparison.
def _kept_place(g: Gen, cond: Int, yes: Int[]) -> VarValue?
  m = g.m
  s = sides_of(m, cond)
  return nil if yes.length != 1 or s == nil
  return nil if s.op != BinOp.Lt and s.op != BinOp.Le and s.op != BinOp.Gt and s.op != BinOp.Ge

  match m.stmts[yes[0]]
    TStmtForm.Store(arr, at, path, v, _) => begin
      first = _element?(m, s.left, arr, at)
      return nil if not first and not _element?(m, s.right, arr, at)

      here = s.right
      here = s.left if first
      other = s.left
      other = s.right if first
      ty = m.exprs[here].ty
      return nil if not array_ty?(m.types, m.exprs[arr].ty) or not (whole_ty?(ty) or ty == FLOAT)
      return nil if not path.empty? or var_of(m, v) < 0 or m.exprs[v].ty != ty or not alike?(m, other, v)

      VarValue.new(here, v)
    end
    _ => nil,
  end
end

def _element?(m: Module, e: Int, arr: Int, at: Int) -> Bool
  match m.exprs[e].form
    TForm.Index(x, i) => alike?(m, x, arr) and alike?(m, i, at),
    _ => false,
  end
end

# A variable that one side or both add a number to, with the whole operation: each
# is -1 on a side that does not.
struct Either
  var: Int
  # It takes the number away.
  less: Bool
  yes: Int
  all_yes: Int
  no: Int
  all_no: Int
end

# The totals of an `if` that does nothing else.
def _totals(m: Module, yes: VarValue[], no: VarValue[], all: Either[]) -> Bool
  # With more of them, an error could come in another order.
  return false if yes.length > 1 or no.length > 1

  for one in yes
    x = addend(m, one.var, one.value)
    return false if x < 0

    all.push(Either.new(one.var, _takes_away?(m, one.value), x, one.value, -1, -1))
  end
  for one in no
    x = addend(m, one.var, one.value)
    return false if x < 0

    less = _takes_away?(m, one.value)
    if all.length == 1 and all[0].var == one.var
      return false if all[0].less != less

      all[0].no = x
      all[0].all_no = one.value
    else
      all.push(Either.new(one.var, less, -1, -1, x, one.value))
    end
  end
  not all.empty?
end

def _takes_away?(m: Module, e: Int) -> Bool
  s = sides_of(m, e)
  s != nil and s.op == BinOp.Sub
end

# Is this computed there too?
def _has?(g: Gen, there: Int, e: Int) -> Bool
  found = false
  walk_expr(g.m, there) do |n|
    match n
      Node.Expr(x) => begin
        found = true if alike?(g.m, x, e)
      end
      _ => begin
      end
    end
  end
  found
end

# The variables that these lines set, if they do nothing else, and none of them
# needs what another one sets.
def _sets(m: Module, lines: Int[], found: VarValue[]) -> Bool
  for s in lines
    match m.stmts[s]
      TStmtForm.Set(var, path, v) => begin
        return false if not path.empty? or found.any? { |f| f.var == var }

        ty = m.exprs[v].ty
        return false if ty != INT and ty != FLOAT and ty != BOOL

        reads = false
        walk_expr(m, v) do |n|
          match n
            Node.Expr(x) => begin
              w = var_of(m, x)
              reads = true if w >= 0 and found.any? { |f| f.var == w }
            end
            _ => begin
            end
          end
        end
        return false if reads

        found.push(VarValue.new(var, v))
      end
      _ => return false,
    end
  end
  true
end
