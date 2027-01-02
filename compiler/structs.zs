# Structs and enums for any type: `struct Stack<T>`. The declaration is kept with
# types that are not known, for the functions that are generic too. Each use with
# other types, as `Stack<Int>`, is a struct of its own.
import "./diag.zs"
import "./lexer.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./sources.zs"
import "./state.zs"
import "./exprs.zs"
import "./absent.zs"
import "./choose.zs"
import "./methods.zs"
import "./generics.zs"
import "./notes.zs"

# More structs, or a longer name, come from one that holds itself with a larger
# type each time.
const MOST_STRUCTS = 10_000
const LONGEST_NAME = 1000

# ---- declarations -----------------------------------------------------------

# Gives their fields to all that the program declares.
def fill_structs(c: Checker)
  for d in c.decls
    for name in type_names(c, d.generics, 0)
      used = d.fields.any? { |f| mentions?(c.tree, f.ty, name.text) }
      variants = d.variants
      if variants != nil
        for v in variants
          used = true if v.fields.any? { |f| mentions?(c.tree, f.ty, name.text) }
        end
      end
      unless used
        err(c, "E0213", name_at(name), "nothing in `#{d.name.text}` has the type `#{name.text}`")
      end
    end
  end
  # What is wrong with a declaration comes before what is wrong with a use of it.
  c.now[0].asking = true
  for i in 0...c.decls.length
    _fill(c, i)
  end
  c.now[0].asking = false
  asked = c.asked.slice(0)
  c.asked.clear
  for a in asked
    _finish(c, a.id)
    _blame(c, a.id, a.at)
  end
  for i in 0...c.decls.length
    next unless _contains?(c, i, i, 0)

    d = c.decls[i]
    message = "`#{d.name.text}` contains itself, so it has no size"
    help = "hold a `#{called(c, struct_ty(c.m.types, i))}[]`, or keep an index into one"
    err_help(c, "E0209", name_at(d.name), message, help)
    c.endless.push(i) unless c.endless.includes?(i)
    _drop(c.growing, i)
    for k in 0...c.m.structs.length
      _forget_fields(c, k) if c.m.structs[k].of == i
    end
    _forget_fields(c, i)
  end
end

def _drop(all: Int[], one: Int)
  left = all.filter { |v| v != one }
  all.clear
  for v in left
    all.push(v)
  end
end

# Checks the names in `<T, U>`, and gives those that a call or a value has to
# decide.
def type_names(c: Checker, all: Name[], outer: Int) -> Name[]
  let good: Name[] = []
  for i in outer...all.length
    name = all[i]
    at = name_at(name)
    # The compiler's own functions do not know the structs of the program.
    if own?(c, at)
      good.push(name)
      next
    end
    # A program can give another meaning to `Json`.
    taken = type_taken?(name.text)
    s = c.struct_names.first_of(name.text)
    while s >= 0
      taken = true unless own?(c, c.m.structs[s].at)
      s = c.struct_names.next[s]
    end
    for k in 0...i
      taken = true if all[k].text == name.text
    end
    if taken
      err(c, "E0207", at, "the type `#{name.text}` already exists")
    elsif not capital?(name.text)
      err(c, "E0207", at, "the name of a type starts with a capital letter")
    else
      good.push(name)
    end
  end
  good
end

def _fill(c: Checker, i: Int)
  s = c.m.structs[i]
  d = i
  d = s.of if s.of >= 0
  decl = c.decls[d]
  let known: Named[] = []
  for k in 0...[decl.generics.length, s.types.length].min
    known.push(Named.new(decl.generics[k].text, s.types[k]))
  end
  outer = c.now[0].generics
  c.now[0].generics = known
  list = decl.variants
  if list != nil
    variants_of(c, i, decl, list)
  else
    let fields: Slot[] = []
    for f in decl.fields
      if slot_named(fields, f.name) >= 0
        err(c, "E0207", Span.new(f.start, f.stop), "the field `#{f.name}` is declared twice")
      end
      fields.push(Slot.new(f.name, ty_written(c, f.ty)))
    end
    c.m.structs[i].fields = fields
  end
  c.now[0].generics = outer
end

