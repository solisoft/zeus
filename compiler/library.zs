# The methods of texts, and those of arrays and numbers that take no block.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./natives.zs"
import "./state.zs"
import "./walk.zs"
import "./exprs.zs"
import "./absent.zs"
import "./numbers.zs"
import "./lanes.zs"
import "./texts.zs"
import "./choose.zs"

# The methods of an array found here.
const OF_ARRAY = "empty? first last min max includes? include? contains? contains index_of count reverse take drop slice join clear"
const _HASH = "length empty? get has_key delete keys values"
const _FLOAT = "floor ceil round clamp abs sqrt"
const _INT = "to_f to_f32 to_f16 to_s to_byte to_i8 to_i16 to_i32 chr clamp abs sqrt"

# What other languages call what Zeus has, then the same for `File` and `JSON`.
const _ELSEWHERE = "size:length len:length count:length append:push add:push upper:upcase to_upper:upcase toUpperCase:upcase to_uppercase:upcase lower:downcase to_lower:downcase toLowerCase:downcase to_lowercase:downcase startswith:starts_with? startsWith:starts_with? start_with?:starts_with? endswith:ends_with? endsWith:ends_with? end_with?:ends_with? substr:substring indexOf:index_of index:index_of find:index_of includes:includes? has:includes? replace_all:replace replaceAll:replace gsub:replace trim_start:lstrip trimStart:lstrip trim_end:rstrip trimEnd:rstrip pad_start:lpad padStart:lpad rjust:lpad pad_end:rpad padEnd:rpad ljust:rpad concat:+ each_char:chars is_empty:empty? isEmpty:empty? isEven:even? is_even:even? isOdd:odd? is_odd:odd? isNaN:nan? is_nan:nan? isFinite:finite? is_finite:finite? power:pow powi:pow powf:pow to_int:to_i to_float:to_f to_string:to_s to_str:to_s toString:to_s str:to_s contains_key:has_key has_key?:has_key key?:has_key remove:delete reversed:reverse sorted:sort select:filter inject:reduce fold:reduce"
const _FILES = "exists?:exists exist?:exists file?:is_file directory?:is_dir readlines:lines read_lines:lines read_text:read write_text:write open:read remove:delete unlink:delete move:rename list:glob"
const _JSON = "load:parse loads:parse decode:parse deserialize:parse dump:stringify dumps:stringify encode:stringify generate:stringify serialize:stringify"

# All the methods of a type that has no fields, for a message.
def methods_known(c: Checker, ty: Int) -> String[]
  if array_ty?(c.m.types, ty)
    of = item_ty(c.m.types, ty)
    all = ["length", "push", "pop"]
    if number_ty?(of)
      all.push("sum")
      all.push("dot")
      last = "to_bytes"
      last = "to_s" if of == BYTE
      all.push(last)
    end
    if vector_ty(of) >= 0
      all.push("load")
      all.push("store")
    end
    all = all + "sort sort_by each each_with_index map filter reduce find any? all?".split(" ")
    return all + OF_ARRAY.split(" ").filter { |n| not n.starts_with?("contain") and n != "include?" }
  end
  return _HASH.split(" ") if hash_ty?(c.m.types, ty)
  return "sum min max abs sqrt to_a to_s".split(" ") if lanes_ty?(ty)

  case ty
  when STR
    all = ["length", "empty?", "bytesize", "byte", "byteslice", "bytes"]
    for n in c.natives
      all.push(n.names[0]) if n.table == "TEXT" and all[-1] != n.names[0]
    end
    all
  when FLOAT then["to_i", "to_s", "to_f32", "to_f16"] + _FLOAT.split(" ") + FLOAT_METHODS.split(" ")
  when FLOAT32 then["to_i", "to_s", "to_f", "to_f16"] + _FLOAT.split(" ") + FLOAT_METHODS.split(" ")
  when INT then _INT.split(" ") + INT_METHODS.split(" ")
  else ["to_s"]
  end
end

# The numbers that a file can hold side by side, or NONE.
def packed_ty(name: String) -> Int
  case name
  when "Int" then INT
  when "Int8" then INT8
  when "Int16" then INT16
  when "Int32" then INT32
  when "Float" then FLOAT
  when "Float16" then FLOAT16
  when "Float32" then FLOAT32
  else NONE
  end
