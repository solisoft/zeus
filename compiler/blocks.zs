# Blocks. The one of `map` or `filter` is copied in the loop that the method
# stands for. The one of a function of the program stays a block, which the
# function calls.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./state.zs"
import "./walk.zs"
import "./exprs.zs"
import "./places.zs"
import "./absent.zs"
import "./stmts.zs"
import "./generics.zs"
import "./notes.zs"

const STRAY = "nothing takes a block here"

# The methods of an array that take a block and give a value.
def block_method?(name: String) -> Bool
  "map filter select reduce sort_by any? all? find".split(" ").includes?(name)
end

# The type of a parameter, which alone can be a block.
def param_ty(c: Checker, id: Int) -> Int
  match c.tree.types[id].form
    TypeForm.Fn(params, ret) => begin
      at = type_at(c, id)
      note_type(c, "Fn", Span.new(at.start, at.start + 2))
      takes = params.map { |t| ty_written(c, t) }
      gives = VOID
      if void_form?(c.tree, ret)
        note_type(c, "Void", type_at(c, ret))
      else
        gives = ty_written(c, ret)
      end
      fn_ty(c.m.types, takes, gives)
    end
    _ => ty_written(c, id),
  end
end

# ---- where statements go ----------------------------------------------------

# The same statements, whose last expression is the value of a block, in each
# way.
def ending(t: Tree, body: Int[]) -> Int[]
  _with_last(t, body, true)
end

# The same for a function, which returns it.
def returning(t: Tree, body: Int[]) -> Int[]
  _with_last(t, body, false)
end

def _with_last(t: Tree, body: Int[], gives: Bool) -> Int[]
  return body if body.empty?

  out = body.slice(0, body.length - 1)
  out.push(_ended(t, body[body.length - 1], gives))
  out
end

def _ended(t: Tree, id: Int, gives: Bool) -> Int
  s = t.stmts[id]
  form = match s.form
    StmtForm.Value(e) => begin
      return id if _diverges?(t, e)

      if gives
        StmtForm.Give(e)
      else
        StmtForm.Return(e)
      end
    end
    StmtForm.If(cond, yes, no) => StmtForm.If(cond, _with_last(t, yes, gives), _with_last(t, no, gives)),
    StmtForm.Match(on, arms) => begin
      StmtForm.Match(on, arms.map { |a| Arm.new(a.pats, a.guard, _with_last(t, a.body, gives)) })
    end
    StmtForm.Arena(body) => StmtForm.Arena(_with_last(t, body, gives)),
    StmtForm.Group(body) => StmtForm.Group(_with_last(t, body, gives)),
    StmtForm.Try(body, caught, last) => begin
      let other: Catch? = nil
      other = Catch.new(caught.name, _with_last(t, caught.body, gives)) if caught != nil
      StmtForm.Try(_with_last(t, body, gives), other, last)
    end
    _ => return id,
  end
  t.stmts.push(Stmt.new(form, s.start, s.stop))
  t.stmts.length - 1
end

def _diverges?(t: Tree, e: Int) -> Bool
  match t.exprs[e].form
    ExprForm.Call(name, _) => name.text == "throw" or name.text == "exit",
    _ => false,
  end
end

# Does every way through these statements meet one that is a `last`?
def always?(m: Module, body: Int[], last: Fn(TStmtForm) -> Bool) -> Bool
  for s in body
    form = m.stmts[s]
    return true if last(form)

    sure = match form
      TStmtForm.Value(e) => begin
        match m.exprs[e].form
          TForm.Builtin(op, _) => op == Builtin.Panic,
          _ => false,
        end
      end
      TStmtForm.If(_, yes, no) => always?(m, yes, last) and always?(m, no, last),
      TStmtForm.Arena(inside) => always?(m, inside, last),
      TStmtForm.Catch(inside, _, _, after, _) => always?(m, inside, last) and always?(m, after, last),
      TStmtForm.Finally(inside, _, after, _) => always?(m, inside, last) or always?(m, after, last),
      TStmtForm.While(cond, _, breaks) => not breaks and m.exprs[cond].form == TForm.Bool(true),
      _ => false,
    end
    return true if sure
  end
  false
