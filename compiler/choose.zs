# Enums, `match`, and an `if` that gives a value.
#
# An enum is a struct: the number of its variant, then slots for the values. Two
# variants share a slot when it has the same type in both. Once checked, a
# `match` is an `if` with its `elsif`, whose last way needs no test.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./state.zs"
import "./exprs.zs"
import "./absent.zs"
import "./structs.zs"
import "./methods.zs"
import "./stmts.zs"
import "./blocks.zs"
import "./lexer.zs"
import "./json.zs"
import "./notes.zs"

# More would not help to understand the mistake.
const _SHOWN = 3

# ---- enums ------------------------------------------------------------------

# Gives its fields to the enum `i`.
def variants_of(c: Checker, i: Int, decl: StructDecl, list: VariantDecl[])
  let out: Variant[] = []
  for v in list
    name = v.name.text
    err(c, "E0207", name_at(v.name), "the name of a variant starts with a capital letter") unless capital?(name)
    if out.any? { |o| o.name == name }
      err(c, "E0207", name_at(v.name), "the variant `#{name}` is declared twice")
    end
    let fields: Slot[] = []
    for f in v.fields
      if slot_named(fields, f.name) >= 0
        err(c, "E0207", Span.new(f.start, f.stop), "the value `#{f.name}` is declared twice")
      end
      fields.push(Slot.new(f.name, ty_written(c, f.ty)))
    end
    out.push(Variant.new(name, fields, []))
  end
  if out.empty?
    err(c, "E0207", name_at(decl.name), "an enum has at least one variant")
  elsif out.length > 256
    err(c, "E0207", name_at(decl.name), "an enum has at most 256 variants")
  end
  slots = _share_slots(out)
  # The small ones first, next to the number of the variant.
  let order: Int[] = []
  for size in 0..3
    for k in 0...slots.length
      order.push(k) if _size_rank(slots[k].ty) == size
    end
  end
  for v in out
    for n in 0...v.slots.length
      v.slots[n] = 1 + place_in(order, v.slots[n])
    end
  end
  fields = [Slot.new("variant", BYTE)]
  for k in order
    fields.push(slots[k])
  end
  c.m.structs[i].fields = fields
  c.m.structs[i].variants = out
end

# Finds a slot for each value of the variants.
def _share_slots(all: Variant[]) -> Slot[]
  let slots: Slot[] = []
  for v in all
    for f in v.fields
      k = 0
      while k < slots.length and (slots[k].ty != f.ty or v.slots.includes?(k))
        k += 1
      end
      if k == slots.length
        slots.push(Slot.new(f.name, f.ty))
      elsif not slots[k].name.split("/").includes?(f.name)
        slots[k].name = "#{slots[k].name}/#{f.name}"
      end
      v.slots.push(k)
    end
  end
  slots
end

def _size_rank(ty: Int) -> Int
  case ty
  when BOOL, BYTE, INT8 then 0
  when INT16, FLOAT16 then 1
  when INT32, FLOAT32 then 2
  else 3
  end
end

# `Shape.Circle(2.0)`
def variant_value(c: Checker, s: Int, name: String, at: Span, args: Arg[], whole: Span) -> Int
  k = variant_named(c, s, name)
  if k < 0
    no_variant(c, s, name, at)
    return bad(c, whole)
  end
  st = c.m.structs[s]
  note_variant(c, s, k, at)
  note_arguments(c, s, name, args)
  given = given_fields(c, st.variants[k].fields, "`#{st.name}.#{name}`", args, false, whole)
  build(c, s, name, given, whole)
end

def no_variant(c: Checker, s: Int, name: String, at: Span)
  offer_made(c, "", s, name)
  st = c.m.structs[s]
  message = "`#{st.name}` has no variant `#{name}`"
  if method_of(c, struct_ty(c.m.types, s), name) >= 0
    err_help(c, "E0204", at, message, "`#{name}` is a method: call it on a value, `x.#{name}`")
    return
  end
  names = st.variants.map { |v| v.name }
  near = nearest(name, names)
  if near.empty?
    err_help(c, "E0204", at, message, "it has #{names.join(", ")}")
  else
    unknown(c, "E0204", at, message, near)
  end
