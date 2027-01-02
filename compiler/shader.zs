# The values of a loop for the graphics card, in WGSL: see `card.zs`.
#
# A card computes with `Float32`, whole numbers of 32 bits and `Bool`. An `Int` is
# one of those there. What does not fit, an index past the end or a `throw` only
# raises a flag: the cores then run the loop again from the start, and give the true
# answer or the true error. So the card never has to explain anything.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./gen.zs"
import "./sums.zs"
import "./tiles.zs"
import "./lifted.zs"
import "./strides.zs"
import "./shader_lines.zs"

# An array that the turns use.
struct OnCard
  # Its variable, in the function that has the loop.
  var: Int
  item: Int
  reads: Bool
  writes: Bool
  # How many elements of its own each turn writes, whatever happens. When the turns
  # have all of them, what was in there does not matter.
  whole: Int
  # Its numbers of 8 bits are read by four, those of 16 bits by two, and those of 8
  # bits are written by four.
  fours: Bool
  twos: Bool
  words: Bool
end

def on_card(var: Int, item: Int) -> OnCard
  OnCard.new(var, item, false, false, 0, false, false, false)
end

def used?(a: OnCard) -> Bool
  a.reads or a.writes
end

# A number from outside: a variable, or a field of one.
struct Scalar
  var: Int
  path: Int[]
  ty: Int
end

def scalar_name(x: Scalar) -> String
  name = "v#{x.var}"
  for n in x.path
    name += "_#{n}"
  end
  name
end

# A function as it is written: which it is, the arrays that it is given, or -1 for
# what is not one, and its code.
struct CardFn
  fn_: Int
  arrays: Int[]
  text: String
end

struct Shader
  m: Module
  errors: Diag[]
  scalars: Scalar[]
  arrays: OnCard[]
  structs: Int[]
  struct_texts: String[]
  fns: CardFn[]
  # The additions and products that were checked before their loop.
  sure: Hash<Int, Bool>
  # The places in arrays that were too.
  inside: Hash<Int, Bool>
  # The loops that the cores looked at before the first turn, by what a turn does,
  # and how many turns they may have.
  seen: Hash<Int, Int>
  ahead: Bool
end

# The side of a tile: four by four sums, and what they add, fit in the registers of
# any card.
const TILE = 4

# The smallest number of 32 bits, which WGSL has no literal for.
const LEAST = "i32(-2147483648)"

struct PenNow
  depth: Int
  # How many names it made.
  count: Int
  # How many loops are around, inside the turn.
  loops: Int
  # It is a part of a total.
  total: Bool
  # The lines are written for all the lanes of a tile: the row and the column of the
  # one being written.
  tiled: Bool
  row: Int
  column: Int
  # The turn being written among several at once, or -1, and the elements of 16 bits
  # that all of them read from an even place on.
  run: Int
  twos: Hash<Int, Bool>
  # What stands for some variables, in the checks before a loop.
  once: Hash<String, String>
  # These checks are being written.
  checks: Bool
  # The lines of this block, and how many of them come before this one.
  here: Int[]
  here_end: Int
end

# The code of the loop, or of a function that it calls.
struct Pen
  fn_: Int
  text: Byte[]
  # The arrays among its variables, by their number on the card.
  arrays: Hash<Int, Int>
  # The variables of the loop, from the first to the one before the last: the others
  # come from outside. -1 in a function.
  own: Int
  own_end: Int
  # The variables that the code names.
  used: Hash<String, Int>
  # On what each variable of a tile depends, and the elements that this line has
  # read, by the code that reads them.
  on: Hash<Int, Int>
  loads: Hash<String, String>
  # The totals of a smallest or a largest number.
  firsts: Int[]
  lifted: Lifted
  # The variables that the function sets once, and to what.
  ones: Hash<Int, Int>
  now: PenNow[]
end

def new_pen(m: Module, f: Int, own: Int, own_end: Int, depth: Int) -> Pen
  now = PenNow.new(
    depth: depth,
    count: 0,
    loops: 0,
    total: false,
    tiled: false,
    row: 0,
    column: 0,
    run: -1,
    twos: {},
    once: {},
    checks: false,
    here: [],
    here_end: 0
  )
  Pen.new(
    fn_: f,
    text: [],
    arrays: {},
    own: own,
    own_end: own_end,
    used: {},
    on: {},
    loads: {},
    firsts: [],
    lifted: new_lifted(),
    ones: set_once(m, f),
    now: [now]
  )
