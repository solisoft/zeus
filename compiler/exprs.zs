# Names and expressions.
import "./diag.zs"
import "./lexer.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./sources.zs"
import "./state.zs"
import "./absent.zs"
import "./structs.zs"
import "./methods.zs"
import "./generics.zs"
import "./texts.zs"
import "./numbers.zs"
import "./blocks.zs"
import "./choose.zs"
import "./library.zs"
import "./kept.zs"
import "./json.zs"
import "./lanes.zs"
import "./asserts.zs"
import "./places.zs"
import "./notes.zs"
import "./names.zs"
import "./docs.zs"

const LOWEST = -0x7fffffffffffffff - 1
const BUILTINS = "fn print len swap clock assert throw int float exit input getenv hasenv mkdir_p assert_not assert_eq assert_ne assert_null assert_not_null assert_gt assert_lt assert_contains assert_hash_has_key assert_raises"
const TYPES = "Int Float Bool String Float32 Byte Int8 Int16 Int32 Float16 Float32x8 Floatx4 Array Hash Fn Void"

def builtin?(name: String) -> Bool
  BUILTINS.split(" ").includes?(name)
end

def type_taken?(name: String) -> Bool
  TYPES.split(" ").includes?(name)
end

# ---- names of other files ---------------------------------------------------

# The value of a constant that the code at `from` can use, or -1.
def constant(c: Checker, name: String, from: Span) -> Int
  private = name.starts_with?("_")
  i = c.const_names.first_of(name)
  while i >= 0
    if sees?(c, from, c.consts[i].at, private)
      note(c, from, name, NameKind.Constant, c.consts[i].at)
      return c.consts[i].value
    end
    i = c.const_names.next[i]
  end
  -1
end

# The struct of this name that the code at `from` can use, or -1.
def struct_named(c: Checker, name: String, from: Span) -> Int
  i = c.struct_names.first_of(name)
  while i >= 0
    if sees?(c, from, c.m.structs[i].at, false)
      note_struct(c, i, from)
      return i
    end
    i = c.struct_names.next[i]
  end
  -1
end

# Reports a name that exists, but not for the file that uses it.
def out_of_sight(c: Checker, name: String, from: Span, decl: Span, private: Bool)
  a = file_at(c.src, from.start)
  b = file_at(c.src, decl.start)
  file = c.src.files[b].path
  if private
    help = "a name that starts with `_` is only for the file that declares it"
    err_help(c, "E0201", from, "`#{name}` is private to #{file}", help)
  else
    help = "add `import \"#{route(c.src, a, b)}\"`"
    err_help(c, "E0201", from, "`#{name}` is in #{file}, which this file does not import", help)
  end
end

# Reports a second declaration of a name.
def twice(c: Checker, what: String, at: Span, first: Span)
  err_help(c, "E0207", at, what, "the other one is at #{shown_at(c, first.start)}")
end

# ---- types that are written -------------------------------------------------

def ty_written(c: Checker, id: Int) -> Int
  at = type_at(c, id)
  match c.tree.types[id].form
    TypeForm.Array(of) => array_ty(c.m.types, ty_written(c, of)),
    TypeForm.Opt(of) => opt_ty(c.m.types, ty_written(c, of)),
    TypeForm.Fn(_, _) => begin
      err(c, "E0201", at, "a block is not a value: only the parameter of a function can have this type")
      WRONG
    end
    TypeForm.Hash(k, v) => begin
      note_type(c, "Hash", Span.new(at.start, at.start + 4))
      key = ty_written(c, k)
      key_type(c, key, type_at(c, k))
      hash_ty(c.m.types, key, ty_written(c, v))
    end
    TypeForm.Of(name, types) => applied(c, name.text, name_at(name), types, at),
    TypeForm.Name(n) => _ty_named(c, n, at),
  end
end

def _ty_named(c: Checker, n: String, at: Span) -> Int
  note_type(c, n, at)
  case n
  when "Int" then return INT
  when "Float" then return FLOAT
  when "Float32" then return FLOAT32
  when "Bool" then return BOOL
  when "Byte" then return BYTE
  when "Int8" then return INT8
  when "Int16" then return INT16
  when "Int32" then return INT32
  when "Float16" then return FLOAT16
  when "Float32x8" then return FLOAT32X8
  when "Floatx4" then return FLOATX4
  when "String" then return STR
  when "Hash"
    help = "write it as `Hash<String, Int>`"
    err_help(c, "E0201", at, "a hash says the types of its keys and of its values", help)
    return WRONG
  end
  for g in c.now[0].generics
    if g.name == n
      note_named(c, n, at)
      return g.ty
    end
  end
  i = struct_named(c, n, at)
  if i >= 0
    return struct_ty(c.m.types, i) if c.m.structs[i].generics.empty?

    no_types(c, i, at)
    return WRONG
  end
  no_type(c, n, TYPES.split(" ").slice(0, 12), at)
  WRONG
end

def no_type(c: Checker, name: String, others: String[], at: Span)
  offer_types(c, name, at)
  first = c.struct_names.first_of(name)
  if first >= 0
    out_of_sight(c, name, at, c.m.structs[first].at, false)
    return
  end
  names = others.slice(0)
  for s in c.m.structs
    written = not s.name.includes?(".") and not s.name.includes?("<")
    names.push(s.name) if written and sees?(c, at, s.at, false)
  end
  unknown(c, "E0201", at, "there is no type `#{name}`", nearest(name, names))
end

def key_type(c: Checker, ty: Int, at: Span)
  return if ty == INT or ty == STR or ty == WRONG

  err_help(c, "E0202", at, "#{called(c, ty)} cannot be a key", "a key is an Int or a String")
end

# ---- values and their types -------------------------------------------------

# An expression that has to be a value of a known type.
def typed(c: Checker, e: Int, want: Int) -> Int
  coerce(c, value_of(c, e, want), want)
end

# An expression that has to be a value.
def value_of(c: Checker, e: Int, want: Int) -> Int
  t = expr(c, e, want)
  ty = ty_of(c, t)
  at = expr_at(c, e)
  if fn_ty?(c.m.types, ty)
    return refuse_help(
      c,
      "E0202",
      at,
      "a block is not a value",
      "call it, or give it to a function that takes one"
    )
  end
  return t if ty != VOID

  declares = match form_of(c, t)
    TForm.Call(_, _) => true,
    TForm.Do(_, v) => form_of(c, v) == TForm.Nothing,
    _ => false,
  end
  message = "this returns nothing, and a value is needed here"
  return refuse(c, "E0202", at, message) unless declares

  refuse_help(c, "E0202", at, message, "declare what the function returns: `def name(…) -> Type`")
end