end

# A field of an enum, which only a `match` can read.
def no_enum_field(c: Checker, s: Int, name: String, at: Span)
  st = c.m.structs[s]
  for v in st.variants
    if slot_named(v.fields, name) >= 0
      arm = "#{st.name}.#{v.name}(#{v.fields.map { |f| f.name }.join(", ")})"
      message = "only some values of #{st.name} have a `#{name}`"
      err_help(c, "E0204", at, message, "read it in a `match`, in the arm `#{arm} => …`")
      return
    end
  end
  let names: String[] = []
  for m in c.methods
    names.push(m.name) if m.owner == origin(c, s)
  end
  near = nearest(name, names)
  message = "#{st.name} has no method `#{name}`"
  if near.empty?
    d = mistake("E0204", at.start, at.stop, message)
    c.diags.push(say_json(c, d, struct_ty(c.m.types, s)))
  else
    unknown(c, "E0204", at, message, near)
  end
end

# The name of the variant of a value.
def variant_name(c: Checker, s: Int, e: Int, at: Span) -> Int
  let out: Int[] = []
  e = hold(c, e, out)
  v = new_var(c, "", STR, nowhere(), SetBy.Program)
  names = c.m.structs[s].variants.map { |one| one.name }
  let ways: Int[] = []
  for n in 1..names.length
    k = names.length - n
    set = [set_var(c, v, plain(c, TForm.Str(names[k]), STR, at))]
    if n == 1
      ways = set
    else
      ways = [add_stmt(c, TStmtForm.If(variant_test(c, e, k, at), set, ways))]
    end
  end
  for w in ways
    out.push(w)
  end
  mk(c, TForm.Do(out, read(c, v, at)), STR, Region.new(0, 0), at)
end

# Is `e` of the variant `k`?
def variant_test(c: Checker, e: Int, k: Int, at: Span) -> Int
  number = plain(c, TForm.Field(e, 0), BYTE, at)
  number = plain(c, TForm.Builtin(Builtin.Widen, [number]), INT, at)
  plain(c, TForm.Bin(BinOp.Eq, number, int_value(c, k, at)), BOOL, at)
end

# `l and r`, or `l or r`. Without `l`, which is then -1, it is `r`.
def _logic(c: Checker, both: Bool, l: Int, r: Int) -> Int
  return r if l < 0

  at = Span.new(at_of(c, l).start, at_of(c, r).stop)
  form = TForm.Or(l, r)
  form = TForm.And(l, r) if both
  plain(c, form, BOOL, at)
end

# ---- == on structs and enums ------------------------------------------------

# Are two values of a struct, or of an enum, the same in every field?
def same_fields(c: Checker, s: Int, op: BinOp, l: Int, r: Int, at: Span) -> Int
  let out: Int[] = []
  l = hold(c, l, out)
  r = hold(c, r, out)
  st = c.m.structs[s]
  all = -1
  if st.variants.empty?
    for i in 0...st.fields.length
      all = _logic(c, true, all, _same_field(c, st, l, r, i, at))
    end
  else
    all = _same_field(c, st, l, r, 0, at)
    for k in 0...st.variants.length
      same = -1
      for i in st.variants[k].slots
        same = _logic(c, true, same, _same_field(c, st, l, r, i, at))
      end
      if same >= 0
        other = negation(c, variant_test(c, l, k, at), at)
        all = _logic(c, true, all, _logic(c, false, other, same))
      end
    end
  end
  all = bool_value(c, true, at) if all < 0
  all = negation(c, all, at) if op == BinOp.Ne
  plain(c, TForm.Do(out, all), BOOL, at)
end

def _same_field(c: Checker, st: TStruct, l: Int, r: Int, i: Int, at: Span) -> Int
  ty = st.fields[i].ty
  a = mk(c, TForm.Field(l, i), ty, reg_of(c, l), at)
  b = mk(c, TForm.Field(r, i), ty, reg_of(c, r), at)
  equal(c, a, b, at)
end

