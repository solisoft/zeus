# How large a whole number can be, with or without its sign. An operation whose
# result has room in 64 bits needs no check.
#
# The types tell some of it, as a `Byte` is at most 255, and operations such as
# `x & 1023` and `x % 1000` the rest. In a loop, so do the variables, when they are
# small enough before it.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./rows.zs"
import "./gen.zs"
import "./sums.zs"

# The most that a loop hopes for the variables that it does not set.
const _SMALL = 0x80000000

# No array and no text has as many bytes.
const _MEMORY = 0x1000000000000

# Any `Int`: it is 2^63, which is one more than what fits here.
const _ANY = -1

const _MAX = 0x7fffffffffffffff

# How large a number can be, and whether it is never less than 0.
struct Size
  most: Int
  up: Bool
end

# A variable, and what it has to be before a loop.
struct VarSize
  var: Int
  size: Size
end

# The bounds of the variables in a loop.
struct Bounds
  m: Module
  # To look at what the functions of the program give.
  calls: Bool
  # The variables that a turn sets, when all their values have bounds: where each
  # is in `sizes`, and its size. This needs the `needs` between two of `ends`.
  set: Hash<Int, Int>
  sizes: Size[]
  needs: VarSize[]
  ends: Int[]
  # How many times a turn sets each. A loop counts one more.
  sets: Hash<Int, Int>
  in_loop: Bool
  # A variable that is supposed to be no larger than that, or -1.
  given: Int
  given_most: Int
end

def _bounds(m: Module, given: Int, most: Int) -> Bounds
  Bounds.new(m, false, {}, [], [], [0], {}, false, given, most)
end

# `values` has what the turns give to whole variables. The number `counts` goes no
# further than the two ends of its loop.
def read_bounds(m: Module, counts: Int, sets: Hash<Int, Int>, values: VarValue[]) -> Bounds
  let mine: Hash<Int, Int> = {}
  for v in sets
    mine[v] = sets[v] if v != counts
  end
  b = Bounds.new(m, true, {}, [], [], [0], mine, true, -1, 0)
  # Each time, some have bounds because others do.
  more = true
  while more
    more = false
    let new: Int[] = []
    first = b.sizes.length
    for v in b.sets
      next if b.set.has_key(v) or _count_of(values, v) != b.sets[v]

      size = Size.new(0, true)
      let vars: VarSize[] = []
      good = true
      for one in values
        next if one.var != v or not good

        let some: VarSize[] = []
        found = bound_of(b, one.value, some)
        if found == nil
          good = false
        else
          size = Size.new([size.most, found.most].max, size.up and found.up)
          for x in some
            vars.push(x)
          end
        end
      end
      next unless good

      vars.push(VarSize.new(v, size))
      b.sizes.push(size)
      for x in vars
        b.needs.push(x)
      end
      b.ends.push(b.needs.length)
      new.push(v)
    end
    for i in 0...new.length
      b.set[new[i]] = first + i
      more = true
    end
  end
  b
end

def _count_of(values: VarValue[], v: Int) -> Int
  n = 0
  for one in values
    n += 1 if one.var == v
  end
  n
end

# The new value of a variable.
struct VarValue
  var: Int
  value: Int
end

# How large a number can be, when these variables are what they have to be before
# the loop. `vars` gets them.
def bound_of(b: Bounds, e: Int, vars: VarSize[]) -> Size?
  size = _size(b, e, vars)
  return nil if size.most == _ANY or size.most >= LARGEST

  size
end

# The variables that a turn sets, and that always fit in 32 bits without a sign:
# LLVM knows better instructions for them.
def narrow_ones(b: Bounds) -> VarSize[]
  let all: VarSize[] = []
  for i in 0...b.sizes.length
    size = b.sizes[i]
    next unless size.up and size.most > 0xffff and size.most <= 0xffffffff

    _add_needs(b, i, all)
  end
  all
end

