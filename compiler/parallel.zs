# Parallel loops. The result has to be the one of the same loop on one core, so a
# turn writes only its own elements of an array, and reads nothing that another
# turn writes. What the functions it calls may write is for `writes.zs`.
#
# A loop can have totals: `sum += x` in every turn, when nothing else in it uses
# `sum`. The turns are then cut in parts, always the same ones for the same loop.
# Each part has a total of its own, and they are put together in order at the
# end: the answer does not depend on the number of cores.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./state.zs"
import "./walk.zs"
import "./exprs.zs"
import "./stmts.zs"
import "./absent.zs"
import "./library.zs"
import "./texts.zs"
import "./rows.zs"

# The first statement in `s` that would leave the function, or the loop around
# with one of these `words`.
def leaves_by(t: Tree, s: Int, words: String[]) -> Name?
  one = t.stmts[s]
  word = ""
  inside = words
  match one.form
    StmtForm.Return(_) => return Name.new("return", one.start, one.stop),
    StmtForm.Break => begin
      word = "break"
    end
    StmtForm.Next => begin
      word = "next"
    end
    StmtForm.Each(_, _, _, _, _) => return nil,
    StmtForm.While(_, _) => begin
      inside = []
    end
    StmtForm.ForRange(_, _, _, _, _, _) => begin
      inside = []
    end
    StmtForm.ForEach(_, _, _) => begin
      inside = []
    end
    _ => begin
    end
  end
  return Name.new(word, one.start, one.stop) if word != "" and words.includes?(word)

  for c in choices(t, s)
    found = leaves_by(t, c, words)
    return found if found != nil
  end
  for b in stmt_bodies(one.form)
    for c in b
      found = leaves_by(t, c, inside)
      return found if found != nil
    end
  end
  nil
end

# The body of a loop, once checked.
struct Turns
  # The number of the turn.
  var: Int
  body: Int[]
  # What the program checks before the loop.
  guards: Int[]
  # The one after the last of its variables: what the guards use comes later.
  own_end: Int
end

# The end of a loop that has only turns of `0...to`, or -1.
def _below(c: Checker, from: Int, to: Int, inclusive: Bool) -> Int
  return -1 if inclusive

  match form_of(c, from)
    TForm.Int(n) => begin
      return to if n >= 0

      -1
    end
    _ => -1,
  end
end

def _number_var(c: Checker, set_by: SetBy) -> Int
  new_var(c, "", INT, nowhere(), set_by)
end

def _add_loop(c: Checker, loop: Parallel) -> Int
  c.m.loops.push(loop)
  add_stmt(c, TStmtForm.Parallel(c.m.loops.length - 1))
end

def _add_block(c: Checker, params: Int[], own: Int, own_end: Int, body: Int[]) -> Int
  c.m.blocks.push(TBlock.new(params, own, own_end, body, VOID))
  c.m.blocks.length - 1
end

def parallel_loop(
  c: Checker,
  by: By,
  name: Name,
  from: Int,
  to: Int,
  inclusive: Bool,
  body: Int[],
  at: Span,
  out: Int[]
)
  for s in body
    way = leaves_by(c.tree, s, ["break"])
    if way != nil
      message = "`#{way.text}` cannot leave a parallel loop: other turns are running"
      err_help(c, "E0206", name_at(way), message, "use `for` alone, or `next` to end this turn")
      break
    end
  end
  totals = _totals(c, body)
  wide = _below(c, from, to, inclusive)
  unless totals.empty?
    _adding_up(c, by, totals, name, from, to, inclusive, wide, body, at, out)
    return
  end
  first = c.vars.length
  a = _number_var(c, SetBy.Loop)
  b = _number_var(c, SetBy.Loop)
  t = _turns(c, name, body, first, wide, at)
  lines = [add_stmt(c, TStmtForm.ForRange(t.var, read(c, a, at), read(c, b, at), true, t.body))]
  turns = _add_block(c, [a, b], first, t.own_end, lines)
  out.push(_add_loop(c, Parallel.new(by == By.Card, t.var, -1, from, to, inclusive, wide, t.guards, turns, at)))
end

