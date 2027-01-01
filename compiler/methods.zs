# Methods of structs. A method is a function whose last parameter is the value it
# runs on, a copy as always. One that writes `@x` also returns the fields it may
# have changed, and the call puts them back where the value came from. So a method
# can do what it wants to the array that its value is in, and changing one number
# asks nothing of the lifetimes of the other fields.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./state.zs"
import "./walk.zs"
import "./exprs.zs"
import "./places.zs"
import "./structs.zs"
import "./generics.zs"

# The type that a method is for, or NONE.
def owner_of(c: Checker, f: FnDecl) -> Int
  name = f.owner
  return NONE if name == nil

  s = struct_named(c, name.text, name_at(name))
  return NONE if s < 0

  struct_ty(c.m.types, s)
end

# Can a method have this name?
def method_name?(c: Checker, f: FnDecl, owner: Int) -> Bool
  id = struct_id(c, owner)
  return false if id < 0

  s = c.m.structs[id]
  name = f.name.text
  of_enum = not s.variants.empty?
  message = ""
  if of_enum and (name == "variant" or name == "nil?")
    message = "every enum already has `#{name}`"
  elsif not of_enum and (name == "new" or name == "with" or name == "nil?")
    message = "every struct already has `#{name}`"
  elsif not of_enum and slot_named(s.fields, name) >= 0
    message = "`#{name}` is already a field of `#{s.name}`"
  end
  return true if message.empty?

  err(c, "E0207", name_at(f.name), message)
  false
end

# The place of a method in `c.sigs`, or -1.
def method_of(c: Checker, ty: Int, name: String) -> Int
  s = struct_id(c, ty)
  return -1 if s < 0

  c.by_name.get("#{origin(c, s)}.#{name}", -1)
end

# ---- what a method changes --------------------------------------------------

# The fields that lead from `self` to an expression, and its type.
struct Inside
  path: Int[]
  ty: Int
end

# `nil` when the expression is not a part of the value itself.
def _inside_self(c: Checker, e: Int, owner: Int) -> Inside?
  match c.tree.exprs[e].form
    ExprForm.Name(n) => begin
      return Inside.new([], owner) if n == "self"
    end
    ExprForm.Method(recv, name, args) => begin
      return nil unless args.empty?

      base = _inside_self(c, recv, owner)
      return nil if base == nil

      s = struct_id(c, inner_or_self(c, base.ty))
      return nil if s < 0

      i = slot_named(c.m.structs[s].fields, name.text)
      return nil if i < 0
      return Inside.new(base.path + [i], c.m.structs[s].fields[i].ty)
    end
    _ => begin
    end
  end
  nil
end

# A method called on a field of `self`, or on `self` with -1, and the type it has.
struct Through
  from: Int
  field: Int
  to: Int
  ty: Int
end

# The fields that a method writes itself go to `own`, and the methods that it
# calls on one of them, or on the whole value, to `through`.
def _writes(c: Checker, f: Int, owner: Int, own: Int[], through: Through[])
  visit(c.tree, c.fns[f].body) do |p|
    match p
      Piece.Target(t) => begin
        at = _inside_self(c, t, owner)
        if at != nil and not at.path.empty?
          own.push(at.path[0]) unless own.includes?(at.path[0])
        end
      end
      Piece.Expr(e) => begin
        match c.tree.exprs[e].form
          ExprForm.Method(recv, name, _) => begin
            at = _inside_self(c, recv, owner)
            if at != nil
              ty = inner_or_self(c, at.ty)
              g = method_of(c, ty, name.text)
              first = -1
              first = at.path[0] unless at.path.empty?
              through.push(Through.new(f, first, g, ty)) if g >= 0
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
end

# Finds the fields that each method writes, itself or with other methods.
def find_changes(c: Checker)
  let all: Int[][] = []
  let through: Through[] = []
  for i in 0...c.sigs.length
    let own: Int[] = []
    _writes(c, i, c.sigs[i].owner, own, through) if c.sigs[i].owner >= 0
    all.push(own)
  end
  _spread(all, through)
  for i in 0...c.sigs.length
    c.sigs[i].changes = all[i].sort
  end
end

# A method also changes what the ones it calls change.
def _spread(all: Int[][], through: Through[])
  more = true
  while more
    more = false
    for t in through
      if t.field >= 0
        if not all[t.to].empty? and not all[t.from].includes?(t.field)
          all[t.from].push(t.field)
          more = true
        end
      else
        for i in 0...all[t.to].length
          unless all[t.from].includes?(all[t.to][i])
            all[t.from].push(all[t.to][i])
            more = true
          end
        end
      end
    end
  end
