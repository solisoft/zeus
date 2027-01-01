# `assert` and its family, with the messages that they have in Soli. Each one is
# checked as the `if` and the `throw` that it stands for, which this file writes
# in the tree.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./state.zs"
import "./exprs.zs"
import "./absent.zs"
import "./stmts.zs"
import "./blocks.zs"

# Names that no program can write: the values an assertion was given.
const GOT = "(got)"
const WANTED = "(wanted)"

def assert?(name: String) -> Bool
  name.starts_with?("assert") and builtin?(name)
end

def assertion(c: Checker, name: String, args: Int[], at: Span) -> Int
  least = case name
  when "assert", "assert_not", "assert_null", "assert_not_null", "assert_raises" then 1
  else 2
  end
  # Then why it matters, if one wants to.
  if args.length != least + 1 and not count?(c, "`#{name}`", least, args.length, at)
    for a in args
      expr(c, a, NONE)
    end
    return bad(c, at)
  end
  if name == "assert" and args.length == 1
    cond = condition(c, args[0])
    c.now[0].known = with_all(c.now[0].known, facts(c, cond).yes)
    return plain(c, TForm.Builtin(Builtin.Assert, [cond]), VOID, at)
  end
  open_scope(c)
  let out: Int[] = []
  done = -1
  if name == "assert_raises"
    done = _raises(c, args, at, out)
  else
    why = -1
    why = args[least] if args.length > least
    _holds(c, name, args.slice(0, least), why, at, out)
    done = plain(c, TForm.Builtin(Builtin.Assert, [bool_value(c, true, at)]), VOID, at)
  end
  close_scope(c)
  after(c, out, done)
end

# Gives a value a name for what follows. Is its type known?
def _named_value(c: Checker, name: String, e: Int, out: Int[]) -> Bool
  held = hold(c, e, out)
  match form_of(c, held)
    TForm.Var(v) => _name_for(c, name, v),
    _ => begin
    end
  end
  ty_of(c, e) != WRONG
end

def _name_for(c: Checker, name: String, v: Int)
  c.bound.push(Bound.new(name, lookup(c, name)))
  c.names[name] = v
end

# ---- lines that the assertion stands for ------------------------------------

def _write(c: Checker, form: ExprForm, at: Span) -> Int
  c.tree.exprs.push(Expr.new(form, at.start, at.stop))
  c.tree.exprs.length - 1
end

def _write_line(c: Checker, form: StmtForm, at: Span) -> Int
  c.tree.stmts.push(Stmt.new(form, at.start, at.stop))
  c.tree.stmts.length - 1
end

def _text(c: Checker, s: String, at: Span) -> Int
  _write(c, ExprForm.Text(s), at)
end

def _call_on(c: Checker, on: Int, name: String, args: Int[], at: Span) -> Int
  let given: Arg[] = []
  for a in args
    given.push(Arg.new(nil, a))
  end
  _write(c, ExprForm.Method(on, Name.new(name, at.start, at.stop), given), at)
end

# `throw` with these parts as its message.
def _throws(c: Checker, parts: Int[], at: Span) -> Int
  # A text that is ready takes no memory.
  message = parts[0]
  message = _write(c, ExprForm.Interp(parts), at) if parts.length > 1
  call = _write(c, ExprForm.Call(Name.new("throw", at.start, at.stop), [message]), at)
  _write_line(c, StmtForm.Value(call), at)
end

def _unless(c: Checker, cond: Int, parts: Int[], at: Span, out: Int[])
  let none: Int[] = []
  stmt(c, _write_line(c, StmtForm.If(cond, none, [_throws(c, parts, at)]), at), out)
end

# ---- what holds -------------------------------------------------------------

def _holds(c: Checker, name: String, args: Int[], why: Int, at: Span, out: Int[])
  first_at = expr_at(c, args[0])
  last_at = expr_at(c, args[-1])
  first = args[0]
  # After `assert_not_null(x)`, `x` is a value.
  direct = name == "assert" or name == "assert_not"
  if args.length == 1
    match c.tree.exprs[first].form
      ExprForm.Name(_) => direct = true,
      _ => begin
      end
    end
  end
  unless direct
    return unless _two_values?(c, name, args, out)

    first = _write(c, ExprForm.Name(GOT), first_at)
  end
  got = _write(c, ExprForm.Name(GOT), first_at)
  wanted = _write(c, ExprForm.Name(WANTED), last_at)
  none = _write(c, ExprForm.Nil, at)
  let no: Int[] = []
  cond = first
  let parts: Int[] = []
  case name
  when "assert" then parts.push(_text(c, "assertion failed", at))
  when "assert_not"
    cond = _write(c, ExprForm.Not(first), first_at)
    parts.push(_text(c, "expected false, got true", at))
  when "assert_null"
    cond = _write(c, ExprForm.Bin(BinOp.Eq, first, none), at)
    parts.push(_text(c, "expected nil, got ", at))
    parts.push(_call_on(c, first, "inspect", no, at))
  when "assert_not_null"
    cond = _write(c, ExprForm.Bin(BinOp.Ne, first, none), at)
    parts.push(_text(c, "expected a value, got nil", at))
  when "assert_ne"
    cond = _write(c, ExprForm.Bin(BinOp.Ne, got, wanted), at)
    parts.push(_text(c, "expected a value other than ", at))
    parts.push(_call_on(c, wanted, "inspect", no, at))
  when "assert_eq"
    cond = _write(c, ExprForm.Bin(BinOp.Eq, got, wanted), at)
    parts = _both(c, wanted, ", got ", got, at)
  when "assert_gt"
    cond = _write(c, ExprForm.Bin(BinOp.Gt, got, wanted), at)
    parts = _both(c, got, " to be greater than ", wanted, at)
  when "assert_lt"
    cond = _write(c, ExprForm.Bin(BinOp.Lt, got, wanted), at)
    parts = _both(c, got, " to be less than ", wanted, at)
  when "assert_contains"
    cond = _call_on(c, got, "includes?", [wanted], at)
    parts = _both(c, got, " to contain ", wanted, at)
  else
    cond = _call_on(c, got, "has_key", [wanted], at)
    parts = _both(c, got, " to have key ", wanted, at)
  end
  parts = [why, _text(c, ": ", at)] + parts if why >= 0
  _unless(c, cond, parts, at, out)