# Checks the body. The variables from `first` on are those of the loop.
def _turns(c: Checker, name: Name, body: Int[], first: Int, wide: Int, at: Span) -> Turns
  open_scope(c)
  v = bind(c, name.text, name_at(name), INT, nowhere(), SetBy.Loop)
  c.now[0].level += 1
  outer = c.now[0].turn
  c.now[0].turn = c.now[0].level
  lines = loop_body(c, body)
  c.now[0].turn = outer
  c.now[0].level -= 1
  close_scope(c)
  own_end = c.vars.length
  guards = _apart(c, lines, v, first, own_end, wide, at)
  Turns.new(v, lines, guards, own_end)
end

# What the turns do with the variables from outside.
struct Shared
  # Whether a turn has one element of an array or a row.
  has: Hash<Int, Own>
  needs: Hash<Int, Need[]>
  # An expression of the turn's own element, or of the length, is no risk.
  safe: Hash<Int, Bool>
  # Where each variable is used first, in three ways.
  written: Hash<Int, Span>
  read: Hash<Int, Span>
  used: Hash<Int, Span>
end

# The array from outside that an expression is, or -1.
def _outside(c: Checker, rows: Rows, e: Int) -> Int
  match form_of(c, e)
    TForm.Var(v) => begin
      return -1 if own_var?(rows, v)

      v
    end
    _ => -1,
  end
end

# Notes that a turn uses `count` elements of an array. Is the place its own, the
# same one as elsewhere in the loop?
def _mine?(c: Checker, rows: Rows, seen: Shared, arr: Int, idx: Int, count: Int) -> Bool
  v = _outside(c, rows, arr)
  return false if v < 0

  place = own_of(rows, idx, count)
  return false if place == nil

  needs = seen.needs.get(v)
  if needs == nil
    seen.needs[v] = place.needs.slice(0)
  else
    for n in place.needs
      needs.push(n)
    end
  end
  first = seen.has.get(v)
  if first == nil
    seen.has[v] = place
    return true
  end
  same_own?(c.m, first, place)
end

def _note(all: Hash<Int, Span>, v: Int, at: Span)
  all[v] = at unless all.has_key(v)
end

# The numbers of these variables, in order.
def _in_order(all: Hash<Int, Span>) -> Int[]
  all.keys.sort
end

def _lanes_in(ty: Int) -> Int
  return lane_count(ty) if lanes_ty?(ty)

  1
end

# Checks what the turns share. Two variables can hold the same array, which only
# the running program knows: the answer is what it has to check.
def _apart(c: Checker, body: Int[], turn: Int, own: Int, own_end: Int, wide: Int, at: Span) -> Int[]
  rows = new_rows(c.m, turn, own, own_end, wide, body)
  seen = Shared.new({}, {}, {}, {}, {}, {})
  before = c.diags.length
  walk(c.m, body) do |n|
    match n
      Node.Sets(v, where) => _set_outside(c, v, where) unless own_var?(rows, v),
      Node.Store(arr, idx) => begin
        if array_ty?(c.m.types, ty_of(c, arr))
          seen.safe[arr] = true if _mine?(c, rows, seen, arr, idx, 1)
          v = _outside(c, rows, arr)
          _note(seen.written, v, at_of(c, arr)) if v >= 0 and own_of(rows, idx, 1) != nil
        end
      end
      Node.Expr(e) => _look_at(c, rows, seen, e),
      _ => begin
      end
    end
  end
  for v in _in_order(seen.written)
    where = seen.read.get(v)
    place = seen.has.get(v)
    next if where == nil or place == nil

    name = c.vars[v].name
    text = own_text(c, place, c.vars[turn].name)
    message = "the turns write `#{name}` at the same time, so a turn can only use `#{name}[#{text}]`"
    err_help(c, "E0214", where, message, "read one array and write another")
  end
  return [] if c.diags.length > before

  guards = _row_guards(c, seen, at)
  for w in _in_order(seen.written)
    _alone(c, seen, w, at, guards)
  end
  guards
end