def _add_needs(b: Bounds, i: Int, all: VarSize[])
  for k in b.ends[i]...b.ends[i + 1]
    all.push(b.needs[k])
  end
end

def _size(b: Bounds, e: Int, vars: VarSize[]) -> Size
  of_type = case b.m.exprs[e].ty
  when BYTE then Size.new(255, true)
  when INT8 then Size.new(1 << 7, false)
  when INT16 then Size.new(1 << 15, false)
  when INT32 then Size.new(1 << 31, false)
  else Size.new(_ANY, false)
  end
  before = vars.length
  s = _look(b, e, vars)
  if s != nil
    return Size.new(s.most, s.up or of_type.up) if s.most != _ANY and (of_type.most == _ANY or s.most < of_type.most)
  end
  # Nothing depends on them.
  while vars.length > before
    vars.pop
  end
  of_type
end

def _added_sizes(a: Int, b: Int) -> Int
  return _ANY if a == _ANY or b == _ANY

  add_fits(a, b) ?? _ANY
end

def _times_sizes(a: Int, b: Int) -> Int
  return 0 if a == 0 or b == 0
  return _ANY if a == _ANY or b == _ANY

  times_fits(a, b) ?? _ANY
end

def _divided(a: Int, n: Int) -> Int
  by = size_of_number(n)
  if by == _ANY
    return 1 if a == _ANY

    return 0
  end
  return a / by if a != _ANY
  return _ANY if by == 1

  # It is one more than `_MAX`.
  return _MAX / by + 1 if _MAX % by == by - 1

  _MAX / by
end

def _look(b: Bounds, e: Int, vars: VarSize[]) -> Size?
  ty = b.m.exprs[e].ty
  match b.m.exprs[e].form
    TForm.Int(n) => Size.new(size_of_number(n), n >= 0),
    TForm.Var(v) => _look_var(b, v, ty, vars),
    TForm.Builtin(op, args) => begin
      match op
        Builtin.Widen => _size(b, args[0], vars),
        Builtin.Abs => Size.new(_size(b, args[0], vars).most, true),
        Builtin.ArrayLen | Builtin.StrByteSize | Builtin.StrLen | Builtin.HashLen => Size.new(_MEMORY, true),
        Builtin.StrByte => Size.new(255, true),
        _ => nil,
      end
    end
    TForm.Neg(a) => Size.new(_size(b, a, vars).most, false),
    TForm.Call(f, _) => begin
      return nil if ty != INT or not b.calls

      _given(b.m, f)
    end
    TForm.Bin(op, l, r) => begin
      return nil if ty != INT or not whole_ty?(b.m.exprs[l].ty) or not whole_ty?(b.m.exprs[r].ty)

      x = _size(b, l, vars)
      _look_bin(op, x, _size(b, r, vars), whole_of(b.m, r))
    end
    _ => nil,
  end
end

def _look_var(b: Bounds, v: Int, ty: Int, vars: VarSize[]) -> Size?
  return Size.new(b.given_most, false) if v == b.given
  return nil if ty != INT or not b.in_loop

  i = b.set.get(v, -1)
  if i >= 0
    _add_needs(b, i, vars)
    return b.sizes[i]
  end
  return nil if b.sets.has_key(v)

  size = Size.new(_SMALL, false)
  vars.push(VarSize.new(v, size))
  size
end

