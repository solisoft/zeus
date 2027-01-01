# Vectors: a few floats that one instruction computes with, `Float32x8` and
# `Floatx4`.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./state.zs"
import "./exprs.zs"
import "./absent.zs"

# `Float32x8.new(x)`, or one number for each lane.
def new_lanes(c: Checker, ty: Int, method: String, method_at: Span, args: Arg[], at: Span) -> Int
  name = ty_name(c.m, ty)
  err(c, "E0204", method_at, "`#{name}` only has `new`") if method != "new"
  given = args.map { |a| typed(c, a.value, lane_ty(ty)) }
  return bad(c, at) if method != "new"

  n = lane_count(ty)
  if given.length != 1 and given.length != n
    message = "`#{name}.new` takes one number for all its lanes, or #{n}, and got #{given.length}"
    return refuse(c, "E0203", at, message)
  end
  plain(c, TForm.Builtin(Builtin.Lanes, given), ty, at)
end

# A number in every lane, where a vector is needed.
def _in_lanes(c: Checker, e: Int, ty: Int) -> Int
  e = wide(c, e)
  return coerce(c, e, ty) if ty_of(c, e) == ty or not number_ty?(ty_of(c, e))

  at = at_of(c, e)
  plain(c, TForm.Builtin(Builtin.Lanes, [coerce(c, e, lane_ty(ty))]), ty, at)
end

# An operator with a vector on one side at least.
def lanes_bin(c: Checker, op: BinOp, l: Int, r: Int, at: Span) -> Int
  a = ty_of(c, l)
  b = ty_of(c, r)
  ty = b
  ty = a if lanes_ty?(a)
  fit = (a == ty or number_ty?(a)) and (b == ty or number_ty?(b))
  same = (op == BinOp.Eq or op == BinOp.Ne) and a == b
  computes = op == BinOp.Add or op == BinOp.Sub or op == BinOp.Mul or op == BinOp.Div
  if same
    v = plain(c, TForm.Builtin(Builtin.LanesSame, [l, r]), BOOL, at)
    return negation(c, v, at) if op == BinOp.Ne
    return v
  end
  unless computes and fit
    message = "`#{op_text(op)}` does not go with #{called(c, a)} and #{called(c, b)}"
    if compares?(op) and fit
      help = "`[a, b].min` and `[a, b].max` keep the lowest or the highest of each lane"
      return refuse_help(c, "E0202", at, message, help)
    end
    return refuse(c, "E0202", at, message)
  end
  l = _in_lanes(c, l, ty)
  r = _in_lanes(c, r, ty)
  return bad(c, at) if ty_of(c, l) == WRONG or ty_of(c, r) == WRONG

  plain(c, TForm.Bin(op, l, r), ty, at)
end

# `[a, b].min` with vectors: the lowest of each lane.
def lanes_extreme(c: Checker, values: Int[], ty: Int, name: String, at: Span) -> Int
  op = Builtin.LanesMost
  op = Builtin.LanesLeast if name == "min"
  best = -1
  for v in values
    one = _in_lanes(c, present(c, v), ty)
    return bad(c, at) if ty_of(c, one) == WRONG

    if best < 0
      best = one
    else
      best = plain(c, TForm.Builtin(op, [best, one]), ty, at)
    end
  end
  best
end

# `v[i]`
def lane(c: Checker, v: Int, i: Int, at: Span) -> Int
  plain(c, TForm.Builtin(Builtin.Lane, [v, i]), lane_ty(ty_of(c, v)), at)
end

# `v.to_a`: an array of the lanes.
def lanes_array(c: Checker, v: Int, at: Span) -> Int
  ty = ty_of(c, v)
  let out: Int[] = []
  v = hold(c, v, out)
  let items: Int[] = []
  for i in 0...lane_count(ty)
    items.push(lane(c, v, int_value(c, i, at), at))
  end
  c.now[0].effects.allocates = true
  after(c, out, mk(c, TForm.Array(items), array_ty(c.m.types, lane_ty(ty)), fresh(c), at))
end