def _set_outside(c: Checker, v: Int, at: Span)
  message = "every turn would change `#{c.vars[v].name}`, and the turns run at the same time"
  help = "give each turn its own element, as in `parts[i] = …`, and put them together after the loop"
  ty = c.vars[v].ty
  if ty == INT or ty == FLOAT or ty == FLOAT32
    help = "a loop adds up with `total += x`, or keeps `best = [best, x].min`. For something else, give "
    help += "each turn its own element: `parts[i] = …`"
  end
  err_help(c, "E0214", at, message, help)
end

def _look_at(c: Checker, rows: Rows, seen: Shared, e: Int)
  match form_of(c, e)
    TForm.Index(a, i) => begin
      if array_ty?(c.m.types, ty_of(c, a))
        seen.safe[a] = true if _mine?(c, rows, seen, a, i, 1)
      end
    end
    TForm.Builtin(op, args) => begin
      if op == Builtin.Load
        seen.safe[args[0]] = true if _mine?(c, rows, seen, args[0], args[1], _lanes_in(ty_of(c, e)))
      elsif op == Builtin.Store
        count = _lanes_in(ty_of(c, args[2]))
        seen.safe[args[0]] = true if _mine?(c, rows, seen, args[0], args[1], count)
        v = _outside(c, rows, args[0])
        _note(seen.written, v, at_of(c, args[0])) if v >= 0 and own_of(rows, args[1], count) != nil
      elsif op == Builtin.ArrayLen or op == Builtin.HashLen
        seen.safe[args[0]] = true
      end
    end
    TForm.Var(v) => begin
      return if own_var?(rows, v)

      at = at_of(c, e)
      if fn_ty?(c.m.types, ty_of(c, e))
        message = "`#{c.vars[v].name}` is a block, which may change what the other turns use"
        err_help(c, "E0214", at, message, "write what it does in the loop")
      end
      _note(seen.used, v, at)
      _note(seen.read, v, at) unless seen.safe.has_key(e)
    end
    _ => begin
    end
  end
end

def _no_rows_in(seen: Shared) -> Within[]
  []
end

# What the running program checks about the rows of the turns.
def _row_guards(c: Checker, seen: Shared, at: Span) -> Int[]
  let some: Int[] = []
  rows = _no_rows_in(seen)
  for v in _in_order(seen.written)
    for need in seen.needs.get(v) ?? []
      match need
        Need.Some(e) => some.push(e),
        Need.Inside(row) => rows.push(row),
      end
    end
  end
  let guards: Int[] = []
  last = ""
  first = true
  for e in some.sort_by { |e| at_of(c, e).stop }.sort_by { |e| at_of(c, e).start }
    text = text_at(c, at_of(c, e))
    next if not first and text == last

    first = false
    last = text
    zero = plain(c, TForm.Bin(BinOp.Eq, e, int_value(c, 0, at)), BOOL, at)
    guards.push(_stop_if(c, zero, "`#{text}` is 0: two turns would write the same element", at))
  end
  first = true
  for row in rows.sort_by { |r| r.at.stop }.sort_by { |r| r.at.start }
    text = text_at(c, row.at)
    next if not first and text == last

    first = false
    last = text
    guards.push(_stop_outside(c, row, at))
  end
  guards
end

# Nothing else that the turns use may be the array `w`, or hold it.
def _alone(c: Checker, seen: Shared, w: Int, at: Span, guards: Int[])
  ty = c.vars[w].ty
  of = item_of(c, ty)
  return if of < 0

  a = c.vars[w].name
  if _may_hold?(c, of, ty, [])
    message = "an element of `#{a}` can hold `#{a}` itself, so a turn cannot write one"
    help = "write numbers to another array, and use them after the loop"
    err_help(c, "E0214", seen.written[w], message, help)
    return
  end
  mine = seen.has[w]
  for r in _in_order(seen.used)
    next if r == w

    same = c.vars[r].ty == ty
    alike = true
    place = seen.has.get(r)
    alike = same_own?(c.m, place, mine) if place != nil
    next if same and not seen.read.has_key(r) and alike
    next unless _may_hold?(c, c.vars[r].ty, ty, [])

    b = c.vars[r].name
    what = "`#{b}` holds `#{a}`"
    what = "`#{a}` and `#{b}` are the same array" if same
    message = "#{what}: a turn would read what another one writes"
    unless _search(c, read(c, r, at), read(c, w, at), message, [], guards)
      what = "`#{b}` may hold `#{a}`" unless same
      message = "#{what}, perhaps at any depth, and a parallel loop cannot check it"
      err(c, "E0214", seen.used[r], message)
    end
  end