def equal(c: Checker, l: Int, r: Int, at: Span) -> Int
  return same_or_nil(c, BinOp.Eq, l, r, at) if opt?(c.m.types, ty_of(c, l))

  bin(c, BinOp.Eq, l, r, at)
end

# ---- match ------------------------------------------------------------------

# What a pattern takes: the shapes inside are numbers in `Shapes`.
enum ShapeForm
  Any
  Variant(of: Int, number: Int)
  Nil
  Some
  Truth(value: Bool)
  # A number or a text, as one that stands for it.
  Text(text: String)
end

struct Shape
  form: ShapeForm
  inside: Int[]
end

struct Shapes
  all: Shape[]
end

def _shape(all: Shapes, form: ShapeForm, inside: Int[]) -> Int
  all.all.push(Shape.new(form, inside))
  all.all.length - 1
end

def _any(all: Shapes, n: Int) -> Int[]
  let out: Int[] = []
  for _i in 0...n
    out.push(_shape(all, ShapeForm.Any, []))
  end
  out
end

# A name in a pattern, and the value that it takes.
struct Taken
  name: String
  at: Span
  value: Int
end

# What an arm tests and names, in this order.
struct Seen
  tests: Int[]
  names: Taken[]
end

# A way of a `match`: its test, or -1, and its lines.
struct Taking
  test: Int
  body: Int[]
end

def matching(c: Checker, on: Int, arms: Arm[], at: Span, out: Int[])
  value = value_of(c, on, NONE)
  ty = ty_of(c, value)
  # A guard could change the variable that the arms look at.
  value = hold(c, value, out)
  sound = ty != WRONG
  all = Shapes.new([])
  # What the arms so far take: one shape in each row.
  let above: Int[][] = []
  no_nil = false
  let made: Taking[] = []
  let after_: Int[]? = nil
  for arm in arms
    seen = Seen.new([], [])
    one = value
    one = inner(c, value) if no_nil
    let shapes: Int[] = []
    test = -1
    for id in arm.pats
      pat = c.tree.pats[id]
      pat_at = Span.new(pat.start, pat.stop)
      own = Seen.new([], [])
      shape = _pattern(c, all, id, one, own)
      shape = _shape(all, ShapeForm.Some, [shape]) if shape >= 0 and no_nil
      shapes.push(shape)
      if arm.pats.length == 1
        seen = own
        break
      end
      unless own.names.empty?
        first = own.names[0]
        message = "`#{first.name}` would have no value when it is another pattern of this arm"
        err_help(c, "E0216", first.at, message, "write `_`, or an arm for each pattern")
        sound = false
      end
      # Nothing to test: this one takes all.
      whole = _all_tests(c, own.tests)
      whole = bool_value(c, true, pat_at) if whole < 0
      test = _logic(c, false, test, whole)
    end
    test = _all_tests(c, seen.tests) if arm.pats.length == 1
    nil_too = arm.pats.any? { |p| c.tree.pats[p].form == PatForm.Nil }
    guard = arm.guard
    no_nil = true if guard == nil and nil_too and opt?(c.m.types, ty)
    own_rows = above.length
    for n in 0...shapes.length
      shape = shapes[n]
      if shape < 0
        sound = false
      elsif sound
        if _left(c, all, above, [shape], [ty]) == nil
          message = "this pattern takes nothing: the ones before take all its values"
          message = "this arm never runs: the ones above take all its values" if arm.pats.length == 1
          pat = c.tree.pats[arm.pats[n]]
          err_help(c, "E0216", Span.new(pat.start, pat.stop), message, "remove it, or put it first")
        else
          above.push([shape])
        end
      end
    end
    if guard != nil
      while above.length > own_rows
        above.pop
      end
    end

    open_scope(c)
    let first: Int[] = []
    for t in seen.names
      v = bind(c, t.name, t.at, ty_of(c, t.value), reg_of(c, t.value), SetBy.Pattern)
      first.push(set_var(c, v, t.value))
    end
    let more: Int[] = []
    if guard != nil
      cond = condition(c, guard)
      more = facts(c, cond).yes
      cond = plain(c, TForm.Do(first, cond), BOOL, at_of(c, cond))
      test = _logic(c, true, test, cond)
      first = []
    end
    before = c.now[0].known
    c.now[0].known = with_all(before, more)
    body = first + block(c, arm.body)
    close_scope(c)
    known = c.now[0].known
    c.now[0].known = before
    unless leaves?(c, body)
      if after_ == nil
        after_ = known
      else
        after_ = only_in(after_, known)
      end
    end
    made.push(Taking.new(test, body))
  end
  c.now[0].known = after_ if after_ != nil
  _forgotten(c, all, above, ty, Span.new(at.start, expr_at(c, on).stop)) if sound
  # Every value goes somewhere, so what the last arm would test is true.
  let ways: Int[] = []
  for n in 1..made.length
    way = made[made.length - n]
    if n == 1 or way.test < 0
      ways = way.body
    else
      ways = [add_stmt(c, TStmtForm.If(way.test, way.body, ways))]
    end
  end
  for w in ways
    out.push(w)
  end