end

# Writes a line.
def say(b: Pen, text: String)
  for i in 0...b.now[0].depth
    add(b.text, "  ")
  end
  add(b.text, text)
  b.text.push(10)
end

# A number that no other name of this code has.
def new_count(b: Pen) -> Int
  b.now[0].count += 1
  b.now[0].count
end

# Keeps a value, for what comes after.
def keep_as(b: Pen, value: String) -> String
  name = "t#{new_count(b)}"
  say(b, "let #{name} = #{value};")
  name
end

# A tile reads once what several of its lanes need.
def load_once(b: Pen, read: String) -> String
  return read unless b.now[0].tiled

  known = b.loads.get(read)
  return known if known != nil

  name = keep_as(b, read)
  b.loads[read] = name
  name
end

def forget_loads(b: Pen)
  for read in b.loads.keys
    b.loads.delete(read)
  end
end

# The name of a variable. In a tile, one that depends on the row or on the column has
# a name for each.
def card_var(b: Pen, v: Int) -> String
  name = "v#{v}"
  if b.now[0].tiled
    on = b.on.get(v, 0)
    name += "_r#{b.now[0].row}" if on & ON_ROW != 0
    name += "_c#{b.now[0].column}" if on & ON_COLUMN != 0
  end
  other = b.now[0].once.get(name)
  return other if other != nil

  b.used[name] = v
  name
end

# The lanes of a tile that have a value of their own, given on what it depends: the
# row times `TILE`, and the column.
def _lanes(on: Int) -> Int[]
  let out: Int[] = []
  for r in 0...TILE
    next if r > 0 and on & ON_ROW == 0

    for c in 0...TILE
      out.push(r * TILE + c) if c == 0 or on & ON_COLUMN != 0
    end
  end
  out
end

def lanes_of_var(b: Pen, v: Int) -> Int[]
  return [0] unless b.now[0].tiled

  _lanes(b.on.get(v, 0))
end

def lanes_of_expr(m: Module, b: Pen, e: Int) -> Int[]
  return [0] unless b.now[0].tiled

  _lanes(depends(m, e, b.on))
end

def stand(b: Pen, lane: Int)
  return unless b.now[0].tiled

  b.now[0].row = lane / TILE
  b.now[0].column = lane % TILE
end

# Its variables: each has the same place wherever it is set.
def pen_vars(s: Shader, b: Pen) -> String
  out = ""
  for name in b.used.keys.sort
    out += "  var #{name}: #{card_ty(s, s.m.fns[b.fn_].vars[b.used[name]].ty)};\n"
  end
  out
end

# ---- what a card does not have ----------------------------------------------

def refuse_card(s: Shader, at: Span, message: String, help: String) -> String
  # One mistake is often in several expressions, one inside the other.
  unless s.errors.length >= 10 or s.errors.any? { |d| d.start <= at.stop and at.start <= d.stop }
    s.errors.push(helped(mistake("E0217", at.start, at.stop, message), help))
  end
  "0"
end

def refuse_this(s: Shader, e: Int) -> String
  refuse_card(s, s.m.exprs[e].at, "the graphics card cannot do this", "a turn works on numbers: do the rest after the loop")
end

# The type of a value there.
def card_ty(s: Shader, ty: Int) -> String
  return "f32" if ty == FLOAT32 or ty == FLOAT16
  return "bool" if ty == BOOL

  i = struct_of(s.m.types, ty)
  return "S#{i}" if i >= 0

  "i32"
end