def _contains?(c: Checker, at: Int, target: Int, depth: Int) -> Bool
  return false if depth > c.m.structs.length

  for f in c.m.structs[at].fields
    s = struct_id(c, inner_or_self(c, f.ty))
    next if s < 0
    return true if origin(c, s) == target or _contains?(c, s, target, depth + 1)
  end
  false
end

# Drops the types of the fields, so that nothing follows them for ever.
def _forget_fields(c: Checker, i: Int)
  s = c.m.structs[i]
  if s.variants.empty?
    c.m.structs[i].fields = []
    return
  end
  for v in s.variants
    for k in 0...v.fields.length
      v.fields[k].ty = WRONG
    end
  end
  for k in 1...s.fields.length
    s.fields[k].ty = WRONG
  end
end

# ---- uses -------------------------------------------------------------------

# The struct as the program declares it.
def origin(c: Checker, i: Int) -> Int
  of = c.m.structs[i].of
  return of if of >= 0

  i
end

# `Stack<Int>`, written as a type or before `.new`.
def applied(c: Checker, name: String, at: Span, types: Int[], whole: Span) -> Int
  let given: Int[] = []
  for t in types
    given.push(ty_written(c, t))
  end
  if name == "Array" and types.length == 1
    text = "#{text_at(c, type_at(c, types[0]))}[]"
    d = mistake("E0201", whole.start, whole.stop, "the type of an array is written with brackets")
    c.diags.push(fixed(helped(d, "write `#{text}`"), whole.start, whole.stop, text, false))
    return WRONG
  end
  i = struct_named(c, name, at)
  if i < 0
    if type_taken?(name) or c.now[0].generics.any? { |g| g.name == name }
      err(c, "E0203", whole, "`#{name}` takes no type")
    else
      no_type(c, name, [], at)
    end
    return WRONG
  end
  want = c.m.structs[i].generics.length
  if want != given.length
    takes = "#{want} types"
    takes = "no type" if want == 0
    takes = "1 type" if want == 1
    err(c, "E0203", whole, "`#{name}` takes #{takes}, and got #{given.length}")
    return WRONG
  end
  struct_ty(c.m.types, instance(c, i, given, whole))
end

# `Stack` alone, where `Stack<Int>` is needed.
def no_types(c: Checker, i: Int, at: Span)
  s = c.m.structs[i]
  types = Array.new(s.generics.length, "Int").join(", ")
  what = "the types"
  what = "the type" if s.generics.length == 1
  message = "`#{s.name}` does not say #{what} `#{s.generics.join("`, `")}` here"
  err_help(c, "E0201", at, message, "write it as `#{s.name}<#{types}>`")
end

# The struct `t` with these types.
def instance(c: Checker, t: Int, types: Int[], at: Span) -> Int
  return t if types.all? { |a| a == WRONG } or c.endless.includes?(t)

  key = "#{t}<#{types.map { |a| a.to_s }.join(",")}>"
  i = c.made.get(key, -1)
  if i < 0
    name = "#{c.m.structs[t].name}<#{types.map { |a| ty_name(c.m, a) }.join(", ")}>"
    if name.bytesize > LONGEST_NAME or c.made.length == MOST_STRUCTS
      c.endless.push(t)
      c.growing.push(t)
      return t
    end
    open = types.any? { |a| unknown_ty?(c, a) }
    add_struct(c, TStruct.new(name, [], t, types, open, [], [], c.m.structs[t].at))
    i = c.m.structs.length - 1
    c.made[key] = i
    c.unfilled.push(i)
  end
  if c.now[0].asking
    c.asked.push(Asked.new(i, at))
  else
    _finish(c, i)
    _blame(c, i, at)
  end
  i
end

# Gives its fields to one that has none yet.
def _finish(c: Checker, i: Int)
  return unless c.unfilled.includes?(i)

  _drop(c.unfilled, i)
  before = c.diags.length
  _fill(c, i)
  first = first_diag(c, before)
  cut_diags(c, before)
  decl = c.decls[origin(c, i)]
  return if first == nil or c.diags.any? { |d| decl.start <= d.start and d.stop <= decl.stop }

  let types: String[] = []
  of = c.m.structs[i].types
  for k in 0...[decl.generics.length, of.length].min
    types.push("`#{decl.generics[k].text}` = #{called(c, of[k])}")
  end
  message = "`#{decl.name.text}` does not work with #{types.join(" and ")}"
  c.broken.push(Broken.new(i, message, "at #{shown_at(c, first.start)}, #{first.message}"))
