# What a library keeps from one call to the next: `keep model = …`. A function
# that the host calls sees it as a variable that was there before the call and
# stays after it. So nothing that the call makes can go in it, and the calls that
# use it are made one after the other: no other function sees it, and none of the
# library calls one that does.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./state.zs"
import "./walk.zs"
import "./exprs.zs"
import "./check.zs"

# The functions that make what the library keeps, each after those that it needs.
def makers(c: Checker) -> Int[]
  let all: Int[] = []
  let lines: Line[] = []
  for i in 0...c.fns.length
    if c.fns[i].kind == FnKind.Keep
      all.push(i)
      lines.push(_line(c, i))
    end
  end
  let out: Int[] = []
  for next_ in in_order(c, lines)
    if next_.wrong
      now_kept(c, all[next_.line], WRONG)
    else
      out.push(all[next_.line])
    end
  end
  for l in lines
    err(c, "E0207", l.at, "`#{l.name}` is a constant") if constant(c, l.name, l.at) >= 0
  end
  out
end

# The name of what a function makes, and its value: its body is one `let`.
def _line(c: Checker, f: Int) -> Line
  match c.tree.stmts[c.fns[f].body[0]].form
    StmtForm.Let(name, _, value) => Line.new(name.text, name_at(name), value),
    _ => throw "the parser makes it with one line",
  end
end

# A line that declares something, as it is written where it is checked.
def as_declared(c: Checker, how: String) -> String
  f = c.now[0].here
  return how if f < 0 or f >= c.fns.length or c.fns[f].kind != FnKind.Keep

  how.replace("`let ", "`keep ")
end

# The type of what the function `f` makes is known now.
def now_kept(c: Checker, f: Int, ty: Int)
  l = _line(c, f)
  if fn_ty?(c.m.types, ty)
    help = "keep the values that it uses, and write a function"
    err_help(c, "E0213", expr_at(c, l.value), "a library cannot keep a block", help)
  end
  c.kept.push(Kept.new(l.name, l.at, ty, f))
end

# The place in `kept` of what the code at `from` can name, or -1.
def _kept_named(c: Checker, name: String, from: Span) -> Int
  for i in 0...c.kept.length
    return i if c.kept[i].name == name and sees?(c, from, c.kept[i].at, name.starts_with?("_"))
  end
  -1
end

def kept?(c: Checker, name: String, from: Span) -> Bool
  _kept_named(c, name, from) >= 0
end

# The names that a function called by the host can use there.
def kept_names(c: Checker, from: Span) -> String[]
  return [] unless c.now[0].host

  c.kept.filter { |k| kept?(c, k.name, from) }.map { |k| k.name }
end

# Reports the use of one by a function that cannot see it.
def not_seen?(c: Checker, name: String, at: Span) -> Bool
  i = _kept_named(c, name, at)
  if i < 0
    for k in c.kept
      if k.name == name
        out_of_sight(c, name, at, k.at, name.starts_with?("_"))
        return true
      end
    end
    return false
  end
  message = "`#{name}` is kept by the library, and only a function that its host calls sees it"
  help = "an `export def` can use it, and give it to a function that takes a #{called(c, c.kept[i].ty)}"
  err_help(c, "E0201", at, message, help)
  true
end

# A function that the host calls has a variable for each one that it names.
def bind_kept(c: Checker, f: FnDecl)
  c.now[0].host = f.kind == FnKind.Export or f.kind == FnKind.Keep
  c.kept_here.clear
  return if not c.now[0].host or c.kept.empty?

  let seen: String[] = []
  visit(c.tree, f.body) do |part|
    id = match part
      Piece.Expr(e) => e,
      Piece.Target(e) => e,
      _ => -1,
    end
    if id >= 0
      match c.tree.exprs[id].form
        ExprForm.Name(n) => _bind_one(c, f, n, expr_at(c, id), seen),
        _ => begin
        end
      end
    end
  end
end

def _bind_one(c: Checker, f: FnDecl, name: String, at: Span, seen: String[])
  i = _kept_named(c, name, at)
  return if i < 0 or seen.includes?(name)

  seen.push_copy(name)
  for p in f.params
    if p.name == name
      err(c, "E0207", Span.new(p.start, p.stop), "`#{name}` is already what the library keeps")
      return
    end
  end
  k = c.kept[i]
  v = bind(c, k.name, k.at, k.ty, Region.new(0, 0), SetBy.Program)
  c.kept_here.push(Filled.new(v, k.maker))
  c.calls.push(k.maker)
  c.now[0].effects.keeps = true if f.kind == FnKind.Export
end

# Notes a call to `f`, which only the host can make if it uses something that the
# library keeps. The program itself and a test are hosts too.
def may_use_kept(c: Checker, f: Int, at: Span)
  return if f >= c.fns.length or c.fns[f].kind != FnKind.Export

  host = c.now[0].here < 0 or c.now[0].in_test
  c.kept_calls.push(KeptCall.new(f, at)) if not host or c.now[0].turn >= 0
end

def check_kept(c: Checker, fns: TFn[])
  calls = c.kept_calls.sort_by { |k| k.at.start }
  for i in 0...calls.length
    call = calls[i]
    next if i > 0 and calls[i - 1] == call

    f = fns[call.fn_]
    next if f.keeps.empty?

    kept = f.vars[f.keeps[0].field].name
    message = "`#{f.name}` uses `#{kept}`, which the library keeps: only its host can call it"
    help = "put the work in a function that takes `#{kept}`, and call that one here"
    err_help(c, "E0207", call.at, message, help)
  end
end
