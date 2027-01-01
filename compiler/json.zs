# `JSON.parse` and `JSON.stringify`. Each type has a reader and a writer of its
# own, so no value goes through another form. Those of a struct and of an enum are
# made here. The rest is in the `json.zs` that comes with programs.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./state.zs"
import "./exprs.zs"
import "./absent.zs"
import "./generics.zs"
import "./structs.zs"
import "./choose.zs"
import "./library.zs"
import "./texts.zs"
import "./kept.zs"

# The text that is read, and the array that says where.
struct Reader
  text: Int
  state: Int
end

def json(c: Checker, name: String, name_at: Span, args: Arg[], want: Int, at: Span) -> Int
  return _step_in(c, name, args, want, at) if own?(c, name_at)

  for a in args
    word = a.name
    if word != nil
      err(c, "E0101", name_at(word), "only `Struct.new` and `with` take named arguments")
      break
    end
  end
  if name != "parse" and name != "stringify"
    for a in args
      expr(c, a.value, NONE)
    end
    d = mistake("E0204", name_at.start, name_at.stop, "`JSON` has no method `#{name}`")
    d = helped(d, "it has parse and stringify")
    near = meant(name, ["parse", "stringify"])
    d = fixed(d, name_at.start, name_at.stop, near, false) unless near.empty?
    c.diags.push(d)
    return bad(c, at)
  end
  unless count?(c, "`JSON.#{name}`", 1, args.length, at)
    for a in args
      expr(c, a.value, NONE)
    end
    return bad(c, at)
  end
  return _parse(c, args[0].value, want, at) if name == "parse"

  _stringify(c, args[0].value, at)
end

# Is it `JSON`, and not something that the program gives this name to?
def json?(c: Checker, e: Int) -> Bool
  return false if c.tree.exprs[e].form != ExprForm.Name("JSON")

  not c.consts.any? { |one| one.name == "JSON" } and not c.m.structs.any? { |s| s.name == "JSON" }
end

# The type `Json`, or NONE. The program can have one of its own, which is another.
def any_json(c: Checker) -> Int
  for i in 0...c.m.structs.length
    s = c.m.structs[i]
    return struct_ty(c.m.types, i) if s.name == "Json" and own?(c, s.at)
  end
  NONE
end

# What to do with a `Json` where another type is needed.
def say_json(c: Checker, d: Diag, ty: Int) -> Diag
  return d if ty < 0 or any_json(c) != ty

  helped(d, "say what the text has, `let x: User = JSON.parse(text)`, or go through the `Json` with `match`")
end

# The type that is needed here says what to read.
def _parse(c: Checker, given: Int, want: Int, at: Span) -> Int
  text = typed(c, given, STR)
  ty = want
  ty = any_json(c) if ty < 0
  if ty < 0
    help = as_declared(c, "write it as `let x: Point = JSON.parse(text)`, with the type to read")
    return refuse_help(c, "E0212", at, "nothing says here what to read", help)
  end
  if ty_of(c, text) == WRONG or not _json_holds?(c, ty, at)
    return add_expr(c, TForm.Error, ty, nowhere(), at)
  end
  let out: Int[] = []
  text = hold(c, text, out)
  here = plain(c, TForm.Builtin(Builtin.Here, []), INT, at)
  state = own_call(c, "(reader)", [], [here], array_ty(c.m.types, INT), at)
  r = Reader.new(text, hold(c, state, out))
  value = hold(c, _read_json(c, ty, r, at), out)
  out.push(_run(c, "(at_end)", r, [], at))
  after(c, out, value)
end

def _stringify(c: Checker, given: Int, at: Span) -> Int
  value = value_of(c, given, NONE)
  return add_expr(c, TForm.Error, STR, nowhere(), at) unless _json_holds?(c, ty_of(c, value), at_of(c, value))

  let out: Int[] = []
  value = hold(c, value, out)
  w = hold(c, own_call(c, "(writer)", [], [], array_ty(c.m.types, BYTE), at), out)
  _write_json(c, value, w, out, at)
  after(c, out, _as_text(c, w, at))