end

# The method that is meant by a name that none has, or "".
def meant(name: String, all: String[]) -> String
  for table in [_ELSEWHERE, _FILES, _JSON]
    for pair in table.split(" ")
      cut = pair.index_of(":")
      there = pair.substring(cut + 1)
      return there if pair.substring(0, cut) == name and all.includes?(there)
    end
  end
  nearest(name, all)
end

# A function of the runtime by its name.
def native_named(c: Checker, name: String) -> Native
  for n in c.natives
    return n if n.name == name
  end
  throw "the runtime has no `#{name}`"
end

# Calls a function of the runtime.
def native(c: Checker, name: String, args: Int[], at: Span) -> Int
  n = native_named(c, name)
  reg = nowhere()
  if n.makes
    c.now[0].effects.allocates = true
    reg = fresh(c)
  end
  c.now[0].effects.reads_system = true if n.reads
  c.now[0].effects.changes_system = true if n.changes
  ty = case n.gives
  when "i" then INT
  when "f" then FLOAT
  when "b" then BOOL
  when "s" then STR
  when "a" then array_ty(c.m.types, STR)
  when "x" then ty_of(c, args[0])
  when "p" then opt_ty(c.m.types, STR)
  else VOID
  end
  if n.shares
    # Only what gives the same type has parts of the others.
    for i in 0...args.length
      reg = join_regions(reg, reg_of(c, args[i])) if i == 0 or n.gives == "x"
    end
  end
  mk(c, TForm.Builtin(Builtin.Native(name), args), ty, reg, at)
end

# The method `name` of a text, of an array or of a number, if it is one of those
# above, or -1.
def library(c: Checker, r: Int, name: String, name_at: Span, args: Arg[], at: Span) -> Int
  ty = ty_of(c, r)
  given = args.map { |a| a.value }
  if ty == STR
    same = c.natives.filter { |n| n.table == "TEXT" and n.names.includes?(name) }
    return -1 if same.empty? and name != "empty?"
    return _of_text(c, r, name, same, given, at)
  end
  if array_ty?(c.m.types, ty)
    return -1 unless OF_ARRAY.split(" ").includes?(name)
    return _of_array_here(c, r, name, name_at, given, at)
  end
  if hash_ty?(c.m.types, ty)
    return -1 if name != "empty?"

    count?(c, "`empty?`", 0, given.length, at)
    return empty_test(c, r, at)
  end
  return -1 if ty != INT and ty != FLOAT and ty != FLOAT32
  return _of_number_here(c, r, name, given, at) if "clamp round to_s chr".split(" ").includes?(name)

  of_maths(c, r, name, given, at)
end

def check_all(c: Checker, args: Int[])
  for a in args
    expr(c, a, NONE)
  end
end

def _of_text(c: Checker, r: Int, name: String, same: Native[], args: Int[], at: Span) -> Int
  if same.empty?
    count?(c, "`empty?`", 0, args.length, at)
    return empty_test(c, r, at)
  end
  for n in same
    next if args.length < n.least or args.length > n.takes.length - 1

    all = [r]
    for i in 0...args.length
      want = STR
      want = INT if n.takes[i + 1] == "i"
      all.push(typed(c, args[i], want))
    end
    return native(c, n.name, all, at)
  end
  least = same[0].least
  most = 0
  for n in same
    least = n.least if n.least < least
    most = n.takes.length - 1 if n.takes.length - 1 > most
  end
  check_all(c, args)
  wrong_count(c, name, least, most, args.length, at)
end

def wrong_count(c: Checker, name: String, least: Int, most: Int, got: Int, at: Span) -> Int
  if least == most
    count?(c, "`#{name}`", most, got, at)
  else
    or_ = "to"
    or_ = "or" if most - least == 1
    err(c, "E0203", at, "`#{name}` takes #{least} #{or_} #{most} argument#{ends_s(most)}, and got #{got}")
  end
  bad(c, at)
end

def empty_test(c: Checker, r: Int, at: Span) -> Int
  len = -1
  if ty_of(c, r) == STR
    len = plain(c, TForm.Builtin(Builtin.StrByteSize, [r]), INT, at)
  else
    len = length_of(c, r, at)
  end
  plain(c, TForm.Bin(BinOp.Eq, len, int_value(c, 0, at)), BOOL, at)