end

# The first mistake in the source among those that came after `before`.
def first_diag(c: Checker, before: Int) -> Diag?
  return nil if c.diags.length <= before

  best = before
  for k in before...c.diags.length
    best = k if c.diags[k].start < c.diags[best].start
  end
  c.diags[best]
end

# Reports what is wrong with these types where the program asks for them.
def _blame(c: Checker, i: Int, at: Span)
  for b in c.broken
    err_help(c, "E0213", at, b.message, b.help) if b.id == i
  end
end

# The structs that hold themselves with a larger type each time.
def too_many(c: Checker)
  for t in c.growing
    name = c.decls[t].name
    err(c, "E0213", name_at(name), "`#{name.text}` needs a new type each time it holds itself")
  end
  c.growing.clear
end

def unknown_ty?(c: Checker, ty: Int) -> Bool
  match c.m.types.forms[ty]
    TyForm.Basic => ty == WRONG,
    TyForm.Array(of) => unknown_ty?(c, of),
    TyForm.Opt(of) => unknown_ty?(c, of),
    TyForm.Hash(k, v) => unknown_ty?(c, k) or unknown_ty?(c, v),
    TyForm.Struct(i) => c.m.structs[i].open,
    TyForm.Fn(_, _) => false,
  end
end

# ---- values -----------------------------------------------------------------

# `Stack.new(items: xs)`: the values tell what `T` is.
def infer(c: Checker, t: Int, name: String, at: Span, args: Arg[], whole: Span) -> Int
  return bad(c, whole) if c.endless.includes?(t)

  decl = c.decls[t]
  let params: Param[]? = nil
  list = decl.variants
  if list == nil
    return only_new(c, t, name, at, whole) if name != "new"

    params = decl.fields
  else
    for k in 0...list.length
      next if list[k].name.text != name or params != nil

      note_variant(c, t, k, at)
      params = list[k].fields
    end
    if params == nil
      no_variant(c, t, name, at)
      return bad(c, whole)
    end
  end
  note_arguments(c, t, name, args)
  note_known(c, at, name, "MADE")
  before = c.diags.length
  what = "`#{decl.name.text}.#{name}`"
  slots = arg_slots(c, params.map { |p| p.name }, what, args, false)
  if c.diags.length == before
    let given: Filled[] = []
    for i in slots
      given.push(Filled.new(i, bad(c, whole))) if i >= 0
    end
    missing(c, _fields_of(c, t, name), what, args.length, given, whole)
  end
  types = decl.generics.map { |g| Named.new(g.text, NONE) }
  let values: Int[] = Array.new(args.length, -1)
  for turn in 0...3
    for k in 0...args.length
      next if doubt(c.tree, args[k].value) != turn or slots[k] < 0

      values[k] = argument(c, args[k].value, params[slots[k]].ty, types)
    end
  end
  for n in types
    next if n.ty >= 0

    # An empty array tells nothing, and what to write is not about it.
    others = false
    for k in before...c.diags.length
      others = true if c.diags[k].code != "E0212"
    end
    unless others
      cut_diags(c, before)
      dots = "(…)"
      dots = "" if args.empty?
      ints = Array.new(types.length, "Int").join(", ")
      help = "write `#{decl.name.text}<#{ints}>.#{name}#{dots}`, with the type it has"
      message = "nothing tells here what `#{n.name}` is in `#{decl.name.text}`"
      err_help(c, "E0213", whole, message, help)
    end
    return bad(c, whole)
  end
  s = instance(c, t, types.map { |n| n.ty }, whole)
  let given: Filled[] = []
  for k in 0...args.length
    given.push(Filled.new(slots[k], values[k])) if slots[k] >= 0 and values[k] >= 0
  end
  missing(c, _fields_of(c, s, name), what, args.length, given, whole) if c.diags.length == before
  build(c, s, name, given, whole)
end

# The fields that `Stack.new` or `Result.Ok` takes.
def _fields_of(c: Checker, s: Int, name: String) -> Slot[]
  k = variant_named(c, s, name)
  return c.m.structs[s].variants[k].fields if k >= 0

  c.m.structs[s].fields
end

# The number of a variant, or -1.
def variant_named(c: Checker, s: Int, name: String) -> Int
  all = c.m.structs[s].variants
  for k in 0...all.length
    return k if all[k].name == name
  end
  -1