end

# A method with the type that it has in a use.
struct Step
  fn_: Int
  ty: Int
end

# The fields that the method `f` may change in a value of this type. With `T` =
# Counter, `@value.up` changes the value, and only this tells.
def changes_of(c: Checker, f: Int, owner: Int) -> Int[]
  s = struct_id(c, owner)
  return c.sigs[f].changes if s < 0 or origin(c, s) == s

  let steps: Step[] = [Step.new(f, owner)]
  let all: Int[][] = []
  let through: Through[] = []
  while all.length < steps.length
    here = all.length
    let own: Int[] = []
    let calls: Through[] = []
    _writes(c, steps[here].fn_, steps[here].ty, own, calls)
    for t in calls
      to = -1
      for k in 0...steps.length
        to = k if steps[k].fn_ == t.to and steps[k].ty == t.ty
      end
      if to < 0
        steps.push(Step.new(t.to, t.ty))
        to = steps.length - 1
      end
      through.push(Through.new(here, t.field, to, t.ty))
    end
    all.push(own)
  end
  _spread(all, through)
  all[0].sort
end

# What the compiled function returns: the fields it changes, then its own value.
def packed_of(c: Checker, owner: Int, changes: Int[], name: String, ret: Int, at: Span) -> Int
  s = struct_id(c, owner)
  return ret if s < 0

  fields = changes.map { |i| c.m.structs[s].fields[i] }
  fields.push(Slot.new("(value)", ret)) if ret != VOID
  return VOID if fields.empty?
  return fields[0].ty if fields.length == 1

  # No program can write a name with a dot.
  open = fields.any? { |f| unknown_ty?(c, f.ty) }
  c.m.structs.push(TStruct.new(name, [], -1, [], open, fields, [], at))
  struct_ty(c.m.types, c.m.structs.length - 1)
end

# Starts the body of the function `f`, whose parameters are in scope.
def receive(c: Checker, f: Int)
  c.now[0].me = -1
  sig = c.sigs[f]
  return if sig.owner < 0

  me = bind(c, "self", no_span(), sig.owner, Region.new(0, 1), SetBy.Program)
  return if sig.changes.empty?

  c.now[0].me = me
  c.now[0].changes = sig.changes
  c.now[0].packed = sig.packed
end

# The value of a `return`, with the fields that the method may change.
def pack(c: Checker, value: Int?, at: Span) -> Int?
  me = c.now[0].me
  return value if me < 0

  s = struct_id(c, c.vars[me].ty)
  return value if s < 0

  let parts: Int[] = []
  for i in c.now[0].changes
    whole = read(c, me, at)
    parts.push(mk(c, TForm.Field(whole, i), c.m.structs[s].fields[i].ty, reg_of(c, whole), at))
  end
  return parts[0] if value == nil and parts.length == 1

  # The value runs first: it can still change a field.
  let fields: Filled[] = []
  fields.push(Filled.new(parts.length, value)) if value != nil
  for i in 0...parts.length
    fields.push(Filled.new(i, parts[i]))
  end
  mk(c, TForm.Struct(fields), c.now[0].packed, reach_fields(c, nowhere(), fields), at)
end

# ---- calls ------------------------------------------------------------------

# Is it a variable, an element of an array, or a field of one?
def _place?(c: Checker, e: Int) -> Bool
  match form_of(c, e)
    TForm.Var(_) => true,
    TForm.Index(_, _) => true,
    TForm.Field(of, _) => _place?(c, of),
    _ => false,
  end
end