end

def _of_array_here(c: Checker, r: Int, name: String, name_at: Span, args: Int[], at: Span) -> Int
  least = 0
  most = 0
  case name
  when "includes?", "include?", "contains?", "contains", "index_of", "take", "drop"
    least = 1
    most = 1
  when "slice"
    least = 1
    most = 2
  when "join", "count" then most = 1
  end
  if args.length < least or args.length > most
    check_all(c, args)
    return wrong_count(c, name, least, most, args.length, at)
  end
  of = item_ty(c.m.types, ty_of(c, r))
  case name
  when "empty?" then return empty_test(c, r, at)
  when "reverse" then return native(c, "array_reverse", [r], at)
  when "take" then return native(c, "array_take", [r, typed(c, args[0], INT)], at)
  when "drop" then return native(c, "array_drop", [r, typed(c, args[0], INT)], at)
  when "first", "last" then return _end_item(c, r, of, name == "first", at)
  when "min", "max" then return _extreme(c, r, of, name, name_at, at)
  when "count"
    return length_of(c, r, at) if args.empty?
  when "slice"
    from = typed(c, args[0], INT)
    to = -1
    if args.length > 1
      to = typed(c, args[1], INT)
    else
      to = int_value(c, 9_223_372_036_854_775_807, at)
    end
    return native(c, "array_slice", [r, from, to], at)
  when "join"
    by = -1
    if args.empty?
      by = plain(c, TForm.Str(""), STR, at)
    else
      by = typed(c, args[0], STR)
    end
    return join_with(c, r, by, at)
  when "clear"
    c.now[0].effects.shortens = true
    return plain(c, TForm.Builtin(Builtin.SetLen, [r, int_value(c, 0, at)]), VOID, at)
  end
  _look_for(c, r, of, name, args[0], at)
end

# What the runtime calls the type of an item, or -1.
def _kind(ty: Int) -> Int
  place_of([INT, FLOAT, FLOAT32, BYTE, STR, BOOL, INT8, INT16, INT32, FLOAT16], ty)
end

def place_of(all: Int[], one: Int) -> Int
  for k in 0...all.length
    return k if all[k] == one
  end
  -1
end

# The texts of the items, with `by` between them.
def join_with(c: Checker, r: Int, by: Int, at: Span) -> Int
  of = item_of(c, ty_of(c, r))
  return bad(c, at) if of < 0 or of == WRONG

  kind = _kind(of)
  return own_call(c, "(join)", [of], [r, by], STR, at) if kind < 0

  native(c, "array_text", [r, by, int_value(c, kind, at)], at)
end

def item_at(c: Checker, arr: Int, index: Int) -> Int
  mk(c, TForm.Index(arr, index), item_ty(c.m.types, ty_of(c, arr)), reg_of(c, arr), at_of(c, arr))
end

# The first item or the last one, and nil when there is none.
def _end_item(c: Checker, r: Int, of: Int, first: Bool, at: Span) -> Int
  let out: Int[] = []
  r = hold(c, r, out)
  len = hold(c, length_of(c, r, at), out)
  nothing = nil_of(c, of, at)
  v = new_var(c, "", ty_of(c, nothing), reg_of(c, r), SetBy.Loop)
  out.push(set_var(c, v, nothing))
  cond = plain(c, TForm.Bin(BinOp.Gt, len, int_value(c, 0, at)), BOOL, at)
  index = -1
  if first
    index = int_value(c, 0, at)
  else
    index = plain(c, TForm.Bin(BinOp.Sub, len, int_value(c, 1, at)), INT, at)
  end
  item = some(c, item_at(c, r, index))
  out.push(add_stmt(c, TStmtForm.If(cond, [set_var(c, v, item)], [])))
  after(c, out, read(c, v, at))
end

# `Float32.from_bytes(bytes)`: the numbers that these bytes are.
def numbers_in(c: Checker, of: Int, method: String, method_at: Span, args: Arg[], at: Span) -> Int
  name = called(c, of)
  if method != "from_bytes"
    for a in args
      value_of(c, a.value, NONE)
    end
    help = "`#{name}.from_bytes(bytes)` gives the numbers of a `Byte[]`"
    err_help(c, "E0204", method_at, "#{name} has no function `#{method}`", help)
    return bad(c, at)
  end
  return bad(c, at) unless count?(c, "`#{name}.from_bytes`", 1, args.length, at)

  before = c.now[0].effects.allocates
  bytes = typed(c, args[0].value, array_ty(c.m.types, BYTE))
  recast(c, bytes, of, before, at)