# Is it the same type, as far as anyone knows?
def same_ty?(c: Checker, a: Int, b: Int) -> Bool
  return true if a == b or a == WRONG or b == WRONG

  t = c.m.types
  match t.forms[a]
    TyForm.Array(x) => return array_ty?(t, b) and same_ty?(c, x, item_ty(t, b)),
    TyForm.Opt(x) => return opt?(t, b) and same_ty?(c, x, inner_ty(t, b)),
    TyForm.Hash(k, v) => begin
      return hash_ty?(t, b) and same_ty?(c, k, key_ty(t, b)) and same_ty?(c, v, value_ty(t, b))
    end
    TyForm.Fn(takes, gives) => begin
      match t.forms[b]
        TyForm.Fn(others, other) => return same_types?(c, takes, others) and same_ty?(c, gives, other),
        _ => return false,
      end
    end
    TyForm.Struct(x) => begin
      y = struct_of(t, b)
      return false if y < 0

      one = c.m.structs[x]
      two = c.m.structs[y]
      return false if not one.open and not two.open or one.of < 0 or two.of < 0
      return one.of == two.of and same_types?(c, one.types, two.types)
    end
    TyForm.Basic => return false,
  end
  false
end

def same_types?(c: Checker, a: Int[], b: Int[]) -> Bool
  return false if a.length != b.length

  for i in 0...a.length
    return false unless same_ty?(c, a[i], b[i])
  end
  true
end

def _convert(c: Checker, op: Builtin, e: Int, ty: Int) -> Int
  plain(c, TForm.Builtin(op, [e]), ty, at_of(c, e))
end

def coerce(c: Checker, e: Int, want: Int) -> Int
  return e if same_ty?(c, ty_of(c, e), want)

  at = at_of(c, e)
  of = inner_ty(c.m.types, want)
  if of >= 0
    name = called(c, want)
    if opt?(c.m.types, ty_of(c, e))
      return refuse(c, "E0202", at, "#{name} is needed here, and this is #{called(c, ty_of(c, e))}")
    end
    e = coerce(c, e, of)
    return e if ty_of(c, e) == WRONG
    return some(c, e)
  end
  e = present(c, e)
  ty = ty_of(c, e)
  return e if ty == WRONG

  # A number that is written, or computed from some that are.
  known = fold(c, e)
  match known
    TForm.Int(v) => begin
      return plain(c, TForm.Float(v.to_f), want, at) if ty == INT and float_ty?(want)

      if ty == INT and ends_ty?(want)
        low = low_of(want)
        high = high_of(want)
        return plain(c, TForm.Int(v), want, at) if v >= low and v <= high

        name = called(c, want)
        return refuse(c, "E0202", at, "#{v} does not fit in #{name}, which goes from #{low} to #{high}")
      end
    end
    TForm.Float(v) => begin
      if ty == FLOAT and (want == FLOAT32 or want == FLOAT16)
        return plain(c, TForm.Float(v), want, at)
      end
    end
    _ => begin
    end
  end
  return _convert(c, Builtin.IntToFloat, e, want) if ty == INT and (want == FLOAT or want == FLOAT32)
  return _convert(c, Builtin.ToFloat, e, FLOAT) if ty == FLOAT32 and want == FLOAT
  return _convert(c, Builtin.ToFloat, e, want) if ty == FLOAT16 and (want == FLOAT or want == FLOAT32)

  if wide_ty(ty) == INT
    # One that holds all the numbers of the other.
    inside = ends_ty?(want) and low_of(want) <= low_of(ty) and high_of(ty) <= high_of(want)
    if inside or want == INT or want == FLOAT or want == FLOAT32
      i = _convert(c, Builtin.Widen, e, INT)
      return i if want == INT
      return _convert(c, Builtin.IntToFloat, i, want) if want == FLOAT or want == FLOAT32
      return _convert(c, Builtin.Narrow, i, want)
    end
  end
  _cannot(c, e, ty, want, at)
end

# Says what would make a value of the type that is needed.
def _cannot(c: Checker, e: Int, ty: Int, want: Int, at: Span) -> Int
  d = mistake(
    "E0202",
    at.start,
    at.stop,
    "#{called(c, want)} is needed here, and this is #{called(c, ty)}"
  )
  d = say_json(c, d, ty)
  method = ""
  help = ""
  whole = whole_ty?(ty)
  stops = "stops the program if the number does not fit"
  case
  when float_ty?(ty) and want == INT
    method = ".to_i"
    help = "`.to_i` drops the decimals"
  when ty == FLOAT and want == FLOAT32
    method = ".to_f32"
    help = "`.to_f32` keeps about 7 digits"
  when number_ty?(ty) and want == FLOAT16
    method = ".to_f16"
    help = "`.to_f16` keeps about 3 digits"
  when whole and want == BYTE
    method = ".to_byte"
    help = "`.to_byte` keeps the low 8 bits"
  when whole and want == INT8
    method = ".to_i8"
    help = "`.to_i8` #{stops}"
  when whole and want == INT16
    method = ".to_i16"
    help = "`.to_i16` #{stops}"
  when whole and want == INT32
    method = ".to_i32"
    help = "`.to_i32` #{stops}"
  when want == STR and (number_ty?(ty) or ty == BOOL)
    method = ".to_s"
    help = "`.to_s` writes it as text"
  end
  text = text_at(c, at)
  if ty == STR and (want == INT or want == FLOAT)
    how = "float"
    zero = "to_f"
    if want == INT
      how = "int"
      zero = "to_i"
    end
    d = helped(d, "`#{how}(…)` reads a number and fails if there is none, and `.#{zero}` then gives 0")
    d = fixed(d, at.start, at.stop, "#{how}(#{text})", false)
  end
  if number_ty?(ty) and lanes_ty?(want)
    new = "#{called(c, want)}.new(#{text})"
    d = fixed(helped(d, "`#{new}` puts the number in every lane"), at.start, at.stop, new, false)
  end
  unless method.empty?
    d = fixed(helped(d, help), at.start, at.stop, _with_method(c, e, ty, text, method), false)
  end
  c.diags.push(d)
  bad(c, at)
end

# The text of an expression with a method after it.
def _with_method(c: Checker, e: Int, ty: Int, text: String, method: String) -> String
  simple = text.starts_with?("(") and text.ends_with?(")")
  match form_of(c, e)
    TForm.Bin(_, l, r) => begin
      # `b += 1` is one expression to the checker, and a statement in the source.
      a = at_of(c, l)
      b = at_of(c, r)
      between = text_at(c, Span.new(a.stop, [b.start, a.stop].max)).strip
      if ty != BOOL and between.ends_with?("=")
        while between.ends_with?("=")
          between = between.delete_suffix("=")
        end
        left = text_at(c, a)
        right = text_at(c, b)
        right = "(#{right})" if right.includes?(" ")
        return "#{left} = (#{left} #{between} #{right})#{method}"
      end
    end
    TForm.Neg(_) => begin
    end
    TForm.And(_, _) => begin
    end
    TForm.Or(_, _) => begin
    end
    TForm.Not(_) => begin
    end
    _ => simple = true,
  end
  return "#{text}#{method}" if simple

  "(#{text})#{method}"
end

# ---- names ------------------------------------------------------------------

