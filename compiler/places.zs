# What a program can change: a variable, an element, or a field of one. And how
# long what it puts there has to live.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./state.zs"
import "./exprs.zs"
import "./kept.zs"
import "./absent.zs"
import "./notes.zs"

enum Target
  Var(var: Int, path: Int[], ty: Int)
  Elem(arr: Int, at: Int, path: Int[], ty: Int)
  Bad
end

def assign(c: Checker, target: Int, op: BinOp?, value: Int, out: Int[])
  t = c.tree.exprs[target]
  at = expr_at(c, target)
  let name: String? = nil
  match t.form
    ExprForm.Name(n) => name = n,
    _ => begin
    end
  end
  if name != nil
    if lookup(c, name) < 0 and constant(c, name, at) < 0 and not kept?(c, name, at)
      if op != nil
        undefined(c, name, at)
        return
      end
      v = value_of(c, value, NONE)
      out.push(declare_var(c, name, at, v, false))
      return
    end
    if name == "self" and lookup(c, name) >= 0
      help = "assign its fields: `@x = …`"
      if enum?(c, c.vars[lookup(c, name)].ty)
        help = "return the new value, and assign it where you call the method: `x = x.next`"
      end
      err_help(c, "E0207", at, "`self` cannot be replaced", help)
      return
    end
  end
  place = place_of(c, target)
  ty = place_ty(place)
  if ty < 0
    expr(c, value, NONE)
    return
  end
  new = -1
  if op == nil
    new = value_of(c, value, ty)
  else
    place = once(c, place, out)
    now = read_place(c, place, at)
    match place
      Target.Var(v, path, _) => now = inner(c, now) if path.empty? and c.now[0].known.includes?(v),
      _ => begin
      end
    end
    right = expr(c, value, NONE)
    new = bin(c, op, now, right, Span.new(at.start, [expr_at(c, value).stop, at.start].max))
  end
  given = ty_of(c, new)
  if name != nil and ty == INT and (given == FLOAT or given == FLOAT32)
    help = "start `#{name}` as a Float, as in `#{name} = 0.0`, or convert with `.to_i`"
    err_help(c, "E0202", at_of(c, new), "`#{name}` is an Int, and this is a Float", help)
    return
  end
  there = not opt?(c.m.types, given)
  new = coerce(c, new, ty)
  match place
    Target.Var(v, path, _) => begin
      fits_var(c, v, new)
      now_holds(c, v, there) if path.empty?
      out.push(add_stmt(c, TStmtForm.Set(v, path, new)))
    end
    Target.Elem(arr, idx, path, _) => begin
      added = hash_ty?(c.m.types, ty_of(c, arr)) and path.empty?
      c.now[0].effects.allocates = true if added
      # A hash copies a text that would not live as long as it does.
      fits_array(c, arr, new, nil) unless added and ty_of(c, new) == STR
      out.push(add_stmt(c, TStmtForm.Store(arr, idx, path, new, false)))
    end
    Target.Bad => begin
    end
  end
end

# `there` says that the value is not nil, whatever its type.
def declare_var(c: Checker, name: String, at: Span, value: Int, there: Bool) -> Int
  # It may later hold anything made at this depth, so `hi` is the depth and not
  # the lifetime of its first value.
  reg = Region.new(reg_of(c, value).lo, c.now[0].level)
  v = bind(c, name, at, ty_of(c, value), reg, SetBy.Program)
  now_holds(c, v, there)
  set_var(c, v, value)
end

def place_ty(p: Target) -> Int
  match p
    Target.Var(_, _, ty) => ty,
    Target.Elem(_, _, _, ty) => ty,
    Target.Bad => NONE,
  end
end

# `a[f()] += 1` runs `f` once: names the array and the index.
def once(c: Checker, place: Target, out: Int[]) -> Target
  match place
    Target.Elem(arr, idx, path, ty) => begin
      first = _once(c, arr, out)
      Target.Elem(first, _once(c, idx, out), path, ty)
    end
    _ => place,
  end