end

def _as_text(c: Checker, w: Int, at: Span) -> Int
  mk(c, TForm.Builtin(Builtin.AsText, [w]), STR, reg_of(c, w), at)
end

# Can JSON hold this type? Reports it if not. One that is not known is no error
# here, and has no code either.
def _json_holds?(c: Checker, ty: Int, at: Span) -> Bool
  left = [ty]
  let seen: Int[] = []
  while not left.empty?
    t = left.pop
    return false if t == WRONG

    if lanes_ty?(t)
      message = "JSON has nothing for #{called(c, t)}"
      err_help(c, "E0202", at, message, "`.to_a` gives an array of its lanes")
      return false
    end
    match c.m.types.forms[t]
      TyForm.Array(of) => left.push(of),
      TyForm.Opt(of) => left.push(of),
      TyForm.Hash(_, of) => left.push(of),
      TyForm.Struct(s) => begin
        unless seen.includes?(s)
          seen.push(s)
          for f in c.m.structs[s].fields
            left.push(f.ty)
          end
          for v in c.m.structs[s].variants
            for f in v.fields
              left.push(f.ty)
            end
          end
        end
      end
      _ => begin
      end
    end
  end
  true
end

# ---- in the functions of the compiler ---------------------------------------

# `JSON.read(t, r)`, or `JSON.peek(t, r)`: what a type needs, or another function.
def _step_in(c: Checker, name: String, args: Arg[], want: Int, at: Span) -> Int
  given = args.map { |a| a.value }
  f = c.fns.length - 1
  while f >= 0 and c.fns[f].name.text != "(#{name})"
    f -= 1
  end
  return call_function(c, f, name, given, -1, at) if f >= 0

  values = given.map { |e| value_of(c, e, NONE) }
  return bad(c, at) if values.empty?

  last = values.pop
  case "#{name} #{values.length}"
  when "as_text 0" then return _as_text(c, last, at)
  when "plain 1" then return plain(c, TForm.Builtin(Builtin.Plain, [values[0], last]), INT, at)
  when "fail 1" then return plain(c, TForm.Builtin(Builtin.FailAt, [values[0], last]), VOID, at)
  when "append 1"
    c.now[0].effects.allocates = true
    return plain(c, TForm.Builtin(Builtin.Append, [values[0], last]), VOID, at)
  when "read 1" then return _read_json(c, want, Reader.new(values[0], last), at) if want >= 0
  when "fields 1"
    return _read_struct(c, struct_id(c, want), Reader.new(values[0], last), at) if struct_id(c, want) >= 0
  when "key 2"
    # The name of a key is a text, which is read already.
    return last if want != INT
    return _step(c, "(key_number)", Reader.new(values[0], values[1]), [last], INT, at)
  end
  let out: Int[] = []
  case "#{name} #{values.length}"
  when "write 1" then _write_json(c, last, values[0], out, at)
  when "write_key 1"
    quote = ""
    quote = "\"" if ty_of(c, last) == INT
    _put(c, quote, values[0], out, at)
    _write_json(c, last, values[0], out, at)
    _put(c, quote + ":", values[0], out, at)
  when "write_fields 1"
    s = struct_id(c, ty_of(c, last))
    return bad(c, at) if s < 0

    _write_struct(c, s, last, values[0], out, at)
  else return bad(c, at)
  end
  after(c, out, plain(c, TForm.Nothing, VOID, at))
end

# ---- reading ----------------------------------------------------------------

# Calls a function that goes on in the text. What it gives can have parts of it.
def _step_for(c: Checker, name: String, types: Int[], r: Reader, more: Int[], ty: Int, at: Span) -> Int
  e = own_call(c, name, types, [r.text, r.state] + more, ty, at)
  mk(c, form_of(c, e), ty_of(c, e), join_regions(fresh(c), reg_of(c, r.text)), at)
end