end

def return_form?(form: TStmtForm) -> Bool
  match form
    TStmtForm.Return(_) => true,
    _ => false,
  end
end

def returns?(c: Checker, body: Int[]) -> Bool
  always?(c.m, body) { |s| return_form?(s) }
end

# Do these statements always go somewhere else than to the next one?
def leaves?(c: Checker, body: Int[]) -> Bool
  always?(c.m, body) { |s| return_form?(s) or s == TStmtForm.Break or s == TStmtForm.Next }
end

def sets?(form: TStmtForm, v: Int) -> Bool
  match form
    TStmtForm.Set(var, _, _) => var == v,
    _ => false,
  end
end

# The first `return` of these statements, in the blocks inside them too.
def _find_return(t: Tree, body: Int[]) -> Int
  for s in body
    found = match t.stmts[s].form
      StmtForm.Return(_) => s,
      _ => -1,
    end
    found = _find_return(t, choices(t, s)) if found < 0
    if found < 0
      for b in stmt_bodies(t.stmts[s].form)
        found = _find_return(t, b) if found < 0
      end
    end
    return found if found >= 0
  end
  -1
end

def no_return(c: Checker, body: Int[])
  s = _find_return(c.tree, body)
  return if s < 0

  message = "`return` in a block leaves only the block in Soli, so Zeus refuses it"
  help = "use a `for` loop to leave the function from inside"
  err_help(c, "E0206", stmt_at(c, s), message, help)
end

# ---- what is given as a block -----------------------------------------------

# The variables and the statements of a block.
struct Lines
  vars: Name[]
  body: Int[]
end

# Those of a block with `n` variables. The name of a function, or of a parameter
# that holds a block, stands for a call to it.
def _lines_of(c: Checker, what: String, e: Int, n: Int) -> Lines?
  at = expr_at(c, e)
  match c.tree.exprs[e].form
    ExprForm.Block(vars, body) => begin
      if vars.length != n
        err(
          c,
          "E0203",
          at,
          "the block of `#{what}` takes #{n} variable#{ends_s(n)}, and this one has #{vars.length}"
        )
        return nil
      end
      no_return(c, body)
      return Lines.new(vars, body)
    end
    ExprForm.Name(name) => begin
      if _callable?(c, name, at)
        # No name in a program has a space.
        let vars: Name[] = []
        let args: Int[] = []
        t = c.tree
        for i in 0...n
          vars.push(Name.new("#{i} ", at.start, at.stop))
          t.exprs.push(Expr.new(ExprForm.Name("#{i} "), at.start, at.stop))
          args.push(t.exprs.length - 1)
        end
        call = ExprForm.Call(Name.new(name, at.start, at.stop), args)
        t.exprs.push(Expr.new(call, at.start, at.stop))
        t.stmts.push(Stmt.new(StmtForm.Value(t.exprs.length - 1), at.start, at.stop))
        return Lines.new(vars, [t.stmts.length - 1])
      end
      if lookup(c, name) < 0 and not builtin?(name)
        no_function(c, name, at)
        return nil
      end
    end
    _ => begin
    end
  end
  vars = case n
  when 0 then ""
  when 1 then "x"
  when 2 then "a, b"
  when 3 then "a, b, c"
  else "…"
  end
  message = "`#{what}` takes a block with #{n} variable#{ends_s(n)}"
  err_help(c, "E0203", at, message, "write it as `{ |#{vars}| … }`")
  nil
end

# Forgets that a block has no place in a call, if the call has an error that says
# it better.
def block_too(c: Checker, before: Int)
  return if c.diags.length <= before + 1

  for i in before...c.diags.length
    if c.diags[i].message == STRAY
      for k in i...c.diags.length - 1
        c.diags[k] = c.diags[k + 1]
      end
      c.diags.pop
      return
    end
  end