end

# The same bytes, in a new array of `of`.
def recast(c: Checker, r: Int, of: Int, before: Bool, at: Span) -> Int
  from = in_place(c, [r], before)
  c.now[0].effects.allocates = true
  mk(c, TForm.Builtin(Builtin.Recast, from), array_ty(c.m.types, of), fresh(c), at)
end

# The arrays that a builtin reads now. A slice among them is not copied, if
# nothing can change its elements before they are read. `before` is whether the
# function allocates without these arrays.
def in_place(c: Checker, arrays: Int[], before: Bool) -> Int[]
  let out: Int[] = []
  for a in arrays
    made = a
    match form_of(c, a)
      TForm.Builtin(op, args) => begin
        if op == Builtin.Native("array_slice") and args.all? { |one| only_reads?(c, one) }
          made = add_expr(c, TForm.Builtin(Builtin.View, args), ty_of(c, a), reg_of(c, a), at_of(c, a))
        end
      end
      _ => begin
      end
    end
    out.push(made)
  end
  # Otherwise every slice is a copy, as it was written.
  return arrays unless out.all? { |one| only_reads?(c, one) }

  c.now[0].effects.allocates = before
  out
end

# Does computing `e` leave everything as it was? Not every answer is known: no is
# always right.
def only_reads?(c: Checker, e: Int) -> Bool
  let quiet: Bool[] = [true]
  walk_expr(c.m, e) do |n|
    match n
      Node.Expr(one) => begin
        quiet[0] = false unless _quiet?(form_of(c, one))
      end
      _ => quiet[0] = false,
    end
  end
  quiet[0]
end

def _quiet?(form: TForm) -> Bool
  match form
    TForm.Int(_) => true,
    TForm.Float(_) => true,
    TForm.Var(_) => true,
    TForm.Bin(_, _, _) => true,
    TForm.Neg(_) => true,
    TForm.Field(_, _) => true,
    TForm.Index(_, _) => true,
    TForm.Builtin(op, _) => op == Builtin.ArrayLen or op == Builtin.View or op == Builtin.Widen,
    _ => false,
  end
end

def _no_order?(c: Checker, ty: Int, name: String, at: Span) -> Bool
  return false if number_ty?(ty) or ty == STR or ty == WRONG

  help = "compare what matters: `xs.map { |x| … }.#{name}`, or `xs.sort_by { |x| … }.first`"
  err_help(c, "E0202", at, "#{called(c, ty)} has no order", help)
  true
end

# `if x < best` or `if x > best`, then x is the best one.
def better(c: Checker, best: Int, x: Int, name: String, at: Span) -> Int
  op = BinOp.Gt
  op = BinOp.Lt if name == "min"
  cond = bin(c, op, x, read(c, best, at), at)
  add_stmt(c, TStmtForm.If(cond, [set_var(c, best, x)], []))
end

# `[a, b].min`: no array is made, and there is always an answer.
def extreme_of(c: Checker, items: Int[], name: String, name_at: Span, args: Arg[], at: Span) -> Int
  values = items.map { |e| value_of(c, e, NONE) }
  for v in values
    if lanes_ty?(ty_of(c, v))
      count?(c, "`#{name}`", 0, args.length, at)
      return lanes_extreme(c, values, ty_of(c, v), name, at)
    end
  end
  ty = shared_ty(c, NONE, values)
  values = coerce_all(c, values, ty)
  return bad(c, at) if ty == WRONG or not count?(c, "`#{name}`", 0, args.length, at)
  return bad(c, at) if _no_order?(c, ty, name, name_at)

  let out: Int[] = []
  reg = reach(c, nowhere(), values)
  held = values.map { |v| hold(c, v, out) }
  best = new_var(c, "", ty, reg, SetBy.Program)
  for i in 0...held.length
    if i == 0
      out.push(set_var(c, best, held[0]))
    else
      out.push(better(c, best, held[i], name, at))
    end
  end
  after(c, out, read(c, best, at))
end

