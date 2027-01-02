# Which array parameters a function may change. The answer errs on the side of
# "changed": an array that is stored inside another one is no longer followed,
# and counts as written.
#
# The same analysis finds what a turn of a parallel loop writes and shares with
# the others.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./rows.zs"
import "./natives.zs"

# What writes an array.
enum How
  Nothing
  Store
  Call(fn_: Int)
  Other
  # Stored in another one, or given where Zeus stops following it: to this
  # function, or to none, which is -1.
  Lost(fn_: Int)
end

# How a parameter is written, and where first.
struct Hit
  how: How
  at: Span
end

# What a function does with one of its parameters.
struct Use
  writes: Bool
  # Put inside something, or given where nothing follows it: it may change.
  lost: Bool
  # It may give back this array, or one that is in it.
  gives: Bool
end

struct Follow
  m: Module
  known: Use[][]
  # The parameters whose memory each variable may reach: each only grows.
  alias: Int[][]
  hit: Hit[]
  # The parameters that a `return` may give.
  back: Int[][]
  # Something new came out.
  more: Bool[]
  # The loop to follow, or -1: a turn may write the element it counts of an array
  # from outside, if it names it. `ys = xs` then `ys[i] = 0` hides `xs`.
  loop: Int
  rows: Rows
end

def _follow_in(m: Module, known: Use[][], alias: Int[][], size: Int, loop: Int, rows: Rows) -> Follow
  hit = Array.new(size, Hit.new(How.Nothing, Span.new(0, 0)))
  Follow.new(m, known, alias, hit, [[]], [false], loop, rows)
end

def _no_rows(m: Module) -> Rows
  Rows.new(m, -1, 0, 0, -1, {}, {}, {})
end

# The variables that a function starts with reach themselves.
def _own_alias(f: TFn) -> Int[][]
  let alias: Int[][] = []
  for v in 0...f.vars.length
    if v < f.params.length
      alias.push([v])
    else
      alias.push([])
    end
  end
  alias
end

# For each function and parameter, where it is written first.
def details(m: Module) -> Hit[][]
  known = _uses(m)
  let out: Hit[][] = []
  for f in m.fns
    w = _follow_in(m, known, _own_alias(f), f.params.length, -1, _no_rows(m))
    _settle(w, f.body)
    out.push(w.hit)
  end
  out
end

def lost?(how: How) -> Bool
  match how
    How.Lost(_) => true,
    _ => false,
  end
end

def wrote?(how: How) -> Bool
  how != How.Nothing and not lost?(how)
end

def _uses(m: Module) -> Use[][]
  let out: Use[][] = m.fns.map { |f| Array.new(f.params.length, Use.new(false, false, false)) }
  more = true
  while more
    more = false
    for i in 0...m.fns.length
      f = m.fns[i]
      w = _follow_in(m, out, _own_alias(f), f.params.length, -1, _no_rows(m))
      _settle(w, f.body)
      for p in 0...f.params.length
        now = Use.new(wrote?(w.hit[p].how), lost?(w.hit[p].how), w.back[0].includes?(p))
        if now != out[i][p]
          out[i][p] = now
          more = true
        end
      end
    end
  end
  out
end

# What each function does with its parameters, to ask `changed_by`.
def known_uses(m: Module) -> Use[][]
  _uses(m)
end

# Does a function only read the array it gets there, and forget it?
def param_read_only?(known: Use[][], f: Int, param: Int) -> Bool
  return false if param >= known[f].length

  u = known[f][param]
  not u.writes and not u.lost and not u.gives
end

# The variables of a function whose arrays these lines and these expressions may
# write.
def changed_by(m: Module, known: Use[][], f: TFn, lines: Int[], exprs: Int[]) -> Hash<Int, Bool>
  let alias: Int[][] = []
  for v in 0...f.vars.length
    alias.push([v])
  end
  w = _follow_in(m, known, alias, f.vars.length, -1, _no_rows(m))
  w.more[0] = true
  while w.more[0]
    w.more[0] = false
    _lines_in(w, lines)
    for e in exprs
      _roots(w, e)
    end
  end
  let out: Hash<Int, Bool> = {}
  for v in 0...f.vars.length
    out[v] = true if w.hit[v].how != How.Nothing
  end
  out
