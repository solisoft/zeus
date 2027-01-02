# What the code of a loop for the graphics card needs to know about its lines: which
# whole numbers go by equal steps, what each turn computes whatever the values, and
# what can end a turn.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./gen.zs"
import "./sums.zs"
import "./bounds.zs"

# The whole numbers of a loop that go by equal steps when its variable counts.
struct Stride
  m: Module
  var: Int
  # How many times the loop sets each variable.
  set: Hash<Int, Int>
  # What a turn computes once, before it uses it: does it move?
  known: Hash<Int, Bool>
  once: VarValue[]
end

# What `moves` answers.
const WILD = -1
const STILL = 0
const GOES = 1

def stride_of(m: Module, var: Int, body: Int[]) -> Stride
  let set: Hash<Int, Int> = {}
  walk(m, body) do |n|
    match n
      Node.Sets(v, _) => begin
        set[v] = set.get(v, 0) + 1
      end
      _ => begin
      end
    end
  end
  s = Stride.new(m, var, set, {}, [])
  _know(s, body)
  s
end

# The same with a loop inside, where `var` counts too.
def stride_with(s: Stride, var: Int, body: Int[]) -> Stride
  let set: Hash<Int, Int> = {}
  for v in s.set
    set[v] = s.set[v]
  end
  let known: Hash<Int, Bool> = {}
  for v in s.known
    known[v] = s.known[v]
  end
  known[s.var] = true unless set.has_key(s.var)
  set.delete(var) if set.get(var, 0) == 1
  inner = Stride.new(s.m, var, set, known, [])
  _know(inner, body)
  inner
end

def _know(s: Stride, body: Int[])
  let read: Hash<Int, Bool> = {}
  for line in body
    walk(s.m, [line]) do |n|
      match n
        Node.Expr(e) => begin
          v = var_of(s.m, e)
          read[v] = true if v >= 0
        end
        _ => begin
        end
      end
    end
    match s.m.stmts[line]
      TStmtForm.Set(var, path, value) => begin
        next if not path.empty? or s.set.get(var, 0) != 1 or read.has_key(var)

        how = moves(s, value)
        next if how == WILD

        s.known[var] = how == GOES
        s.once.push(VarValue.new(var, value))
      end
      _ => begin
      end
    end
  end
end

# Does it go from a number to the next one?
def by_one?(s: Stride, e: Int) -> Bool
  match s.m.exprs[e].form
    TForm.Var(v) => v == s.var,
    TForm.Bin(op, l, r) => begin
      return true if (op == BinOp.Add or op == BinOp.Sub) and by_one?(s, l) and moves(s, r) == STILL

      op == BinOp.Add and moves(s, l) == STILL and by_one?(s, r)
    end
    _ => false,
  end
end

# `WILD` when it changes in another way: with a variable that the loop sets.
def moves(s: Stride, e: Int) -> Int
  return WILD if s.m.exprs[e].ty != INT

  match s.m.exprs[e].form
    TForm.Int(n) => begin
      return WILD if n < -0x80000000 or n > 0x7fffffff

      STILL
    end
    TForm.Var(v) => begin
      if v == s.var
        return WILD if s.set.has_key(v)

        return GOES
      end
      # The variable of the loop around is known, unless it is set.
      how = s.known.get(v)
      if how != nil
        return GOES if how

        return STILL
      end
      return WILD if s.set.has_key(v)

      STILL
    end
    TForm.Builtin(op, args) => begin
      return WILD if op != Builtin.ArrayLen or not _same?(s, args[0])

      STILL
    end
    TForm.Field(x, _) => begin
      return WILD unless _same?(s, x)

      STILL
    end
    TForm.Bin(op, l, r) => begin
      a = moves(s, l)
      if op == BinOp.Div
        # `0...n / 4` is a loop on blocks of 4.
        return WILD if (whole_of(s.m, r) ?? 0) < 1 or a != STILL

        return STILL
      end
      return WILD if op != BinOp.Add and op != BinOp.Sub and op != BinOp.Mul

      b = moves(s, r)
      return WILD if a == WILD or b == WILD or op == BinOp.Mul and a == GOES and b == GOES

      [a, b].max
    end
    _ => WILD,
  end
end

# A variable that the loop does not set.
def _same?(s: Stride, e: Int) -> Bool
  v = var_of(s.m, e)
  v >= 0 and not s.set.has_key(v)
end

# ---- what each turn does ----------------------------------------------------

# An element: the array, the index, and the number of what stands for the place.
struct Element
  arr: Int
  at: Int
  place: Int
end