def _extreme(c: Checker, r: Int, of: Int, name: String, name_at: Span, at: Span) -> Int
  return bad(c, at) if of == WRONG or _no_order?(c, of, name, name_at)

  let out: Int[] = []
  r = hold(c, r, out)
  nothing = nil_of(c, of, at)
  v = new_var(c, "", ty_of(c, nothing), reg_of(c, r), SetBy.Loop)
  out.push(set_var(c, v, nothing))
  cond = negation(c, empty_test(c, r, at), at)
  if of == INT or of == FLOAT or of == FLOAT32
    op = Builtin.Max
    op = Builtin.Min if name == "min"
    found = some(c, plain(c, TForm.Builtin(op, [r]), of, at))
    out.push(add_stmt(c, TStmtForm.If(cond, [set_var(c, v, found)], [])))
    return after(c, out, read(c, v, at))
  end
  first = item_at(c, r, int_value(c, 0, at))
  best = new_var(c, "", of, reg_of(c, r), SetBy.Program)
  x = new_var(c, "", of, reg_of(c, r), SetBy.Loop)
  next_ = better(c, best, read(c, x, at), name, at)
  run = [
    set_var(c, best, first),
    add_stmt(c, TStmtForm.ForEach(x, -1, r, [next_])),
    set_var(c, v, some(c, read(c, best, at)))
  ]
  out.push(add_stmt(c, TStmtForm.If(cond, run, [])))
  after(c, out, read(c, v, at))
end

# `includes?`, `index_of` and `count`: a loop that compares.
def _look_for(c: Checker, r: Int, of: Int, name: String, what: Int, at: Span) -> Int
  let out: Int[] = []
  r = hold(c, r, out)
  want = wide_ty(of)
  want = of if want < 0
  value = typed(c, what, want)
  return value if ty_of(c, value) == WRONG

  value = hold(c, value, out)
  x = new_var(c, "", of, reg_of(c, r), SetBy.Loop)
  cond = equal(c, read(c, x, at), value, at)
  index = new_var(c, "", INT, nowhere(), SetBy.Loop)
  start = case name
  when "count" then int_value(c, 0, at)
  when "index_of" then int_value(c, -1, at)
  else bool_value(c, false, at)
  end
  answer = new_var(c, "", ty_of(c, start), nowhere(), SetBy.Program)
  out.push(set_var(c, answer, start))
  let run: Int[] = []
  case name
  when "count"
    more = TForm.Bin(BinOp.Add, read(c, answer, at), int_value(c, 1, at))
    run.push(set_var(c, answer, plain(c, more, INT, at)))
  when "index_of"
    run.push(set_var(c, answer, read(c, index, at)))
    run.push(add_stmt(c, TStmtForm.Break))
  else
    run.push(set_var(c, answer, bool_value(c, true, at)))
    run.push(add_stmt(c, TStmtForm.Break))
  end
  body = [add_stmt(c, TStmtForm.If(cond, run, []))]
  out.push(add_stmt(c, TStmtForm.ForEach(x, index, r, body)))
  after(c, out, read(c, answer, at))
end

# -1 when it is another method.
def _of_number_here(c: Checker, r: Int, name: String, args: Int[], at: Span) -> Int
  ty = ty_of(c, r)
  whole = ty == INT
  if name == "clamp"
    if args.length != 2
      check_all(c, args)
      return wrong_count(c, name, 2, 2, args.length, at)
    end
    let out: Int[] = []
    x = hold(c, r, out)
    low = typed(c, args[0], ty)
    high = typed(c, args[1], ty)
    return bad(c, at) if ty_of(c, low) == WRONG or ty_of(c, high) == WRONG

    low = hold(c, low, out)
    high = hold(c, high, out)
    best = new_var(c, "", ty, nowhere(), SetBy.Program)
    out.push(set_var(c, best, x))
    # What is not a number becomes the lowest one, as in Soli.
    _keep(c, best, low, BinOp.Gt, at, out)
    _keep(c, best, high, BinOp.Lt, at, out)
    return after(c, out, read(c, best, at))
  end
  if args.length > 1 and (name == "round" and not whole or name == "to_s" and whole)
    check_all(c, args)
    return wrong_count(c, name, 0, 1, args.length, at)
  end
  if name == "round" and not whole and args.length == 1
    x = coerce(c, r, FLOAT)
    places = typed(c, args[0], INT)
    v = native(c, "round_to", [x, places, bool_value(c, ty == FLOAT32, at)], at)
    return v if ty != FLOAT32
    return plain(c, TForm.Builtin(Builtin.ToFloat, [v]), FLOAT32, at)
  end
  return native(c, "int_base", [r, typed(c, args[0], INT)], at) if name == "to_s" and whole and args.length == 1

  if name == "chr" and whole
    count?(c, "`chr`", 0, args.length, at)
    return native(c, "int_chr", [r], at)
  end
  -1