end

def _once(c: Checker, e: Int, out: Int[]) -> Int
  match form_of(c, e)
    TForm.Var(_) => e,
    TForm.Int(_) => e,
    _ => hold(c, e, out),
  end
end

# Goes to the value of a variable that is known not to be nil.
def open_place(c: Checker, place: Target) -> Target
  match place
    Target.Var(v, path, ty) => begin
      of = inner_ty(c.m.types, ty)
      if path.empty? and of >= 0 and c.now[0].known.includes?(v)
        Target.Var(v, [1], of)
      else
        place
      end
    end
    _ => place,
  end
end

# The place of a value when only a part of it changes. In a parameter, the change
# would be lost at the end of the function.
def part_of(c: Checker, e: Int) -> Target
  match c.tree.exprs[e].form
    ExprForm.Name(n) => begin
      v = lookup(c, n)
      if v >= 0 and c.vars[v].set_by == SetBy.Caller
        s = struct_id(c, inner_or_self(c, c.vars[v].ty))
        if s >= 0
          help = "write a method of `#{c.m.structs[s].name}`, which changes the value it is called on, or change a variable: `copy = #{n}`"
          err_help(c, "E0207", expr_at(c, e), "`#{n}` is a copy, so the caller would not see this change", help)
          return Target.Bad
        end
      end
    end
    _ => begin
    end
  end
  place_of(c, e)
end

def place_of(c: Checker, e: Int) -> Target
  at = expr_at(c, e)
  match c.tree.exprs[e].form
    ExprForm.Name(n) => _place_named(c, n, at),
    ExprForm.Index(a, i) => begin
      arr = present(c, expr(c, a, NONE))
      idx = index(c, arr, i)
      ty = ty_of(c, arr)
      of = item_of(c, ty)
      of = value_ty(c.m.types, ty) if of < 0
      return Target.Elem(arr, idx, [], of) if of >= 0

      if ty != WRONG
        d = mistake(
          "E0202",
          expr_at(c, a).start,
          expr_at(c, a).stop,
          "#{called(c, ty)} cannot be changed by index"
        )
        if lanes_ty?(ty)
          d = helped(d, "make another one with `new`, or change the array that it comes from")
        end
        c.diags.push(d)
      end
      Target.Bad
    end
    ExprForm.Method(recv, name, args) => begin
      if not args.empty?
        err(c, "E0207", at, "this cannot be assigned")
        return Target.Bad
      end
      # The value of a variable that is not nil, or an error.
      base = open_place(c, part_of(c, recv))
      ty = place_ty(base)
      return Target.Bad if ty < 0

      if opt?(c.m.types, ty)
        present(c, read_place(c, base, expr_at(c, recv)))
        return Target.Bad
      end
      i = field(c, ty, name.text, name_at(name))
      return Target.Bad if i < 0

      of = c.m.structs[struct_id(c, ty)].fields[i].ty
      match base
        Target.Var(v, path, _) => Target.Var(v, path + [i], of),
        Target.Elem(a, x, path, _) => Target.Elem(a, x, path + [i], of),
        Target.Bad => Target.Bad,
      end
    end
    _ => begin
      err(c, "E0207", at, "this cannot be assigned")
      Target.Bad
    end
  end
end

def _place_named(c: Checker, n: String, at: Span) -> Target
  v = lookup(c, n)
  if v < 0
    if constant(c, n, at) >= 0
      err(c, "E0207", at, "`#{n}` is a constant")
    else
      undefined(c, n, at)
    end
    return Target.Bad
  end
  ty = c.vars[v].ty
  if c.vars[v].set_by == SetBy.Pattern
    help = "it is a copy of what the value holds: copy it to another variable"
    err_help(c, "E0207", at, "`#{n}` is set by its pattern", help)
    return Target.Bad
  end
  if c.vars[v].set_by == SetBy.Loop
    if fn_ty?(c.m.types, ty)
      err(c, "E0207", at, "`#{n}` is a block, and cannot be assigned")
      return Target.Bad
    end
    help = "copy it to another variable, or use `while`"
    if struct_id(c, ty) >= 0
      help = "it is a copy of the element: to change the array, go through its indexes and use `xs[i]`"
    end
    err_help(c, "E0207", at, "`#{n}` is set by its loop", help)
    return Target.Bad
  end
  note_variable(c, v, at)
  Target.Var(v, [], ty)