end

# Can a value of type `ty` give an array of type `inside`?
def _may_hold?(c: Checker, ty: Int, inside: Int, seen: Int[]) -> Bool
  return true if ty == inside

  match c.m.types.forms[ty]
    TyForm.Array(of) => _may_hold?(c, of, inside, seen),
    TyForm.Hash(_, of) => _may_hold?(c, of, inside, seen),
    TyForm.Opt(of) => _may_hold?(c, of, inside, seen),
    TyForm.Struct(i) => begin
      return false if seen.includes?(i)

      seen.push(i)
      for f in c.m.structs[i].fields
        return true if _may_hold?(c, f.ty, inside, seen)
      end
      false
    end
    _ => false,
  end
end

# ---- what the running program checks ----------------------------------------

def _stop_if(c: Checker, cond: Int, message: String, at: Span) -> Int
  text = plain(c, TForm.Str(message), STR, at)
  stop = plain(c, TForm.Builtin(Builtin.Panic, [text]), VOID, at)
  add_stmt(c, TStmtForm.If(cond, [add_stmt(c, TStmtForm.Value(stop))], []))
end

def _math(c: Checker, op: BinOp, a: Int, b: Int, at: Span) -> Int
  plain(c, TForm.Bin(op, a, b), INT, at)
end

def _is_number?(c: Checker, e: Int, n: Int) -> Bool
  match form_of(c, e)
    TForm.Int(k) => k == n,
    _ => false,
  end
end

def _product_of(c: Checker, t: Term, at: Span) -> Int
  out = int_value(c, t.times, at)
  for e in t.by
    if _is_number?(c, out, 1)
      out = e
    else
      out = _math(c, BinOp.Mul, out, e, at)
    end
  end
  out
end

def _added(c: Checker, a: Int, b: Int, at: Span) -> Int
  return b if _is_number?(c, a, 0)

  _math(c, BinOp.Add, a, b, at)
end

# Stops the program when what a turn uses is not all in its row.
def _stop_outside(c: Checker, row: Within, at: Span) -> Int
  from = int_value(c, 0, at)
  for t in row.from
    from = _added(c, from, _product_of(c, t, at), at)
  end
  last = from
  for one in row.counters
    turns = _math(c, BinOp.Sub, one.count, int_value(c, 1, at), at)
    last = _added(c, last, _math(c, BinOp.Mul, _product_of(c, one.part, at), turns, at), at)
  end
  last = _added(c, last, int_value(c, row.last, at), at)
  size = _product_of(c, row.size, at)
  low = plain(c, TForm.Bin(BinOp.Lt, from, int_value(c, 0, at)), BOOL, at)
  high = plain(c, TForm.Bin(BinOp.Ge, last, size), BOOL, at)
  outside = plain(c, TForm.Or(low, high), BOOL, at)
  # A loop without turns uses nothing.
  for one in row.counters
    some = plain(c, TForm.Bin(BinOp.Gt, one.count, int_value(c, 0, at)), BOOL, at)
    outside = plain(c, TForm.And(some, outside), BOOL, at)
  end
  message = "`#{text_at(c, row.at)}` goes out of the `#{term_text(c, row.size)}` elements that each turn has: "
  _stop_if(c, outside, message + "two turns would write the same element", at)
end

