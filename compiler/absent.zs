# Values that may be absent. An `Int?` is an `Int` or `nil`, and only a test gives
# the `Int`: the checker follows which variables a test, or an assignment, has
# shown to hold a value.
#
# In the typed tree a `T?` is a struct of two fields: whether it is there, and the
# value.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./state.zs"
import "./walk.zs"
import "./exprs.zs"
import "./stmts.zs"
import "./json.zs"
import "./choose.zs"
import "./kept.zs"
import "./blocks.zs"

# ---- making and opening -----------------------------------------------------

def nil_of(c: Checker, of: Int, at: Span) -> Int
  there = bool_value(c, false, at)
  plain(c, TForm.Struct([Filled.new(0, there)]), opt_ty(c.m.types, of), at)
end

def some(c: Checker, e: Int) -> Int
  ty = ty_of(c, e)
  return e if opt?(c.m.types, ty)

  at = at_of(c, e)
  there = bool_value(c, true, at)
  fields = [Filled.new(0, there), Filled.new(1, e)]
  mk(c, TForm.Struct(fields), opt_ty(c.m.types, ty), reg_of(c, e), at)
end

def is_there(c: Checker, e: Int, at: Span) -> Int
  plain(c, TForm.Field(e, 0), BOOL, at)
end

def inner(c: Checker, e: Int) -> Int
  of = inner_ty(c.m.types, ty_of(c, e))
  return e if of < 0

  mk(c, TForm.Field(e, 1), of, reg_of(c, e), at_of(c, e))
end

# `nil` where `want` is expected.
def nil_for(c: Checker, want: Int, at: Span) -> Int
  if want < 0
    help = as_declared(c, "write it as `let x: Int? = nil`, with the type it can hold")
    return refuse_help(c, "E0212", at, "nil needs a type", help)
  end
  of = inner_ty(c.m.types, want)
  return nil_of(c, of, at) if of >= 0
  return bad(c, at) if want == WRONG

  name = called(c, want)
  help = "a type that accepts nil is written `#{name}?`"
  refuse_help(c, "E0215", at, "#{name} is needed here, and nil is not one", help)
end

# Refuses a value that may be nil where one is used.
def present(c: Checker, e: Int) -> Int
  return e unless opt?(c.m.types, ty_of(c, e))

  at = at_of(c, e)
  text = text_at(c, at)
  named = match form_of(c, e)
    TForm.Var(v) => c.vars[v].name == text,
    _ => false,
  end
  message = "this value may be nil"
  message = "`#{text}` may be nil here" if text.bytesize < 40 and not text.includes?("\n")
  help = "give it a name and test it: `x = …`, then `if x != nil`. Or say what replaces nil: `(… ?? 0)`"
  help = "test it first, as in `if #{text} != nil`, or say what replaces nil: `(#{text} ?? …)`" if named
  refuse_help(c, "E0215", at, message, help)
end

# The value with the possible nil that a test already excluded.
def _whole(c: Checker, e: Int) -> Int
  match c.tree.exprs[e].form
    ExprForm.Name(n) => begin
      v = lookup(c, n)
      return read(c, v, expr_at(c, e)) if v >= 0
    end
    _ => begin
    end
  end
  value_of(c, e, NONE)
end

# ---- tests ------------------------------------------------------------------

# `x == nil`, or `x != nil`.
def nil_test(c: Checker, e: Int, equal: Bool, at: Span) -> Int
  x = _whole(c, e)
  ty = ty_of(c, x)
  return bad(c, at) if ty == WRONG

  unless opt?(c.m.types, ty)
    message = "this is always #{not equal}: #{called(c, ty)} is never nil"
    return refuse_help(c, "E0215", at, message, "remove the test, or declare a type that accepts nil")
  end
  there = is_there(c, x, at)
  return negation(c, there, at) if equal

  there
end

def _flag(c: Checker, e: Int, at: Span) -> Int
  return is_there(c, e, at) if opt?(c.m.types, ty_of(c, e))

  bool_value(c, true, at)
end

# `==` or `!=` when a side may be nil: nil is equal to nil only.
def same_or_nil(c: Checker, op: BinOp, l: Int, r: Int, at: Span) -> Int
  let out: Int[] = []
  l = hold(c, l, out)
  r = hold(c, r, out)
  a = _flag(c, l, at)
  b = _flag(c, r, at)
  values = bin(c, BinOp.Eq, inner(c, l), inner(c, r), at)
  return values if ty_of(c, values) == WRONG

  none = plain(c, TForm.And(negation(c, a, at), negation(c, b, at)), BOOL, at)
  both = plain(c, TForm.And(a, b), BOOL, at)
  equal = plain(c, TForm.And(both, values), BOOL, at)
  answer = plain(c, TForm.Or(none, equal), BOOL, at)
  answer = negation(c, answer, at) if op == BinOp.Ne
  plain(c, TForm.Do(out, answer), BOOL, at)
end