def undefined(c: Checker, n: String, at: Span)
  offer_values(c, n, at)
  if n == "self"
    err(c, "E0201", at, "`self` and `@` are for the methods of a struct")
    return
  end
  missing = "there is no variable `#{n}` here"
  me = lookup(c, "self")
  if me >= 0
    s = struct_id(c, c.vars[me].ty)
    if s >= 0 and c.m.structs[s].fields.any? { |f| f.name == n }
      d = helped(mistake("E0201", at.start, at.stop, missing), "the field is `@#{n}`")
      c.diags.push(fixed(d, at.start, at.stop, "@#{n}", true))
      return
    end
  end
  if own_method?(c, n)
    method_named?(c, n, at)
    return
  end
  for one in c.consts
    if one.name == n
      out_of_sight(c, n, at, one.at, n.starts_with?("_"))
      return
    end
  end
  return if not_seen?(c, n, at)

  let names: String[] = []
  for b in c.bound
    names.push(b.name)
  end
  for one in c.consts
    names.push(one.name) if constant(c, one.name, at) >= 0
  end
  for name in kept_names(c, at)
    names.push(name)
  end
  near = nearest(n, names)
  function = builtin?(n)
  if not function and near.empty?
    function = sig_named(c, n, at) >= 0
  end
  if function
    err_help(c, "E0201", at, "`#{n}` is a function", "call it: `#{n}(…)`")
  elsif near.empty? and c.vars.any? { |v| v.name == n }
    help = "it was created inside a block that has ended: create it before the block"
    err_help(c, "E0201", at, missing, help)
  else
    unknown(c, "E0201", at, missing, near)
  end
end

# The number of a field, or -1 when there is none, which is reported.
def field(c: Checker, ty: Int, name: String, at: Span) -> Int
  s = struct_id(c, ty)
  if s < 0
    err(c, "E0204", at, "#{called(c, ty)} has no field `#{name}`") if ty != WRONG
    return -1
  end
  if enum?(c, ty)
    no_enum_field(c, s, name, at)
    return -1
  end
  st = c.m.structs[s]
  i = slot_named(st.fields, name)
  if i >= 0
    note_field(c, s, i, at)
    return i
  end
  if method_of(c, ty, name) >= 0
    err(c, "E0207", at, "`#{name}` is a method of #{st.name}, and cannot be assigned")
    return -1
  end
  names = st.fields.map { |f| f.name }
  what = "field"
  for m in c.methods
    if m.owner == origin(c, s)
      names.push(m.name)
      what = "field or method"
    end
  end
  unknown(c, "E0204", at, "#{st.name} has no #{what} `#{name}`", nearest(name, names))
  -1
end

def slot_named(all: Slot[], name: String) -> Int
  for i in 0...all.length
    return i if all[i].name == name
  end
  -1
end

# ---- expressions ------------------------------------------------------------

def nil_form?(c: Checker, e: Int) -> Bool
  c.tree.exprs[e].form == ExprForm.Nil
end

def expr(c: Checker, id: Int, want: Int) -> Int
  e = c.tree.exprs[id]
  at = Span.new(e.start, e.stop)
  # Only these care whether nil is accepted.
  cares = match e.form
    ExprForm.Nil => true,
    ExprForm.OrElse(_, _) => true,
    ExprForm.Choice(_) => true,
    # `null` is one of the values that it reads.
    ExprForm.Method(recv, _, _) => json?(c, recv),
    _ => false,
  end
  want = inner_or_self(c, want) if want >= 0 and not cares
  match e.form
    ExprForm.Nil => nil_for(c, want, at),
    ExprForm.OrElse(a, b) => or_else(c, a, b, want, at),
    ExprForm.Choice(s) => choice(c, s, want, at),
    ExprForm.Whole(v) => plain(c, TForm.Int(v), INT, at),
    ExprForm.Real(v) => plain(c, TForm.Float(v), FLOAT, at),
    ExprForm.Truth(v) => plain(c, TForm.Bool(v), BOOL, at),
    ExprForm.Text(s) => literal(c, s, at),
    ExprForm.Interp(parts) => begin
      let out: Int[] = []
      for p in parts
        v = value_of(c, p, NONE)
        out.push(text_of(c, v))
      end
      c.now[0].effects.allocates = true
      mk(c, TForm.Concat(out), STR, fresh(c), at)
    end
    ExprForm.Type(_, _) => refuse(c, "E0201", at, "a type is not a value"),
    ExprForm.Name(n) => begin
      v = lookup(c, n)
      if v >= 0
        whole = read(c, v, at)
        return inner(c, whole) if c.now[0].known.includes?(v)
        return whole
      end
      value = constant(c, n, at)
      return moved(c, value, at) if value >= 0

      undefined(c, n, at)
      bad(c, at)
    end
    ExprForm.Bin(op, l, r) => _binary_expr(c, op, l, r, at),
    ExprForm.And(l, r) => begin
      left = condition_of(c, l)
      right = _knowing(c, facts(c, left).yes, r)
      plain(c, TForm.And(left, right), BOOL, at)
    end
    ExprForm.Or(l, r) => begin
      left = condition_of(c, l)
      right = _knowing(c, facts(c, left).no, r)
      plain(c, TForm.Or(left, right), BOOL, at)
    end
    ExprForm.Not(x) => negation(c, condition_of(c, x), at),
    ExprForm.Neg(x) => _negative(c, x, at),
    ExprForm.Index(a, i) => _element(c, a, i, at),
    ExprForm.Array(items) => _array(c, items, want, at),
    ExprForm.Hash(pairs) => _hash(c, pairs, want, at),
    ExprForm.Block(_, _) => begin
      refuse_help(c, "E0203", at, STRAY, "a function takes one with a parameter such as `f: Fn(Int) -> Int`")
    end
    ExprForm.Call(name, args) => begin
      before = c.diags.length
      made = _call(c, name.text, name_at(name), args, at)
      block_too(c, before)
      made
    end
    ExprForm.Method(recv, name, args) => begin
      before = c.diags.length
      made = _method(c, recv, name.text, name_at(name), args, want, at)
      block_too(c, before)
      made
    end
  end
end

def condition_of(c: Checker, e: Int) -> Int
  t = present(c, expr(c, e, BOOL))
  ty = ty_of(c, t)
  return t if ty == BOOL or ty == WRONG

  message = "a condition is a Bool, and this is #{called(c, ty)}"
  refuse_help(c, "E0202", at_of(c, t), message, "compare it, as in `n != 0` or `xs.length > 0`")
end

# A condition that only runs when the variables of `more` hold a value.
def _knowing(c: Checker, more: Int[], e: Int) -> Int
  before = c.now[0].known
  c.now[0].known = with_all(before, more)
  out = condition_of(c, e)
  c.now[0].known = only_in(c.now[0].known, before)
  out
end

def _binary_expr(c: Checker, op: BinOp, l: Int, r: Int, at: Span) -> Int
  equals = op == BinOp.Eq or op == BinOp.Ne
  return nil_test(c, l, op == BinOp.Eq, at) if equals and nil_form?(c, r)
  return nil_test(c, r, op == BinOp.Eq, at) if equals and nil_form?(c, l)

  left = value_of(c, l, NONE)
  ty = ty_of(c, left)
  # `tree == Tree.Leaf`, `xs == []`: the left side tells the type.
  like = NONE
  like = ty if struct_id(c, ty) >= 0 or array_ty?(c.m.types, ty) or hash_ty?(c.m.types, ty)
  right = value_of(c, r, like)
  if equals and (opt?(c.m.types, ty) or opt?(c.m.types, ty_of(c, right)))
    return same_or_nil(c, op, left, right, at)
  end
  bin(c, op, left, right, at)