def _step(c: Checker, name: String, r: Reader, more: Int[], ty: Int, at: Span) -> Int
  _step_for(c, name, [], r, more, ty, at)
end

# The same, for what it does.
def _run(c: Checker, name: String, r: Reader, more: Int[], at: Span) -> Int
  add_stmt(c, TStmtForm.Value(_step(c, name, r, more, VOID, at)))
end

def _read_json(c: Checker, ty: Int, r: Reader, at: Span) -> Int
  t = c.m.types
  return _step(c, "(read_bool)", r, [], BOOL, at) if ty == BOOL
  return _step(c, "(read_text)", r, [], STR, at) if ty == STR
  return _step(c, "(read_float)", r, [], FLOAT, at) if ty == FLOAT

  if ty == FLOAT32 or ty == FLOAT16
    x = _step(c, "(read_float)", r, [], FLOAT, at)
    return plain(c, TForm.Builtin(Builtin.ToFloat, [x]), ty, at)
  end
  if whole_ty?(ty)
    low = LOWEST
    high = 0x7fffffffffffffff
    if ends_ty?(ty)
      low = low_of(ty)
      high = high_of(ty)
    end
    x = _step(c, "(read_int)", r, [int_value(c, low, at), int_value(c, high, at)], INT, at)
    return x if ty == INT

    return plain(c, TForm.Builtin(Builtin.Narrow, [x]), ty, at)
  end
  match t.forms[ty]
    TyForm.Opt(of) => begin
      v = new_var(c, "", ty, join_regions(fresh(c), reg_of(c, r.text)), SetBy.Program)
      cond = negation(c, _step(c, "(is_null)", r, [], BOOL, at), at)
      there = _read_json(c, of, r, at)
      yes = [set_var(c, v, some(c, there))]
      out = [set_var(c, v, nil_of(c, of, at)), add_stmt(c, TStmtForm.If(cond, yes, []))]
      after(c, out, read(c, v, at))
    end
    TyForm.Array(of) => _step_for(c, "(read_items)", [of], r, [], ty, at),
    TyForm.Hash(k, v) => _step_for(c, "(read_pairs)", [k, v], r, [], ty, at),
    TyForm.Struct(_) => begin
      return _step(c, "(read_any)", r, [], ty, at) if any_json(c) == ty

      _step_for(c, "(read_whole)", [ty], r, [], ty, at)
    end
    _ => bad(c, at),
  end
end

def _read_struct(c: Checker, s: Int, r: Reader, at: Span) -> Int
  decl = c.m.structs[s]
  let out: Int[] = []
  if decl.variants.empty?
    given = _read_fields(c, decl.fields, r, out, at)
    return after(c, out, build(c, s, "new", given, at))
  end
  # Those with values start with a `{`: see `read_variant`.
  names = ""
  let places: Int[] = []
  for v in decl.variants
    places.push(names.bytesize)
    names += "{" unless v.fields.empty?
    names += v.name + "\""
  end
  which = hold(c, _step(c, "(read_variant)", r, [literal(c, names, at)], INT, at), out)
  ty = struct_ty(c.m.types, s)
  result = new_var(c, "", ty, join_regions(fresh(c), reg_of(c, r.text)), SetBy.Program)
  let ways: Int[] = []
  for i in 0...decl.variants.length
    k = decl.variants.length - 1 - i
    v = decl.variants[k]
    let yes: Int[] = []
    let given: Filled[] = []
    cond = _number_is(c, which, places[k], at)
    last = _run(c, "(variant_end)", r, [], at)
    if v.fields.empty?
      # `"Empty"`, or `{"Empty": …}` with anything.
      yes.push(add_stmt(c, TStmtForm.If(cond, [_run(c, "(skip)", r, [], at), last], [])))
      alone = _number_is(c, which, -1 - places[k], at)
      cond = plain(c, TForm.Or(alone, cond), BOOL, at)
    else
      given = _read_fields(c, v.fields, r, yes, at)
      yes.push(last)
    end
    yes.push(set_var(c, result, build(c, s, v.name, given, at)))
    if ways.empty?
      ways = yes
    else
      ways = [add_stmt(c, TStmtForm.If(cond, yes, ways))]
    end
  end
  for line in ways
    out.push(line)
  end
  after(c, out, read(c, result, at))