end

# What goes between the brackets: a key for a hash.
def index(c: Checker, over: Int, i: Int) -> Int
  ty = ty_of(c, over)
  return value_of(c, i, NONE) if ty == WRONG
  return typed(c, i, key_ty(c.m.types, ty)) if hash_ty?(c.m.types, ty)

  typed(c, i, INT)
end

def read_place(c: Checker, p: Target, at: Span) -> Int
  match p
    Target.Var(v, path, _) => _follow(c, read(c, v, at), path, at),
    Target.Elem(a, i, path, _) => begin
      of = item_of(c, ty_of(c, a))
      of = value_ty(c.m.types, ty_of(c, a)) if of < 0
      return bad(c, at) if of < 0

      _follow(c, mk(c, TForm.Index(a, i), of, reg_of(c, a), at), path, at)
    end
    Target.Bad => bad(c, at),
  end
end

def _follow(c: Checker, e: Int, path: Int[], at: Span) -> Int
  for i in path
    if opt?(c.m.types, ty_of(c, e))
      e = inner(c, e)
      next
    end
    s = struct_id(c, ty_of(c, e))
    return bad(c, at) if s < 0

    e = mk(c, TForm.Field(e, i), c.m.structs[s].fields[i].ty, reg_of(c, e), at)
  end
  e
end

# ---- lifetimes --------------------------------------------------------------

def fits_var(c: Checker, v: Int, value: Int)
  reg = reg_of(c, value)
  # The first array of a variable that started with nil.
  c.vars[v].reg.lo = reg.lo if c.vars[v].reg.lo == FAR
  to = c.vars[v].reg
  name = c.vars[v].name
  at = at_of(c, value)
  if reg.hi > to.hi and to.hi == 0
    help = "its `keep` line makes all the memory that it has: change its numbers, and the items of its arrays"
    err_help(c, "E0301", at, "this value ends with the call, and the library keeps `#{name}`", help)
  elsif reg.hi > to.hi
    help = "create the value before the `arena` block, or declare `#{name}` inside it"
    err_help(c, "E0301", at, "this value is freed when its `arena` ends, and `#{name}` outlives it", help)
  elsif holds_refs?(c, ty_of(c, value)) and reg.lo < to.lo
    message = "`#{name}` would then hold an array that lives longer than its first one"
    err_help(c, "E0302", at, message, "use a new variable for this value")
  end
end

# A reference stored in an array must live as long as the array may.
def fits_array(c: Checker, arr: Int, v: Int, push: Span?)
  ty = ty_of(c, v)
  to = reg_of(c, arr)
  reg = reg_of(c, v)
  slots = holds_refs?(c, ty)
  return if not refs?(c, ty) or reg.hi <= to.lo and (not slots or reg.lo >= to.lo)
  return if callers_check?(c, arr, v, push)

  what = text_at(c, at_of(c, arr))
  if what.bytesize < 40 and not what.includes?("\n")
    what = "`#{what}`"
  else
    what = "it"
  end
  kept = c.now[0].host and to.lo == 0
  message = "this value may be freed before #{what}, which would still point at it"
  if kept
    message = "the library keeps #{what}, and this value ends with the call"
  elsif to.lo == 0
    message = "#{what} belongs to the caller, and may live longer than this value"
  end
  d = mistake("E0302", at_of(c, v).start, at_of(c, v).stop, message)
  turn = c.now[0].turn
  if push != nil and ty == STR
    d = helped(d, "`push_copy` copies the string to where the array lives")
    d = fixed(d, push.start, push.stop, "push_copy", true)
  elsif turn >= 0 and reg.hi >= turn and to.lo < turn
    d = helped(d, "what a turn builds is freed with it: it can leave numbers, Bool, and structs of them")
  elsif kept
    d = helped(d, "it can take numbers, Bool, and structs of them")
  elsif to.lo == 0 and reg.hi <= 1
    d = helped(d, "do it before or after the `arena`")
  elsif hash_ty?(c.m.types, ty_of(c, arr))
    d = helped(d, "create both in the same `arena`")
  else
    d = helped(d, "create both in the same `arena`; to exchange two elements, use `swap(xs, i, j)`")
  end
  c.diags.push(d)