end

def _callable?(c: Checker, name: String, from: Span) -> Bool
  v = lookup(c, name)
  return fn_ty?(c.m.types, c.vars[v].ty) if v >= 0

  sig_named(c, name, from) >= 0
end

# ---- blocks copied in place -------------------------------------------------

# `each` goes through the items that are there when it starts, unlike `for`,
# which also meets the ones that its body adds.
def only_first_items(c: Checker, each: Int, out: Int[])
  match c.m.stmts[each]
    TStmtForm.ForEach(v, index, arr, body) => begin
      if _resizes?(c, body)
        at = at_of(c, arr)
        items = hold(c, arr, out)
        len = hold(c, length_of(c, items, at), out)
        i = index
        i = new_var(c, "", INT, nowhere(), SetBy.Loop) if i < 0
        turns = [_stop_after(c, i, len, at)] + body
        out.push(add_stmt(c, TStmtForm.ForEach(v, i, items, turns)))
        return
      end
    end
    _ => begin
    end
  end
  out.push(each)
end

def _stop_after(c: Checker, index: Int, len: Int, at: Span) -> Int
  cond = plain(c, TForm.Bin(BinOp.Ge, read(c, index, at), len), BOOL, at)
  add_stmt(c, TStmtForm.If(cond, [add_stmt(c, TStmtForm.Break)], []))
end

# Can these statements change the length of an array that is not theirs?
def _resizes?(c: Checker, body: Int[]) -> Bool
  let found: Bool[] = [false]
  walk(c.m, body) do |n|
    match n
      Node.Expr(e) => begin
        match c.m.exprs[e].form
          TForm.Call(_, _) => found[0] = true,
          TForm.CallBlock(_, _) => found[0] = true,
          TForm.Builtin(op, _) => begin
            case op
            when Builtin.Push, Builtin.PushCopy, Builtin.Append, Builtin.Pop, Builtin.SetLen
              found[0] = true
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
  found[0]
end

# The statement that gives the value of a block.
def give(c: Checker, e: Int, out: Int[])
  to = c.now[0].give
  c.now[0].give = Give.Away
  level = c.now[0].level
  want = NONE
  v = -1
  choice = false
  caller = false
  match to
    Give.Away => return,
    Give.Nobody => begin
      out.push(add_stmt(c, TStmtForm.Value(expr(c, e, NONE))))
      c.now[0].give = to
      return
    end
    Give.Var(var, wanted, deep) => begin
      v = var
      want = wanted
      level = deep
    end
    Give.Choice(var, wanted) => begin
      v = var
      want = wanted
      choice = true
    end
    Give.Caller(ret, deep, _) => begin
      want = ret
      level = deep
      caller = true
    end
  end
  want = c.vars[v].ty if v >= 0
  # A block inside this expression has its own.
  value = -1
  if want >= 0
    value = typed(c, e, want)
  else
    value = value_of(c, e, NONE)
  end
  reg = reg_of(c, value)
  if reg.hi > level
    message = "this value is freed when its `arena` ends, before the block gives it"
    help = "build what the block gives outside the `arena`"
    err_help(c, "E0301", expr_at(c, e), message, help)
  end
  if caller
    match to
      Give.Caller(ret, deep, all) => begin
        gives = ret
        gives = ty_of(c, value) if ret < 0
        c.now[0].give = Give.Caller(gives, deep, join_regions(all, reg))
      end
      _ => begin
      end
    end
    out.push(add_stmt(c, TStmtForm.Return(value)))
    return
  end
  reg = Region.new(reg.lo, level) unless choice
  v = new_var(c, "", ty_of(c, value), reg, SetBy.Program) if v < 0
  c.vars[v].reg = join_regions(c.vars[v].reg, reg)
  out.push(set_var(c, v, value))
  if choice
    c.now[0].give = Give.Choice(v, want_of(to))
  else
    c.now[0].give = Give.Var(v, want_of(to), level)
  end
