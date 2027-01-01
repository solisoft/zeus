# Generic functions. Their body is checked once with types that are not known,
# which finds the errors that every call would have. Each call then decides the
# types, and a version of the function is compiled for them.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./sources.zs"
import "./state.zs"
import "./exprs.zs"
import "./places.zs"
import "./structs.zs"
import "./methods.zs"
import "./blocks.zs"
import "./check.zs"
import "./kept.zs"

# More versions than that come from a function that calls itself with a larger
# type each time.
const MOST_VERSIONS = 1000
# So does a type with more types than that inside each other.
const DEEPEST_TYPE = 40

def generic_names(c: Checker, f: FnDecl)
  for name in type_names(c, f.generics, f.outer)
    # The checker itself decides the types of its own functions.
    used = f.params.any? { |p| mentions?(c.tree, p.ty, name.text) }
    unless used or own?(c, name_at(name))
      message = "no parameter has the type `#{name.text}`, so a call cannot tell what it is"
      err(c, "E0213", name_at(name), message)
    end
  end
  if (f.kind == FnKind.Export or f.kind == FnKind.Extern) and not f.generics.empty?
    message = "a function that C can call has only one version, so its types are written"
    err(c, "E0211", name_at(f.generics[0]), message)
  end
end

def shape_params(c: Checker, f: FnDecl) -> Slot[]
  let out: Slot[] = []
  for p in f.params
    out.push(Slot.new(p.name, param_ty(c, p.ty)))
  end
  out
end

def shape_ret(c: Checker, f: FnDecl) -> Int
  ret = f.ret
  return VOID if ret == nil

  ty_written(c, ret)
end

# The names of the types of a function, while nothing that depends on them is an
# error.
def unknown_types(f: FnDecl) -> Named[]
  f.generics.map { |g| Named.new(g.text, WRONG) }
end

# Gives their meaning to the names of these types, and what they meant before.
def _with_types(c: Checker, types: Named[]) -> Named[]
  outer = c.now[0].generics
  let known: Named[] = []
  for t in types
    ty = t.ty
    ty = WRONG if ty < 0
    known.push(Named.new(t.name, ty))
  end
  c.now[0].generics = known
  outer
end

# A type written in a function. What is wrong with it was reported with the
# function.
def _written(c: Checker, t: Int, types: Named[]) -> Int
  outer = _with_types(c, types)
  before = c.diags.length
  ty = ty_written(c, t)
  cut_diags(c, before)
  c.now[0].generics = outer
  ty
end

# The same, or NONE when the call has not decided all that it needs.
def _decided(c: Checker, t: Int, types: Named[]) -> Int
  return NONE if types.any? { |n| n.ty < 0 and mentions?(c.tree, t, n.name) }

  _written(c, t, types)
end

# ---- calls ------------------------------------------------------------------

# `me` is the value that a method runs on, or -1.
def call_function(c: Checker, f: Int, name: String, args: Int[], me: Int, at: Span) -> Int
  generic = f < c.fns.length and not c.fns[f].generics.empty?
  let types: Named[] = []
  if generic
    for g in c.fns[f].generics
      known = NONE
      known = VOID if g.text == USED
      types.push(Named.new(g.text, known))
    end
  end
  # `Stack<Int>` tells what `T` is in its methods.
  if me >= 0
    s = struct_id(c, ty_of(c, me))
    if s >= 0 and c.m.structs[s].of >= 0
      for i in 0...[types.length, c.m.structs[s].types.length].min
        types[i].ty = c.m.structs[s].types[i]
      end
    end
  end
  params = c.sigs[f].params
  ret = c.sigs[f].packed
  unless generic
    c.calls.push(f)
    may_use_kept(c, f, at)
  end
  unless count?(c, "`#{name}`", params.length, args.length, at)
    ret = WRONG if ret == VOID
    return add_expr(c, TForm.Error, ret, nowhere(), at)
  end
  let out: Int[] = []
  for a in args
    out.push(bad(c, expr_at(c, a)))
  end
  # A literal takes the type that the other arguments decide, and nil has none of
  # its own.
  for turn in 0...3
    for i in 0...args.length
      next if fn_ty?(c.m.types, params[i].ty)

      when_ = 0
      when_ = doubt(c.tree, args[i]) if generic
      next if when_ != turn

      if generic
        out[i] = argument(c, args[i], c.fns[f].params[i].ty, types)
      else
        out[i] = typed(c, args[i], params[i].ty)
      end
    end
  end
  # The result is new, or was reached through an argument. So is what the function
  # gives to a block, and what the block gives back may be old.
  reg = reach(c, fresh(c), out)
  reg = join_regions(reg, reg_of(c, me)) if me >= 0
  takes_reg = reg
  for p in params
    match c.m.types.forms[p.ty]
      TyForm.Fn(_, gives) => takes_reg.lo = 0 if gives == WRONG or holds_refs?(c, gives),
      _ => begin
      end
    end
  end
  for i in 0...args.length
    match c.m.types.forms[params[i].ty]
      TyForm.Fn(takes, gives) => begin
        made = Made.new(-1, nowhere())
        if generic
          made = _block_argument(c, name, args[i], c.fns[f].params[i].ty, types, takes_reg)
        else
          made = closure(c, name, args[i], takes, gives, takes_reg)
        end
        out[i] = made.block
        reg = join_regions(reg, made.gave)
      end
      _ => begin
      end
    end
  end
  if generic
    v = version_of(c, f, types, at)
    if v < 0
      c.calls.push(f)
      let ret_ty = VOID
      written = c.fns[f].ret
      ret_ty = _written(c, written, types) if written != nil
      return add_expr(c, TForm.Error, ret_ty, nowhere(), at)
    end
    f = v
    ret = c.sigs[v].packed
    c.calls.push(f)
  end
  out.push(me) if me >= 0
  may_keep(c, f, name, reg, at)
  mk(c, TForm.Call(f, out), ret, reg, at)