end

# A function that a library gives, and whether it may write each of its arrays.
struct Exported
  fn_: Int
  writes: Bool[]
end

def exports(m: Module) -> Exported[]
  let out: Exported[] = []
  hits = details(m)
  for i in 0...m.fns.length
    out.push(Exported.new(i, hits[i].map { |h| h.how != How.Nothing })) if m.fns[i].kind == FnKind.Export
  end
  out
end

# The functions that a page can come to: those it can call, the program itself,
# which is the last one, and what they call.
def _reached(m: Module) -> Int[]
  let out: Int[] = []
  seen = Array.new(m.fns.length, false)
  for i in 0...m.fns.length
    seen[i] = m.fns[i].kind == FnKind.Export or i == m.fns.length - 1
    out.push(i) if seen[i]
  end
  i = 0
  while i < out.length
    for f in m.fns[out[i]].calls
      out.push(f) unless seen[f]
      seen[f] = true
    end
    i += 1
  end
  out
end

# Where a program first uses the files, the input, the environment or its
# arguments, or ends itself, or -1. A page has none of them.
def uses_system(m: Module) -> Int
  # What only varies, as `Math.random`, a page has too.
  uses = new_natives().filter { |n| (n.reads or n.changes) and n.name != "random" and n.name != "card_ready" }
  names = uses.map { |n| n.name }
  first = [FAR]
  for f in _reached(m)
    walk(m, m.fns[f].body) do |n|
      match n
        Node.Expr(e) => begin
          first[0] = [first[0], m.exprs[e].at.start].min if _of_system?(m.exprs[e].form, names)
        end
        _ => begin
        end
      end
    end
  end
  return -1 if first[0] == FAR

  first[0]
end

def _of_system?(form: TForm, names: String[]) -> Bool
  match form
    TForm.Builtin(op, _) => begin
      match op
        Builtin.Exit => true,
        Builtin.Native(name) => names.includes?(name),
        _ => false,
      end
    end
    _ => false,
  end
end

# Does it have a parallel loop?
def uses_threads?(m: Module) -> Bool
  any = [false]
  for f in _reached(m)
    walk(m, m.fns[f].body) do |n|
      match n
        Node.Parallel(_) => begin
          any[0] = true
        end
        _ => begin
        end
      end
    end
  end
  any[0]
end

# ---- parallel loops ---------------------------------------------------------

# The errors of the parallel loops that write more than their own elements, or
# that print.
def races(m: Module) -> Diag[]
  let out: Diag[] = []
  # Most programs have no such loop.
  return out if m.loops.empty?

  known = _uses(m)
  changing = new_natives().filter { |n| n.changes }.map { |n| n.name }
  for f in m.fns
    next if f.generic

    walk(m, f.body) do |n|
      match n
        Node.Parallel(p) => _race(m, f, p, known, changing, out),
        _ => begin
        end
      end
    end
  end
  out
end

def _race(m: Module, f: TFn, loop: Int, known: Use[][], changing: String[], out: Diag[])
  # The variables from outside are to the loop what its parameters are to a
  # function.
  p = m.loops[loop]
  b = m.blocks[p.turns]
  let alias: Int[][] = []
  for v in 0...f.vars.length
    if v >= b.own and v < b.own_end
      alias.push([])
    else
      alias.push([v])
    end
  end
  rows = new_rows(m, p.var, b.own, b.own_end, p.wide, b.body)
  w = _follow_in(m, known, alias, f.vars.length, loop, rows)
  _settle(w, b.body)
  for v in 0...f.vars.length
    out.push(_race_diag(m, f, p, v, w.hit[v])) if w.hit[v].how != How.Nothing
  end
  walk(m, b.body) do |n|
    match n
      Node.Expr(e) => _in_any_order(m, e, changing, out),
      _ => begin
      end
    end
  end
end