# `a ?? b`
def or_else(c: Checker, a: Int, b: Int, want: Int, at: Span) -> Int
  reads = match c.tree.exprs[a].form
    ExprForm.Method(recv, _, _) => json?(c, recv),
    _ => false,
  end
  first = -1
  if reads and want >= 0 and want != WRONG
    # What it reads can be `null`, as a value was expected after it.
    first = expr(c, a, opt_ty(c.m.types, want))
  else
    first = _whole(c, a)
  end
  ty = ty_of(c, first)
  of = inner_ty(c.m.types, ty)
  throws = _thrown(c, b)
  if of < 0
    if ty != WRONG
      help = "remove it, and what follows"
      if _loose?(c.tree.exprs[a].form)
        help = "`??` goes last: `n + x ?? 0` is `(n + x) ?? 0`. Write `n + (x ?? 0)`"
      end
      err_help(c, "E0215", expr_at(c, a), "`??` replaces nil, and #{called(c, ty)} is never nil", help)
    end
    if throws >= 0
      block(c, [throws])
    else
      value_of(c, b, want)
    end
    return bad(c, at)
  end
  before = c.now[0].known
  want = of unless want >= 0 and opt?(c.m.types, want)
  let out: Int[] = []
  if throws >= 0
    els = block(c, [throws])
    c.now[0].known = before
    first = hold(c, first, out)
    cond = is_there(c, first, at)
    out.push(add_stmt(c, TStmtForm.If(cond, [], els)))
    value = inner(c, first)
    return mk(c, TForm.Do(out, value), ty_of(c, value), reg_of(c, value), at)
  end
  second = value_of(c, b, want)
  c.now[0].known = only_in(c.now[0].known, before)
  gives = of
  gives = ty if opt?(c.m.types, ty_of(c, second))
  second = coerce(c, second, gives)
  return bad(c, at) if ty_of(c, second) == WRONG

  first = hold(c, first, out)
  cond = is_there(c, first, at)
  value = first
  value = inner(c, first) if gives == of
  reg = join_regions(reg_of(c, value), reg_of(c, second))
  v = new_var(c, "", gives, reg, SetBy.Loop)
  out.push(add_stmt(c, TStmtForm.If(cond, [set_var(c, v, value)], [set_var(c, v, second)])))
  result = read(c, v, at)
  mk(c, TForm.Do(out, result), ty_of(c, result), reg_of(c, result), at)
end

def _loose?(form: ExprForm) -> Bool
  match form
    ExprForm.Bin(_, _, _) => true,
    ExprForm.And(_, _) => true,
    ExprForm.Or(_, _) => true,
    ExprForm.Not(_) => true,
    _ => false,
  end
end

# The statement of a `throw …` after a `??`, or -1.
def _thrown(c: Checker, e: Int) -> Int
  match c.tree.exprs[e].form
    ExprForm.Choice(s) => begin
      match c.tree.stmts[s].form
        StmtForm.Value(_) => s,
        _ => -1,
      end
    end
    _ => -1,
  end
end

# ---- what the tests have shown ----------------------------------------------

# Variables that hold a value: when a condition is true, and when it is not.
struct Facts
  yes: Int[]
  no: Int[]
end

def facts(c: Checker, cond: Int) -> Facts
  shown = _facts(c, cond)
  let sets: Int[] = []
  # A block in the condition may have run after the test.
  walk_expr(c.m, cond) do |n|
    match n
      Node.Sets(v, _) => sets.push(v),
      _ => begin
      end
    end
  end
  Facts.new(not_in(shown.yes, sets), not_in(shown.no, sets))
end

def _facts(c: Checker, e: Int) -> Facts
  match form_of(c, e)
    TForm.Field(x, i) => begin
      if i == 0 and opt?(c.m.types, ty_of(c, x))
        match form_of(c, x)
          TForm.Var(v) => return Facts.new([v], []),
          _ => begin
          end
        end
      end
    end
    TForm.Not(x) => begin
      f = _facts(c, x)
      return Facts.new(f.no, f.yes)
    end
    TForm.And(a, b) => begin
      f = _facts(c, a)
      g = _facts(c, b)
      return Facts.new(with_all(f.yes, g.yes), only_in(f.no, g.no))
    end
    TForm.Or(a, b) => begin
      f = _facts(c, a)
      g = _facts(c, b)
      return Facts.new(only_in(f.yes, g.yes), with_all(f.no, g.no))
    end
    _ => begin
    end
  end
  Facts.new([], [])
end

# Both ways of an `if`.
struct Ways
  yes: Int[]
  no: Int[]
end

# What is still known after it is in `c.now[0].known`.
def branches(c: Checker, cond: Int, yes: Int[], no: Int[]) -> Ways
  shown = facts(c, cond)
  other = with_all(c.now[0].known, shown.no)
  c.now[0].known = with_all(c.now[0].known, shown.yes)
  first = block(c, yes)
  known = c.now[0].known
  c.now[0].known = other
  second = block(c, no)
  either(c, first, known, second)
  Ways.new(first, second)
end

# What is known after one way, or after the other, which was the last to be
# checked.
def either(c: Checker, one: Int[], known: Int[], other: Int[])
  return if leaves?(c, one)

  if leaves?(c, other)
    c.now[0].known = known
  else
    c.now[0].known = only_in(c.now[0].known, known)
  end
end

# These statements may run again, or later: what they assign may be nil from the
# start.
def forget(c: Checker, body: Int[])
  return if c.now[0].known.empty?

  let gone: Int[] = []
  visit(c.tree, body) do |p|
    match p
      Piece.Target(e) => begin
        match c.tree.exprs[e].form
          ExprForm.Name(n) => gone.push(lookup(c, n)),
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
  end
  c.now[0].known = not_in(c.now[0].known, gone)
end

# After `x = value`.
def now_holds(c: Checker, v: Int, there: Bool)
  if there and opt?(c.m.types, c.vars[v].ty)
    c.now[0].known = with_all(c.now[0].known, [v])
  else
    c.now[0].known = not_in(c.now[0].known, [v])
  end
end