# The elements that a loop uses in each of its turns, whatever the values.
def always(m: Module, lines: Int[]) -> Element[]
  let out: Element[] = []
  for s in lines
    match m.stmts[s]
      TStmtForm.Set(_, _, e) => begin
        return out if jumps?(m, e)

        _always_in(m, e, out)
      end
      TStmtForm.Value(e) => begin
        return out if jumps?(m, e)

        _always_in(m, e, out)
      end
      TStmtForm.Store(arr, at, path, e, _) => begin
        return out if jumps?(m, at) or jumps?(m, e)

        _always_in(m, at, out)
        _always_in(m, e, out)
        out.push(Element.new(arr, at, arr)) if path.empty?
      end
      TStmtForm.ForRange(_, from, to, _, body) => begin
        _always_in(m, from, out)
        _always_in(m, to, out)
        return out if has_return?(m, body)
      end
      TStmtForm.If(cond, yes, no) => begin
        return out if jumps?(m, cond)

        _always_in(m, cond, out)
        return out if (yes + no).any? { |x| ends?(m, x) }
      end
      _ => return out,
    end
  end
  out
end

def _always_in(m: Module, e: Int, out: Element[])
  # The second part of an `and` is not always there, nor what is in an `if`.
  let maybe: Hash<Int, Bool> = {}
  walk_expr(m, e) do |n|
    match n
      Node.Expr(one) => begin
        match m.exprs[one].form
          TForm.And(_, x) => _note_expr(m, x, maybe),
          TForm.Or(_, x) => _note_expr(m, x, maybe),
          TForm.Do(lines, _) => _sometimes(m, lines, maybe),
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
  end
  walk_expr(m, e) do |n|
    match n
      Node.Expr(one) => begin
        match m.exprs[one].form
          TForm.Index(arr, at) => begin
            out.push(Element.new(arr, at, one)) unless maybe.has_key(one)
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

def _note_expr(m: Module, e: Int, all: Hash<Int, Bool>)
  walk_expr(m, e) do |n|
    match n
      Node.Expr(one) => begin
        all[one] = true
      end
      _ => begin
      end
    end
  end
end

def _note_lines(m: Module, lines: Int[], all: Hash<Int, Bool>)
  walk(m, lines) do |n|
    match n
      Node.Expr(one) => begin
        all[one] = true
      end
      _ => begin
      end
    end
  end
end

# What these lines only compute in some turns.
def _sometimes(m: Module, lines: Int[], all: Hash<Int, Bool>)
  for s in lines
    match m.stmts[s]
      TStmtForm.If(_, yes, no) => begin
        _note_lines(m, yes, all)
        _note_lines(m, no, all)
      end
      TStmtForm.ForRange(_, _, _, _, body) => _note_lines(m, body, all),
      TStmtForm.ForEach(_, _, _, body) => _note_lines(m, body, all),
      TStmtForm.While(_, body, _) => _note_lines(m, body, all),
      TStmtForm.Arena(body) => _sometimes(m, body, all),
      _ => begin
      end
    end
  end
end

# The loops that each turn of the one around them runs: where they are among its
# lines.
def always_loops(m: Module, lines: Int[]) -> Int[]
  let out: Int[] = []
  for i in 0...lines.length
    good = match m.stmts[lines[i]]
      TStmtForm.Set(_, _, e) => not jumps?(m, e),
      TStmtForm.Value(e) => not jumps?(m, e),
      TStmtForm.Store(_, at, _, e, _) => not jumps?(m, at) and not jumps?(m, e),
      TStmtForm.ForRange(_, _, _, _, body) => begin
        fine = not has_return?(m, body)
        out.push(i) if fine
        fine
      end
      TStmtForm.If(_, yes, no) => not (yes + no).any? { |x| ends?(m, x) },
      _ => false,
    end
    return out unless good
  end
  out
end

# Do these lines read an array?
def reads_arrays?(m: Module, lines: Int[]) -> Bool
  reads = false
  walk(m, lines) do |n|
    match n
      Node.Expr(e) => begin
        match m.exprs[e].form
          TForm.Index(_, _) => begin
            reads = true
          end
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
  end
  reads
end

# About how many instructions these lines are, with all the turns of their loops. -1
# for lines that have a call or a long loop, or that leave the turn.
def cost_of(m: Module, lines: Int[]) -> Int
  sum = 0
  for s in lines
    let parts: Int[] = []
    match m.stmts[s]
      TStmtForm.Set(_, _, e) => parts.push(_cost_in(m, e)),
      TStmtForm.Value(e) => parts.push(_cost_in(m, e)),
      TStmtForm.Store(_, at, _, e, _) => begin
        parts.push(_cost_in(m, at))
        parts.push(_cost_in(m, e))
      end
      TStmtForm.If(cond, yes, no) => begin
        parts.push(_cost_in(m, cond))
        parts.push(cost_of(m, yes))
        parts.push(cost_of(m, no))
      end
      TStmtForm.ForRange(_, from, to, inclusive, body) => begin
        a = whole_of(m, from)
        b = whole_of(m, to)
        return -1 if inclusive or a == nil or b == nil or b <= a or b > a + 4

        one = cost_of(m, body)
        return -1 if one < 0

        parts.push(one * (b - a))
      end
      TStmtForm.Arena(body) => parts.push(cost_of(m, body)),
      _ => return -1,
    end
    for n in parts
      return -1 if n < 0

      sum += n
    end
  end
  sum
