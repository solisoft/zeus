# A product of matrices, in the tiles of a loop. Some cards have instructions that
# multiply 16 rows by 16 columns at once, of numbers of 16 or 8 bits. Two sums
# become that. One of numbers of 16 bits:
#
#     for k in 0...n
#       sum += a[k * rows + row] * b[k * columns + column]
#     end
#
# and one of numbers of 8 bits by blocks, each with a scale of its own:
#
#     for b in 0...blocks
#       part = 0
#       for i in 0...32
#         part += a[(row * blocks + b) * 32 + i] * b[(column * blocks + b) * 32 + i]
#       end
#       sum += part.to_f32 * scales[row * blocks + b] * steps[column * blocks + b]
#     end
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./rows.zs"
import "./gen.zs"
import "./tiles.zs"

# The side of the matrices that a card multiplies.
const GRID_SIDE = 16

struct Grid
  m: Module
  # The lines that only name values, before the loop and in it.
  names: Int[]
  # The total of a row and a column, and what it starts from.
  sum: Int
  start: Int
  # The loop that adds.
  turns: Adding
  # What a turn multiplies: the first one is the same for the whole row, the second
  # one for the column.
  row: Int
  column: Int
  # They are numbers of 8 bits. If not, of 16 bits.
  bytes: BytesLoop?
end

struct Adding
  var: Int
  from: Int
  to: Int
  inclusive: Bool
  body: Int[]
end

# A turn of the loop has another one inside, which goes from 0 to `count`.
struct BytesLoop
  names: Int[]
  var: Int
  count: Int
  # What its total is multiplied by, for the row and for the column.
  by_row: Int[]
  by_column: Int[]
end

# All the lines that name something.
def grid_names(g: Grid) -> Int[]
  b = g.bytes
  return g.names if b == nil

  g.names + b.names
end

# How much more is this whole number when `var` counts one more? Not known when that
# depends on the program.
def grid_step(g: Grid, e: Int, var: Int) -> Int?
  match g.m.exprs[e].form
    TForm.Var(v) => begin
      return 1 if v == var

      value = _named_value(g, v)
      return 0 if value < 0

      grid_step(g, value, var)
    end
    TForm.Int(_) => 0,
    TForm.Bin(op, l, r) => begin
      if op == BinOp.Add or op == BinOp.Sub or op == BinOp.Mul
        a = grid_step(g, l, var)
        b = grid_step(g, r, var)
        return nil if a == nil or b == nil
        return add_fits(a, b) if op == BinOp.Add
        if op == BinOp.Sub
          less = times_fits(b, -1)
          return nil if less == nil

          return add_fits(a, less)
        end
        return 0 if a == 0 and b == 0

        by = whole_of(g.m, r)
        return times_fits(a, by) if b == 0 and by != nil

        by = whole_of(g.m, l)
        return times_fits(b, by) if a == 0 and by != nil

        return nil
      end
      return nil if _reads?(g.m, [e], var)

      0
    end
    _ => begin
      return nil if _reads?(g.m, [e], var)

      0
    end
  end
end

# Is this whole number always one of the turns of `var`, after a number of whole
# rows of a matrix?
def grid_even?(g: Grid, e: Int, var: Int) -> Bool
  match g.m.exprs[e].form
    TForm.Int(n) => n % GRID_SIDE == 0,
    TForm.Var(v) => begin
      return true if v == var

      value = _named_value(g, v)
      value >= 0 and grid_even?(g, value, var)
    end
    TForm.Bin(op, l, r) => begin
      if op == BinOp.Mul
        return [l, r].any? { |x| grid_step(g, x, var) == 0 and grid_even?(g, x, var) }
      end
      (op == BinOp.Add or op == BinOp.Sub) and grid_even?(g, l, var) and grid_even?(g, r, var)
    end
    _ => false,
  end
end

# What a name of these lines stands for, or -1.
def _named_value(g: Grid, var: Int) -> Int
  for s in grid_names(g)
    match g.m.stmts[s]
      TStmtForm.Set(v, _, value) => return value if v == var,
      _ => begin
      end
    end
  end
  -1
end