# `recv.name(args)`, where `value` is `recv` and `f` the method.
def call_method(
  c: Checker,
  f: Int,
  recv: Int,
  value: Int,
  name: String,
  name_at: Span,
  given: Arg[],
  at: Span
) -> Int
  decl = c.sigs[f].at
  if name.starts_with?("_") and not sees?(c, name_at, decl, true)
    out_of_sight(c, name, name_at, decl, true)
    return bad(c, at)
  end
  let args: Int[] = []
  for a in given
    word = a.name
    if word != nil
      err(c, "E0101", name_at(word), "only `Struct.new` and `with` take named arguments")
      return bad(c, at)
    end
    args.push(a.value)
  end
  ty = ty_of(c, value)
  let out: Int[] = []
  if changes_of(c, f, ty).empty?
    # The value is read after the arguments, which can change it.
    me = value
    me = hold(c, value, out) unless args.empty? or _place?(c, value)
    call = call_function(c, f, name, args, me, at)
    return call if out.empty?
    return mk(c, TForm.Do(out, call), ty_of(c, call), reg_of(c, call), at)
  end
  recv_at = expr_at(c, recv)
  unless _place?(c, value)
    message = "`#{name}` changes the #{called(c, ty)} it is called on, and nothing keeps this one"
    help = "put it in a variable first, and call the method on it"
    err_help(c, "E0207", recv_at, message, help)
    return bad(c, at)
  end
  place = once(c, open_place(c, part_of(c, recv)), out)
  me = read_place(c, place, recv_at)
  return me if ty_of(c, me) == WRONG

  call = call_function(c, f, name, args, me, at)
  let passed: Int[] = []
  match form_of(c, call)
    TForm.Call(g, list) => begin
      f = g
      passed = list.slice(0)
    end
    _ => return call,
  end
  _both_change(c, place, passed, name)
  changes = c.sigs[f].changes
  ret = c.sigs[f].ret
  whole = hold(c, call, out)
  alone = changes.length == 1 and ret == VOID
  fields = c.m.structs[struct_id(c, ty)].fields
  for n in 0...changes.length
    i = changes[n]
    new = whole
    new = mk(c, TForm.Field(whole, n), fields[i].ty, reg_of(c, whole), at) unless alone
    match place
      Target.Var(v, path, _) => begin
        fits_var(c, v, new)
        out.push(add_stmt(c, TStmtForm.Set(v, path + [i], new)))
      end
      Target.Elem(arr, idx, path, _) => begin
        fits_array(c, arr, new, nil)
        out.push(add_stmt(c, TStmtForm.Store(arr, idx, path + [i], new, false)))
      end
      Target.Bad => begin
      end
    end
  end
  gives = -1
  if ret == VOID
    gives = plain(c, TForm.Nothing, VOID, at)
  else
    gives = mk(c, TForm.Field(whole, changes.length), ret, reg_of(c, whole), at)
  end
  mk(c, TForm.Do(out, gives), ty_of(c, gives), reg_of(c, gives), at)
end

# Refuses a block that changes the variable that the method changes too.
def _both_change(c: Checker, place: Target, passed: Int[], name: String)
  changed = match place
    Target.Var(v, _, _) => v,
    _ => -1,
  end
  return if changed < 0

  for a in passed
    block = match form_of(c, a)
      TForm.Block(_) => true,
      _ => false,
    end
    next unless block

    twice = false
    walk_expr(c.m, a) do |n|
      match n
        Node.Sets(v, _) => twice = true if v == changed,
        _ => begin
        end
      end
    end
    if twice
      message = "this block changes `#{c.vars[changed].name}`, and so does `#{name}` while it runs the block"
      help = "the change of the block would be lost: keep it in another variable"
      err_help(c, "E0207", at_of(c, a), message, help)
      return
    end
  end
end

# Does this expression call a method that changes its value? It is then a
# statement, even when nobody uses what it gives.
def changes_something?(c: Checker, e: Int) -> Bool
  match form_of(c, e)
    TForm.Do(first, _) => begin
      for s in first
        match c.m.stmts[s]
          TStmtForm.Set(_, _, value) => begin
            match form_of(c, value)
              TForm.Call(f, _) => return true unless c.sigs[f].changes.empty?,
              _ => begin
              end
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
  false
end

# Is it a method of the struct whose method this is?
def own_method?(c: Checker, name: String) -> Bool
  me = lookup(c, "self")
  me >= 0 and method_of(c, c.vars[me].ty, name) >= 0
end

# A function that does not exist, but a method has its name.
def method_named?(c: Checker, name: String, at: Span) -> Bool
  if own_method?(c, name)
    ty = c.vars[lookup(c, "self")].ty
    message = "`#{name}` is a method of #{called(c, ty)}"
    d = helped(mistake("E0201", at.start, at.stop, message), "write `@#{name}`")
    c.diags.push(fixed(d, at.start, at.stop, "@#{name}", true))
    return true
  end
  for m in c.methods
    if m.name == name
      message = "`#{name}` is a method of #{called(c, struct_ty(c.m.types, m.owner))}"
      err_help(c, "E0201", at, message, "call it on a value: `x.#{name}`")
      return true
    end
  end
  false
end
