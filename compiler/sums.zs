# Totals of small numbers.
#
#     for i in 0...32
#       total += a[i] * b[i]        # two `Int8[]`
#     end
#
# Each addition has to stop the program when 64 bits are not enough, and a loop
# that may stop at any turn runs one turn after the other. But the product of two
# `Int8` is at most 16384: a loop would need centuries to get there. So the total
# of a loop is added on 32 bits, without a check, in parts that cannot be too
# large, and the processor computes many turns with one instruction.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./rows.zs"
import "./gen.zs"

# The most turns of a loop, and the largest total before it, for which no sum is
# too large. See `add_totals`.
const LARGEST = 0x4000000000000000

# The most that a turn adds, for the graphics card to add it up without a check at
# each turn: it has 32 bits.
const SMALL = 0x100000

struct SmallSum
  var: Int
  # What one turn adds is not larger, with or without its sign.
  most: Int
end

struct SumLook
  m: Module
  # What a turn computes first, and how large it can be, or -1.
  known: Hash<Int, Int>
  sure: Sure
end

# The totals of a loop, when its lines do nothing else than computing them and
# cannot fail. `sure` has the indexes and the numbers checked before the loop.
def find_sums(m: Module, body: Int[], sure: Sure) -> SmallSum[]
  let none: SmallSum[] = []
  let totals: SmallSum[] = []
  look = SumLook.new(m, {}, sure)
  for s in body
    match m.stmts[s]
      TStmtForm.Set(var, path, value) => begin
        return none if not path.empty? or look.known.has_key(var) or totals.any? { |t| t.var == var }

        added = addend(m, var, value)
        most = -1
        most = _most(look, added) if added >= 0
        if added >= 0
          return none if most < 0 or not _calm?(look, added) or _reads?(m, added, var)

          totals.push(SmallSum.new(var, [most, 1].max))
        elsif _calm?(look, value)
          look.known[var] = _most(look, value)
        else
          return none
        end
      end
      _ => return none,
    end
  end
  # A total is only read by its own line.
  for t in totals
    return none if _times_read(m, body, t.var) != 1
  end
  totals
end

# What `v = v + x` adds, or -1.
def addend(m: Module, v: Int, value: Int) -> Int
  s = sides_of(m, value)
  return -1 if s == nil or m.exprs[value].ty != INT
  return s.right if var_of(m, s.left) == v and (s.op == BinOp.Add or s.op == BinOp.Sub)
  return s.left if var_of(m, s.right) == v and s.op == BinOp.Add

  -1
end

def _times_read(m: Module, body: Int[], var: Int) -> Int
  n = 0
  walk(m, body) do |x|
    match x
      Node.Expr(e) => begin
        n += 1 if var_of(m, e) == var
      end
      _ => begin
      end
    end
  end
  n
end

def _reads?(m: Module, e: Int, var: Int) -> Bool
  found = false
  walk_expr(m, e) do |x|
    match x
      Node.Expr(one) => begin
        found = true if var_of(m, one) == var
      end
      _ => begin
      end
    end
  end
  found
end

# The size of a number, without its sign, or -1 when it does not fit.
def size_of_number(n: Int) -> Int
  return n if n >= 0
  return -1 if n == 0x8000000000000000

  -n
end

# The same for any whole number of a program.
def most_from_types(m: Module, e: Int) -> Int
  _most(SumLook.new(m, {}, nothing_sure()), e)
end

# The largest that this whole number can be, with or without its sign, from the
# types of what it is made of, or -1.
def _most(l: SumLook, e: Int) -> Int
  ty = l.m.exprs[e].ty
  return -1 unless whole_ty?(ty)

  found = -1
  match l.m.exprs[e].form
    TForm.Int(n) => begin
      found = size_of_number(n)
    end
    TForm.Var(v) => begin
      found = l.known.get(v, -1)
    end
    TForm.Builtin(op, args) => begin
      found = _most(l, args[0]) if op == Builtin.Widen or op == Builtin.Abs
    end
    TForm.Bin(op, a, b) => begin
      x = _most(l, a)
      y = _most(l, b)
      if x >= 0 and y >= 0
        found = add_fits(x, y) ?? -1 if op == BinOp.Add or op == BinOp.Sub
        found = times_fits(x, y) ?? -1 if op == BinOp.Mul
      end
    end
    _ => begin
    end
  end
  if found < 0
    found = case ty
    when BYTE then 255
    when INT8 then 1 << 7
    when INT16 then 1 << 15
    when INT32 then 1 << 31
    else -1
    end
  end
  return -1 if found >= LARGEST

  found
end

# Nothing in it can fail or be seen from outside.
def _calm?(l: SumLook, e: Int) -> Bool
  ty = l.m.exprs[e].ty
  match l.m.exprs[e].form
    TForm.Int(_) => true,
    TForm.Float(_) => true,
    TForm.Bool(_) => true,
    TForm.Var(_) => number_ty?(ty),
    TForm.Index(arr, at) => var_of(l.m, arr) >= 0 and l.sure.right.has_key(at) and number_ty?(ty),
    TForm.Builtin(op, args) => begin
      return false if op != Builtin.Widen and op != Builtin.ToFloat and op != Builtin.Abs

      _calm?(l, args[0]) and (not whole_ty?(ty) or _most(l, e) >= 0)
    end
    TForm.Bin(op, a, b) => begin
      good = false
      if op == BinOp.Add or op == BinOp.Sub or op == BinOp.Mul
        good = not whole_ty?(ty) or l.sure.fits.has_key(e) or _most(l, e) >= 0
      elsif op == BinOp.Div
        good = not whole_ty?(ty)
      end
      good and number_ty?(ty) and _calm?(l, a) and _calm?(l, b)
    end
    _ => false,
  end
end
