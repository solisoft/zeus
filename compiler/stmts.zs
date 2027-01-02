# Statements.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./state.zs"
import "./walk.zs"
import "./exprs.zs"
import "./places.zs"
import "./absent.zs"
import "./blocks.zs"
import "./choose.zs"
import "./parallel.zs"
import "./methods.zs"
import "./json.zs"
import "./asserts.zs"
import "./notes.zs"

def block(c: Checker, stmts: Int[]) -> Int[]
  open_scope(c)
  let out: Int[] = []
  for s in stmts
    stmt(c, s, out)
  end
  close_scope(c)
  out
end

# The body of a loop. What it learns ends with it.
def loop_body(c: Checker, stmts: Int[]) -> Int[]
  forget(c, stmts)
  c.now[0].loops.push(false)
  before = c.now[0].known
  out = block(c, stmts)
  c.now[0].known = only_in(c.now[0].known, before)
  c.now[0].loops.pop
  out
end

def condition(c: Checker, e: Int) -> Int
  want_bool(c, expr(c, e, BOOL))
end

def want_bool(c: Checker, e: Int) -> Int
  e = present(c, e)
  ty = ty_of(c, e)
  return e if ty == BOOL or ty == WRONG

  message = "a condition is a Bool, and this is #{called(c, ty)}"
  refuse_help(c, "E0202", at_of(c, e), message, "compare it, as in `n != 0` or `xs.length > 0`")
end

def stmt(c: Checker, id: Int, out: Int[])
  at = stmt_at(c, id)
  match c.tree.stmts[id].form
    StmtForm.Let(name, written, e) => begin
      ty = NONE
      ty = ty_written(c, written) if written != nil
      if lookup(c, name.text) >= 0
        help = "drop `let` to assign it, or choose another name"
        err_help(c, "E0207", name_at(name), "`#{name.text}` already exists here", help)
        return
      end
      value = value_of(c, e, ty)
      there = not opt?(c.m.types, ty_of(c, value))
      value = coerce(c, value, ty) if ty >= 0
      out.push(declare_var(c, name.text, name_at(name), value, there))
    end
    StmtForm.Assign(target, op, value) => assign(c, target, op, value, out),
    StmtForm.Value(e) => begin
      t = expr(c, e, NONE)
      unless _runs?(c, e, t)
        help = "assign it, or remove the line"
        if c.now[0].in_test
          help = "say what it must be: `assert_eq(value, …)`"
        elsif c.now[0].ret_ok and c.now[0].ret == VOID
          help = "to return it, declare the function's type: `def name(…) -> Type`"
        end
        err_help(c, "E0208", expr_at(c, e), "this value is never used", help)
      end
      out.push(add_stmt(c, TStmtForm.Value(t)))
    end
    StmtForm.If(e, yes, no) => begin
      cond = condition(c, e)
      ways = branches(c, cond, yes, no)
      out.push(add_stmt(c, TStmtForm.If(cond, ways.yes, ways.no)))
    end
    StmtForm.Match(on, arms) => matching(c, on, arms, at, out),
    StmtForm.Group(body) => begin
      for s in block(c, body)
        out.push(s)
      end
    end
    StmtForm.While(e, body) => begin
      # The condition is read again after each turn.
      forget(c, [id])
      cond = condition(c, e)
      shown = facts(c, cond)
      c.now[0].loops.push(false)
      before = c.now[0].known
      c.now[0].known = with_all(before, shown.yes)
      turns = block(c, body)
      c.now[0].known = only_in(c.now[0].known, before)
      breaks = c.now[0].loops.pop
      c.now[0].known = with_all(c.now[0].known, shown.no) unless breaks
      out.push(add_stmt(c, TStmtForm.While(cond, turns, breaks)))
    end
    StmtForm.ForRange(by, name, a, b, inclusive, body) => begin
      from = typed(c, a, INT)
      to = typed(c, b, INT)
      if by != By.One
        header = Span.new(at.start, [at_of(c, to).stop, at.start].max)
        parallel_loop(c, by, name, from, to, inclusive, body, header, out)
        return
      end
      open_scope(c)
      v = bind(c, name.text, name_at(name), INT, nowhere(), SetBy.Loop)
      turns = loop_body(c, body)
      close_scope(c)
      out.push(add_stmt(c, TStmtForm.ForRange(v, from, to, inclusive, turns)))
    end
    StmtForm.ForEach(name, iter, body) => begin
      over = present(c, expr(c, iter, NONE))
      ty = ty_of(c, over)
      unless array_ty?(c.m.types, ty) or hash_ty?(c.m.types, ty) or ty == STR or ty == WRONG
        message = "`for` goes over a range, an array, a hash or a String, and this is #{called(c, ty)}"
        d = mistake("E0202", expr_at(c, iter).start, expr_at(c, iter).stop, message)
        c.diags.push(say_json(c, helped(d, "a range is written `0...n`"), ty))
      end
      out.push(each(c, over, [name], false, body))
    end
    StmtForm.Each(name, iter, indexed, vars, body) => begin
      _each_block(c, iter, indexed, name_at(name), vars, body, at, out)
    end
    StmtForm.Arena(body) => begin
      c.now[0].level += 1
      inside = block(c, body)
      c.now[0].level -= 1
      out.push(add_stmt(c, TStmtForm.Arena(inside)))
    end
    StmtForm.Try(_, _, _) => out.push(attempt(c, id)),
    StmtForm.Return(e) => _return(c, e, at, out),
    StmtForm.Give(e) => give(c, e, out),
    StmtForm.Break => _leave_loop(c, at, true, out),
    StmtForm.Next => _leave_loop(c, at, false, out),
  end