end

def _negative(c: Checker, e: Int, at: Span) -> Int
  x = wide(c, present(c, value_of(c, e, NONE)))
  match form_of(c, x)
    # The lowest number stays what it is.
    TForm.Int(v) => begin
      return plain(c, TForm.Int(v), INT, at) if v == LOWEST
      return plain(c, TForm.Int(-v), INT, at)
    end
    TForm.Float(v) => return plain(c, TForm.Float(-v), FLOAT, at),
    _ => begin
    end
  end
  ty = ty_of(c, x)
  return plain(c, TForm.Neg(x), ty, at) if ty == INT or ty == FLOAT or ty == FLOAT32 or lanes_ty?(ty)
  return x if ty == WRONG

  refuse(c, "E0202", at, "`-` needs a number, and this is #{called(c, ty)}")
end

def _element(c: Checker, a: Int, i: Int, at: Span) -> Int
  arr = present(c, value_of(c, a, NONE))
  idx = index(c, arr, i)
  ty = ty_of(c, arr)
  of = item_of(c, ty)
  of = value_ty(c.m.types, ty) if of < 0
  return mk(c, TForm.Index(arr, idx), of, reg_of(c, arr), at) if of >= 0
  return arr if ty == WRONG
  return lane(c, arr, idx, at) if lanes_ty?(ty)

  d = mistake("E0202", at.start, at.stop, "#{called(c, ty)} has no `[]`")
  if ty == STR
    d = helped(d, "`for c in s` goes over the characters, and `s.substring(i, i + 1)` is one of them")
  end
  c.diags.push(say_json(c, d, ty))
  bad(c, at)
end

def _array(c: Checker, items: Int[], want: Int, at: Span) -> Int
  c.now[0].effects.allocates = true
  of = item_of(c, want)
  let out: Int[] = []
  for e in items
    out.push(value_of(c, e, of))
  end
  elem = shared_ty(c, of, out)
  if elem < 0
    # A type that is unknown was reported already.
    return bad(c, at) if want == WRONG

    help = as_declared(c, "write it as `let xs: Int[] = []`, with the type it will hold")
    return refuse_help(c, "E0212", at, "an empty array needs a type", help)
  end
  out = coerce_all(c, out, elem)
  mk(c, TForm.Array(out), array_ty(c.m.types, elem), reach(c, fresh(c), out), at)
end

def _hash(c: Checker, pairs: Int[], want: Int, at: Span) -> Int
  c.now[0].effects.allocates = true
  want_key = NONE
  want_value = NONE
  if want >= 0 and hash_ty?(c.m.types, want)
    want_key = key_ty(c.m.types, want)
    want_value = value_ty(c.m.types, want)
  end
  let keys: Int[] = []
  let values: Int[] = []
  for i in 0...pairs.length / 2
    keys.push(value_of(c, pairs[i * 2], want_key))
    values.push(value_of(c, pairs[i * 2 + 1], want_value))
  end
  key = shared_ty(c, want_key, keys)
  keys = coerce_all(c, keys, key) if key >= 0
  value = shared_ty(c, want_value, values)
  values = coerce_all(c, values, value) if value >= 0
  if key < 0 or value < 0
    # A type that is unknown was reported already.
    return bad(c, at) if want == WRONG

    help = as_declared(c, "write it as `let h: Hash<String, Int> = {}`, with the types it will hold")
    return refuse_help(c, "E0212", at, "an empty hash needs a type", help)
  end
  key_type(c, key, expr_at(c, pairs[0])) if want < 0
  reg = reach(c, reach(c, fresh(c), keys), values)
  let out: Int[] = []
  for i in 0...keys.length
    out.push(keys[i])
    out.push(values[i])
  end
  mk(c, TForm.Hash(out), hash_ty(c.m.types, key, value), reg, at)
end

# The type shared by the items of an array: the one that is expected, or the one
# of the first item. NONE when nothing says it.
def shared_ty(c: Checker, want: Int, items: Int[]) -> Int
  return want if want >= 0
  return NONE if items.empty?
  return widest(c, items) if items.all? { |e| number_ty?(ty_of(c, e)) }

  ty_of(c, items[0])
end

def coerce_all(c: Checker, items: Int[], ty: Int) -> Int[]
  let out: Int[] = []
  for e in items
    out.push(coerce(c, e, ty))
  end
  out
end

def _whole_literal?(c: Checker, e: Int) -> Bool
  match form_of(c, e)
    TForm.Int(_) => true,
    _ => false,
  end
end

# The type for all these numbers. One that is written takes the type of its
# neighbours.
def widest(c: Checker, items: Int[]) -> Int
  let types: Int[] = []
  decimals = false
  for e in items
    decimal = literal_float?(c, e)
    decimals = true if decimal
    next if decimal or _whole_literal?(c, e)

    ty = ty_of(c, e)
    types.push(ty) if types.empty? or types[-1] != ty
  end
  if types.empty?
    return FLOAT if decimals
    return INT
  end
  ty = types[0]
  return ty if types.length == 1 and (not decimals or float_ty?(ty)) and _fit?(c, items, ty)

  floats = types.any? { |t| float_ty?(t) }
  return FLOAT if types.includes?(FLOAT) or not floats and decimals
  return FLOAT32 if floats

  INT
end

def _fit?(c: Checker, items: Int[], ty: Int) -> Bool
  return true unless ends_ty?(ty)

  for e in items
    match form_of(c, e)
      TForm.Int(v) => return false if v < low_of(ty) or v > high_of(ty),
      _ => begin
      end
    end
  end
  true
end

# The same number, in a type to compute with.
def wide(c: Checker, e: Int) -> Int
  ty = wide_ty(ty_of(c, e))
  return e if ty < 0

  coerce(c, e, ty)
end

def compares?(op: BinOp) -> Bool
  case op
  when BinOp.Eq, BinOp.Ne, BinOp.Lt, BinOp.Le, BinOp.Gt, BinOp.Ge then true
  else false
  end
end

def bits?(op: BinOp) -> Bool
  case op
  when BinOp.BitAnd, BinOp.BitOr, BinOp.BitXor, BinOp.Shl, BinOp.Shr then true
  else false
  end
end