end

# The value of a struct or of a variant, from those of its fields.
def build(c: Checker, s: Int, name: String, given: Filled[], at: Span) -> Int
  k = variant_named(c, s, name)
  let fields: Filled[] = []
  if k >= 0
    fields.push(Filled.new(0, plain(c, TForm.Int(k), BYTE, at)))
    slots = c.m.structs[s].variants[k].slots
    for g in given
      fields.push(Filled.new(slots[g.field], g.value))
    end
  else
    fields = given.slice(0)
  end
  mk(c, TForm.Struct(fields), struct_ty(c.m.types, s), reach_fields(c, nowhere(), fields), at)
end

# `Point.make`, when only `new` makes one.
def only_new(c: Checker, s: Int, method: String, at: Span, whole: Span) -> Int
  message = "`#{c.m.structs[s].name}` only has `new`"
  if method_of(c, struct_ty(c.m.types, s), method) >= 0
    err_help(c, "E0204", at, message, "`#{method}` is for a value: `x.#{method}`")
  else
    err(c, "E0204", at, message)
  end
  bad(c, whole)
end

# `Point.new(…)` or `Shape.Circle(…)`, for a struct whose types are known.
def construct_in(c: Checker, s: Int, method: String, at: Span, args: Arg[], whole: Span) -> Int
  return variant_value(c, s, method, at, args, whole) if enum?(c, struct_ty(c.m.types, s))
  return only_new(c, s, method, at, whole) if method != "new"

  note_known(c, at, method, "MADE")
  note_arguments(c, s, method, args)
  given = struct_args(c, s, args, false, whole)
  build(c, s, method, given, whole)
end

# The arguments of `new` (all fields) or `with` (some, by name).
def struct_args(c: Checker, s: Int, args: Arg[], partial: Bool, at: Span) -> Filled[]
  given_fields(c, c.m.structs[s].fields, "`#{c.m.structs[s].name}.new`", args, partial, at)
end

# The values given for the fields `all` of `what`.
def given_fields(
  c: Checker,
  all: Slot[],
  what: String,
  args: Arg[],
  partial: Bool,
  at: Span
) -> Filled[]
  before = c.diags.length
  slots = arg_slots(c, all.map { |f| f.name }, what, args, partial)
  unknown = c.diags.length > before
  let out: Filled[] = []
  for k in 0...args.length
    i = slots[k]
    out.push(Filled.new(i, typed(c, args[k].value, all[i].ty))) if i >= 0
  end
  missing(c, all, what, args.length, out, at) if not partial and not unknown
  out
end

# The field that each argument is for, or -1.
def arg_slots(c: Checker, all: String[], what: String, args: Arg[], partial: Bool) -> Int[]
  let out: Int[] = []
  for k in 0...args.length
    name = args[k].name
    at = expr_at(c, args[k].value)
    slot = -1
    if name != nil
      for i in 0...all.length
        slot = i if slot < 0 and all[i] == name.text
      end
      if slot < 0
        of = what.delete_suffix(".new`").delete_prefix("`").delete_suffix("`")
        message = "#{of} has no field `#{name.text}`"
        unknown(c, "E0204", name_at(name), message, nearest(name.text, all))
      end
    elsif partial
      err(c, "E0203", at, "`with` takes named fields: `p.with(x: 1.0)`")
    elsif k < all.length
      slot = k
    end
    if slot < 0
      expr(c, args[k].value, NONE)
    elsif out.includes?(slot)
      err(c, "E0203", at, "the field `#{all[slot]}` is given twice")
    end
    out.push(slot)
  end
  out
end

# Adds the fields that can be left out, and reports the others.
def missing(c: Checker, all: Slot[], what: String, n: Int, out: Filled[], at: Span)
  if n > all.length
    count?(c, what, all.length, n, at)
    return
  end
  let names: String[] = []
  for i in 0...all.length
    next if out.any? { |f| f.field == i }

    of = inner_ty(c.m.types, all[i].ty)
    if of >= 0
      out.push(Filled.new(i, nil_of(c, of, at)))
    else
      names.push("`#{all[i].name}`")
    end
  end
  err(c, "E0203", at, "#{what} is missing #{names.join(", ")}") unless names.empty?
end