end

# Does this expression do something by itself?
def _runs?(c: Checker, e: Int, t: Int) -> Bool
  match form_of(c, t)
    TForm.Call(_, _) => return true,
    TForm.CallBlock(_, _) => return true,
    TForm.Builtin(_, _) => return true,
    TForm.Error => return true,
    _ => begin
    end
  end
  match c.tree.exprs[e].form
    ExprForm.Call(name, _) => return true if assert?(name.text),
    _ => begin
    end
  end
  changes_something?(c, t) or own?(c, expr_at(c, e))
end

def _each_block(
  c: Checker,
  iter: Int,
  indexed: Bool,
  name_at: Span,
  vars: Name[],
  body: Int[],
  at: Span,
  out: Int[]
)
  over = present(c, expr(c, iter, NONE))
  ty = ty_of(c, over)
  name = "each"
  name = "each_with_index" if indexed
  note_method(c, ty, name_at, name)
  what = ""
  shape = ""
  n = 1
  if array_ty?(c.m.types, ty) and indexed
    what = "an array"
    shape = "`|x, i|`"
    n = 2
  elsif array_ty?(c.m.types, ty)
    what = "an array"
    shape = "`|x|`"
  elsif hash_ty?(c.m.types, ty) and not indexed
    what = "a hash"
    shape = "`|key, value|`"
    n = 2
  elsif ty != WRONG
    who = "arrays and hashes have it"
    who = "arrays have it" if indexed
    err_help(c, "E0204", expr_at(c, iter), "#{called(c, ty)} has no method `#{name}`", who)
  end
  if not what.empty? and vars.length != n
    place = at
    place = name_at(vars[0]) unless vars.empty?
    message = "the block of `#{name}` takes #{n} variable#{ends_s(n)} for #{what}"
    err_help(c, "E0203", place, message, "write it as #{shape}")
  end
  no_return(c, body)
  only_first_items(c, each(c, over, vars, indexed, body), out)
end

# A loop over an array, over the keys of a hash and maybe their values, or over
# the characters of a text.
def each(c: Checker, over: Int, vars: Name[], indexed: Bool, body: Int[]) -> Int
  open_scope(c)
  ty = ty_of(c, over)
  let types: Int[] = [WRONG, WRONG]
  if array_ty?(c.m.types, ty)
    types[0] = item_of(c, ty)
    types[1] = INT if indexed
  elsif hash_ty?(c.m.types, ty)
    types[0] = key_ty(c.m.types, ty)
    types[1] = value_ty(c.m.types, ty)
  elsif ty == STR
    types[0] = STR
  end
  let bound: Int[] = []
  for i in 0...vars.length
    of = WRONG
    of = types[i] if i < 2
    bound.push(bind(c, vars[i].text, name_at(vars[i]), of, reg_of(c, over), SetBy.Loop))
  end
  turns = loop_body(c, body)
  close_scope(c)
  first = 0
  second = -1
  first = bound[0] unless bound.empty?
  second = bound[1] if bound.length > 1
  return add_stmt(c, TStmtForm.ForHash(first, second, over, turns)) if hash_ty?(c.m.types, ty)

  add_stmt(c, TStmtForm.ForEach(first, second, over, turns))
end