def _look_bin(op: BinOp, a: Size, b: Size, known: Int?) -> Size?
  both = a.up and b.up
  n = known ?? 0
  match op
    BinOp.Add => Size.new(_added_sizes(a.most, b.most), both),
    BinOp.Sub => Size.new(_added_sizes(a.most, b.most), false),
    BinOp.Mul => Size.new(_times_sizes(a.most, b.most), both),
    # Any number is less than what it is divided by.
    BinOp.Rem => begin
      return nil if n == 0

      less = _MAX
      less = size_of_number(n) - 1 if size_of_number(n) != _ANY
      less = [less, a.most].min if a.most != _ANY
      Size.new(less, a.up)
    end
    BinOp.Div => begin
      return nil if n == 0

      Size.new(_divided(a.most, n), a.up and n > 0)
    end
    BinOp.Shr => begin
      return nil if known == nil or n < 0 or n > 63

      most = a.most
      if a.most != _ANY
        most = a.most >> n
      elsif n > 0
        most = 1 << (63 - n)
      end
      most = _added_sizes(most, 1) unless a.up
      Size.new(most, a.up)
    end
    BinOp.Shl => begin
      return nil if known == nil or n < 0 or n > 62

      Size.new(_times_sizes(a.most, 1 << n), a.up)
    end
    BinOp.BitAnd => begin
      return Size.new([a.most, b.most].min, true) if both
      return Size.new(a.most, true) if a.up
      return Size.new(b.most, true) if b.up

      _bits(a, b)
    end
    BinOp.BitOr | BinOp.BitXor => _bits(a, b),
    _ => nil,
  end
end

# All the bits above the highest one are the sign.
def _bits(a: Size, b: Size) -> Size?
  return nil if a.most == _ANY or b.most == _ANY

  most = [a.most, b.most].max
  # One less than the power of two that is above.
  less = 0
  while less < most
    less = less * 2 + 1
  end
  return Size.new(less, true) if a.up and b.up
  return nil if less == _MAX

  Size.new(less + 1, false)
end

# What a function gives, whatever it is called with.
def _given(m: Module, f: Int) -> Size?
  let all: Size[] = []
  return nil unless _returns(_bounds(m, -1, 0), m.fns[f].body, all)
  return nil if all.empty?

  out = all[0]
  for s in all
    out = Size.new([out.most, s.most].max, out.up and s.up)
  end
  out
end

# False when one is not known.
def _returns(b: Bounds, body: Int[], all: Size[]) -> Bool
  good = true
  for s in body
    match b.m.stmts[s]
      TStmtForm.Return(e) => begin
        return false if e == nil

        let vars: VarSize[] = []
        size = bound_of(b, e, vars)
        return false if size == nil

        all.push(size)
      end
      TStmtForm.If(_, yes, no) => begin
        good = good and _returns(b, yes, all) and _returns(b, no, all)
      end
      TStmtForm.Set(_, _, _) => begin
      end
      TStmtForm.Store(_, _, _, _, _) => begin
      end
      TStmtForm.Value(_) => begin
      end
      # Not looked at.
      _ => return false,
    end
  end
  good
end

# The most that a number is wherever it is computed, or -1.
def most_of(m: Module, e: Int) -> Int
  return -1 unless whole_ty?(m.exprs[e].ty)

  let vars: VarSize[] = []
  size = bound_of(_bounds(m, -1, 0), e, vars)
  return -1 if size == nil

  size.most
end

# When the numbers of these expressions depend on one variable only: this one, and
# how large it can be for all of them to fit, as a power of two.
struct Alone
  var: Int
  power: Int
end

def alone(m: Module, all: Int[]) -> Alone?
  let vars: Int[] = []
  let numbers: Int[] = []
  for e in all
    walk_expr(m, e) do |n|
      match n
        Node.Expr(one) => begin
          v = var_of(m, one)
          vars.push(v) if v >= 0 and m.exprs[one].ty == INT and not vars.includes?(v)
          s = sides_of(m, one)
          if s != nil
            numbers.push(one) if s.op == BinOp.Add or s.op == BinOp.Sub or s.op == BinOp.Mul
          end
        end
        _ => begin
        end
      end
    end
  end
  return nil if vars.length != 1

  power = 61
  while power >= 32
    small = _bounds(m, vars[0], 1 << power)
    fits = true
    for one in numbers
      let none: VarSize[] = []
      fits = false if bound_of(small, one, none) == nil
    end
    return Alone.new(vars[0], power) if fits

    power -= 1
  end
  nil
end