end

def _cost_in(m: Module, e: Int) -> Int
  all = 0
  walk_expr(m, e) do |n|
    match n
      Node.Expr(one) => begin
        more = match m.exprs[one].form
          TForm.Call(_, _) => -1,
          TForm.Do(lines, _) => cost_of(m, lines),
          _ => 1,
        end
        if all < 0 or more < 0
          all = -1
        else
          all += more
        end
      end
      _ => begin
      end
    end
  end
  all
end

# ---- what ends a turn -------------------------------------------------------

# Can computing this end the turn of the loop around it, or the function?
def jumps?(m: Module, e: Int) -> Bool
  any = false
  walk_expr(m, e) do |n|
    match n
      Node.Expr(one) => begin
        match m.exprs[one].form
          TForm.Do(lines, _) => begin
            any = true if lines.any? { |x| ends?(m, x) }
          end
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
  end
  any
end

# Can this line end the turn of the loop around it, or the function?
def ends?(m: Module, s: Int) -> Bool
  match m.stmts[s]
    TStmtForm.Break => true,
    TStmtForm.Next => true,
    TStmtForm.Return(_) => true,
    TStmtForm.If(_, yes, no) => (yes + no).any? { |x| ends?(m, x) },
    TStmtForm.Arena(body) => body.any? { |x| ends?(m, x) },
    TStmtForm.ForRange(_, _, _, _, body) => has_return?(m, body),
    TStmtForm.ForEach(_, _, _, body) => has_return?(m, body),
    TStmtForm.While(_, body, _) => has_return?(m, body),
    _ => false,
  end
end

def has_return?(m: Module, lines: Int[]) -> Bool
  for s in lines
    found = match m.stmts[s]
      TStmtForm.Return(_) => true,
      TStmtForm.If(_, yes, no) => has_return?(m, yes) or has_return?(m, no),
      TStmtForm.Arena(body) => has_return?(m, body),
      TStmtForm.ForRange(_, _, _, _, body) => has_return?(m, body),
      TStmtForm.ForEach(_, _, _, body) => has_return?(m, body),
      TStmtForm.While(_, body, _) => has_return?(m, body),
      _ => false,
    end
    return true if found
  end
  false
end

# Can this line end the turn that it is in?
def leaves_turn?(m: Module, s: Int) -> Bool
  match m.stmts[s]
    TStmtForm.Next => true,
    TStmtForm.If(_, yes, no) => (yes + no).any? { |x| leaves_turn?(m, x) },
    TStmtForm.Arena(body) => body.any? { |x| leaves_turn?(m, x) },
    # A `next` in there is for the loop inside.
    _ => false,
  end
end

# What a turn does, or nil when no loop here counts `turn`.
def turns_of(m: Module, turn: Int, lines: Int[]) -> Int[]?
  for s in lines
    match m.stmts[s]
      TStmtForm.ForRange(var, _, _, _, body) => begin
        return body if var == turn

        inner = turns_of(m, turn, body)
        return inner if inner != nil
      end
      _ => begin
      end
    end
  end
  nil
end

# ---- how large a number can be ----------------------------------------------

struct Between
  low: Float
  high: Float
end

# Two numbers that this one always stays between, when the program says so. It is
# then never the one that is not a number. `known` has those of some variables.
def between_of(m: Module, e: Int, known: Hash<Int, Between>) -> Between?
  let found: Between? = nil
  match m.exprs[e].form
    TForm.Int(n) => begin
      found = Between.new(n.to_f, n.to_f)
    end
    TForm.Float(x) => begin
      found = Between.new(x, x) if x.finite?
    end
    TForm.Var(v) => begin
      found = known.get(v)
    end
    TForm.Do(lines, value) => begin
      found = _best_of(m, lines, value, known)
    end
    TForm.Builtin(op, args) => begin
      if op == Builtin.Round or op == Builtin.Floor or op == Builtin.Ceil or op == Builtin.FloatToInt
        of = between_of(m, args[0], known)
        found = Between.new(_down(of.low), 0.0 - _down(0.0 - of.high)) if of != nil
      elsif op == Builtin.Widen or op == Builtin.IntToFloat or op == Builtin.ToFloat
        found = between_of(m, args[0], known)
      end
    end
    _ => begin
    end
  end
  ty = m.exprs[e].ty
  found = Between.new(low_of(ty).to_f, high_of(ty).to_f) if found == nil and ends_ty?(ty)
  found