def bin(c: Checker, op: BinOp, l: Int, r: Int, at: Span) -> Int
  l = present(c, l)
  r = present(c, r)
  a = ty_of(c, l)
  b = ty_of(c, r)
  return bad(c, at) if a == WRONG or b == WRONG
  return lanes_bin(c, op, l, r, at) if lanes_ty?(a) or lanes_ty?(b)

  if op == BinOp.Add and a == STR and b == STR
    c.now[0].effects.allocates = true
    return mk(c, TForm.Concat([l, r]), STR, fresh(c), at)
  end
  made = library_bin(c, op, l, r, at)
  return made if made >= 0

  equals = op == BinOp.Eq or op == BinOp.Ne
  return same_fields(c, struct_id(c, a), op, l, r, at) if struct_id(c, a) >= 0 and a == b and equals

  many = array_ty?(c.m.types, a) or hash_ty?(c.m.types, a)
  return same_items(c, op, l, r, at) if many and equals and same_ty?(c, a, b)

  l = wide(c, l)
  r = wide(c, r)
  a = ty_of(c, l)
  b = ty_of(c, r)
  # A literal, or arithmetic on literals, takes the type of the other side.
  to = NONE
  if a == INT and (b == FLOAT or b == FLOAT32)
    to = b
  elsif b == INT and (a == FLOAT or a == FLOAT32)
    to = a
  elsif a == FLOAT32 and b == FLOAT
    to = FLOAT
    to = FLOAT32 if literal_float?(c, r)
  elsif a == FLOAT and b == FLOAT32
    to = FLOAT
    to = FLOAT32 if literal_float?(c, l)
  end
  if to >= 0
    l = coerce(c, _short(c, l, to), to)
    r = coerce(c, _short(c, r, to), to)
    a = ty_of(c, l)
    b = ty_of(c, r)
  end
  number = a == INT or a == FLOAT or a == FLOAT32
  ok = a == b
  if bits?(op)
    ok = ok and a == INT
  elsif equals
    ok = ok and (number or a == BOOL or a == STR)
  elsif compares?(op)
    ok = ok and (number or a == STR)
  else
    ok = ok and number
  end
  if not ok
    message = "`#{op_text(op)}` does not go with #{called(c, a)} and #{called(c, b)}"
    d = say_json(c, say_json(c, mistake("E0202", at.start, at.stop, message), a), b)
    d = helped(d, "put the value in the text: \"total: \#{n}\"") if op == BinOp.Add and (a == STR or b == STR)
    c.diags.push(d)
    return bad(c, at)
  end
  ty = a
  ty = BOOL if compares?(op)
  plain(c, TForm.Bin(op, l, r), ty, at)
end

# A literal as one number, before it becomes shorter.
def _short(c: Checker, e: Int, to: Int) -> Int
  return e if to != FLOAT32 or not literal_float?(c, e)

  add_expr(c, fold(c, e), ty_of(c, e), reg_of(c, e), at_of(c, e))
end

# Reports a wrong number of arguments.
def count?(c: Checker, what: String, want: Int, got: Int, at: Span) -> Bool
  err(c, "E0203", at, "#{what} takes #{want} argument#{ends_s(want)}, and got #{got}") if want != got
  want == got
end

def no_function(c: Checker, name: String, at: Span)
  offer_values(c, name, at)
  return if method_named?(c, name, at)

  let names: String[] = []
  for s in c.sigs
    names.push(s.name) if s.owner < 0 and sees?(c, at, s.at, s.private)
  end
  first = c.sig_names.first_of(name)
  if first >= 0
    out_of_sight(c, name, at, c.sigs[first].at, c.sigs[first].private)
    return
  end
  message = "there is no function `#{name}`"
  if name == "min" or name == "max"
    err_help(c, "E0201", at, message, "write `[a, b].#{name}`, which makes no array")
  elsif name == "test" or name == "it" or name == "describe"
    message = "`#{name}` stands at the top level of a file, and only `zeus test` runs it"
    err_help(c, "E0201", at, message, "a function shared by tests is a `def` that they call")
  elsif name == "puts" or name == "println"
    unknown(c, "E0201", at, message, "print")
  else
    unknown(c, "E0201", at, message, nearest(name, names + BUILTINS.split(" ")))
  end
end

def _call(c: Checker, name: String, name_at: Span, args: Int[], at: Span) -> Int
  v = lookup(c, name)
  if v >= 0
    match c.m.types.forms[c.vars[v].ty]
      TyForm.Fn(params, ret) => begin
        note_variable(c, v, name_at)
        return call_block(c, name, v, params, ret, args, at)
      end
      _ => begin
      end
    end
  end
  note_known(c, name_at, name, "FUNCTIONS")
  return assertion(c, name, args, at) if assert?(name)
  return _builtin_call(c, name, args, at) if builtin?(name)

  f = sig_named(c, name, name_at)
  if f >= 0
    note(c, name_at, name, NameKind.Function, c.sigs[f].at)
    return call_function(c, f, name, args, -1, at)
  end
  for a in args
    expr(c, a, NONE)
  end
  # Zeus had it until 0.8.
  if name == "panic" and args.length == 1
    d = mistake("E0201", at.start, at.stop, "there is no function `panic`: an error is thrown")
    d = helped(d, "write `throw` before the text, without parentheses")
    c.diags.push(fixed(d, at.start, at.stop, "throw #{text_at(c, expr_at(c, args[0]))}", true))
  else
    no_function(c, name, name_at)
  end
  bad(c, at)
end

def _builtin_call(c: Checker, name: String, args: Int[], at: Span) -> Int
  let out: Int[] = []
  for a in args
    out.push(present(c, value_of(c, a, NONE)))
  end
  case name
  when "print"
    c.now[0].effects.prints = true
    # Numbers and texts are printed as they are.
    for i in 0...out.length
      ty = ty_of(c, out[i])
      made = array_ty?(c.m.types, ty) or hash_ty?(c.m.types, ty) or struct_id(c, ty) >= 0 or lanes_ty?(ty)
      if made
        out[i] = text_of(c, out[i])
      else
        out[i] = wide(c, out[i])
      end
    end
    return plain(c, TForm.Builtin(Builtin.Print, out), VOID, at)
  when "len"
    return bad(c, at) unless count?(c, "`len`", 1, out.length, at)
    return length_of(c, out[0], at)
  when "swap"
    return bad(c, at) unless count?(c, "`swap`", 3, out.length, at)

    ty = ty_of(c, out[0])
    unless array_ty?(c.m.types, ty) or ty == WRONG
      message = "`swap` exchanges two elements of an array: `swap(xs, i, j)`"
      return refuse_at(c, "E0202", at_of(c, out[0]), message, at)
    end
    out[2] = coerce(c, out[2], INT)
    out[1] = coerce(c, out[1], INT)
    return plain(c, TForm.Builtin(Builtin.Swap, out), VOID, at)
  when "clock"
    return bad(c, at) unless count?(c, "`clock`", 0, out.length, at)

    c.now[0].effects.reads_system = true
    return plain(c, TForm.Builtin(Builtin.Clock, out), FLOAT, at)
  when "exit"
    return bad(c, at) unless count?(c, "`exit`", 1, out.length, at)

    c.now[0].effects.changes_system = true
    out[0] = coerce(c, out[0], INT)
    return plain(c, TForm.Builtin(Builtin.Exit, out), VOID, at)
  when "input", "getenv", "hasenv", "mkdir_p" then return system_call(c, name, out, at)
  when "int", "float"
    return bad(c, at) unless count?(c, "`#{name}`", 1, out.length, at)
    return number_of(c, name, out[0], at)
  end
  # `throw`, which the parser gives as a call.
  plain(c, TForm.Builtin(Builtin.Panic, [coerce(c, out[0], STR)]), VOID, at)