def _race_diag(m: Module, f: TFn, p: Parallel, v: Int, hit: Hit) -> Diag
  turn = f.vars[p.var].name
  name = f.vars[v].name
  of = item_ty(m.types, f.vars[v].ty)
  flat = of >= 0
  nested = flat and arrays?(m, of)
  own = "`#{name}[#{turn}]`"
  by = match hit.how
    How.Call(g) => g,
    How.Lost(g) => g,
    _ => -1,
  end
  message = "this changes `#{name}`, which the other turns use at the same time"
  help = "write each result to its own element of an array, and use them after the loop"
  if by >= 0
    message = "`#{m.fns[by].name.split("<")[0]}` may change `#{name}`, which the other turns use at the same time"
    help = "let it return a value, and use it after the loop"
    help = "let it return a value, for #{own}" if flat and not nested
  elsif nested
    message = "two elements of `#{name}` can be the same array, so a turn cannot change what is in one"
    help = "use one flat array, with one turn for each element"
  elsif flat and hit.how == How.Store
    n = "n"
    n = "size" if turn == "n"
    j = "j"
    j = "k" if turn == "j"
    message = "a turn of a parallel loop can only write its own element, #{own}"
    help = "or its own row, `#{name}[#{turn} * #{n} + #{j}]` with `#{j}` in `0...#{n}`, where `#{n}` is the same "
    help += "for all, or its own column, `#{name}[#{j} * #{n} + #{turn}]`, when the loop is on `0...#{n}`"
  elsif flat
    message = "this may change `#{name}`, which the other turns use at the same time"
    help = "a turn can only write its own element, #{own}"
  end
  helped(mistake("E0214", hit.at.start, hit.at.stop, message), help)
end

# What a turn cannot do, because the turns would do it in any order.
def _in_any_order(m: Module, e: Int, changing: String[], out: Diag[])
  prints = false
  changes = false
  match m.exprs[e].form
    TForm.Builtin(op, _) => begin
      match op
        Builtin.Print => begin
          prints = true
        end
        Builtin.Exit => begin
          changes = true
        end
        Builtin.Native(name) => begin
          changes = changing.includes?(name)
        end
        _ => begin
        end
      end
    end
    TForm.Call(g, _) => begin
      prints = m.fns[g].effects.prints
      changes = m.fns[g].effects.changes_system
    end
    _ => begin
    end
  end
  at = m.exprs[e].at
  if prints
    message = "a turn of a parallel loop cannot print: the lines would come in any order"
    help = "keep the values in an array, and print them after the loop"
    out.push(helped(mistake("E0214", at.start, at.stop, message), help))
  elsif changes
    message = "a turn of a parallel loop cannot change files, read the input or end the program"
    help = "the turns would do it in any order: do it after the loop, or before"
    out.push(helped(mistake("E0214", at.start, at.stop, message), help))
  end
end

# ---- following --------------------------------------------------------------

# Does a value of this type have an array, or a hash?
def arrays?(m: Module, ty: Int) -> Bool
  match m.types.forms[ty]
    TyForm.Array(_) => true,
    TyForm.Hash(_, _) => true,
    TyForm.Struct(i) => begin
      for f in m.structs[i].fields
        return true if arrays?(m, f.ty)
      end
      false
    end
    TyForm.Opt(of) => arrays?(m, of),
    _ => false,
  end
end

def _all_of(a: Int[], b: Int[]) -> Int[]
  return a if b.empty?
  return b if a.empty?

  out = a
  for v in b
    out = out + [v] unless a.includes?(v)
  end
  out
end

def _write_to(w: Follow, roots: Int[], at: Span, how: How)
  for r in roots
    old = w.hit[r].how
    # A write that is sure comes before losing track.
    w.hit[r] = Hit.new(how, at) if old == How.Nothing or lost?(old) and not lost?(how)
  end
end

# The variable `v` may reach these too.
def _reaches(w: Follow, v: Int, roots: Int[])
  w.more[0] = true if _adds?(w.alias[v], roots)
end

# Adds to a list what it does not have yet. Is there something?
def _adds?(all: Int[], more: Int[]) -> Bool
  before = all.length
  for v in more
    all.push(v) unless all.includes?(v)
  end
  all.length > before
end

# Visits the statements until nothing new comes out: a loop can give to a
# variable what the lines above already used.
def _settle(w: Follow, body: Int[])
  w.more[0] = true
  while w.more[0]
    w.more[0] = false
    _lines_in(w, body)
  end
