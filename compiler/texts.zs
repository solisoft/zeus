# Values that hold others: whether two are the same, and their texts. What goes
# through items is written in Zeus too, in `prelude.zs`.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./state.zs"
import "./exprs.zs"
import "./absent.zs"
import "./structs.zs"
import "./methods.zs"
import "./generics.zs"
import "./library.zs"
import "./lanes.zs"
import "./choose.zs"

# Calls a function of the compiler with these types.
def own_call(c: Checker, name: String, types: Int[], args: Int[], ret: Int, at: Span) -> Int
  f = c.fns.length - 1
  while f >= 0 and c.fns[f].name.text != name
    f -= 1
  end
  unknown_ = add_expr(c, TForm.Error, ret, nowhere(), at)
  return unknown_ if f < 0

  let known: Named[] = []
  generics = c.fns[f].generics
  for i in 0...generics.length
    ty = VOID
    ty = types[i] if i < types.length
    known.push(Named.new(generics[i].text, ty))
  end
  v = version_of(c, f, known, at)
  return unknown_ if v < 0

  c.calls.push(v)
  mk(c, TForm.Call(v, args), ret, fresh(c), at)
end

# `==` on two arrays or on two hashes.
def same_items(c: Checker, op: BinOp, l: Int, r: Int, at: Span) -> Int
  ty = ty_of(c, l)
  same = -1
  if hash_ty?(c.m.types, ty)
    same = own_call(c, "(same_pairs)", [key_ty(c.m.types, ty), value_ty(c.m.types, ty)], [l, r], BOOL, at)
  else
    of = item_ty(c.m.types, ty)
    if whole_ty?(of) or of == BOOL
      size = case of
      when INT then 8
      when INT32 then 4
      when INT16 then 2
      else 1
      end
      same = native(c, "array_same", [l, r, int_value(c, size, at)], at)
    else
      same = own_call(c, "(same_items)", [of], [l, r], BOOL, at)
    end
  end
  return negation(c, same, at) if op == BinOp.Ne

  same
end

# Has it one text only, with or without quotes?
def _simple_ty?(ty: Int) -> Bool
  number_ty?(ty) or ty == BOOL
end

# What `print` writes, and `#{…}`.
def text_of(c: Checker, e: Int) -> Int
  at = at_of(c, e)
  # `T?` in an array: elsewhere, a program says what it wants for nil.
  e = present(c, e) unless own?(c, at)
  ty = ty_of(c, e)
  return e if ty == STR or ty == WRONG

  if _simple_ty?(ty)
    e = wide(c, e)
    c.now[0].effects.allocates = true
    return mk(c, TForm.Builtin(Builtin.ToStr, [e]), STR, fresh(c), at)
  end
  return _joined(c, lanes_array(c, e, at), at) if lanes_ty?(ty)

  t = c.m.types
  if array_ty?(t, ty)
    of = item_ty(t, ty)
    return _joined(c, e, at) if _simple_ty?(of) or of == STR
    return _bracketed(c, own_call(c, "(join)", [of], [e, literal(c, ", ", at)], STR, at), at)
  end
  return own_call(c, "(pairs)", [key_ty(t, ty), value_ty(t, ty)], [e], STR, at) if hash_ty?(t, ty)
  return own_call(c, "(perhaps)", [inner_ty(t, ty)], [e], STR, at) if opt?(t, ty)
  return bad(c, at) if struct_id(c, ty) < 0

  f = _says(c, ty, "to_s")
  return inspected(c, e) if f < 0

  call_function(c, f, "to_s", [], e, at)
end

# The same, where a text has its quotes: `x.inspect`.
def inspected(c: Checker, e: Int) -> Int
  ty = ty_of(c, e)
  at = at_of(c, e)
  t = c.m.types
  return native(c, "str_quote", [e], at) if ty == STR

  if array_ty?(t, ty)
    of = item_ty(t, ty)
    return _joined(c, e, at) if _simple_ty?(of)
    return own_call(c, "(items_inside)", [of], [e], STR, at)
  end
  return own_call(c, "(pairs_inside)", [key_ty(t, ty), value_ty(t, ty)], [e], STR, at) if hash_ty?(t, ty)
  return own_call(c, "(perhaps_inside)", [inner_ty(t, ty)], [e], STR, at) if opt?(t, ty)
  return text_of(c, e) if struct_id(c, ty) < 0

  f = _says(c, ty, "inspect")
  return call_function(c, f, "inspect", [], e, at) if f >= 0
  return _written_out(c, struct_id(c, ty), e, at) if own?(c, at)

  own_call(c, "(whole)", [ty], [e], STR, at)
end

# The method of a struct that gives its text better than its fields do, or -1.
def _says(c: Checker, ty: Int, method: String) -> Int
  f = method_of(c, ty, method)
  return -1 if f < 0

  s = c.sigs[f]
  return f if s.ret == STR and s.params.empty? and changes_of(c, f, ty).empty?

  -1
end

def _concat(c: Checker, parts: Int[], at: Span) -> Int
  c.now[0].effects.allocates = true
  mk(c, TForm.Concat(parts), STR, fresh(c), at)
end

# An array of numbers or of texts.
def _joined(c: Checker, e: Int, at: Span) -> Int
  _bracketed(c, join_with(c, e, literal(c, ", ", at), at), at)
end

def _bracketed(c: Checker, items: Int, at: Span) -> Int
  _concat(c, [literal(c, "[", at), items, literal(c, "]", at)], at)
end

def _part(c: Checker, st: TStruct, e: Int, i: Int, at: Span) -> Int
  inspected(c, mk(c, TForm.Field(e, i), st.fields[i].ty, reg_of(c, e), at))
end

# `Point(x: 1, name: "a")` or `Shape.Circle(1.5)`
def _written_out(c: Checker, s: Int, e: Int, at: Span) -> Int
  let out: Int[] = []
  e = hold(c, e, out)
  st = c.m.structs[s]
  name = c.m.structs[origin(c, s)].name
  if st.variants.empty?
    parts = [literal(c, "#{name}(", at)]
    for i in 0...st.fields.length
      comma = ""
      comma = ", " if i > 0
      parts.push(literal(c, "#{comma}#{st.fields[i].name}: ", at))
      parts.push(_part(c, st, e, i, at))
    end
    parts.push(literal(c, ")", at))
    return after(c, out, _concat(c, parts, at))
  end
  v = new_var(c, "", STR, fresh(c), SetBy.Program)
  let ways: Int[] = []
  for n in 1..st.variants.length
    k = st.variants.length - n
    variant = st.variants[k]
    parts = [literal(c, "#{name}.#{variant.name}", at)]
    for m in 0...variant.slots.length
      open = "("
      open = ", " if m > 0
      parts.push(literal(c, open, at))
      parts.push(_part(c, st, e, variant.slots[m], at))
    end
    parts.push(literal(c, ")", at)) if parts.length > 1
    set = [set_var(c, v, _concat(c, parts, at))]
    if n == 1
      ways = set
    else
      ways = [add_stmt(c, TStmtForm.If(variant_test(c, e, k, at), set, ways))]
    end
  end
  for w in ways
    out.push(w)
  end
  after(c, out, read(c, v, at))
end