def _return(c: Checker, e: Int?, at: Span, out: Int[])
  if not c.now[0].ret_ok
    err(c, "E0206", at, "`return` is only for functions")
    return
  end
  ret = c.now[0].ret
  let value: Int? = nil
  if e == nil
    err(c, "E0202", at, "this function returns #{called(c, ret)}") if ret != VOID and ret != WRONG
  elsif ret == VOID
    expr(c, e, NONE)
    err_help(
      c,
      "E0202",
      expr_at(c, e),
      "this function has no return type",
      "declare it: `def name(…) -> Type`"
    )
  else
    t = typed(c, e, ret)
    if reg_of(c, t).hi > 1
      help = "build what you return outside the `arena` block, and keep only the scratch work inside"
      message = "this value is freed when its `arena` ends, before the caller gets it"
      err_help(c, "E0301", expr_at(c, e), message, help)
    end
    value = t
  end
  out.push(add_stmt(c, TStmtForm.Return(pack(c, value, at))))
end

def _leave_loop(c: Checker, at: Span, stop: Bool, out: Int[])
  loops = c.now[0].loops
  if loops.empty?
    word = "next"
    word = "break" if stop
    d = mistake("E0206", at.start, at.stop, "`#{word}` is only for loops")
    gives = match c.now[0].give
      Give.Var(_, _, _) => true,
      Give.Caller(_, _, _) => true,
      _ => false,
    end
    d = helped(d, "this block gives a value each time it runs: use `if` and `else`, or a loop") if gives
    c.diags.push(d)
  elsif stop
    loops[loops.length - 1] = true
  end
  if stop
    out.push(add_stmt(c, TStmtForm.Break))
  else
    out.push(add_stmt(c, TStmtForm.Next))
  end
end

# ---- `try` ------------------------------------------------------------------

def attempt(c: Checker, id: Int) -> Int
  let body: Int[] = []
  let handler: Catch? = nil
  let last: Int[]? = nil
  match c.tree.stmts[id].form
    StmtForm.Try(b, h, l) => begin
      body = b
      handler = h
      last = l
    end
    _ => begin
    end
  end
  at = stmt_at(c, id)
  return _caught(c, body, handler, at) if last == nil

  for s in last
    way = leaves_by(c.tree, s, ["break", "next"])
    if way != nil
      message = "`#{way.text}` cannot leave a `finally`: the error that brought here would be lost"
      err_help(c, "E0206", name_at(way), message, "put it after the `end` of the `try`")
      break
    end
  end
  # It also runs after an error, so what the lines above assign may be assigned,
  # or not.
  before = c.now[0].known
  forget(c, body)
  forget(c, handler.body) if handler != nil
  failed = c.now[0].known
  c.now[0].known = before
  first = c.vars.length
  let inside: Int[] = []
  if handler == nil
    inside = block(c, body)
  else
    inside = [_caught(c, body, handler, at)]
  end
  own = _only_there(c, first)
  done = c.now[0].known
  c.now[0].known = failed
  end_ = block(c, last)
  c.now[0].known = done
  forget(c, last)
  add_stmt(c, TStmtForm.Finally(inside, own, end_, at))
end

# The `try` without its `finally`.
def _caught(c: Checker, body: Int[], handler: Catch?, at: Span) -> Int
  return add_stmt(c, TStmtForm.Arena([])) if handler == nil

  before = c.now[0].known
  forget(c, body)
  failed = c.now[0].known
  c.now[0].known = before
  first = c.vars.length
  inside = block(c, body)
  own = _only_there(c, first)
  done = c.now[0].known
  c.now[0].known = failed
  open_scope(c)
  error = -1
  name = handler.name
  if name != nil
    error = bind(c, name.text, name_at(name), STR, fresh(c), SetBy.Program)
    c.now[0].effects.allocates = true
  end
  let lines: Int[] = []
  # `save(x) rescue nil`, when nothing wants a value.
  lines = block(c, handler.body) unless _only_nil?(c, handler.body)
  close_scope(c)
  either(c, inside, done, lines)
  add_stmt(c, TStmtForm.Catch(inside, own, error, lines, at))
end

def _only_nil?(c: Checker, body: Int[]) -> Bool
  return false if body.length != 1

  match c.tree.stmts[body[0]].form
    StmtForm.Value(e) => c.tree.exprs[e].form == ExprForm.Nil,
    _ => false,
  end
end

# The variables made since `first` that nothing else uses.
def _only_there(c: Checker, first: Int) -> Int[]
  # The variable that gets the value of the `try` can be made inside.
  given = match c.now[0].give
    Give.Var(v, _, _) => v,
    Give.Choice(v, _) => v,
    _ => -1,
  end
  let out: Int[] = []
  for v in first...c.vars.length
    out.push(v) if v != given
  end
  out
end