end

# Is it an array from outside that a turn names?
def _shared?(w: Follow, e: Int) -> Bool
  return false if w.loop < 0

  match w.m.exprs[e].form
    TForm.Var(v) => not own_var?(w.rows, v),
    _ => false,
  end
end

# The parameters that the arrays of an expression may be.
def _roots(w: Follow, e: Int) -> Int[]
  one = w.m.exprs[e]
  let r: Int[] = []
  match one.form
    TForm.Var(v) => begin
      r = w.alias[v]
    end
    TForm.Bin(_, a, b) => begin
      _roots(w, a)
      _roots(w, b)
    end
    TForm.And(a, b) => begin
      _roots(w, a)
      _roots(w, b)
    end
    TForm.Or(a, b) => begin
      _roots(w, a)
      _roots(w, b)
    end
    TForm.Not(a) => begin
      _roots(w, a)
    end
    TForm.Neg(a) => begin
      _roots(w, a)
    end
    TForm.Index(a, i) => begin
      r = _roots(w, a)
      _roots(w, i)
    end
    TForm.Field(a, _) => begin
      r = _roots(w, a)
    end
    TForm.Concat(items) => begin
      for i in items
        _roots(w, i)
      end
    end
    TForm.Array(items) => begin
      for i in items
        _write_to(w, _roots(w, i), w.m.exprs[i].at, How.Lost(-1))
      end
    end
    TForm.Hash(pairs) => begin
      for k in 0...pairs.length
        inside = _roots(w, pairs[k])
        _write_to(w, inside, w.m.exprs[pairs[k]].at, How.Lost(-1)) if k % 2 == 1
      end
    end
    TForm.ArrayFill(n, v) => begin
      _roots(w, n)
      _write_to(w, _roots(w, v), w.m.exprs[v].at, How.Lost(-1))
    end
    TForm.Struct(fields) => begin
      for f in fields
        r = _all_of(r, _roots(w, f.value))
      end
    end
    TForm.With(base, fields) => begin
      r = _roots(w, base)
      for f in fields
        r = _all_of(r, _roots(w, f.value))
      end
    end
    TForm.Call(f, args) => begin
      r = _of_call(w, f, args, one.at)
    end
    TForm.Builtin(op, args) => begin
      r = _of_builtin(w, op, args, one)
    end
    TForm.ArrayRoom(n) => begin
      _roots(w, n)
    end
    TForm.Do(first, value) => begin
      _lines_in(w, first)
      r = _roots(w, value)
    end
    # The function may write an array that its block gives, and this may be any one
    # that the block can see.
    TForm.Block(id) => begin
      b = w.m.blocks[id]
      _lines_in(w, b.body)
      return r unless arrays?(w.m, b.ret)

      let seen: Int[] = []
      walk(w.m, b.body) do |n|
        match n
          Node.Expr(x) => begin
            match w.m.exprs[x].form
              TForm.Var(v) => seen.push(v),
              _ => begin
              end
            end
          end
          _ => begin
          end
        end
      end
      for v in seen
        r = _all_of(r, w.alias[v])
      end
      _write_to(w, r, one.at, How.Lost(-1))
      return r
    end
    TForm.CallBlock(_, args) => begin
      for a in args
        r = _all_of(r, _roots(w, a))
      end
      _write_to(w, r, one.at, How.Lost(-1))
    end
    _ => begin
    end
  end
  return r if r.empty? or arrays?(w.m, one.ty)

  []
end

# The block that an expression is, or -1.
def _block_of(m: Module, e: Int) -> Int
  match m.exprs[e].form
    TForm.Block(b) => b,
    _ => -1,
  end
end

def _of_call(w: Follow, f: Int, args: Int[], at: Span) -> Int[]
  let given: Int[] = []
  for a in args
    given = _all_of(given, _roots(w, a)) if _block_of(w.m, a) < 0
  end
  let r: Int[] = []
  for i in 0...args.length
    b = _block_of(w.m, args[i])
    if b >= 0
      for v in w.m.blocks[b].params
        _reaches(w, v, given)
      end
    end
    roots = _roots(w, args[i])
    use = w.known[f][i]
    if use.writes
      _write_to(w, roots, at, How.Call(f))
    elsif use.lost
      _write_to(w, roots, at, How.Lost(f))
    end
    r = _all_of(r, roots) if use.gives or b >= 0
  end
  r