end

def _all_tests(c: Checker, tests: Int[]) -> Int
  all = -1
  for t in tests
    all = _logic(c, true, all, t)
  end
  all
end

def _forgotten(c: Checker, all: Shapes, above: Int[][], ty: Int, at: Span)
  let missing: String[] = []
  while missing.length <= _SHOWN
    row = _left(c, all, above, _any(all, 1), [ty])
    break if row == nil

    missing.push(_shown(c, all, row[0]))
    above.push(row)
  end
  return if missing.empty?

  first = missing[0]
  if first == "_"
    message = "this `match` does not say what to do with every #{called(c, ty)}"
    err_help(c, "E0216", at, message, "end it with `_ => …`, for all the others")
    return
  end
  and_ = ""
  and_ = " and others" if missing.length > _SHOWN
  names = missing.slice(0, [missing.length, _SHOWN].min).map { |m| "`#{m}`" }
  help = "add an arm, `#{first} => …`, or `_ => …` for all the others"
  err_help(c, "E0216", at, "this `match` forgets #{names.join(", ")}#{and_}", help)
end

# What `value` must be for a pattern: its shape, or -1 after an error.
def _pattern(c: Checker, all: Shapes, id: Int, value: Int, seen: Seen) -> Int
  pat = c.tree.pats[id]
  at = Span.new(pat.start, pat.stop)
  ty = ty_of(c, value)
  match pat.form
    PatForm.Any => return _shape(all, ShapeForm.Any, []),
    PatForm.Bind(name) => return _named(c, all, name, at, value, seen),
    _ => begin
    end
  end
  if opt?(c.m.types, ty)
    there = is_there(c, value, at)
    if pat.form == PatForm.Nil
      seen.tests.push(negation(c, there, at))
      return _shape(all, ShapeForm.Nil, [])
    end
    seen.tests.push(there)
    inside = _pattern(c, all, id, inner(c, value), seen)
    return -1 if inside < 0
    return _shape(all, ShapeForm.Some, [inside])
  end
  match pat.form
    PatForm.Nil => begin
      if ty != WRONG
        err_help(c, "E0215", at, "this arm never runs: #{called(c, ty)} is never nil", "remove it")
      end
      -1
    end
    PatForm.Value(e) => _value_pattern(c, all, e, ty, value, at, seen),
    PatForm.Variant(owner, name, fields) => _variant_pattern(c, all, owner, name, fields, value, at, seen),
    _ => _shape(all, ShapeForm.Any, []),
  end
end

def _named(c: Checker, all: Shapes, name: String, at: Span, value: Int, seen: Seen) -> Int
  if seen.names.any? { |t| t.name == name }
    err(c, "E0207", at, "`#{name}` is twice in this pattern")
    return -1
  end
  taken = lookup(c, name) >= 0
  if taken
    message = "`#{name}` already exists here, and a name in a pattern is a new variable"
    new = "x"
    new = "y" if name == "x"
    err_help(c, "E0207", at, message, "choose another name, or compare: `#{new} if #{new} == #{name}`")
  end
  # The body can use it all the same.
  seen.names.push(Taken.new(name, at, value))
  return -1 if taken

  _shape(all, ShapeForm.Any, [])
end