# Writes what stops the program if `e` is `w`, or holds it. `false` when a struct
# holds others like itself, and there is no end to the search.
def _search(c: Checker, e: Int, w: Int, message: String, path: Int[], out: Int[]) -> Bool
  at = at_of(c, w)
  ty = ty_of(c, e)
  if ty == ty_of(c, w)
    same = plain(c, TForm.Builtin(Builtin.SameArray, [e, w]), BOOL, at)
    out.push(_stop_if(c, same, message, at))
    return true
  end
  return true unless _may_hold?(c, ty, ty_of(c, w), [])

  let body: Int[] = []
  match c.m.types.forms[ty]
    TyForm.Array(of) => begin
      v = new_var(c, "", of, reg_of(c, e), SetBy.Loop)
      ok = _search(c, read(c, v, at), w, message, path, body)
      out.push(add_stmt(c, TStmtForm.ForEach(v, -1, e, body)))
      ok
    end
    TyForm.Hash(k, of) => begin
      key = new_var(c, "", k, reg_of(c, e), SetBy.Loop)
      v = new_var(c, "", of, reg_of(c, e), SetBy.Loop)
      ok = _search(c, read(c, v, at), w, message, path, body)
      out.push(add_stmt(c, TStmtForm.ForHash(key, v, e, body)))
      ok
    end
    TyForm.Opt(_) => begin
      cond = is_there(c, e, at)
      ok = _search(c, inner(c, e), w, message, path, body)
      out.push(add_stmt(c, TStmtForm.If(cond, body, [])))
      ok
    end
    TyForm.Struct(i) => begin
      return false if path.includes?(i)

      path.push(i)
      ok = true
      fields = c.m.structs[i].fields
      for n in 0...fields.length
        next if not ok

        field_ = mk(c, TForm.Field(e, n), fields[n].ty, reg_of(c, e), at)
        ok = _search(c, field_, w, message, path, out)
      end
      path.pop
      ok
    end
    _ => false,
  end
end

# ---- how to write a place ---------------------------------------------------

def term_text(c: Checker, t: Term) -> String
  let parts: String[] = []
  parts.push("#{t.times}") if t.times != 1 or t.by.empty?
  for e in t.by
    parts.push(text_at(c, at_of(c, e)))
  end
  parts.join(" * ")
end

# What the turn `i` has.
def own_text(c: Checker, place: Own, i: String) -> String
  shape = match place.form
    OwnForm.Item => i,
    OwnForm.Row(n) => "#{i} * #{term_text(c, n)} + j",
    OwnForm.Column(n) => "j * #{term_text(c, n)} + #{i}",
    OwnForm.Band(n, m) => "(j * #{term_text(c, n)} + #{i}) * #{term_text(c, m)} + k",
  end
  out = ""
  for t in place.start.parts
    out += "#{term_text(c, t)} + " if t.times >= 0
  end
  out += shape
  for t in place.start.parts
    out += " - #{term_text(c, Term.new(0 - t.times, t.by))}" if t.times < 0
  end
  n = place.start.number
  return out if n == 0
  return "#{out} - #{0 - n}" if n < 0

  "#{out} + #{n}"
end

# ---- totals -----------------------------------------------------------------

# How the turns change a total.
enum HowMuch
  Add
  Times
  Min
  Max
end

# A variable from outside that the turns add to.
struct Total
  name: String
  # The variable itself, the array of what each part gives, and the variable that
  # stands for it in the loop.
  whole: Int
  parts: Int
  own: Int
  how: HowMuch
end

# A name that lines change in one way.
struct Found
  name: String
  how: HowMuch
  lines: Int[]
  # Another line changes it in another way.
  mixed: Bool
end

def _named?(t: Tree, e: Int, name: String) -> Bool
  match t.exprs[e].form
    ExprForm.Name(n) => n == name,
    _ => false,
  end
end

# The name that a statement gives a value to, or "".
def _set_name(t: Tree, s: Int) -> String
  match t.stmts[s].form
    StmtForm.Assign(target, _, _) => begin
      match t.exprs[target].form
        ExprForm.Name(n) => n,
        _ => "",
      end
    end
    _ => "",
  end
end

# How a statement changes the variable `name`, and how many times its value reads
# it, when it is one of the ways above.
struct WayIn
  how: HowMuch
  again: Int
end