end

def want_of(to: Give) -> Int
  match to
    Give.Var(_, want, _) => want,
    Give.Choice(_, want) => want,
    Give.Caller(ret, _, _) => ret,
    _ => NONE,
  end
end

# The statements of a block, and what it gives each time.
struct Inline
  run: Int[]
  gave: Int
end

# Checks the lines of a block, where nothing outside it is known yet.
def _block_lines(c: Checker, body: Int[], to: Give) -> Int[]
  outer = c.now[0].loops
  c.now[0].give = to
  c.now[0].loops = []
  forget(c, body)
  before = c.now[0].known
  out = block(c, body)
  c.now[0].known = only_in(c.now[0].known, before)
  c.now[0].loops = outer
  out
end

def _inline(c: Checker, lines: Int[], want: Int, at: Span) -> Inline?
  body = ending(c.tree, lines)
  outer = c.now[0].give
  before = c.diags.length
  out = _block_lines(c, body, Give.Var(-1, want, c.now[0].level))
  v = match c.now[0].give
    Give.Var(var, _, _) => var,
    _ => -1,
  end
  c.now[0].give = outer
  return Inline.new(out, read(c, v, at)) if v >= 0 and always?(c.m, out) { |s| sets?(s, v) }

  _no_value(c, at) if c.diags.length == before
  nil
end

def _no_value(c: Checker, at: Span)
  help = "every path must end with one: an `if` needs an `else`, or put the value after it"
  err_help(c, "E0205", at, "this block can end without a value", help)
end