end

# ---- what functions keep ----------------------------------------------------

# A function does not know how long an array that it is given lives, so it cannot
# tell whether what it puts there lives as long. Its callers know: they are the
# ones to check. The call is right when everything given can be freed with what
# the function makes, that is when all the arrays were made in the arena of the
# call.

# Can the callers answer for this value? It lives as long as what the function
# returns, and so does the shortest array it can be given.
def callers_check?(c: Checker, arr: Int, v: Int, push: Span?) -> Bool
  # Deeper, what is read from the array later could pass for something that ends
  # with the arena.
  flat = c.now[0].level == 1 or not holds_refs?(c, ty_of(c, v))
  # What the host gives has only numbers: this array is one that the library
  # keeps.
  return false if reg_of(c, arr).lo > 0 or reg_of(c, v).hi > 1 or not flat or c.now[0].host

  f = c.now[0].here
  return true if f < 0 or _keep_of(c, f) >= 0

  # In a function for any type, the same line pushes other values too.
  let shown: Span? = nil
  shown = push if ty_of(c, v) == STR and c.now[0].current < 0
  c.found.push(Keep.new(f, at_of(c, v), shown))
  true
end

def _keep_of(c: Checker, f: Int) -> Int
  for i in 0...c.found.length
    return i if c.found[i].fn_ == f
  end
  -1
end

# Notes a call that would be wrong if the function kept something.
def may_keep(c: Checker, f: Int, name: String, reg: Region, at: Span)
  now = c.now[0]
  # Everything the program can reach at this depth ends with it.
  return if reg.lo >= now.level or now.here < 0 and now.level == 1

  ends = "this `arena`"
  if now.turn == now.level
    ends = "the turn of its loop"
  elsif now.level == 1 and now.host
    ends = "the call"
  end
  c.keep_calls.push(Call.new(now.here, f, name, at, ends, now.level == 1 and not now.host))
end

# Finds the functions that keep something through others, and reports the calls
# that are wrong.
def check_keeps(c: Checker)
  more = true
  while more
    more = false
    for call in c.keep_calls
      next if not call.passes or call.from < 0

      k = _keep_of(c, call.to)
      if k >= 0 and _keep_of(c, call.from) < 0
        c.found.push(Keep.new(call.from, c.found[k].value, c.found[k].push))
        more = true
      end
    end
  end
  first = c.diags.length
  for call in c.keep_calls
    next if call.passes

    k = _keep_of(c, call.to)
    next if k < 0

    # The versions of a function have the same calls.
    seen = false
    for i in first...c.diags.length
      seen = true if c.diags[i].start == call.at.start and c.diags[i].stop == call.at.stop
    end
    next if seen

    at = shown_at(c, c.found[k].value.start)
    message = "`#{call.name}` keeps a value in an array that lives longer than #{call.ends}"
    d = mistake("E0302", call.at.start, call.at.stop, message)
    push = c.found[k].push
    if push == nil
      d = helped(d, "it does it at #{at}: make the array in #{call.ends} too, or call it outside")
    else
      d = helped(d, "`push_copy` at #{at} copies the string to where the array lives")
      d = fixed(d, push.start, push.stop, "push_copy", true)
    end
    c.diags.push(d)
  end
end