def _way_in(t: Tree, name: String, op: BinOp?, value: Int) -> WayIn?
  if op != nil
    return WayIn.new(HowMuch.Add, 0) if op == BinOp.Add or op == BinOp.Sub
    return WayIn.new(HowMuch.Times, 0) if op == BinOp.Mul

    return nil
  end
  match t.exprs[value].form
    ExprForm.Bin(o, a, _) => begin
      return nil unless _named?(t, a, name)
      return WayIn.new(HowMuch.Add, 1) if o == BinOp.Add or o == BinOp.Sub
      return WayIn.new(HowMuch.Times, 1) if o == BinOp.Mul
    end
    # `best = [best, x].min`
    ExprForm.Method(recv, method, args) => begin
      return nil unless args.empty?

      match t.exprs[recv].form
        ExprForm.Array(items) => begin
          return nil if items.empty? or not _named?(t, items[0], name)
          return WayIn.new(HowMuch.Min, 1) if method.text == "min"
          return WayIn.new(HowMuch.Max, 1) if method.text == "max"
        end
        _ => begin
        end
      end
    end
    _ => begin
    end
  end
  nil
end

# Where these statements name `name`.
def _uses_of(t: Tree, body: Int[], name: String) -> Int[]
  let out: Int[] = []
  visit(t, body) do |p|
    match p
      Piece.Expr(e) => out.push(e) if _named?(t, e, name),
      _ => begin
      end
    end
  end
  out
end

# The way of a statement, if it is one of a total.
def _total_way(t: Tree, s: Int) -> HowMuch?
  match t.stmts[s].form
    StmtForm.Assign(_, op, value) => begin
      name = _set_name(t, s)
      return nil if name.empty?

      way = _way_in(t, name, op, value)
      # It names what it changes, and nothing else reads it.
      return nil if way == nil or _uses_of(t, [s], name).length != way.again + 1

      way.how
    end
    _ => nil,
  end
end

# Does something in `body` make a variable of this name?
def _makes?(t: Tree, body: Int[], name: String) -> Bool
  found = [false]
  visit(t, body) do |p|
    match p
      Piece.Stmt(s) => begin
        match t.stmts[s].form
          StmtForm.Let(n, _, _) => begin
            found[0] = true if n.text == name
          end
          StmtForm.ForRange(_, n, _, _, _, _) => begin
            found[0] = true if n.text == name
          end
          StmtForm.ForEach(n, _, _) => begin
            found[0] = true if n.text == name
          end
          StmtForm.Each(_, _, _, vars, _) => begin
            found[0] = true if vars.any? { |v| v.text == name }
          end
          _ => begin
          end
        end
      end
      Piece.Expr(e) => begin
        match t.exprs[e].form
          ExprForm.Block(vars, _) => begin
            found[0] = true if vars.any? { |v| v.text == name }
          end
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
  end
  found[0]
end

# The totals of a loop. What is wrong with the others is for `_apart`.
def _totals(c: Checker, body: Int[]) -> Total[]
  let found: Found[] = []
  let sets: Int[] = []
  visit(c.tree, body) do |p|
    match p
      Piece.Stmt(s) => sets.push(s) if _set_name(c.tree, s) != "",
      _ => begin
      end
    end
  end
  for s in sets
    how = _total_way(c.tree, s)
    next if how == nil

    name = _set_name(c.tree, s)
    k = -1
    for i in 0...found.length
      k = i if found[i].name == name
    end
    if k < 0
      found.push(Found.new(name, how, [s], false))
    elsif found[k].how != how
      found[k].mixed = true
    else
      found[k].lines.push(s)
    end
  end
  let out: Total[] = []
  for f in found
    whole = lookup(c, f.name)
    next if whole < 0

    ty = c.vars[whole].ty
    number = (ty == INT or ty == FLOAT or ty == FLOAT32) and c.vars[whole].set_by == SetBy.Program
    other = sets.any? { |s| _set_name(c.tree, s) == f.name and not f.lines.includes?(s) }
    next if not number or other or f.mixed or _makes?(c.tree, body, f.name)

    for e in _uses_of(c.tree, body, f.name)
      at = expr_at(c, e)
      inside = f.lines.any? { |l| stmt_at(c, l).start <= at.start and at.stop <= stmt_at(c, l).stop }
      next if inside

      message = "a turn cannot read `#{f.name}`: the others are changing it at the same time"
      err_help(c, "E0214", at, message, "read it after the loop")
      break
    end
    out.push(Total.new(f.name, whole, 0, 0, f.how))
  end
  out