# `xs.map { |x| … }` and the others: the loop they stand for.
def array_block(
  c: Checker,
  r: Int,
  name: String,
  name_at: Span,
  args: Arg[],
  hint: Int,
  at: Span
) -> Int
  folds = name == "reduce"
  elem = item_of(c, ty_of(c, r))
  wanted = 1
  wanted = 2 if folds
  if args.length != wanted or folds and _block_expr?(c, args[1].value)
    shape = "xs.#{name} { |x| … }"
    shape = "xs.reduce(fn(sum, x) sum + x, 0)" if folds
    what = "a block"
    what = "a block and the value to start from" if folds
    err_help(c, "E0203", name_at, "`#{name}` takes #{what}", "write it as `#{shape}`")
    return bad(c, at)
  end
  lines = _lines_of(c, name, args[0].value, wanted)
  return bad(c, at) if lines == nil

  let out: Int[] = []
  src = hold(c, r, out)
  src_at = at_of(c, src)
  len = hold(c, length_of(c, src, src_at), out)
  open_scope(c)
  index = new_var(c, "", INT, nowhere(), SetBy.Loop)
  # What `reduce` has so far.
  sum = -1
  if folds
    start = value_of(c, args[1].value, hint)
    whole = match form_of(c, start)
      TForm.Int(_) => elem == FLOAT or elem == FLOAT32,
      _ => false,
    end
    start = coerce(c, start, elem) if whole
    reg = Region.new(reg_of(c, start).lo, c.now[0].level)
    first = lines.vars[0]
    sum = bind(c, first.text, Span.new(first.start, first.stop), ty_of(c, start), reg, SetBy.Program)
    out.push(set_var(c, sum, start))
  end
  own = lines.vars[wanted - 1]
  v = bind(c, own.text, Span.new(own.start, own.stop), elem, reg_of(c, src), SetBy.Loop)
  want = BOOL
  case name
  when "map" then want = item_of(c, hint)
  when "sort_by" then want = NONE
  when "reduce" then want = c.vars[sum].ty
  end
  inline = _inline(c, lines.body, want, expr_at(c, args[0].value))
  close_scope(c)
  return bad(c, at) if inline == nil
  return bad(c, at) if ty_of(c, inline.gave) == WRONG

  # The array can change size under the loop only if the block calls something.
  # It then stops at the items that were there.
  run = inline.run.slice(0)
  gave = inline.gave
  count = read(c, index, at)
  resized = _resizes?(c, run)
  run = [_stop_after(c, index, len, at)] + run if resized
  item = read(c, v, src_at)
  result = -1
  case name
  when "map", "sort_by"
    c.now[0].effects.allocates = true
    gave_ty = ty_of(c, gave)
    if name == "sort_by" and not ordered?(gave_ty)
      message = "`sort_by` compares what its block gives, and #{called(c, gave_ty)} has no order"
      return refuse_at_help(
        c,
        "E0202",
        expr_at(c, args[0].value),
        message,
        "give a number or a String",
        at
      )
    end
    reg = join_regions(fresh(c), reg_of(c, gave))
    made = mk(c, TForm.ArrayRoom(len), array_ty(c.m.types, gave_ty), reg, at)
    made = hold(c, made, out)
    run.push(add_stmt(c, TStmtForm.Store(made, count, [], gave, true)))
    out.push(add_stmt(c, TStmtForm.ForEach(v, index, src, run)))
    if resized
      cut = plain(c, TForm.Builtin(Builtin.SetLen, [made, count]), VOID, at)
      out.push(add_stmt(c, TStmtForm.Value(cut)))
    end
    result = made
    if name == "sort_by"
      reg = join_regions(fresh(c), reg_of(c, src))
      result = mk(c, TForm.Builtin(Builtin.SortBy, [src, made]), ty_of(c, src), reg, at)
    end
  when "filter", "select"
    c.now[0].effects.allocates = true
    reg = join_regions(fresh(c), reg_of(c, item))
    made = mk(c, TForm.Array([]), array_ty(c.m.types, elem), reg, at)
    made = hold(c, made, out)
    push = plain(c, TForm.Builtin(Builtin.Push, [made, item]), VOID, at)
    run.push(add_stmt(c, TStmtForm.If(gave, [add_stmt(c, TStmtForm.Value(push))], [])))
    out.push(add_stmt(c, TStmtForm.ForEach(v, index, src, run)))
    result = made
  when "reduce"
    fits_var(c, sum, gave)
    run.push(set_var(c, sum, gave))
    out.push(add_stmt(c, TStmtForm.ForEach(v, index, src, run)))
    result = read(c, sum, at)
  when "count"
    start = int_value(c, 0, at)
    total = new_var(c, "", INT, nowhere(), SetBy.Program)
    out.push(set_var(c, total, start))
    n = read(c, total, at)
    more = plain(c, TForm.Bin(BinOp.Add, n, int_value(c, 1, at)), INT, at)
    run.push(add_stmt(c, TStmtForm.If(gave, [set_var(c, total, more)], [])))
    out.push(add_stmt(c, TStmtForm.ForEach(v, index, src, run)))
    result = read(c, total, at)
  when "find"
    nothing = nil_of(c, elem, at)
    answer = new_var(c, "", ty_of(c, nothing), reg_of(c, item), SetBy.Loop)
    out.push(set_var(c, answer, nothing))
    then_ = [set_var(c, answer, some(c, item)), add_stmt(c, TStmtForm.Break)]
    run.push(add_stmt(c, TStmtForm.If(gave, then_, [])))
    out.push(add_stmt(c, TStmtForm.ForEach(v, index, src, run)))
    result = read(c, answer, at)
  else
    # The first item that decides ends the loop.
    all = name == "all?"
    answer = new_var(c, "", BOOL, nowhere(), SetBy.Loop)
    out.push(set_var(c, answer, bool_value(c, all, at)))
    result = read(c, answer, at)
    cond = gave
    cond = negation(c, gave, at) if all
    value = bool_value(c, not all, at)
    then_ = [set_var(c, answer, value), add_stmt(c, TStmtForm.Break)]
    run.push(add_stmt(c, TStmtForm.If(cond, then_, [])))
    out.push(add_stmt(c, TStmtForm.ForEach(v, index, src, run)))
  end
  mk(c, TForm.Do(out, result), ty_of(c, result), reg_of(c, result), at)