end

def _number_is(c: Checker, x: Int, n: Int, at: Span) -> Int
  plain(c, TForm.Bin(BinOp.Eq, x, int_value(c, n, at)), BOOL, at)
end

# Reads an object, and gives the values of these fields.
def _read_fields(c: Checker, fields: Slot[], r: Reader, out: Int[], at: Span) -> Filled[]
  all = ""
  let places: Int[] = []
  for f in fields
    places.push(all.bytesize)
    all += f.name + "\""
  end
  names = literal(c, all, at)
  out.push(_run(c, "(open_map)", r, [], at))
  key = new_var(c, "", INT, nowhere(), SetBy.Program)
  out.push(set_var(c, key, int_value(c, -1, at)))
  let vars: Int[] = []
  for f in fields
    reg = join_regions(fresh(c), reg_of(c, r.text))
    v = new_var(c, "", opt_ty(c.m.types, f.ty), reg, SetBy.Program)
    out.push(set_var(c, v, nil_of(c, inner_or_self(c, f.ty), at)))
    vars.push(v)
  end
  more = new_var(c, "", BOOL, nowhere(), SetBy.Program)
  next_ = _step(c, "(next_key)", r, [], BOOL, at)
  out.push(set_var(c, more, next_))
  # Most texts have the fields in their order.
  for i in 0...fields.length
    f = fields[i]
    # LLVM compares a short literal in one go when it sees it.
    size = int_value(c, f.name.bytesize + 1, at)
    here = plain(c, TForm.Index(r.state, int_value(c, 0, at)), INT, at)
    part = mk(c, TForm.Builtin(Builtin.StrByteSlice, [r.text, here, size]), STR, reg_of(c, r.text), at)
    same = plain(c, TForm.Bin(BinOp.Eq, part, literal(c, f.name + "\"", at)), BOOL, at)
    cond = plain(c, TForm.And(read(c, more, at), same), BOOL, at)
    passed = _run(c, "(after_key)", r, [size], at)
    value = _read_json(c, f.ty, r, at)
    yes = [passed, set_var(c, vars[i], some(c, value)), set_var(c, more, next_)]
    out.push(add_stmt(c, TStmtForm.If(cond, yes, [])))
  end
  # The others, and what is not a field.
  ways = [_run(c, "(skip)", r, [], at)]
  for k in 0...fields.length
    i = fields.length - 1 - k
    cond = _number_is(c, read(c, key, at), places[i], at)
    value = _read_json(c, fields[i].ty, r, at)
    ways = [add_stmt(c, TStmtForm.If(cond, [set_var(c, vars[i], some(c, value))], ways))]
  end
  which = _step(c, "(other_key)", r, [names, read(c, key, at)], INT, at)
  ways = [set_var(c, key, which)] + ways
  ways.push(set_var(c, more, next_))
  out.push(add_stmt(c, TStmtForm.While(read(c, more, at), ways, false)))
  let given: Filled[] = []
  for i in 0...fields.length
    value = read(c, vars[i], at)
    if opt?(c.m.types, fields[i].ty)
      given.push(Filled.new(i, value))
      next
    end
    cond = negation(c, is_there(c, value, at), at)
    lost = _run(c, "(missing)", r, [names, int_value(c, places[i], at)], at)
    out.push(add_stmt(c, TStmtForm.If(cond, [lost], [])))
    given.push(Filled.new(i, inner(c, value)))
  end
  given
end

# ---- writing ----------------------------------------------------------------

def _put(c: Checker, text: String, w: Int, out: Int[], at: Span)
  return if text.empty?

  c.now[0].effects.allocates = true
  put = TForm.Builtin(Builtin.Append, [w, literal(c, text, at)])
  out.push(add_stmt(c, TStmtForm.Value(plain(c, put, VOID, at))))