end

# What a total is before its first turn, for each part: it changes nothing to the
# others, down to the sign of a zero.
def _nothing_yet(c: Checker, how: HowMuch, ty: Int, at: Span) -> Int
  whole = 0
  real = -0.0
  match how
    HowMuch.Add => begin
    end
    HowMuch.Times => begin
      whole = 1
      real = 1.0
    end
    HowMuch.Min => begin
      whole = 0x7fffffffffffffff
      real = 1.0 / 0.0
    end
    HowMuch.Max => begin
      whole = LOWEST
      real = -1.0 / 0.0
    end
  end
  return plain(c, TForm.Int(whole), ty, at) if ty == INT

  plain(c, TForm.Float(real), ty, at)
end

def _adding_up(
  c: Checker,
  by: By,
  totals: Total[],
  name: Name,
  from: Int,
  to: Int,
  inclusive: Bool,
  wide: Int,
  loop: Int[],
  at: Span,
  out: Int[]
)
  let lines: Int[] = []
  from = hold(c, from, lines)
  to = hold(c, to, lines)
  ends = [from, to, bool_value(c, inclusive, at)]
  count = hold(c, own_call(c, "(parts)", [INT], ends, INT, at), lines)
  for i in 0...totals.length
    ty = c.vars[totals[i].whole].ty
    fill = TForm.ArrayFill(count, _nothing_yet(c, totals[i].how, ty, at))
    parts = mk(c, fill, array_ty(c.m.types, ty), fresh(c), at)
    totals[i].parts = new_var(c, "", ty_of(c, parts), reg_of(c, parts), SetBy.Loop)
    lines.push(set_var(c, totals[i].parts, parts))
  end
  first = c.vars.length
  a = _number_var(c, SetBy.Loop)
  b = _number_var(c, SetBy.Loop)
  part = _number_var(c, SetBy.Loop)
  open_scope(c)
  for i in 0...totals.length
    w = c.vars[totals[i].whole]
    totals[i].own = bind(c, totals[i].name, w.at, w.ty, nowhere(), SetBy.Program)
  end
  t = _turns(c, name, loop, first, wide, at)
  close_scope(c)

  # What one part does: its turns, on its own totals.
  let one: Int[] = []
  for x in totals
    one.push(set_var(c, x.own, _nothing_yet(c, x.how, c.vars[x.whole].ty, at)))
  end
  low = own_call(c, "(part_start)", [INT], ends + [read(c, part, at)], INT, at)
  high = own_call(c, "(part_end)", [INT], ends + [read(c, part, at)], INT, at)
  one.push(add_stmt(c, TStmtForm.ForRange(t.var, low, high, true, t.body)))
  for x in totals
    one.push(add_stmt(c, TStmtForm.Store(read(c, x.parts, at), read(c, part, at), [], read(c, x.own, at), true)))
  end
  body = [add_stmt(c, TStmtForm.ForRange(part, read(c, a, at), read(c, b, at), true, one))]
  turns = _add_block(c, [a, b], first, t.own_end, body)
  zero = int_value(c, 0, at)
  lines.push(_add_loop(c, Parallel.new(by == By.Card, t.var, part, zero, count, false, wide, t.guards, turns, at)))

  for x in totals
    v = new_var(c, "", c.vars[x.whole].ty, nowhere(), SetBy.Loop)
    value = read(c, v, at)
    line = match x.how
      HowMuch.Add => set_var(c, x.whole, bin(c, BinOp.Add, read(c, x.whole, at), value, at)),
      HowMuch.Times => set_var(c, x.whole, bin(c, BinOp.Mul, read(c, x.whole, at), value, at)),
      HowMuch.Min => better(c, x.whole, value, "min", at),
      HowMuch.Max => better(c, x.whole, value, "max", at),
    end
    lines.push(add_stmt(c, TStmtForm.ForEach(v, -1, read(c, x.parts, at), [line])))
  end
  out.push(add_stmt(c, TStmtForm.Arena(lines)))
end