# Says no to what a card does not have, and writes the structs that it needs.
def has_ty?(s: Shader, ty: Int, at: Span) -> Bool
  return true if whole_ty?(ty) or ty == FLOAT32 or ty == FLOAT16 or ty == BOOL or ty == VOID or ty == WRONG

  help = "a turn works on numbers: do the rest after the loop"
  i = struct_of(s.m.types, ty)
  if ty == FLOAT
    help = "it computes on 32 bits: make each number a `Float32` first, as in `i.to_f32 * 0.5`"
  elsif i >= 0
    return true if s.structs.includes?(i)

    good = true
    list = ""
    fields = s.m.structs[i].fields
    for n in 0...fields.length
      next unless good

      good = not array_ty?(s.m.types, fields[n].ty) and has_ty?(s, fields[n].ty, at)
      list += " f#{n}: #{card_ty(s, fields[n].ty)},"
    end
    if good
      s.structs.push(i)
      s.struct_texts.push("struct S#{i} {#{list} }\n")
      return true
    end
    help = "a struct there has numbers and `Bool` only"
  elsif lanes_ty?(ty)
    help = "write the loop with single numbers: the card runs many turns at once"
  elsif array_ty?(s.m.types, ty)
    help = "a turn uses arrays from outside, and makes none"
  end
  refuse_card(s, at, "the graphics card has no `#{ty_name(s.m, ty)}`", help)
  false
end

const NUMBERS_ONLY = "the graphics card has arrays of numbers only"

# ---- arrays -----------------------------------------------------------------

# The number of an array on the card, or -1.
def array_on(s: Shader, b: Pen, e: Int) -> Int
  one = s.m.exprs[e]
  v = var_of(s.m, e)
  if v < 0
    message = "a loop on the graphics card uses its arrays by their names"
    refuse_card(s, one.at, message, "give the array a name before the loop")
    return -1
  end
  return -1 unless array_ty?(s.m.types, one.ty)

  known = b.arrays.get(v)
  return known if known != nil

  if b.own < 0 or v >= b.own and v < b.own_end
    has_ty?(s, one.ty, one.at)
    return -1
  end
  for i in 0...s.arrays.length
    return i if s.arrays[i].var == v
  end
  item = item_ty(s.m.types, one.ty)
  if struct_of(s.m.types, item) >= 0
    refuse_card(s, one.at, NUMBERS_ONLY, "use one array for each field")
    return -1
  end
  return -1 unless has_ty?(s, item, one.at)

  s.arrays.push(on_card(v, item))
  s.arrays.length - 1
end

# The index of an element. A negative literal counts from the end.
def index_on(s: Shader, b: Pen, arr: Int, at: Int) -> String
  a = array_on(s, b, arr)
  n = whole_of(s.m, at) ?? 0
  return "(i32(u.len#{a}) - #{unsigned_size(n)})" if n < 0 and a >= 0

  card_expr(s, b, at)
end

def unsigned_size(n: Int) -> String
  text = n.to_s
  text.delete_prefix("-")
end

# `xs[i]`
def element_on(s: Shader, b: Pen, arr: Int, i: String, sure: Bool) -> String
  a = array_on(s, b, arr)
  return "0" if a < 0

  s.arrays[a].reads = true
  return load_once(b, "at#{a}(#{i})") if sure

  load_once(b, "get#{a}(#{i})")
end

# ---- values from outside ----------------------------------------------------

# The variable from outside that this reads, then the fields, or nothing.
def _from_outside(m: Module, b: Pen, e: Int) -> Int[]
  match m.exprs[e].form
    TForm.Var(v) => begin
      return [] if b.own < 0 or v >= b.own and v < b.own_end

      [v]
    end
    TForm.Field(x, n) => begin
      path = _from_outside(m, b, x)
      return [] if path.empty?

      path + [n]
    end
    _ => [],
  end
end

# A value from outside. The numbers of a struct come one by one.
def _given(s: Shader, var: Int, path: Int[], ty: Int) -> String
  i = struct_of(s.m.types, ty)
  if i >= 0
    let list: String[] = []
    fields = s.m.structs[i].fields
    for n in 0...fields.length
      list.push(_given(s, var, path + [n], fields[n].ty))
    end
    return "S#{i}(#{list.join(", ")})"
  end
  x = Scalar.new(var, path, ty)
  name = "u." + scalar_name(x)
  s.scalars.push(x) unless s.scalars.any? { |y| y.var == var and y.ty == ty and y.path == path }
  return "(#{name} != 0)" if ty == BOOL

  name