end

# Puts `last` in `best`, unless `best` is on the right side of it.
def _keep(c: Checker, best: Int, last: Int, op: BinOp, at: Span, out: Int[])
  inside = bin(c, op, read(c, best, at), last, at)
  out.push(add_stmt(c, TStmtForm.If(negation(c, inside, at), [set_var(c, best, last)], [])))
end

# ---- files, the system and the graphics card --------------------------------

# `File.read(path)`, `System.argv`, `GPU.ready?`.
def system(c: Checker, of: String, name: String, name_at: Span, args: Arg[], at: Span) -> Int
  table = c.natives.filter { |n| n.table == of.upcase }
  for n in table
    next unless n.names.includes?(name)

    no_names(c, args)
    values = args.map { |a| value_of(c, a.value, NONE) }
    done = _system_native(c, n, name, values, at)
    return native(c, "str_lines", [done], at) if name == "lines" and ty_of(c, done) == STR
    return done
  end
  for a in args
    expr(c, a.value, NONE)
  end
  all = table.map { |n| n.names[0] }
  d = mistake("E0204", name_at.start, name_at.stop, "`#{of}` has no method `#{name}`")
  d = helped(d, "it has #{all.join(", ")}")
  near = meant(name, all)
  d = fixed(d, name_at.start, name_at.stop, near, false) unless near.empty?
  c.diags.push(d)
  bad(c, at)
end

def system_call(c: Checker, name: String, args: Int[], at: Span) -> Int
  for n in c.natives
    return _system_native(c, n, name, args, at) if n.table == "CALLS" and n.names.includes?(name)
  end
  bad(c, at)
end

def _system_native(c: Checker, n: Native, name: String, args: Int[], at: Span) -> Int
  most = n.takes.length
  return wrong_count(c, name, n.least, most, args.length, at) if args.length < n.least or args.length > most

  runs = n.name
  if args.length > 1 and ty_of(c, args[1]) == array_ty(c.m.types, BYTE)
    runs = "file_write_bytes" if name == "write"
    runs = "file_append_bytes" if name == "append"
  end
  takes = native_named(c, runs).takes
  let out: Int[] = []
  for i in 0...args.length
    a = args[i]
    a = coerce(c, a, STR) if takes[i] == "s"
    # The command of `System.status`. The bytes of a file are `Byte[]` already.
    a = coerce(c, a, array_ty(c.m.types, STR)) if takes[i] == "a" and name == "status"
    out.push(a)
  end
  native(c, runs, out, at)
end

# `text * 3` and `xs + ys`, or -1.
def library_bin(c: Checker, op: BinOp, l: Int, r: Int, at: Span) -> Int
  a = ty_of(c, l)
  b = ty_of(c, r)
  return native(c, "str_repeat", [l, coerce(c, r, INT)], at) if op == BinOp.Mul and a == STR and whole_ty?(b)
  return native(c, "array_add", [l, r], at) if op == BinOp.Add and a == b and array_ty?(c.m.types, a)

  -1
end

# `int(x)` and `float(x)`: a text has to be a number and nothing else.
def number_of(c: Checker, name: String, x: Int, at: Span) -> Int
  ty = ty_of(c, x)
  return x if ty == WRONG

  whole = name == "int"
  if ty == STR
    return native(c, "str_int", [x], at) if whole
    return native(c, "str_float", [x], at)
  end
  return plain(c, TForm.Builtin(Builtin.FloatToInt, [x]), INT, at) if whole and (ty == FLOAT or ty == FLOAT32)

  if number_ty?(ty)
    to = FLOAT
    to = INT if whole
    return moved(c, coerce(c, x, to), at)
  end
  err(c, "E0202", at_of(c, x), "`#{name}` takes a String or a number, and this is #{called(c, ty)}")
  bad(c, at)
end