# The product that the lines of a tile compute, if that is all they do. `before` are
# those that name something for the row and the column.
def find_grid(m: Module, shared: SharedTile, before: Int[]) -> Grid?
  on = shared.on
  return nil if shared.first.empty?

  outer = _adding_loop(m, shared.first[-1])
  return nil if outer == nil or outer.body.empty?

  sum = _added_to(m, outer.body[-1])
  return nil if sum < 0

  more = _added(m, outer.body[-1])
  lines = outer.body.slice(0, outer.body.length - 1)
  names = before.slice(0)
  return nil unless before.all? { |s| _name?(m, s) }

  let starts: Int[] = []
  for s in shared.first.slice(0, shared.first.length - 1)
    match m.stmts[s]
      TStmtForm.Set(var, _, value) => begin
        if var == sum
          starts.push(value)
        elsif _name?(m, s)
          names.push(s)
        else
          return nil
        end
      end
      _ => return nil,
    end
  end
  return nil if starts.length != 1 or m.exprs[starts[0]].ty != FLOAT32 or depends(m, starts[0], on) != 0

  g = Grid.new(m, names, sum, starts[0], outer, -1, -1, nil)
  inside = -1
  for i in 0...lines.length
    inside = i if inside < 0 and _adding_loop(m, lines[i]) != nil
  end
  if inside < 0
    s = _product(m, more)
    return nil if s == nil

    sides = _by_side(m, _half(m, s.left), _half(m, s.right), on)
    return nil if sides.empty? or not lines.all? { |x| _name?(m, x) }

    g.row = sides[0]
    g.column = sides[1]
    for x in lines
      names.push(x)
    end
  else
    g = _by_blocks(g, lines, inside, more, on)
    return nil if g.bytes == nil
  end
  return nil unless _alone?(g, shared)

  g
end

# The same with what the loop inside does. `bytes` stays empty when it is not one of
# these sums.
def _by_blocks(of: Grid, lines: Int[], at: Int, more: Int, on: Hash<Int, Int>) -> Grid
  g = of
  m = g.m
  inner = _adding_loop(m, lines[at])
  return g if inner == nil or inner.body.empty?

  part = _added_to(m, inner.body[-1])
  return g if part < 0

  product = _product(m, _added(m, inner.body[-1]))
  before = lines.slice(0, at)
  return g if before.filter { |s| _zero?(m, s, part) }.length != 1

  for s in before.filter { |s| not _zero?(m, s, part) } + lines.slice(at + 1)
    return g unless _name?(m, s)

    g.names.push(s)
  end
  count = whole_of(m, inner.to) ?? 0
  return g if whole_of(m, inner.from) != 0 or inner.inclusive
  return g if count <= 0 or count > 4 * GRID_SIDE or count % GRID_SIDE != 0 or product == nil

  sides = _by_side(m, _byte(m, product.left), _byte(m, product.right), on)
  return g if sides.empty?

  # The total of the part, once, and what it is multiplied by.
  let all: Int[] = []
  _factors(m, more, all)
  parts = 0
  let by_row: Int[] = []
  let by_column: Int[] = []
  for e in all
    if _total?(m, e, part)
      parts += 1
    elsif depends(m, e, on) & ON_COLUMN != 0
      by_column.push(e)
    else
      by_row.push(e)
    end
  end
  return g if parts != 1 or by_column.any? { |e| depends(m, e, on) & ON_ROW != 0 }
  return g if _reads?(m, by_row, part) or _reads?(m, by_column, part)

  names = inner.body.slice(0, inner.body.length - 1)
  return g unless names.all? { |s| _name?(m, s) }

  g.row = sides[0]
  g.column = sides[1]
  g.bytes = BytesLoop.new(names, inner.var, count, by_row, by_column)
  g
end