end

# ---- expressions ------------------------------------------------------------

# A whole number that needs no check, as a sum of products of variables.
def _sum_of(s: Shader, b: Pen, e: Int) -> Product[]?
  one = s.m.exprs[e]
  return nil if one.ty != INT

  from = _from_outside(s.m, b, e)
  return name_sum(b.lifted, -1, _given(s, from[0], from.slice(1), INT)) unless from.empty?

  match one.form
    TForm.Int(n) => begin
      return nil if n < -0x80000000 or n > 0x7fffffff

      number_sum(n)
    end
    TForm.Var(v) => name_sum(b.lifted, v, card_var(b, v)),
    TForm.Bin(op, l, r) => begin
      return nil if op != BinOp.Add and op != BinOp.Sub and op != BinOp.Mul

      x = _sum_of(s, b, l)
      return nil if x == nil

      y = _sum_of(s, b, r)
      return nil if y == nil
      return times_sum(x, y) if op == BinOp.Mul
      return plus_sum(x, y, 1) if op == BinOp.Add

      plus_sum(x, y, -1)
    end
    _ => nil,
  end
end

# The values of some expressions, computed in this order.
def card_list(s: Shader, b: Pen, all: Int[]) -> String[]
  let out: String[] = []
  for e in all
    before = b.text.length
    value = card_expr(s, b, e)
    if b.text.length > before and not b.now[0].tiled
      # It has statements: what comes before them is computed before.
      after = cut(b.text, before)
      for i in 0...out.length
        out[i] = keep_as(b, out[i])
      end
      add(b.text, after)
    end
    out.push(value)
  end
  out
end

def card_expr(s: Shader, b: Pen, e: Int) -> String
  m = s.m
  one = m.exprs[e]
  return "0" if not array_ty?(m.types, one.ty) and not has_ty?(s, one.ty, one.at)

  from = _from_outside(m, b, e)
  return _given(s, from[0], from.slice(1), one.ty) unless from.empty?

  match one.form
    TForm.Int(n) => begin
      return LEAST if n == -0x80000000
      if n < -0x80000000 or n > 0x7fffffff
        return refuse_card(s, one.at, "this number does not fit in 32 bits", "the graphics card has no larger `Int`")
      end

      n.to_s
    end
    TForm.Float(x) => _float_text(x.to_f32),
    TForm.Bool(x) => of_two(x, "true", "false"),
    TForm.Var(v) => card_var(b, v),
    TForm.Bin(op, l, r) => _bin_expr(s, b, e, op, l, r),
    TForm.And(l, r) => _both(s, b, l, r, true),
    TForm.Or(l, r) => _both(s, b, l, r, false),
    TForm.Not(x) => "(!#{card_expr(s, b, x)})",
    TForm.Neg(x) => begin
      v = card_expr(s, b, x)
      return "sub(0, #{v})" if m.exprs[x].ty == INT and not s.sure.has_key(e)

      "(-#{v})"
    end
    TForm.Index(arr, at) => begin
      return refuse_this(s, e) unless array_ty?(m.types, m.exprs[arr].ty)

      i = index_on(s, b, arr, at)
      turn = b.now[0].run
      if turn >= 0 and b.now[0].twos.has_key(e)
        a = array_on(s, b, arr)
        if a >= 0
          s.arrays[a].reads = true
          return load_once(b, "two#{a}((#{i}) - #{turn}, #{turn}u)")
        end
      end
      element_on(s, b, arr, i, s.inside.has_key(e))
    end
    TForm.Field(x, n) => "#{card_expr(s, b, x)}.f#{n}",
    TForm.Struct(given) => begin
      v = card_list(s, b, given.map { |f| f.value })
      let list: String[] = []
      for n in given.map { |f| f.field }.sort
        for i in 0...given.length
          list.push(v[i]) if given[i].field == n
        end
      end
      "#{card_ty(s, one.ty)}(#{list.join(", ")})"
    end
    TForm.With(x, given) => begin
      v = card_list(s, b, [x] + given.map { |f| f.value })
      name = "t#{new_count(b)}"
      say(b, "var #{name} = #{v[0]};")
      for i in 0...given.length
        say(b, "#{name}.f#{given[i].field} = #{v[i + 1]};")
      end
      name
    end
    TForm.Do(first, value) => begin
      card_lines(s, b, first)
      return "" if m.exprs[value].form == TForm.Nothing

      card_expr(s, b, value)
    end
    TForm.Call(g, args) => _call_on(s, b, g, args, one.at),
    TForm.Builtin(op, args) => _builtin_on(s, b, op, args, e),
    TForm.Nothing => "",
    TForm.Error => "",
    TForm.Array(_) => _no_array(s, one),
    TForm.ArrayFill(_, _) => _no_array(s, one),
    TForm.ArrayRoom(_) => _no_array(s, one),
    _ => refuse_this(s, e),
  end