end

# Reports a mistake at one place, and gives the value of another.
def refuse_at(c: Checker, code: String, at: Span, message: String, whole: Span) -> Int
  err(c, code, at, message)
  bad(c, whole)
end

def length_of(c: Checker, e: Int, at: Span) -> Int
  ty = ty_of(c, e)
  return e if ty == WRONG

  op = Builtin.StrLen
  if array_ty?(c.m.types, ty)
    op = Builtin.ArrayLen
  elsif hash_ty?(c.m.types, ty)
    op = Builtin.HashLen
  elsif ty != STR
    return refuse(c, "E0204", at, "#{called(c, ty)} has no length")
  end
  plain(c, TForm.Builtin(op, [e]), INT, at)
end

# ---- methods ----------------------------------------------------------------

def check_args(c: Checker, args: Arg[])
  for a in args
    expr(c, a.value, NONE)
  end
end

def no_names(c: Checker, args: Arg[])
  for a in args
    name = a.name
    if name != nil
      err(c, "E0101", name_at(name), "only `Struct.new` and `with` take named arguments")
      return
    end
  end
end

def _block_form?(c: Checker, e: Int) -> Bool
  match c.tree.exprs[e].form
    ExprForm.Block(_, _) => true,
    _ => false,
  end
end

def _method(c: Checker, recv: Int, name: String, name_at: Span, args: Arg[], hint: Int, at: Span) -> Int
  recv_at = expr_at(c, recv)
  match c.tree.exprs[recv].form
    ExprForm.Type(n, types) => begin
      s = struct_id(
        c,
        applied(c, n, Span.new(recv_at.start, recv_at.start + n.bytesize), types, recv_at)
      )
      return construct_in(c, s, name, name_at, args, at) if s >= 0

      check_args(c, args)
      return bad(c, at)
    end
    ExprForm.Name(n) => begin
      if capital?(n) and lookup(c, n) < 0 and constant(c, n, recv_at) < 0
        return _construct(c, n, recv_at, name, name_at, args, hint, at)
      end
    end
    _ => begin
    end
  end
  if name == "nil?"
    note_known(c, name_at, name, "ABSENT")
    count?(c, "`nil?`", 0, args.length, at)
    return nil_test(c, recv, true, at)
  end
  extreme = name == "min" or name == "max"
  match c.tree.exprs[recv].form
    ExprForm.Array(items) => begin
      if extreme and not items.empty?
        note_known(c, name_at, name, "ARRAY")
        return extreme_of(c, items, name, name_at, args, at)
      end
    end
    _ => begin
    end
  end
  before = c.now[0].effects.allocates
  r = value_of(c, recv, NONE)
  note_method(c, ty_of(c, r), name_at, name)
  if name == "inspect" and method_of(c, ty_of(c, r), name) < 0
    count?(c, "`inspect`", 0, args.length, at)
    return moved(c, inspected(c, r), at)
  end
  offer_members(c, ty_of(c, r), name)
  r = wide(c, present(c, r))
  ty = ty_of(c, r)
  if ty == WRONG
    check_args(c, args)
    return bad(c, at)
  end
  return _struct_method(c, recv, r, name, name_at, args, at) if struct_id(c, ty) >= 0

  t = c.m.types
  if array_ty?(t, ty)
    counts = name == "count" and args.length == 1 and _block_form?(c, args[0].value)
    return array_block(c, r, name, name_at, args, hint, at) if block_method?(name) or counts
  end
  no_names(c, args)
  r = in_place(c, [r], before)[0] if extreme
  let given: Int[] = []
  for a in args
    given.push(a.value)
  end
  made = library(c, r, name, name_at, args, at)
  return made if made >= 0

  _known_method(c, r, name, name_at, given, before, at)
end

def _struct_method(c: Checker, recv: Int, r: Int, name: String, name_at: Span, args: Arg[], at: Span) -> Int
  ty = ty_of(c, r)
  s = struct_id(c, ty)
  of_enum = enum?(c, ty)
  if of_enum and name == "variant"
    count?(c, "`variant`", 0, args.length, at)
    return variant_name(c, s, r, at)
  end
  if name == "with" and not of_enum
    note_arguments(c, s, name, args)
    given = struct_args(c, s, args, true, at)
    return mk(c, TForm.With(r, given), ty, reach_fields(c, reg_of(c, r), given), at)
  end
  f = method_of(c, ty, name)
  if f >= 0
    note(c, name_at, name, NameKind.Method, c.sigs[f].at)
    return call_method(c, f, recv, r, name, name_at, args, at)
  end

  if name == "to_s" and slot_named(c.m.structs[s].fields, name) < 0
    count?(c, "`to_s`", 0, args.length, at)
    return moved(c, text_of(c, r), at)
  end
  i = field(c, ty, name, name_at)
  return bad(c, at) if i < 0

  err(c, "E0203", at, "`#{name}` is a field, and takes no arguments") unless args.empty?
  mk(c, TForm.Field(r, i), c.m.structs[s].fields[i].ty, reg_of(c, r), at)
end

# A method that the runtime has: what does it, the types of its arguments, and
# what it gives.
struct Known
  op: Builtin
  params: Int[]
  ret: Int
end