end

# `expected a… b`
def _both(c: Checker, a: Int, middle: String, b: Int, at: Span) -> Int[]
  let no: Int[] = []
  [
    _text(c, "expected ", at),
    _call_on(c, a, "inspect", no, at),
    _text(c, middle, at),
    _call_on(c, b, "inspect", no, at)
  ]
end

# Names the values of an assertion. Do they suit it?
def _two_values?(c: Checker, name: String, args: Int[], out: Int[]) -> Bool
  got = value_of(c, args[0], NONE)
  like = ty_of(c, got)
  t = c.m.types
  fine = _named_value(c, GOT, got, out)
  if args.length > 1
    hint = NONE
    holds = struct_id(c, like) >= 0 or array_ty?(t, like) or hash_ty?(t, like) or opt?(t, like)
    hint = like if holds and (name == "assert_eq" or name == "assert_ne")
    hint = item_ty(t, like) if array_ty?(t, like) and name == "assert_contains"
    wanted = value_of(c, args[1], hint)
    # Before the second value has its name.
    single = c.vars[lookup(c, GOT)].ty == FLOAT32
    if hint == FLOAT32 or single and literal_float?(c, wanted)
      known = fold(c, wanted)
      wanted = add_expr(c, known, ty_of(c, wanted), reg_of(c, wanted), at_of(c, wanted)) if known != TForm.Error
      wanted = coerce(c, wanted, FLOAT32)
    end
    fine = false unless _named_value(c, WANTED, wanted, out)
  end
  holder = ""
  holder = "a text or an array" if name == "assert_contains" and like != STR and not array_ty?(t, like)
  holder = "a hash" if name == "assert_hash_has_key" and not hash_ty?(t, like)
  return fine if holder.empty?

  message = "`#{name}` looks into #{holder}, and this is #{called(c, like)}"
  err(c, "E0202", expr_at(c, args[0]), message) if fine
  false
end

# ---- what fails -------------------------------------------------------------

# `assert_raises("fragment") do … end` gives the message of the error.
def _raises(c: Checker, args: Int[], at: Span, out: Int[]) -> Int
  let names: Name[] = []
  let body: Int[] = []
  block_ = false
  match c.tree.exprs[args[-1]].form
    ExprForm.Block(vars, lines) => begin
      names = vars
      body = lines
      block_ = true
    end
    _ => begin
    end
  end
  unless block_
    for a in args
      expr(c, a, NONE)
    end
    help = "write `assert_raises(\"part of the message\") do … end`"
    return refuse_help(c, "E0203", at, "`assert_raises` takes a block", help)
  end
  unless names.empty?
    err(c, "E0203", name_at(names[0]), "the block of `assert_raises` takes no argument")
  end
  for s in body
    way = leaves_by(c.tree, s, ["break", "next"])
    if way != nil
      message = "`#{way.text}` cannot leave the block of `assert_raises`"
      err(c, "E0206", name_at(way), message)
      return bad(c, at)
    end
  end
  part = args.length > 1
  _named_value(c, WANTED, typed(c, args[0], STR), out) if part

  nothing = nil_for(c, opt_ty(c.m.types, STR), at)
  got = new_var(c, "", ty_of(c, nothing), fresh(c), SetBy.Program)
  out.push(set_var(c, got, nothing))
  _name_for(c, GOT, got)
  # What the last line gives does not matter: it is there to fail.
  outer = c.now[0].give
  c.now[0].give = Give.Nobody
  keep = StmtForm.Assign(_write(c, ExprForm.Name(GOT), at), nil, _write(c, ExprForm.Name("(error)"), at))
  caught = Catch.new(Name.new("(error)", 0, 0), [_write_line(c, keep, at)])
  stmt(c, _write_line(c, StmtForm.Try(ending(c.tree, body), caught, nil), at), out)
  c.now[0].give = outer

  let no: Int[] = []
  word = _write(c, ExprForm.Name(GOT), at)
  raised = _write(c, ExprForm.Bin(BinOp.Ne, word, _write(c, ExprForm.Nil, at)), at)
  _unless(c, raised, [_text(c, "expected the block to raise, but it raised nothing", at)], at, out)
  if part
    wanted = _write(c, ExprForm.Name(WANTED), at)
    parts = [
      _text(c, "expected an error containing ", at),
      _call_on(c, wanted, "inspect", no, at),
      _text(c, ", got ", at),
      _call_on(c, word, "inspect", no, at)
    ]
    _unless(c, _call_on(c, word, "includes?", [wanted], at), parts, at, out)
  end
  inner(c, read(c, got, at))
end