end

def _no_array(s: Shader, one: TExpr) -> String
  has_ty?(s, one.ty, one.at)
  "0"
end

# A number with a point as WGSL writes it.
def _float_text(x: Float32) -> String
  wide = x.to_f
  # It has no literal for these.
  return "bitcast<f32>(2143289344u + u.turns * 0u)" if wide.nan?
  return "bitcast<f32>(#{of_two(wide > 0.0, "2139095040", "4286578688")}u + u.turns * 0u)" if wide.infinite?

  rust_float(x) + "f"
end

# The shortest text that gives this number back, always with a point or a power.
def rust_float(x: Float32) -> String
  text = x.to_s
  size = x.abs
  if size == 0.0.to_f32 or size >= 0.0001.to_f32 and size < 1.0e16.to_f32
    return text if text.includes?(".")

    return text + ".0"
  end
  sign = of_two(text.starts_with?("-"), "-", "")
  text = text.delete_prefix("-")
  point = text.index_of(".")
  point = text.bytesize if point < 0
  digits = text.replace(".", "")
  zeros = 0
  while digits.byte(zeros) == 48
    zeros += 1
  end
  digits = digits.byteslice(zeros, digits.bytesize - zeros)
  while digits.ends_with?("0")
    digits = digits.delete_suffix("0")
  end
  digits = digits.byteslice(0, 1) + "." + digits.byteslice(1, digits.bytesize - 1) if digits.bytesize > 1
  "#{sign}#{digits}e#{point - zeros - 1}"
end

def _bin_expr(s: Shader, b: Pen, e: Int, op: BinOp, l: Int, r: Int) -> String
  sure = s.sure.has_key(e)
  if sure and not b.now[0].checks and not b.lifted.loops.empty?
    sum = _sum_of(s, b, e)
    return write_sum(b.lifted, sum) if sum != nil
  end
  v = card_list(s, b, [l, r])
  by = whole_of(s.m, r)
  simple = sure
  if (op == BinOp.Div or op == BinOp.Rem) and by != nil
    simple = by != 0 and by != -1
  elsif not simple
    most = most_from_types(s.m, e)
    simple = most >= 0 and most <= 0x7fffffff
  end
  _bin_text(op, simple or s.m.exprs[l].ty != INT, v[0], v[1])
end

# `simple` when the result always fits.
def _bin_text(op: BinOp, simple: Bool, a: String, b: String) -> String
  sign = ""
  call = ""
  match op
    BinOp.Add => begin
      sign = "+"
      call = "add"
    end
    BinOp.Sub => begin
      sign = "-"
      call = "sub"
    end
    BinOp.Mul => begin
      sign = "*"
      call = "mul"
    end
    BinOp.Div => begin
      sign = "/"
      call = "div"
    end
    BinOp.Rem => begin
      sign = "%"
      call = "rem"
    end
    BinOp.Shl => begin
      call = "shl"
    end
    BinOp.Shr => begin
      call = "shr"
    end
    BinOp.BitAnd => begin
      sign = "&"
    end
    BinOp.BitOr => begin
      sign = "|"
    end
    BinOp.BitXor => begin
      sign = "^"
    end
    BinOp.Eq => begin
      sign = "=="
    end
    BinOp.Ne => begin
      sign = "!="
    end
    BinOp.Lt => begin
      sign = "<"
    end
    BinOp.Le => begin
      sign = "<="
    end
    BinOp.Gt => begin
      sign = ">"
    end
    BinOp.Ge => begin
      sign = ">="
    end
  end
  return "(#{a} #{sign} #{b})" if sign != "" and simple or call == ""

  "#{call}(#{a}, #{b})"