end

# An argument whose type `t` may depend on the call.
def argument(c: Checker, a: Int, t: Int, types: Named[]) -> Int
  before = c.diags.length
  at = expr_at(c, a)
  value = -1
  want = _decided(c, t, types)
  if want >= 0
    value = typed(c, a, want)
  else
    value = value_of(c, a, NONE)
    _learn(c, t, ty_of(c, value), types)
    want = _decided(c, t, types)
    if want >= 0
      value = coerce(c, value, want)
    elsif ty_of(c, value) != WRONG
      message = "`#{text_at(c, type_at(c, t))}` is needed here, and this is #{called(c, ty_of(c, value))}"
      value = refuse(c, "E0202", at, message)
    end
  end
  return value if c.diags.length == before

  for n in types
    if n.ty >= 0 and mentions?(c.tree, t, n.name)
      last = c.diags.length - 1
      c.diags[last].help = "`#{n.name}` is #{called(c, n.ty)} in this call" if c.diags[last].help == nil
      break
    end
  end
  value
end

# A block whose types may depend on the call. What it gives can decide one.
def _block_argument(c: Checker, name: String, a: Int, t: Int, types: Named[], reg: Region) -> Made
  let takes: Int[] = []
  gives = -1
  match c.tree.types[t].form
    TypeForm.Fn(params, ret) => begin
      takes = params.slice(0)
      gives = ret
    end
    _ => begin
    end
  end
  at = expr_at(c, a)
  # The parameter of the caller has all its types.
  match c.tree.exprs[a].form
    ExprForm.Name(n) => begin
      v = lookup(c, n)
      if v >= 0
        match c.m.types.forms[c.vars[v].ty]
          TyForm.Fn(own, _) => begin
            for i in 0...[takes.length, own.length].min
              _learn(c, takes[i], own[i], types)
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
  let known: Int[] = []
  for one in takes
    ty = _decided(c, one, types)
    if ty < 0
      message = "the other arguments do not tell what `#{text_at(c, type_at(c, one))}` is"
      return Made.new(refuse(c, "E0213", at, message), nowhere())
    end
    known.push(ty)
  end
  want = NONE
  if void_form?(c.tree, gives)
    want = VOID
  else
    want = _decided(c, gives, types)
  end
  made = closure(c, name, a, known, want, reg)
  return made if want >= 0

  match c.m.types.forms[ty_of(c, made.block)]
    TyForm.Fn(_, own) => begin
      _learn(c, gives, own, types)
      decided = _decided(c, gives, types)
      if decided < 0 or not same_ty?(c, decided, own)
        written = text_at(c, type_at(c, gives))
        err(c, "E0202", at, "this block gives #{called(c, own)}, and `#{written}` is needed")
      end
    end
    _ => begin
    end
  end
  made
end

def void_form?(t: Tree, id: Int) -> Bool
  match t.types[id].form
    TypeForm.Name(n) => n == "Void",
    _ => false,
  end
end

# Finds in the type of a value the types that `t` leaves open.
def _learn(c: Checker, t: Int, ty: Int, types: Named[])
  m = c.m.types
  match c.tree.types[t].form
    TypeForm.Name(n) => begin
      for i in 0...types.length
        if types[i].name == n and types[i].ty < 0
          types[i].ty = ty
          return
        end
      end
    end
    TypeForm.Array(of) => _learn(c, of, item_ty(m, ty), types) if array_ty?(m, ty),
    TypeForm.Opt(of) => _learn(c, of, inner_or_self(c, ty), types),
    TypeForm.Hash(k, v) => begin
      if hash_ty?(m, ty)
        _learn(c, k, key_ty(m, ty), types)
        _learn(c, v, value_ty(m, ty), types)
      end
    end
    TypeForm.Of(name, inside) => begin
      s = struct_of(m, ty)
      if s >= 0 and c.m.structs[s].of >= 0 and c.m.structs[c.m.structs[s].of].name == name.text
        of = c.m.structs[s].types
        for i in 0...[inside.length, of.length].min
          _learn(c, inside[i], of[i], types)
        end
      end
    end
    TypeForm.Fn(_, _) => begin
    end
  end
end

# ---- versions ---------------------------------------------------------------