def _known_method(c: Checker, r: Int, name: String, name_at: Span, args: Int[], before: Bool, at: Span) -> Int
  ty = ty_of(c, r)
  t = c.m.types
  of = item_of(c, ty)
  many = hash_ty?(t, ty)
  let a: Int[] = []
  for i in 0...args.length
    # What an empty array or hash given as an argument is for.
    want = NONE
    want = of if of >= 0 and name == "push" and i == 0
    want = value_ty(t, ty) if many and name == "get" and i == 1
    a.push(value_of(c, args[i], want))
  end
  if name == "length" and (of >= 0 or many or ty == STR)
    count?(c, "`length`", 0, a.length, at)
    return length_of(c, r, at)
  end
  let found: Known? = nil
  if of >= 0
    if name == "sort" and not ordered?(of)
      help = "say what to compare: `xs.sort_by { |x| … }`"
      return refuse_help(c, "E0202", at, "#{called(c, of)} has no order", help)
    end
    if name == "to_bytes" and number_ty?(of) and of != BYTE
      count?(c, "`to_bytes`", 0, a.length, at)
      return recast(c, r, BYTE, before, at)
    end
    found = _of_array(ty, of, name)
  elsif many
    found = _of_hash(c, ty, name, a.length)
  elsif lanes_ty?(ty)
    if name == "to_a"
      count?(c, "`to_a`", 0, a.length, at)
      return lanes_array(c, r, at)
    end
    found = _of_lanes(ty, name)
  elsif ty == STR
    found = case name
    when "bytesize" then Known.new(Builtin.StrByteSize, [], INT)
    when "byte" then Known.new(Builtin.StrByte, [INT], INT)
    when "byteslice" then Known.new(Builtin.StrByteSlice, [INT, INT], STR)
    when "bytes" then Known.new(Builtin.StrBytes, [], array_ty(t, BYTE))
    else nil
    end
  end
  if found == nil and name == "to_s"
    count?(c, "`to_s`", 0, a.length, at)
    return moved(c, text_of(c, r), at)
  end
  if found == nil and (ty == INT or ty == FLOAT or ty == FLOAT32)
    made = _same_number(c, r, name, a.length, at)
    return made if made >= 0

    found = _of_number(c, r, ty, name)
  end
  return _no_method(c, r, name, name_at, args, at) if found == nil
  return bad(c, at) unless count?(c, "`#{name}`", found.params.length, a.length, at)

  for i in 0...a.length
    a[i] = coerce(c, a[i], found.params[i])
  end
  op = found.op
  if op == Builtin.Sum or op == Builtin.Dot
    return plain(c, TForm.Builtin(op, in_place(c, [r] + a, before)), found.ret, at)
  end
  r = coerce(c, r, found.ret) if op == Builtin.Sqrt
  fits_array(c, r, a[0], name_at) if op == Builtin.Push
  c.now[0].effects.shortens = true if op == Builtin.Pop
  reg = fresh(c)
  case op
  when Builtin.Push, Builtin.PushCopy, Builtin.BytesToStr, Builtin.StrBytes
    c.now[0].effects.allocates = true
  when Builtin.HashKeys, Builtin.HashValues, Builtin.Sort
    c.now[0].effects.allocates = true
    reg = join_regions(reg_of(c, r), fresh(c))
  when Builtin.Pop, Builtin.StrByteSlice then reg = reg_of(c, r)
  when Builtin.HashGet
    reg = reg_of(c, r)
    reg = join_regions(reg, reg_of(c, a[1])) if a.length > 1
  end
  mk(c, TForm.Builtin(op, [r] + a), found.ret, reg, at)
end

def ordered?(ty: Int) -> Bool
  number_ty?(ty) or ty == BOOL or ty == STR or ty == WRONG
end

def _of_array(ty: Int, of: Int, name: String) -> Known?
  total = FLOAT
  total = INT if whole_ty?(of)
  case name
  when "push" then return Known.new(Builtin.Push, [of], VOID)
  when "push_copy" then return Known.new(Builtin.PushCopy, [STR], VOID) if of == STR
  when "pop" then return Known.new(Builtin.Pop, [], of)
  when "sort" then return Known.new(Builtin.Sort, [], ty)
  when "to_s" then return Known.new(Builtin.BytesToStr, [], STR) if of == BYTE
  when "sum" then return Known.new(Builtin.Sum, [], total) if number_ty?(of)
  when "dot" then return Known.new(Builtin.Dot, [ty], total) if number_ty?(of)
  when "load" then return Known.new(Builtin.Load, [INT], vector_ty(of)) if vector_ty(of) >= 0
  when "store" then return Known.new(Builtin.Store, [INT, vector_ty(of)], VOID) if vector_ty(of) >= 0
  end
  nil
end

def _of_hash(c: Checker, ty: Int, name: String, given: Int) -> Known?
  t = c.m.types
  k = key_ty(t, ty)
  v = value_ty(t, ty)
  case name
  when "get"
    return Known.new(Builtin.HashGet, [k], opt_ty(t, v)) if given == 1
    return Known.new(Builtin.HashGet, [k, v], v)
  when "has_key" then return Known.new(Builtin.HashHas, [k], BOOL)
  when "delete" then return Known.new(Builtin.HashDelete, [k], VOID)
  when "keys" then return Known.new(Builtin.HashKeys, [], array_ty(t, k))
  when "values" then return Known.new(Builtin.HashValues, [], array_ty(t, v))
  end
  nil
end

def _of_lanes(ty: Int, name: String) -> Known?
  case name
  when "sum" then return Known.new(Builtin.LanesSum, [], FLOAT)
  when "min" then return Known.new(Builtin.LanesMin, [], lane_ty(ty))
  when "max" then return Known.new(Builtin.LanesMax, [], lane_ty(ty))
  when "abs" then return Known.new(Builtin.Abs, [], ty)
  when "sqrt" then return Known.new(Builtin.Sqrt, [], ty)
  end
  nil
end

# A number that only changes its type, or -1.
def _same_number(c: Checker, r: Int, name: String, given: Int, at: Span) -> Int
  ty = ty_of(c, r)
  real = match form_of(c, r)
    TForm.Float(_) => true,
    _ => false,
  end
  whole = _whole_literal?(c, r)
  case name
  when "to_f16"
    return -1 if ty != INT and not real

    count?(c, "`to_f16`", 0, given, at)
    r = coerce(c, r, FLOAT) unless whole
    # It is known by now if it was computed from numbers that are written.
    known = false
    match form_of(c, r)
      TForm.Int(_) => begin
        known = true
      end
      TForm.Float(_) => begin
        known = true
      end
      _ => begin
      end
    end
    return moved(c, coerce(c, r, FLOAT16), at) if known
    return plain(c, TForm.Builtin(Builtin.ToFloat, [r]), FLOAT16, at)
  when "to_f32"
    return -1 if ty == FLOAT and not real

    count?(c, "`to_f32`", 0, given, at)
    return moved(c, coerce(c, r, FLOAT32), at)
  when "to_f"
    count?(c, "`to_f`", 0, given, at)
    return moved(c, coerce(c, r, FLOAT), at)
  when "to_i", "floor", "ceil", "round"
    return -1 if ty != INT

    count?(c, "`#{name}`", 0, given, at)
    return moved(c, coerce(c, r, INT), at)
  end
  -1
end

def _of_number(c: Checker, r: Int, ty: Int, name: String) -> Known?
  if ty == INT
    case name
    when "to_byte" then return Known.new(Builtin.Narrow, [], BYTE)
    when "to_i8" then return Known.new(Builtin.Narrow, [], INT8)
    when "to_i16" then return Known.new(Builtin.Narrow, [], INT16)
    when "to_i32" then return Known.new(Builtin.Narrow, [], INT32)
    when "abs" then return Known.new(Builtin.Abs, [], INT)
    when "sqrt" then return Known.new(Builtin.Sqrt, [], FLOAT)
    end
    return nil
  end
  case name
  when "to_f32" then return Known.new(Builtin.ToFloat, [], FLOAT32)
  when "to_f16" then return Known.new(Builtin.ToFloat, [], FLOAT16)
  when "to_i" then return Known.new(Builtin.FloatToInt, [], INT)
  when "floor" then return Known.new(Builtin.Floor, [], INT)
  when "ceil" then return Known.new(Builtin.Ceil, [], INT)
  when "round" then return Known.new(Builtin.Round, [], INT)
  when "abs" then return Known.new(Builtin.Abs, [], ty)
  when "sqrt" then return Known.new(Builtin.Sqrt, [], ty)
  end
  nil
end