end

# `and` and `or`
def _both(s: Shader, b: Pen, l: Int, r: Int, and_: Bool) -> String
  first = card_expr(s, b, l)
  before = b.text.length
  b.now[0].depth += 1
  second = card_expr(s, b, r)
  b.now[0].depth -= 1
  return "(#{first} #{of_two(and_, "&&", "||")} #{second})" if b.text.length == before

  # The second one has statements, for when it counts.
  inside = cut(b.text, before)
  name = "t#{new_count(b)}"
  say(b, "var #{name} = #{first};")
  say(b, "if (#{of_two(and_, "", "!")}#{name}) {")
  add(b.text, inside)
  say(b, "  #{name} = #{second};")
  say(b, "}")
  name
end

# ---- calls ------------------------------------------------------------------

def _call_on(s: Shader, b: Pen, g: Int, args: Int[], at: Span) -> String
  m = s.m
  f = m.fns[g]
  if f.recursive
    message = "the graphics card cannot run `#{f.name}`, which calls itself"
    return refuse_card(s, at, message, "write it with a loop")
  end
  shares = false
  walk(m, f.body) do |n|
    match n
      Node.Parallel(_) => begin
        shares = true
      end
      _ => begin
      end
    end
  end
  if shares
    message = "`#{f.name}` shares a loop between cores, and a turn on the graphics card runs in order"
    return refuse_card(s, at, message, "give it a plain `for`")
  end
  let arrays: Int[] = []
  let plain_: Int[] = []
  for a in args
    if array_ty?(m.types, m.exprs[a].ty)
      n = array_on(s, b, a)
      return "0" if n < 0

      arrays.push(n)
    else
      arrays.push(-1)
      plain_.push(a)
    end
  end
  v = card_list(s, b, plain_)
  k = -1
  for i in 0...s.fns.length
    k = i if s.fns[i].fn_ == g and s.fns[i].arrays == arrays
  end
  k = _write_fn(s, g, arrays, at) if k < 0
  return "0" if k < 0

  "f#{k}(#{v.join(", ")})"
end

# Writes a function for these arrays, and gives its number, or -1.
def _write_fn(s: Shader, g: Int, arrays: Int[], at: Span) -> Int
  f = s.m.fns[g]
  inner = new_pen(s.m, g, -1, -1, 1)
  for i in 0...arrays.length
    inner.arrays[i] = arrays[i] if arrays[i] >= 0
  end
  let head: String[] = []
  for i in 0...f.params.length
    ty = f.params[i].ty
    next if array_ty?(s.m.types, ty)
    return -1 unless has_ty?(s, ty, at)

    head.push("p#{i}: #{card_ty(s, ty)}")
    say(inner, "v#{i} = p#{i};")
    card_var(inner, i)
  end
  before = s.errors.length
  card_lines(s, inner, f.body)
  if s.errors.length > before
    # The error is far from the loop.
    for i in before...s.errors.length
      s.errors[i].message += ", and a `gpu for` calls `#{f.name}`"
    end
    return -1
  end
  back = ""
  if f.ret != VOID
    back = " -> #{card_ty(s, f.ret)}"
    ended = false
    unless f.body.empty?
      match s.m.stmts[f.body[-1]]
        TStmtForm.Return(_) => begin
          ended = true
        end
        _ => begin
        end
      end
    end
    say(inner, "return #{card_ty(s, f.ret)}();") unless ended
  end
  # Those that it calls came before it.
  text = "fn f#{s.fns.length}(#{head.join(", ")})#{back} {\n#{pen_vars(s, inner)}#{inner.text.to_s}}\n"
  s.fns.push(CardFn.new(g, arrays, text))
  s.fns.length - 1
end

# The smallest or the largest of a list makes no array there.
def _best_on(s: Shader, b: Pen, items: Int[], sign: String) -> String
  v = card_list(s, b, items)
  best = v[0]
  for i in 1...v.length
    a = keep_as(b, best)
    x = keep_as(b, v[i])
    best = "select(#{a}, #{x}, #{x} #{sign} #{a})"
  end
  best