def _value_pattern(c: Checker, all: Shapes, e: Int, ty: Int, value: Int, at: Span, seen: Seen) -> Int
  v = value_of(c, e, ty)
  form = match fold(c, v)
    TForm.Bool(b) => ShapeForm.Truth(b),
    TForm.Int(n) => ShapeForm.Text("i#{n}"),
    TForm.Float(x) => ShapeForm.Text("f#{x}"),
    TForm.Str(s) => ShapeForm.Text("s#{s}"),
    _ => begin
      err(c, "E0202", at, "a text in a pattern is written in full")
      return -1
    end
  end
  message = "#{called(c, ty)} is needed here, and this is #{called(c, ty_of(c, v))}"
  before = c.diags.length
  test = bin(c, BinOp.Eq, value, v, at)
  if ty_of(c, test) == WRONG
    if c.diags.length > before
      cut_diags(c, before)
      err(c, "E0202", at, message)
    end
    return -1
  end
  seen.tests.push(test)
  _shape(all, form, [])
end

def _variant_pattern(
  c: Checker,
  all: Shapes,
  owner: Name,
  name: Name,
  fields: Int[]?,
  value: Int,
  at: Span,
  seen: Seen
) -> Int
  ty = ty_of(c, value)
  s = struct_named(c, owner.text, name_at(owner))
  if s < 0
    no_type(c, owner.text, [], name_at(owner))
    return _anyway(c, all, fields, seen)
  end
  # `Result.Ok(x)` is a value of `Result<Int>` too.
  own = struct_id(c, ty)
  s = own if own >= 0 and origin(c, own) == s
  if c.m.structs[s].variants.empty? or own != s
    if ty != WRONG
      message = "#{called(c, ty)} is needed here, and this is #{owner.text}"
      err(c, "E0202", name_at(owner), message)
    end
    return _anyway(c, all, fields, seen)
  end
  k = variant_named(c, s, name.text)
  if k < 0
    no_variant(c, s, name.text, name_at(name))
    return _anyway(c, all, fields, seen)
  end
  v = c.m.structs[s].variants[k]
  n = v.fields.length
  note_variant(c, s, k, name_at(name))
  seen.tests.push(variant_test(c, value, k, at))
  return _shape(all, ShapeForm.Variant(s, k), _any(all, n)) if fields == nil

  if fields.length != n
    whole = "#{owner.text}.#{name.text}"
    message = "`#{whole}` holds #{n} value#{ends_s(n)}, and this pattern has #{fields.length}"
    help = "write `#{whole}`"
    if n > 0
      let blanks: String[] = Array.new(n, "_")
      help = "write `_` for the ones you do not need: `#{whole}(#{blanks.join(", ")})`"
    end
    err_help(c, "E0203", at, message, help)
    return _anyway(c, all, fields, seen)
  end
  let inside: Int[] = []
  for i in 0...n
    part_at = Span.new(c.tree.pats[fields[i]].start, c.tree.pats[fields[i]].stop)
    part = mk(c, TForm.Field(value, v.slots[i]), v.fields[i].ty, reg_of(c, value), part_at)
    inside.push(_pattern(c, all, fields[i], part, seen))
  end
  return -1 if inside.any? { |one| one < 0 }

  _shape(all, ShapeForm.Variant(s, k), inside)
end

# The names of a pattern that is wrong exist all the same for its arm.
def _anyway(c: Checker, all: Shapes, fields: Int[]?, seen: Seen) -> Int
  return -1 if fields == nil

  for p in fields
    _pattern(c, all, p, bad(c, Span.new(c.tree.pats[p].start, c.tree.pats[p].stop)), seen)
  end
  -1
end

# ---- what the arms forget ---------------------------------------------------