def _no_method(c: Checker, r: Int, name: String, name_at: Span, args: Int[], at: Span) -> Int
  ty = ty_of(c, r)
  of = item_of(c, ty)
  if of >= 0 or hash_ty?(c.m.types, ty)
    if name == "each" or name == "each_with_index"
      if not args.empty? and _block_form?(c, args[-1])
        help = "put it on a line of its own, or use `map` to make an array"
        err_help(c, "E0202", at, "`#{name}` gives no value", help)
      else
        err_help(c, "E0203", name_at, "`#{name}` takes a block", "write it as `xs.#{name} { |x| … }`")
      end
      return bad(c, at)
    end
  end
  # The type of a generic function decides whether it has it.
  return bad(c, at) if of == WRONG and (name == "sum" or name == "dot" or name == "to_s")

  all = methods_known(c, ty)
  d = mistake("E0204", name_at.start, name_at.stop, "#{called(c, ty)} has no method `#{name}`")
  d = helped(d, "it has #{all.join(", ")}")
  new = in_maths(c, ty, at_of(c, r), name, args.empty?)
  near = meant(name, all)
  if not new.empty?
    d = fixed(d, at.start, at.stop, new, true)
  elsif not near.empty?
    d = fixed(d, name_at.start, name_at.stop, near, false)
  end
  c.diags.push(d)
  bad(c, at)
end

def _construct(
  c: Checker,
  ty: String,
  ty_at: Span,
  method: String,
  method_at: Span,
  args: Arg[],
  hint: Int,
  at: Span
) -> Int
  if ty == "Hash"
    help = "write `let h: Hash<String, Int> = {}`"
    err_help(c, "E0204", method_at, "a hash is made with braces", help)
    return bad(c, at)
  end
  s = struct_named(c, ty, ty_at)
  offer_made(c, ty, s, method)
  if s >= 0
    return construct_in(c, s, method, method_at, args, at) if c.m.structs[s].generics.empty?

    # `let s: Stack<Int> = Stack.new(items: [])`
    h = struct_id(c, hint)
    return construct_in(c, h, method, method_at, args, at) if h >= 0 and origin(c, h) == s
    return infer(c, s, method, method_at, args, at)
  end
  note_type(c, ty, ty_at)
  note_known(c, method_at, method, after_name_of(ty))
  case ty
  when "Math" then return maths(c, method, method_at, args, at)
  when "Float32x8" then return new_lanes(c, FLOAT32X8, method, method_at, args, at)
  when "Floatx4" then return new_lanes(c, FLOATX4, method, method_at, args, at)
  when "File", "System", "GPU" then return system(c, ty, method, method_at, args, at)
  when "JSON" then return json(c, method, method_at, args, hint, at)
  end
  of = packed_ty(ty)
  return numbers_in(c, of, method, method_at, args, at) if of >= 0

  if ty != "Array"
    no_type(c, ty, ["Array", "File", "Float32x8", "Floatx4", "GPU", "JSON", "Math", "System"], ty_at)
    return bad(c, at)
  end
  _new_array(c, method, method_at, args, hint, at)
end

def _new_array(c: Checker, method: String, method_at: Span, args: Arg[], hint: Int, at: Span) -> Int
  return refuse_at(c, "E0204", method_at, "`Array` only has `new`", at) if method != "new"
  return bad(c, at) unless count?(c, "`Array.new`", 2, args.length, at)

  c.now[0].effects.allocates = true
  n = typed(c, args[0].value, INT)
  # `let b: Byte[] = Array.new(n, 0)`: the declared type says what 0 is.
  of = item_of(c, hint)
  of = NONE if of >= 0 and not number_ty?(of) and not opt?(c.m.types, of)
  v = value_of(c, args[1].value, of)
  v = coerce(c, v, of) if of >= 0
  ty = ty_of(c, v)
  return v if ty == WRONG

  if array_ty?(c.m.types, ty)
    help = "start with `let rows: Int[][] = []` and push a new array for each row"
    err_help(c, "E0202", at_of(c, v), "every element would be this same array", help)
    return bad(c, at)
  end
  reg = join_regions(fresh(c), reg_of(c, v))
  mk(c, TForm.ArrayFill(n, v), array_ty(c.m.types, ty), reg, at)
end

# ---- what is known before the program runs ----------------------------------

# Is it a `Float` whose value is known here?
def literal_float?(c: Checker, e: Int) -> Bool
  return false if ty_of(c, e) != FLOAT

  match fold(c, e)
    TForm.Float(_) => true,
    _ => false,
  end
end

# The value of an expression, or an error.
def fold(c: Checker, e: Int) -> TForm
  compute(c, e, [""])
end

const TOO_LARGE = "the value of this constant does not fit in an Int"
const BY_ZERO = "the value of this constant is divided by zero"

# The same. When every part is known, and the result is not a number, `why` says
# the reason.
def compute(c: Checker, e: Int, why: String[]) -> TForm
  form = form_of(c, e)
  match form
    TForm.Int(_) => form,
    TForm.Float(_) => form,
    TForm.Bool(_) => form,
    TForm.Str(_) => form,
    TForm.Builtin(op, args) => begin
      return TForm.Error if op != Builtin.IntToFloat

      match compute(c, args[0], why)
        TForm.Int(v) => TForm.Float(v.to_f),
        _ => TForm.Error,
      end
    end
    TForm.Bin(op, l, r) => begin
      left = compute(c, l, why)
      return left if left == TForm.Error

      right = compute(c, r, why)
      match left
        TForm.Int(a) => begin
          match right
            TForm.Int(b) => _whole_result(op, a, b, why),
            _ => TForm.Error,
          end
        end
        TForm.Float(a) => begin
          match right
            TForm.Float(b) => _real_result(op, a, b),
            _ => TForm.Error,
          end
        end
        _ => TForm.Error,
      end
    end
    _ => TForm.Error,
  end
end

def _whole_result(op: BinOp, a: Int, b: Int, why: String[]) -> TForm
  if b == 0 and (op == BinOp.Div or op == BinOp.Rem)
    why[0] = BY_ZERO
    return TForm.Error
  end
  try
    return case op
    when BinOp.Add then TForm.Int(a + b)
    when BinOp.Sub then TForm.Int(a - b)
    when BinOp.Mul then TForm.Int(a * b)
    when BinOp.Div then TForm.Int(a / b)
    when BinOp.Rem then TForm.Int(a % b)
      # The 6 low bits of the count, as in the program that runs.
    when BinOp.Shl then TForm.Int(a << (b & 63))
    when BinOp.Shr then TForm.Int(a >> (b & 63))
    when BinOp.BitOr then TForm.Int(a | b)
    when BinOp.BitAnd then TForm.Int(a & b)
    when BinOp.BitXor then TForm.Int(a ^ b)
    else TForm.Error
    end
  catch
    why[0] = TOO_LARGE
  end
  TForm.Error
end

def _real_result(op: BinOp, a: Float, b: Float) -> TForm
  case op
  when BinOp.Add then TForm.Float(a + b)
  when BinOp.Sub then TForm.Float(a - b)
  when BinOp.Mul then TForm.Float(a * b)
  when BinOp.Div then TForm.Float(a / b)
  when BinOp.Rem then TForm.Float(a % b)
  else TForm.Error
  end
end