end

def _builtin_on(s: Shader, b: Pen, op: Builtin, args: Int[], e: Int) -> String
  m = s.m
  if op == Builtin.ArrayLen
    a = array_on(s, b, args[0])
    return "0" if a < 0

    return "i32(u.len#{a})"
  end
  if op == Builtin.Min or op == Builtin.Max
    match m.exprs[args[0]].form
      TForm.Array(items) => return _best_on(s, b, items, of_two(op == Builtin.Min, "<", ">")),
      _ => begin
      end
    end
  end
  return "fail()" if op == Builtin.Panic

  if op == Builtin.Assert
    x = card_expr(s, b, args[0])
    say(b, "if (!#{x}) { fail(); }")
    return ""
  end
  name = ""
  known = match op
    Builtin.Sqrt => true,
    Builtin.Abs => true,
    Builtin.Floor => true,
    Builtin.Ceil => true,
    Builtin.Round => true,
    Builtin.IntToFloat => true,
    Builtin.FloatToInt => true,
    Builtin.ToFloat => true,
    Builtin.Widen => true,
    Builtin.Narrow => true,
    Builtin.Power => true,
    Builtin.Math(n) => begin
      name = n
      true
    end
    _ => false,
  end
  return refuse_this(s, e) unless known

  v = card_list(s, b, args)
  return _maths_on(s, e, name, v) if name != ""

  # From a number that is never large, the whole one always has room.
  size = between_of(m, args[0], {})
  ty = m.exprs[e].ty
  small = size != nil and size.low >= -1073741824.0 and size.high <= 1073741824.0
  match op
    Builtin.Floor => begin
      return "i32(floor(#{v[0]}))" if small

      "whole(floor(#{v[0]}))"
    end
    Builtin.Ceil => begin
      return "i32(ceil(#{v[0]}))" if small

      "whole(ceil(#{v[0]}))"
    end
    Builtin.Round => begin
      return "near(#{v[0]})" if small

      "nearest(#{v[0]})"
    end
    Builtin.FloatToInt => begin
      return "i32(#{v[0]})" if small

      "whole(#{v[0]})"
    end
    Builtin.Sqrt => "sqrt(#{v[0]})",
    Builtin.Abs => begin
      return "size(#{v[0]})" if whole_ty?(m.exprs[args[0]].ty)

      "abs(#{v[0]})"
    end
    Builtin.IntToFloat => "f32(#{v[0]})",
    Builtin.ToFloat => begin
      return "quantizeToF16(#{v[0]})" if ty == FLOAT16

      v[0]
    end
    Builtin.Narrow => begin
      return "(#{v[0]} & 255)" if ty == BYTE
      return v[0] if not ends_ty?(ty) or ty == INT32

      low = low_of(ty)
      high = high_of(ty)
      return v[0] if size != nil and size.low >= low.to_f and size.high <= high.to_f

      "within(#{v[0]}, #{low}, #{high})"
    end
    Builtin.Power => begin
      n = whole_of(m, args[1]) ?? 0
      if n < 1 or n > 31
        return refuse_card(s, m.exprs[e].at, "the graphics card cannot do this", "multiply in a loop")
      end

      x = keep_as(b, v[0])
      all = x
      for i in 1...n
        all = "mul(#{all}, #{x})"
      end
      all
    end
    _ => v[0],
  end
end

def _maths_on(s: Shader, e: Int, name: String, v: String[]) -> String
  case name
  when "sin", "cos", "tan", "asin", "acos", "atan", "sinh", "cosh", "tanh", "exp", "log", "log2"
    "#{name}(#{v[0]})"
  when "log10" then "(log(#{v[0]}) * 0.4342945)"
  when "atan2" then "atan2(#{v[0]}, #{v[1]})"
  when "hypot" then "length(vec2f(#{v[0]}, #{v[1]}))"
  when "pow" then "power(#{v[0]}, #{v[1]})"
  else refuse_card(s, s.m.exprs[e].at, "the graphics card has no `#{name}`", "compute it from `exp` and `log`")
  end
end