# Values that `row` takes and that no row above does, or nil. A row has one
# shape for each type.
def _left(c: Checker, all: Shapes, above: Int[][], row: Int[], types: Int[]) -> Int[]?
  if row.empty?
    return nil unless above.empty?

    let none: Int[] = []
    return none
  end
  first = all.all[row[0]]
  return _left_in(c, all, above, row, types, first.form, first.inside) if first.form != ShapeForm.Any

  told = above.any? { |r| all.all[r[0]].form != ShapeForm.Any }
  cases = _cases(c, types[0])
  if told and not cases.empty?
    for form in cases
      inside = _any(all, _inside(c, form, types[0]).length)
      found = _left_in(c, all, above, row, types, form, inside)
      return found if found != nil
    end
    return nil
  end
  let others: Int[][] = []
  for r in above
    others.push(r.slice(1)) if all.all[r[0]].form == ShapeForm.Any
  end
  rest = _left(c, all, others, row.slice(1), types.slice(1))
  return nil if rest == nil

  _any(all, 1) + rest
end

# The same, among the values of one case.
def _left_in(
  c: Checker,
  all: Shapes,
  above: Int[][],
  row: Int[],
  types: Int[],
  form: ShapeForm,
  inside: Int[]
) -> Int[]?
  n = inside.length
  let open: Int[][] = []
  for r in above
    other = all.all[r[0]]
    if other.form == ShapeForm.Any
      open.push(_any(all, n) + r.slice(1))
    elsif other.form == form
      open.push(other.inside + r.slice(1))
    end
  end
  found = _left(c, all, open, inside + row.slice(1), _inside(c, form, types[0]) + types.slice(1))
  return nil if found == nil

  [_shape(all, form, found.slice(0, n))] + found.slice(n)
end

# All that a value of this type can be, when a pattern can say it.
def _cases(c: Checker, ty: Int) -> ShapeForm[]
  let out: ShapeForm[] = []
  s = struct_id(c, ty)
  if s >= 0
    for k in 0...c.m.structs[s].variants.length
      out.push(ShapeForm.Variant(s, k))
    end
  elsif opt?(c.m.types, ty)
    out.push(ShapeForm.Nil)
    out.push(ShapeForm.Some)
  elsif ty == BOOL
    out.push(ShapeForm.Truth(true))
    out.push(ShapeForm.Truth(false))
  end
  out
end

# The types of what a value holds.
def _inside(c: Checker, form: ShapeForm, ty: Int) -> Int[]
  match form
    ShapeForm.Variant(s, k) => c.m.structs[s].variants[k].fields.map { |f| f.ty },
    ShapeForm.Some => [inner_ty(c.m.types, ty)],
    _ => [],
  end
end

def _shown(c: Checker, all: Shapes, id: Int) -> String
  s = all.all[id]
  match s.form
    ShapeForm.Any => "_",
    ShapeForm.Nil => "nil",
    ShapeForm.Some => _shown(c, all, s.inside[0]),
    ShapeForm.Truth(b) => "#{b}",
    ShapeForm.Text(t) => t,
    ShapeForm.Variant(of, k) => begin
      st = c.m.structs[of]
      whole = "#{st.name}.#{st.variants[k].name}"
      return whole if s.inside.empty?

      "#{whole}(#{s.inside.map { |one| _shown(c, all, one) }.join(", ")})"
    end
  end
end

# ---- values -----------------------------------------------------------------

# `x = if …` or `x = match …`: a statement whose ways all give a value, or leave.
def choice(c: Checker, s: Int, want: Int, at: Span) -> Int
  body = ending(c.tree, [s])
  outer = c.now[0].give
  c.now[0].give = Give.Choice(-1, want)
  before = c.diags.length
  out = block(c, body)
  v = match c.now[0].give
    Give.Choice(var, _) => var,
    _ => -1,
  end
  c.now[0].give = outer
  if v >= 0
    if always?(c.m, out) { |f| sets?(f, v) or return_form?(f) or f == TStmtForm.Break or f == TStmtForm.Next }
      return after(c, out, read(c, v, at))
    end
  end
  if c.diags.length == before
    word = match c.tree.stmts[s].form
      StmtForm.Match(_, _) => "match",
      StmtForm.Group(_) => "case",
      StmtForm.Try(_, _, _) => "try",
      _ => "if",
    end
    help = "every way must end with one: an `if` or a `case` needs an `else`"
    help = "its lines end with one, and so do those of its `catch`: a `finally` gives none" if word == "try"
    err_help(c, "E0205", at, "this `#{word}` can end without a value", help)
  end
  bad(c, at)
end