# What comes after only needs the total, and no name has two values.
def _alone?(g: Grid, shared: SharedTile) -> Bool
  m = g.m
  let inside: Hash<Int, Bool> = {}
  walk(m, [shared.first[-1]]) do |n|
    match n
      Node.Sets(v, _) => begin
        inside[v] = true if v != g.sum
      end
      _ => begin
      end
    end
  end
  good = true
  walk(m, shared.after) do |n|
    match n
      Node.Expr(e) => begin
        good = false if inside.has_key(var_of(m, e))
      end
      _ => begin
      end
    end
  end
  let seen: Hash<Int, Bool> = {}
  for s in grid_names(g)
    match m.stmts[s]
      TStmtForm.Set(var, _, value) => begin
        good = false if seen.has_key(var) or _reads?(m, [value], g.sum)
        seen[var] = true
      end
      _ => begin
      end
    end
  end
  good
end

def _adding_loop(m: Module, s: Int) -> Adding?
  match m.stmts[s]
    TStmtForm.ForRange(var, from, to, inclusive, body) => Adding.new(var, from, to, inclusive, body),
    _ => nil,
  end
end

# The variable of `total += more`, or -1.
def _added_to(m: Module, s: Int) -> Int
  match m.stmts[s]
    TStmtForm.Set(var, path, value) => begin
      sides = sides_of(m, value)
      return -1 if sides == nil or sides.op != BinOp.Add or not path.empty?
      return -1 if (var_of(m, sides.left) == var) == (var_of(m, sides.right) == var)

      var
    end
    _ => -1,
  end
end

# What it adds.
def _added(m: Module, s: Int) -> Int
  match m.stmts[s]
    TStmtForm.Set(var, _, value) => begin
      sides = sides_of(m, value)
      return -1 if sides == nil
      return sides.right if var_of(m, sides.left) == var

      sides.left
    end
    _ => -1,
  end
end

def _product(m: Module, e: Int) -> Sides?
  sides = sides_of(m, e)
  return nil if sides == nil or sides.op != BinOp.Mul

  sides
end

# A number of 16 bits, as it is or as a larger one, or -1.
def _half(m: Module, e: Int) -> Int
  match m.exprs[e].form
    TForm.Builtin(op, args) => return args[0] if op == Builtin.ToFloat and m.exprs[args[0]].ty == FLOAT16,
    _ => begin
    end
  end
  return e if m.exprs[e].ty == FLOAT16

  -1
end

# A number of 8 bits made an `Int`, or -1.
def _byte(m: Module, e: Int) -> Int
  match m.exprs[e].form
    TForm.Builtin(op, args) => return args[0] if op == Builtin.Widen and m.exprs[args[0]].ty == INT8,
    _ => begin
    end
  end
  -1
end

# Does this line start the total at 0?
def _zero?(m: Module, s: Int, part: Int) -> Bool
  match m.stmts[s]
    TStmtForm.Set(var, _, value) => var == part and whole_of(m, value) == 0,
    _ => false,
  end
end

# Is it this total, as a float?
def _total?(m: Module, e: Int, part: Int) -> Bool
  match m.exprs[e].form
    TForm.Builtin(op, args) => op == Builtin.IntToFloat and var_of(m, args[0]) == part,
    _ => false,
  end
end

# A line that gives a name to a value which does not need the one before.
def _name?(m: Module, s: Int) -> Bool
  match m.stmts[s]
    TStmtForm.Set(var, path, value) => path.empty? and not _reads?(m, [value], var),
    _ => false,
  end
end

def _reads?(m: Module, all: Int[], var: Int) -> Bool
  found = false
  for e in all
    walk_expr(m, e) do |n|
      match n
        Node.Expr(one) => begin
          found = true if var_of(m, one) == var
        end
        _ => begin
        end
      end
    end
  end
  found
end

# The one of the row, then the one of the column, or none.
def _by_side(m: Module, x: Int, y: Int, on: Hash<Int, Int>) -> Int[]
  return [] if x < 0 or y < 0

  a = depends(m, x, on)
  b = depends(m, y, on)
  return [x, y] if a == ON_ROW and b == ON_COLUMN
  return [y, x] if a == ON_COLUMN and b == ON_ROW

  []
end

def _factors(m: Module, e: Int, out: Int[])
  sides = _product(m, e)
  if sides != nil and m.exprs[e].ty == FLOAT32
    _factors(m, sides.left, out)
    _factors(m, sides.right, out)
  else
    out.push(e)
  end
end