end

def _of_builtin(w: Follow, op: Builtin, args: Int[], one: TExpr) -> Int[]
  let all: Int[][] = []
  for a in args
    all.push(_roots(w, a))
  end
  if op == Builtin.Store
    ty = w.m.exprs[args[2]].ty
    count = 0
    count = lane_count(ty) if lanes_ty?(ty)
    unless _shared?(w, args[0]) and own_of(w.rows, args[1], count) != nil
      _write_to(w, all[0], w.m.exprs[args[0]].at, How.Store)
    end
  end
  let r: Int[] = []
  # A new array can hold arrays that were in another one.
  of = item_ty(w.m.types, one.ty)
  if op == Builtin.HashGet or of >= 0 and arrays?(w.m, of)
    for roots in all
      r = _all_of(r, roots)
    end
  end
  if _changes_first?(op) and not all.empty?
    _write_to(w, all[0], one.at, How.Other)
    for k in 1...all.length
      _write_to(w, all[k], one.at, How.Lost(-1))
    end
    r = all[0]
  end
  r
end

def _changes_first?(op: Builtin) -> Bool
  match op
    Builtin.Push => true,
    Builtin.PushCopy => true,
    Builtin.Append => true,
    Builtin.Pop => true,
    Builtin.Swap => true,
    Builtin.HashDelete => true,
    Builtin.SetLen => true,
    _ => false,
  end
end

def _lines_in(w: Follow, body: Int[])
  for s in body
    _line_in(w, s)
  end
end

def _line_in(w: Follow, s: Int)
  match w.m.stmts[s]
    TStmtForm.Set(v, _, value) => _reaches(w, v, _roots(w, value)),
    TStmtForm.Store(arr, at, _, value, _) => begin
      r = _roots(w, arr)
      mine = false
      if _shared?(w, arr) and array_ty?(w.m.types, w.m.exprs[arr].ty)
        part = w.m.loops[w.loop].part
        mine = part >= 0 and w.m.exprs[at].form == TForm.Var(part) or own_of(w.rows, at, 1) != nil
      end
      _roots(w, at)
      inside = _roots(w, value)
      unless mine
        _write_to(w, r, w.m.exprs[arr].at, How.Store)
        _write_to(w, inside, w.m.exprs[value].at, How.Lost(-1))
      end
    end
    TStmtForm.Value(e) => begin
      _roots(w, e)
    end
    TStmtForm.Return(e) => begin
      _adds?(w.back[0], _roots(w, e)) if e != nil
    end
    TStmtForm.If(cond, yes, no) => begin
      _roots(w, cond)
      _lines_in(w, yes)
      _lines_in(w, no)
    end
    TStmtForm.While(cond, body, _) => begin
      _roots(w, cond)
      _lines_in(w, body)
    end
    TStmtForm.ForRange(_, from, to, _, body) => begin
      _roots(w, from)
      _roots(w, to)
      _lines_in(w, body)
    end
    TStmtForm.Parallel(p) => begin
      _roots(w, w.m.loops[p].from)
      _roots(w, w.m.loops[p].to)
      _lines_in(w, w.m.blocks[w.m.loops[p].turns].body)
    end
    TStmtForm.ForEach(v, _, arr, body) => begin
      r = _roots(w, arr)
      _reaches(w, v, r) if arrays?(w.m, w.m.exprs[arr].ty)
      _lines_in(w, body)
    end
    TStmtForm.ForHash(_, v, hash, body) => begin
      r = _roots(w, hash)
      _reaches(w, v, r) if v >= 0
      _lines_in(w, body)
    end
    TStmtForm.Arena(body) => _lines_in(w, body),
    TStmtForm.Catch(body, _, _, after, _) => begin
      _lines_in(w, body)
      _lines_in(w, after)
    end
    TStmtForm.Finally(body, _, after, _) => begin
      _lines_in(w, body)
      _lines_in(w, after)
    end
    TStmtForm.Break => begin
    end
    TStmtForm.Next => begin
    end
  end
end