# The function `f` for these types. -1 when one of them is not known, because of
# an error or because the caller is generic itself.
def version_of(c: Checker, f: Int, known: Named[], call: Span) -> Int
  for n in known
    return -1 if n.ty < 0 or unknown_ty?(c, n.ty)
  end
  types = known.map { |n| n.ty }
  first = c.sigs.length - c.versions.length
  for i in 0...c.versions.length
    return first + i if c.versions[i].of == f and c.versions[i].types == types
  end
  decl = c.fns[f]
  names = types.map { |t| called(c, t) }
  outer = _with_types(c, known)
  before = c.diags.length
  params = shape_params(c, decl)
  ret = shape_ret(c, decl)
  cut_diags(c, before)
  c.now[0].generics = outer
  owner = NONE
  s = struct_id(c, c.sigs[f].owner)
  owner = struct_ty(c.m.types, instance(c, s, types.slice(0, decl.outer), call)) if s >= 0
  changes = changes_of(c, f, owner)
  # No call can write this name.
  name = c.sigs[f].name
  name = "#{called(c, owner)}.#{decl.name.text}" if owner >= 0 and decl.outer > 0
  name = "#{name}<#{names.slice(decl.outer).join(", ")}>" if names.length > decl.outer
  at = name_at(decl.name)
  packed = packed_of(c, owner, changes, name, ret, at)
  c.sigs.push(Sig.new(name, c.sigs[f].private, params, ret, at, false, owner, changes, packed))
  c.versions.push(Version.new(f, types, call, c.now[0].current))
  c.sigs.length - 1
end

# Checks the versions that the calls need, which may need others.
def check_versions(c: Checker, fns: TFn[])
  let broken: Bool[] = []
  for f in c.fns
    broken.push(c.diags.any? { |d| f.start <= d.start and d.stop <= f.stop })
  end
  i = 0
  while i < c.versions.length
    v = c.versions[i]
    decl = c.fns[v.of]
    endless = v.types.any? { |t| _depth(c, t) > DEEPEST_TYPE }
    let known: Named[] = []
    for k in 0...decl.generics.length
      known.push(Named.new(decl.generics[k].text, v.types[k]))
    end
    c.now[0].generics = known
    c.now[0].current = i
    before = c.diags.length
    f = check_function(c, c.fns.length + i, decl)
    first = first_diag(c, before)
    cut_diags(c, before)
    _does_not_work(c, i, first) if first != nil and not broken[v.of]
    f.made_from = v.of
    fns.push(f)
    i += 1
    if i == MOST_VERSIONS or endless
      message = "`#{decl.name.text}` needs a new type each time it calls itself"
      err(c, "E0213", name_at(decl.name), message)
      break
    end
  end
  c.now[0].generics = []
  c.now[0].current = -1
end

# How many types are inside each other in this one.
def _depth(c: Checker, ty: Int) -> Int
  match c.m.types.forms[ty]
    TyForm.Array(of) => 1 + _depth(c, of),
    TyForm.Opt(of) => 1 + _depth(c, of),
    TyForm.Hash(k, v) => 1 + [_depth(c, k), _depth(c, v)].max,
    TyForm.Struct(s) => begin
      most = 0
      for t in c.m.structs[s].types
        most = [most, _depth(c, t)].max
      end
      1 + most
    end
    _ => 0,
  end
end

# Reports an error of a version where the program asked for these types.
def _does_not_work(c: Checker, i: Int, d: Diag)
  while c.versions[i].from >= 0
    i = c.versions[i].from
  end
  v = c.versions[i]
  decl = c.fns[v.of]
  let types: String[] = []
  for k in 0...[decl.generics.length, v.types.length].min
    types.push("`#{decl.generics[k].text}` = #{called(c, v.types[k])}")
  end
  message = "`#{decl.name.text}` does not work with #{types.join(" and ")}"
  err_help(c, "E0213", v.call, message, "at #{shown_at(c, d.start)}, #{d.message}")
end

# ---- types that are written -------------------------------------------------

def mentions?(t: Tree, id: Int, name: String) -> Bool
  match t.types[id].form
    TypeForm.Name(n) => n == name,
    TypeForm.Array(of) => mentions?(t, of, name),
    TypeForm.Opt(of) => mentions?(t, of, name),
    TypeForm.Hash(k, v) => mentions?(t, k, name) or mentions?(t, v, name),
    TypeForm.Of(_, types) => types.any? { |x| mentions?(t, x, name) },
    TypeForm.Fn(params, ret) => params.any? { |x| mentions?(t, x, name) } or mentions?(t, ret, name),
  end
end

# How much doubt does it leave about its type? `1` can be a Float, and `[]` or
# `nil` anything.
def doubt(t: Tree, e: Int) -> Int
  match t.exprs[e].form
    ExprForm.Nil => 2,
    ExprForm.Whole(_) => 1,
    ExprForm.Real(_) => 1,
    ExprForm.Neg(of) => doubt(t, of),
    ExprForm.Array(items) => begin
      if items.all? { |i| doubt(t, i) > 0 }
        1
      else
        0
      end
    end
    ExprForm.Hash(pairs) => begin
      if pairs.empty?
        1
      else
        0
      end
    end
    _ => 0,
  end
end