end

def _block_expr?(c: Checker, e: Int) -> Bool
  match c.tree.exprs[e].form
    ExprForm.Block(_, _) => true,
    _ => false,
  end
end

# The same as `refuse_at`, with what to do.
def refuse_at_help(c: Checker, code: String, at: Span, message: String, help: String, whole: Span) -> Int
  err_help(c, code, at, message, help)
  bad(c, whole)
end

# ---- blocks for the functions of the program --------------------------------

# Calls the block that the parameter `v` holds.
def call_block(c: Checker, name: String, v: Int, params: Int[], ret: Int, args: Int[], at: Span) -> Int
  return bad(c, at) unless count?(c, "`#{name}`", params.length, args.length, at)

  let out: Int[] = []
  for i in 0...args.length
    value = typed(c, args[i], params[i])
    if reg_of(c, value).hi > 1
      message = "this value is freed when its `arena` ends, and the block may keep it"
      err_help(c, "E0301", expr_at(c, args[i]), message, "create it outside the `arena`")
    end
    out.push(value)
  end
  # What a block gives belongs to the caller, like a parameter.
  mk(c, TForm.CallBlock(read(c, v, at), out), ret, Region.new(0, 1), at)
end

# A block that is given, and what it gives back can reach.
struct Made
  block: Int
  gave: Region
end

# The block given to a function. `reg` is what the function can reach, and so what
# it can give to the block. `gives` is NONE while nobody knows it.
def closure(c: Checker, name: String, e: Int, takes: Int[], gives: Int, reg: Region) -> Made
  at = expr_at(c, e)
  match c.tree.exprs[e].form
    ExprForm.Name(n) => begin
      v = lookup(c, n)
      if v >= 0
        match c.m.types.forms[c.vars[v].ty]
          TyForm.Fn(own, own_gives) => begin
            if own == takes and (gives < 0 or gives == own_gives)
              # The caller of this function may keep what its block receives.
              if reg.hi > 1 and takes.any? { |t| refs?(c, t) }
                message = "`#{name}` may give `#{n}` a value that is freed when this `arena` ends"
                err_help(c, "E0301", at, message, "call `#{name}` outside the `arena`")
              end
              return Made.new(read(c, v, at), cut_region(c, own_gives, Region.new(0, 1)))
            end
          end
          _ => begin
          end
        end
      end
    end
    _ => begin
    end
  end
  lines = _lines_of(c, name, e, takes.length)
  return Made.new(bad(c, at), nowhere()) if lines == nil

  first = c.vars.length
  open_scope(c)
  let vars: Int[] = []
  for i in 0...takes.length
    own = lines.vars[i]
    place = Span.new(own.start, own.stop)
    vars.push(bind(c, own.text, place, takes[i], cut_region(c, takes[i], reg), SetBy.Caller))
  end
  silent = gives == VOID
  let body: Int[] = lines.body
  body = ending(c.tree, body) unless silent
  outer = c.now[0].give
  before = c.diags.length
  run = _block_lines(c, body, Give.Caller(gives, c.now[0].level, nowhere()))
  given = nowhere()
  match c.now[0].give
    Give.Caller(ret, _, all) => begin
      gives = ret
      given = all
    end
    _ => gives = WRONG,
  end
  gives = WRONG if gives < 0
  c.now[0].give = outer
  close_scope(c)
  _no_value(c, at) if not silent and not returns?(c, run) and c.diags.length == before
  c.m.blocks.push(TBlock.new(vars, first, c.vars.length, run, gives))
  ty = fn_ty(c.m.types, takes, gives)
  Made.new(plain(c, TForm.Block(c.m.blocks.length - 1), ty, at), given)
end