end

# The whole number just below. The large ones are whole already.
def _down(x: Float) -> Float
  return x if x.abs >= 4503599627370496.0

  x.floor.to_f
end

# `[a, b].max` keeps `a`, then `b` if it is larger. So it is `a` when `b` is not a
# number, and not the other way.
def _best_of(m: Module, lines: Int[], value: Int, before: Hash<Int, Between>) -> Between?
  let known: Hash<Int, Between> = {}
  for v in before
    known[v] = before[v]
  end
  for s in lines
    match m.stmts[s]
      TStmtForm.Set(var, path, x) => begin
        return nil unless path.empty?

        now = between_of(m, x, known)
        if now == nil
          known.delete(var)
        else
          known[var] = now
        end
      end
      TStmtForm.If(cond, yes, no) => begin
        sides = sides_of(m, cond)
        return nil if sides == nil or not no.empty? or yes.length != 1

        match m.stmts[yes[0]]
          TStmtForm.Set(var, path, x) => begin
            a = var_of(m, sides.left)
            return nil if a < 0 or a != var_of(m, x) or var != var_of(m, sides.right) or not path.empty?

            old = known.get(var)
            return nil if old == nil

            other = between_of(m, x, known) ?? Between.new(-1.0 / 0.0, 1.0 / 0.0)
            if sides.op == BinOp.Gt
              known[var] = Between.new(old.low, [old.high, other.high].max)
            elsif sides.op == BinOp.Lt
              known[var] = Between.new([old.low, other.low].min, old.high)
            else
              return nil
            end
          end
          _ => return nil,
        end
      end
      _ => return nil,
    end
  end
  between_of(m, value, known)
end

# ---- totals of small numbers ------------------------------------------------

# How many turns a loop may have for its totals of small numbers to fit in 32 bits,
# from what they start with before it. -1 when that is not known. `here` has the
# lines before the loop.
def most_turns(m: Module, here: Int[], body: Int[]) -> Int
  let sure: Hash<Int, Bool> = {}
  _note_lines(m, body, sure)
  least = 0x7fffffff
  for t in find_sums(m, body, Sure.new(sure, sure, {}))
    start = _start_of(m, here, t.var)
    return -1 if start < 0 or start > 0x7fffffff

    least = [least, (0x7fffffff - start) / t.most].min
  end
  least
end

# The number that the lines before a loop give to a variable, without its sign, or
# -1.
def _start_of(m: Module, here: Int[], var: Int) -> Int
  for i in 1..here.length
    s = here[here.length - i]
    match m.stmts[s]
      TStmtForm.Set(v, path, value) => begin
        n = whole_of(m, value)
        return size_of_number(n) if v == var and path.empty? and n != nil
      end
      _ => begin
      end
    end
    sets = false
    walk(m, [s]) do |n|
      match n
        Node.Sets(v, _) => begin
          sets = true if v == var
        end
        _ => begin
        end
      end
    end
    return -1 if sets
  end
  -1
end

# The variables that a function sets once, and to what.
def set_once(m: Module, f: Int) -> Hash<Int, Int>
  let sets: Hash<Int, Int> = {}
  let values: Hash<Int, Int> = {}
  walk(m, m.fns[f].body) do |n|
    match n
      Node.Sets(v, _) => begin
        sets[v] = sets.get(v, 0) + 1
      end
      Node.Value(v, e) => begin
        values[v] = e
      end
      _ => begin
      end
    end
  end
  let out: Hash<Int, Int> = {}
  for v in values
    out[v] = values[v] if v >= m.fns[f].params.length and sets[v] == 1
  end
  out
end

# Is this number always a multiple of 4? `whole` says it of the variable `var`.
def by_four?(m: Module, e: Int, var: Int, whole: Bool, ones: Hash<Int, Int>) -> Bool
  match m.exprs[e].form
    TForm.Int(n) => n % 4 == 0,
    TForm.Var(v) => begin
      return whole if v == var

      value = ones.get(v)
      value != nil and by_four?(m, value, var, whole, ones)
    end
    TForm.Bin(op, l, r) => begin
      a = by_four?(m, l, var, whole, ones)
      b = by_four?(m, r, var, whole, ones)
      return a or b if op == BinOp.Mul

      (op == BinOp.Add or op == BinOp.Sub) and a and b
    end
    _ => false,
  end
end