end

def _write_json(c: Checker, e: Int, w: Int, out: Int[], at: Span)
  ty = ty_of(c, e)
  if ty == STR
    _write_with(c, "(put_text)", [], e, w, out, at)
  elsif whole_ty?(ty)
    _write_with(c, "(put_int)", [], coerce(c, e, INT), w, out, at)
  elsif float_ty?(ty)
    _write_with(c, "(put_float)", [ty], e, w, out, at)
  elsif ty == BOOL
    let yes: Int[] = []
    let no: Int[] = []
    _put(c, "true", w, yes, at)
    _put(c, "false", w, no, at)
    out.push(add_stmt(c, TStmtForm.If(e, yes, no)))
  else
    _write_made(c, ty, e, w, out, at)
  end
end

def _write_with(c: Checker, name: String, types: Int[], e: Int, w: Int, out: Int[], at: Span)
  out.push(add_stmt(c, TStmtForm.Value(own_call(c, name, types, [w, e], VOID, at))))
end

# A value that is made of others.
def _write_made(c: Checker, ty: Int, e: Int, w: Int, out: Int[], at: Span)
  match c.m.types.forms[ty]
    TyForm.Opt(_) => begin
      e = hold(c, e, out)
      cond = is_there(c, e, at)
      let yes: Int[] = []
      let no: Int[] = []
      _write_json(c, inner(c, e), w, yes, at)
      _put(c, "null", w, no, at)
      out.push(add_stmt(c, TStmtForm.If(cond, yes, no)))
    end
    TyForm.Array(of) => _write_with(c, "(put_items)", [of], e, w, out, at),
    TyForm.Hash(k, v) => _write_with(c, "(put_pairs)", [k, v], e, w, out, at),
    TyForm.Struct(_) => begin
      if any_json(c) == ty
        _write_with(c, "(put_any)", [], e, w, out, at)
      else
        _write_with(c, "(put_whole)", [ty], e, w, out, at)
      end
    end
    _ => begin
    end
  end
end

# `{"x":1,"y":2}`. An enum is `"Empty"`, or `{"Circle":{"radius":2.0}}`.
def _write_struct(c: Checker, s: Int, e: Int, w: Int, out: Int[], at: Span)
  decl = c.m.structs[s]
  e = hold(c, e, out)
  if decl.variants.empty?
    let slots: Int[] = []
    for i in 0...decl.fields.length
      slots.push(i)
    end
    _write_fields(c, "{", "}", decl, decl.fields, slots, e, w, out, at)
    return
  end
  let ways: Int[] = []
  for i in 0...decl.variants.length
    k = decl.variants.length - 1 - i
    v = decl.variants[k]
    let yes: Int[] = []
    if v.fields.empty?
      _put(c, "\"#{v.name}\"", w, yes, at)
    else
      _write_fields(c, "{\"#{v.name}\":{", "}}", decl, v.fields, v.slots, e, w, yes, at)
    end
    cond = variant_test(c, e, k, at)
    if ways.empty?
      ways = yes
    else
      ways = [add_stmt(c, TStmtForm.If(cond, yes, ways))]
    end
  end
  for line in ways
    out.push(line)
  end
end

# `slots` has the field of the struct where each value is.
def _write_fields(
  c: Checker,
  open: String,
  close: String,
  decl: TStruct,
  fields: Slot[],
  slots: Int[],
  e: Int,
  w: Int,
  out: Int[],
  at: Span
)
  let values: Int[] = []
  for i in slots
    values.push(mk(c, TForm.Field(e, i), decl.fields[i].ty, reg_of(c, e), at))
  end
  before = open
  for i in 0...fields.length
    _put(c, "#{before}\"#{fields[i].name}\":", w, out, at)
    _write_json(c, values[i], w, out, at)
    before = ","
  end
  # A struct can have no field.
  last = close
  last = open + close if fields.empty?
  _put(c, last, w, out, at)
end
