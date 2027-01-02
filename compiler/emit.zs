# The code of an expression. Each function here writes the instructions, and gives
# the name of the register with the value, or the value itself when it is known.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./bits.zs"
import "./llvm.zs"
import "./gen.zs"
import "./sums.zs"
import "./bounds.zs"
import "./turns.zs"
import "./choice.zs"
import "./lines.zs"
import "./calls.zs"
import "./builtins.zs"
import "./held.zs"
import "./calls_card.zs"

# Fields of `%hash`, which starts like `%arr`.
const LIVE = 6
const ADDED = 7

def value(g: Gen, e: Int) -> String
  before = g.now[0].here
  mark(g, g.m.exprs[e].at.start)
  v = _value(g, e)
  g.now[0].here = before
  v
end

# ---- arrays -----------------------------------------------------------------

# A field of an array: its elements, its length, its room, or its arena.
def header(g: Gen, a: String, field: Int) -> String
  p = tmp(g, "getelementptr %arr, ptr #{a}, i32 0, i32 #{field}")
  return tmp(g, "load ptr, ptr #{p}#{HDR}") if field == 0 or field == 3

  tmp(g, "load i64, ptr #{p}#{HDR}, !range !17")
end

def item_ptr(g: Gen, a: String, i: String, t: Int) -> String
  data = header(g, a, 0)
  tmp(g, "getelementptr inbounds #{mem(g, t)}, ptr #{data}, i64 #{i}")
end

# The address of an element, with its bounds checked. A negative literal counts
# from the end.
def checked_item(g: Gen, a: String, at: Int, i: String, t: Int) -> String
  return item_ptr(g, a, i, t) if right?(g, at)

  len = header(g, a, 1)
  place = i
  n = whole_of(g.m, at) ?? 0
  place = tmp(g, "add i64 #{len}, #{n}") if n < 0
  ok = tmp(g, "icmp ult i64 #{place}, #{len}")
  guard(g, ok, "@zs_fail_index(i64 #{i}, i64 #{len}, #{place_of_error(g, g.m.exprs[at].at)})")
  item_ptr(g, a, place, t)
end

def new_array(g: Gen, n: String, t: Int, e: Int) -> String
  tmp(g, "call ptr @zs_array_new(ptr #{arena_now(g)}, i64 #{n}, i64 #{size_text(g, t)}, #{error_at(g, e)})")
end

# The place of an expression, for an error in it.
def error_at(g: Gen, e: Int) -> String
  place_of_error(g, g.m.exprs[e].at)
end

def set_length(g: Gen, a: String, len: String, by: Int)
  n = tmp(g, "add i64 #{len}, #{by}")
  p = tmp(g, "getelementptr %arr, ptr #{a}, i32 0, i32 1")
  put(g, "store i64 #{n}, ptr #{p}#{HDR}")
end

# ---- hashes -----------------------------------------------------------------

# One pair: its hash, or 0 once it is deleted, the key and the value.
def pair_text(g: Gen, hash: Int) -> String
  "{ i64, #{mem(g, key_ty(g.m.types, hash))}, #{mem(g, value_ty(g.m.types, hash))} }"
end

def pair_size(g: Gen, hash: Int) -> String
  "ptrtoint (ptr getelementptr (#{pair_text(g, hash)}, ptr null, i64 1) to i64)"
end

def pair_field(g: Gen, hash: Int, pair: String, field: Int) -> String
  tmp(g, "getelementptr #{pair_text(g, hash)}, ptr #{pair}, i32 0, i32 #{field}")
end

def counter(g: Gen, h: String, field: Int) -> String
  p = tmp(g, "getelementptr %hash, ptr #{h}, i32 0, i32 #{field}")
  tmp(g, "load i64, ptr #{p}#{HDR}")
end

def _text_keys?(g: Gen, hash: Int) -> Bool
  key_ty(g.m.types, hash) == STR
end

# A key as the runtime takes it, and the end of the name of its functions.
def _key(g: Gen, hash: Int, key: String) -> String
  return "ptr #{spill(g, key)}" if _text_keys?(g, hash)

  "i64 #{key}"
end

def _key_kind(g: Gen, hash: Int) -> String
  of_two(_text_keys?(g, hash), "str", "int")
end

# The pair of a key, or null.
def find_pair(g: Gen, h: String, hash: Int, key: String) -> String
  one = _key(g, hash, key)
  tmp(g, "call ptr @zs_hash_find_#{_key_kind(g, hash)}(ptr #{h}, #{one}, i64 #{pair_size(g, hash)})")
end

# Where the value of a key goes, with the key added if it is new.
def _add_key(g: Gen, h: String, hash: Int, key: String, from: Int) -> String
  ty = type_of(g, hash)
  one = _key(g, ty, key)
  copies = ""
  copies = ", i1 zeroext #{not outlives?(g, from, hash)}" if _text_keys?(g, ty)
  pair = tmp(g, "call ptr @zs_hash_add_#{_key_kind(g, ty)}(ptr #{h}, #{one}, i64 #{pair_size(g, ty)}#{copies})")
  pair_field(g, ty, pair, 2)
end

# The same, when the pair was looked for already.
def add_or_find(g: Gen, looked: Looked, h: String, hash: Int, key: String, from: Int) -> String
  return _add_key(g, h, hash, key, from) if looked.hash < 0

  there = label(g, "there")
  new = label(g, "new")
  stop = label(g, "end")
  where = slot(g, "ptr")
  found = tmp(g, "icmp ne ptr #{g.names[looked.entry]}, null")
  branch(g, found, there, new)
  open_label(g, there)
  p = pair_field(g, type_of(g, hash), g.names[looked.entry], 2)
  put(g, "store ptr #{p}, ptr #{where}")
  jump(g, stop)
  open_label(g, new)
  p = _add_key(g, h, hash, key, from)
  put(g, "store ptr #{p}, ptr #{where}")
  jump(g, stop)
  open_label(g, stop)
  tmp(g, "load ptr, ptr #{where}")
end

# The pair of a key, or null, which may be known.
def look_pair(g: Gen, h: String, hash: Int, key: String, from: Int) -> String
  l = g.looked[0]
  return g.names[l.entry] if l.hash >= 0 and alike?(g.m, l.hash, hash) and alike?(g.m, l.key, from)

  find_pair(g, h, type_of(g, hash), key)
end

# The value of a key that has to be there.
def value_at_key(g: Gen, h: String, hash: Int, key: String, from: Int) -> String
  ty = type_of(g, hash)
  pair = look_pair(g, h, hash, key, from)
  ok = tmp(g, "icmp ne ptr #{pair}, null")
  one = _key(g, ty, key)
  guard(g, ok, "@zs_fail_key_#{_key_kind(g, ty)}(#{one}, #{error_at(g, from)})")
  pair_field(g, ty, pair, 2)
end

# The same text in another arena.
def copy_text(g: Gen, v: String, arena_: String) -> String
  p = spill(g, v)
  out = slot(g, "%str")
  put(g, "call void @zs_concat(ptr #{out}, ptr #{arena_}, ptr #{p}, i64 1)")
  tmp(g, "load %str, ptr #{out}")
end

# Does a value live at least as long as the array or hash it goes into?
def outlives?(g: Gen, v: Int, home: Int) -> Bool
  g.m.exprs[v].reg.hi <= g.m.exprs[home].reg.lo
end

# ---- addresses --------------------------------------------------------------

# Where a value is. `heap`: in an array or a hash, and not in a variable.
struct Address
  at: String
  heap: Bool
end

# The address of a value that already has one, to read a field without loading the
# whole struct.
def address(g: Gen, e: Int) -> Address?
  match form(g, e)
    TForm.Var(v) => Address.new(where_is(g, v), false),
    TForm.Index(a, i) => begin
      x = value(g, a)
      k = value(g, i)
      t = item_ty(g.m.types, type_of(g, a))
      return Address.new(value_at_key(g, x, a, k, i), true) if t < 0

      Address.new(checked_item(g, x, i, k, t), true)
    end
    TForm.Field(of, i) => begin
      p = address(g, of)
      return nil if p == nil

      Address.new(field_ptr(g, type_of(g, of), p.at, [i]).at, p.heap)
    end
    _ => nil,
  end
end

def _read_address(g: Gen, e: Int, p: Address) -> String
  ty = type_of(g, e)
  read_mem(g, ty, p.at, of_two(p.heap, tag(ty), ""))
end

# ---- expressions ------------------------------------------------------------

# A name for a constant of this function.
def _constant(g: Gen) -> String
  g.now[0].strings += 1
  "@\"s.#{now_fn(g).symbol}.#{g.now[0].strings}\""
end

def _value(g: Gen, e: Int) -> String
  m = g.m
  ty = type_of(g, e)
  match form(g, e)
    TForm.Int(n) => n.to_s,
    # LLVM writes a float as the double of the same value.
    TForm.Float(x) => begin
      return half_bits(x).to_s if ty == FLOAT16
      return hex64(float_bits(x.to_f32.to_f)) if ty == FLOAT32

      hex64(float_bits(x))
    end
    TForm.Bool(yes) => yes.to_s,
    TForm.Str(text) => begin
      name = _constant(g)
      add(g.globals, "#{name} = private unnamed_addr constant [#{text.bytesize} x i8] #{quoted_bytes(text, false)}\n")
      "{ ptr #{name}, i64 #{text.bytesize} }"
    end
    TForm.Var(v) => begin
      x = read_mem(g, ty, where_is(g, v), "")
      most = g.sure.narrow.get(v, -1)
      if most >= 0
        fits = tmp(g, "icmp ule i64 #{x}, #{most}")
        put(g, "call void @llvm.assume(i1 #{fits})")
      end
      x
    end
    TForm.Index(_, _) => begin
      p = address(g, e)
      return "undef" if p == nil

      _read_address(g, e, p)
    end
    TForm.Field(of, i) => begin
      p = address(g, e)
      return _read_address(g, e, p) if p != nil

      v = value(g, of)
      x = tmp(g, "extractvalue #{reg(g, type_of(g, of))} #{v}, #{i}")
      loaded(g, ty, x)
    end
    TForm.Concat(parts) => _concat(g, parts),
    TForm.Bin(op, l, r) => begin
      if fits?(g, e)
        a = value(g, l)
        b = value(g, r)
        return tmp(g, "#{plain_op(op)} nsw i64 #{a}, #{b}")
      end
      turned = nil_rotation()
      turned = _rotation(m, l, r) if op == BinOp.BitAnd and g.opts.fast
      return _rotate(g, turned, l) if turned.of >= 0

      _bin(g, op, l, r, e)
    end
    TForm.And(l, r) => _short(g, e, l, r, true),
    TForm.Or(l, r) => _short(g, e, l, r, false),
    TForm.Not(x) => begin
      v = value(g, x)
      tmp(g, "xor i1 #{v}, true")
    end
    TForm.Neg(x) => begin
      v = value(g, x)
      return tmp(g, "fneg #{reg(g, type_of(g, x))} #{v}") if type_of(g, x) != INT

      arith(g, "sub", "0", v, e)
    end
    TForm.Call(f, args) => _call(g, f, args),
    TForm.Array(items) => _array(g, e, items),
    TForm.Hash(pairs) => _hash(g, e, pairs),
    TForm.ArrayFill(n, v) => _fill(g, e, n, v),
    TForm.Struct(fields) => begin
      vals = fields.map { |f| value(g, f.value) }
      _insert(g, of_two(opt?(m.types, ty), "zeroinitializer", "undef"), ty, fields, vals)
    end
    TForm.With(of, fields) => begin
      first = value(g, of)
      vals = fields.map { |f| value(g, f.value) }
      _insert(g, first, ty, fields, vals)
    end
    TForm.ArrayRoom(n) => begin
      count = value(g, n)
      new_array(g, count, item_ty(m.types, ty), e)
    end
    TForm.Do(first, v) => begin
      write_lines(g, first)
      value(g, v)
    end
    TForm.Block(b) => block_value(g, b, m.exprs[e].at),
    TForm.CallBlock(f, args) => _call_block(g, f, args, ty),
    TForm.Builtin(op, args) => builtin(g, op, args, e),
    TForm.Nothing => "",
    TForm.Error => "undef",
  end
end

def _concat(g: Gen, parts: Int[]) -> String
  vals = parts.map { |p| value(g, p) }
  list = slot(g, "[#{vals.length} x %str]")
  for i in 0...vals.length
    p = tmp(g, "getelementptr %str, ptr #{list}, i64 #{i}")
    put(g, "store %str #{vals[i]}, ptr #{p}")
  end
  out = slot(g, "%str")
  put(g, "call void @zs_concat(ptr #{out}, ptr #{arena_now(g)}, ptr #{list}, i64 #{vals.length})")
  tmp(g, "load %str, ptr #{out}")
end

# Writes a call, and gives its value if it has one.
def _called(g: Gen, ret: Int, call: String) -> String
  return tmp(g, call) if ret != VOID

  put(g, call)
  ""
end

def _call(g: Gen, id: Int, args: Int[]) -> String
  f = g.m.fns[id]
  let list: String[] = []
  if f.kind == FnKind.Extern
    for a in args
      v = value(g, a)
      list.push("#{reg(g, type_of(g, a))}#{extended(type_of(g, a))} #{v}")
    end
    return _called(g, f.ret, "call #{reg(g, f.ret)} @#{f.name}(#{list.join(", ")})")
  end
  list.push("ptr #{arena_now(g)}")
  for a in args
    v = value(g, a)
    list.push("#{reg(g, type_of(g, a))} #{v}")
  end
  v = _called(g, f.ret, "call fastcc #{reg(g, f.ret)} @\"z.#{f.symbol}\"(#{list.join(", ")})")
  return v unless g.held.there

  if g.held.comes[id]
    settle(g)
    settle_value(g, v, f.ret)
  end
  gives = args.any? { |a| block_form?(g.m, a) }
  after_block(g) if args.any? { |a| fn_ty?(g.m.types, type_of(g, a)) and not block_form?(g.m, a) }
  touch(g, any_array()) if gives and g.now[0].asks == ASKS_AFTER_BLOCKS
  v
end

def _call_block(g: Gen, f: Int, args: Int[], ret: Int) -> String
  block = value(g, f)
  let list: String[] = []
  for a in args
    v = value(g, a)
    list.push(", #{reg(g, type_of(g, a))} #{v}")
  end
  code = tmp(g, "extractvalue %fn #{block}, 0")
  env = tmp(g, "extractvalue %fn #{block}, 1")
  v = _called(g, ret, "call fastcc #{reg(g, ret)} #{code}(ptr #{env}#{list.join("")})")
  after_block(g)
  v
end

def _array(g: Gen, e: Int, items: Int[]) -> String
  t = item_ty(g.m.types, type_of(g, e))
  # A long table of constants is copied in one go. Written one by one, LLVM needs
  # a time that grows with the cube of its length.
  if items.length >= 16 and items.all? { |x| _constant?(g.m, x) }
    vals = items.map { |x| _in_table(g, x) }
    list = "[#{vals.length} x #{mem(g, t)}]"
    name = _constant(g)
    add(g.globals, "#{name} = private unnamed_addr constant #{list} [#{vals.join(", ")}]\n")
    a = new_array(g, vals.length.to_s, t, e)
    data = header(g, a, 0)
    size = "ptrtoint (ptr getelementptr (#{list}, ptr null, i64 1) to i64)"
    put(g, "call void @llvm.memcpy.p0.p0.i64(ptr #{data}, ptr #{name}, i64 #{size}, i1 false)")
    return a
  end
  vals = items.map { |x| value(g, x) }
  a = new_array(g, vals.length.to_s, t, e)
  return a if vals.empty?

  data = header(g, a, 0)
  for i in 0...vals.length
    p = tmp(g, "getelementptr inbounds #{mem(g, t)}, ptr #{data}, i64 #{i}")
    write_mem(g, t, vals[i], p, tag(t))
  end
  a
end

# Is this value known before the program runs?
def _constant?(m: Module, e: Int) -> Bool
  match m.exprs[e].form
    TForm.Int(_) => true,
    TForm.Float(_) => true,
    TForm.Bool(_) => true,
    TForm.Str(_) => true,
    TForm.Struct(fields) => fields.all? { |f| _constant?(m, f.value) },
    _ => false,
  end
end

# A constant with its type, as memory holds it.
def _in_table(g: Gen, e: Int) -> String
  ty = type_of(g, e)
  text = ""
  match form(g, e)
    TForm.Bool(yes) => begin
      text = of_two(yes, "1", "0")
    end
    TForm.Struct(fields) => begin
      let types: Int[] = []
      s = struct_of(g.m.types, ty)
      if s >= 0
        types = g.m.structs[s].fields.map { |f| f.ty }
      elsif opt?(g.m.types, ty)
        types = [BOOL, inner_ty(g.m.types, ty)]
      end
      # Nil has no value, and a variant of an enum has only its own.
      let vals: String[] = []
      for i in 0...types.length
        one = "#{mem(g, types[i])} zeroinitializer"
        f = fields.find { |x| x.field == i }
        one = _in_table(g, f.value) if f != nil
        vals.push(one)
      end
      text = "{ #{vals.join(", ")} }"
    end
    _ => begin
      text = _value(g, e)
    end
  end
  "#{mem(g, ty)} #{text}"
end

def _hash(g: Gen, e: Int, pairs: Int[]) -> String
  t = value_ty(g.m.types, type_of(g, e))
  h = tmp(g, "call ptr @zs_hash_new(ptr #{arena_now(g)})")
  i = 0
  while i < pairs.length
    k = value(g, pairs[i])
    v = value(g, pairs[i + 1])
    p = _add_key(g, h, e, k, pairs[i])
    write_mem(g, t, v, p, tag(t))
    i += 2
  end
  h
end

def _fill(g: Gen, e: Int, size: Int, item: Int) -> String
  t = item_ty(g.m.types, type_of(g, e))
  n = value(g, size)
  v = value(g, item)
  a = new_array(g, n, t, e)
  data = header(g, a, 0)
  i = slot(g, "i64")
  start = label(g, "fill")
  run_ = label(g, "do")
  stop = label(g, "end")
  put(g, "store i64 0, ptr #{i}")
  jump(g, start)
  open_label(g, start)
  k = tmp(g, "load i64, ptr #{i}")
  c = tmp(g, "icmp slt i64 #{k}, #{n}")
  branch(g, c, run_, stop)
  open_label(g, run_)
  p = tmp(g, "getelementptr inbounds #{mem(g, t)}, ptr #{data}, i64 #{k}")
  write_mem(g, t, v, p, tag(t))
  k = tmp(g, "add nuw nsw i64 #{k}, 1")
  put(g, "store i64 #{k}, ptr #{i}")
  jump(g, start)
  open_label(g, stop)
  a
end

def _insert(g: Gen, first: String, ty: Int, fields: Filled[], vals: String[]) -> String
  out = first
  for i in 0...fields.length
    t = type_of(g, fields[i].value)
    v = stored(g, t, vals[i])
    out = tmp(g, "insertvalue #{reg(g, ty)} #{out}, #{mem(g, t)} #{v}, #{fields[i].field}")
  end
  out
end

# A value, or nil, from a register that tells which, and one with the value.
def some_value(g: Gen, ty: Int, there: String, v: String) -> String
  of = inner_ty(g.m.types, ty)
  b = stored(g, BOOL, there)
  first = tmp(g, "insertvalue #{reg(g, ty)} undef, i8 #{b}, 0")
  x = stored(g, of, v)
  tmp(g, "insertvalue #{reg(g, ty)} #{first}, #{mem(g, of)} #{x}, 1")
end

# ---- conditions -------------------------------------------------------------

# Goes to `yes` or to `no`. Each part of the condition has its own jump, so LLVM
# knows which ones are true further on.
def write_test(g: Gen, cond: Int, yes: String, no: String)
  at = at_once(g, cond)
  if at != nil
    branch(g, at, yes, no)
    return
  end
  match form(g, cond)
    TForm.And(l, r) => begin
      more = label(g, "and")
      write_test(g, l, more, no)
      open_label(g, more)
      write_test(g, r, yes, no)
    end
    TForm.Or(l, r) => begin
      more = label(g, "or")
      write_test(g, l, yes, more)
      open_label(g, more)
      write_test(g, r, yes, no)
    end
    TForm.Not(x) => write_test(g, x, no, yes),
    _ => begin
      c = value(g, cond)
      branch(g, c, yes, no)
    end
  end
end

# The value of `and` and of `or`, which may not need their second part.
def _short(g: Gen, e: Int, l: Int, r: Int, both: Bool) -> String
  at = at_once(g, e)
  return at if at != nil

  out = slot(g, "i1")
  more = label(g, "more")
  stop = label(g, "end")
  a = value(g, l)
  put(g, "store i1 #{a}, ptr #{out}")
  branch(g, a, of_two(both, more, stop), of_two(both, stop, more))
  open_label(g, more)
  b = value(g, r)
  put(g, "store i1 #{b}, ptr #{out}")
  jump(g, stop)
  open_label(g, stop)
  tmp(g, "load i1, ptr #{out}")
end

# Most texts that differ do not have the same length.
def _same_text(g: Gen, a: String, b: String, same: Bool) -> String
  out = slot(g, "i1")
  put(g, "store i1 #{not same}, ptr #{out}")
  la = tmp(g, "extractvalue %str #{a}, 1")
  lb = tmp(g, "extractvalue %str #{b}, 1")
  c = tmp(g, "icmp eq i64 #{la}, #{lb}")
  look = label(g, "look")
  stop = label(g, "end")
  branch(g, c, look, stop)
  open_label(g, look)
  if g.opts.wasm
    pa = spill(g, a)
    pb = spill(g, b)
    c = tmp(g, "call i32 @zs_str_cmp(ptr #{pa}, ptr #{pb})")
  else
    # LLVM knows this one, and compares a short literal in one go.
    pa = tmp(g, "extractvalue %str #{a}, 0")
    pb = tmp(g, "extractvalue %str #{b}, 0")
    c = tmp(g, "call i32 @memcmp(ptr #{pa}, ptr #{pb}, i64 #{lb})")
  end
  v = tmp(g, "icmp #{of_two(same, "eq", "ne")} i32 #{c}, 0")
  put(g, "store i1 #{v}, ptr #{out}")
  jump(g, stop)
  open_label(g, stop)
  tmp(g, "load i1, ptr #{out}")
end

# ---- numbers ----------------------------------------------------------------

def arith(g: Gen, op: String, a: String, b: String, e: Int) -> String
  return tmp(g, "#{op} i64 #{a}, #{b}") unless g.opts.overflow

  p = tmp(g, "call {i64, i1} @llvm.s#{op}.with.overflow.i64(i64 #{a}, i64 #{b})")
  v = tmp(g, "extractvalue {i64, i1} #{p}, 0")
  o = tmp(g, "extractvalue {i64, i1} #{p}, 1")
  ok = tmp(g, "xor i1 #{o}, true")
  guard(g, ok, "@zs_fail_overflow(#{error_at(g, e)})")
  v
end

def _compare(op: BinOp) -> String
  case op
  when BinOp.Eq then "eq"
  when BinOp.Ne then "ne"
  when BinOp.Lt then "slt"
  when BinOp.Le then "sle"
  when BinOp.Gt then "sgt"
  else "sge"
  end
end

def _float_op(op: BinOp) -> String
  case op
  when BinOp.Add then "fadd"
  when BinOp.Sub then "fsub"
  when BinOp.Mul then "fmul"
  when BinOp.Div then "fdiv"
  when BinOp.Rem then "frem"
  when BinOp.Eq then "fcmp oeq"
  when BinOp.Ne then "fcmp une"
  when BinOp.Lt then "fcmp olt"
  when BinOp.Le then "fcmp ole"
  when BinOp.Gt then "fcmp ogt"
  else "fcmp oge"
  end
end

# Does the result have room, from the types of both sides only?
def _small?(m: Module, op: BinOp, l: Int, r: Int) -> Bool
  return false if op != BinOp.Add and op != BinOp.Sub and op != BinOp.Mul

  x = most_of(m, l)
  return false if x < 0

  y = most_of(m, r)
  return false if y < 0
  return x + y < LARGEST if op != BinOp.Mul

  y == 0 or x <= (LARGEST - 1) / y
end

def _bin(g: Gen, op: BinOp, l: Int, r: Int, e: Int) -> String
  a = value(g, l)
  b = value(g, r)
  return tmp(g, "#{plain_op(op)} nsw i64 #{a}, #{b}") if _small?(g.m, op, l, r)

  t = type_of(g, l)
  if t == STR
    return _same_text(g, a, b, op == BinOp.Eq) if op == BinOp.Eq or op == BinOp.Ne

    pa = spill(g, a)
    pb = spill(g, b)
    c = tmp(g, "call i32 @zs_str_cmp(ptr #{pa}, ptr #{pb})")
    return tmp(g, "icmp #{_compare(op)} i32 #{c}, 0")
  end
  if t == FLOAT or t == FLOAT32 or lanes_ty?(t)
    return tmp(g, "#{_float_op(op)} #{reg(g, t)} #{a}, #{b}")
  end
  case op
  when BinOp.Add
    # With a number that cannot be negative on the right, WebAssembly needs one
    # comparison less.
    return arith(g, "add", b, a, e) if _widened?(g.m, l)

    arith(g, "add", a, b, e)
  when BinOp.Sub
    arith(g, "sub", a, b, e)
  when BinOp.Mul
    arith(g, "mul", a, b, e)
  when BinOp.Div, BinOp.Rem
    _divide(g, op, l, r, a, b, e)
  when BinOp.BitAnd
    tmp(g, "and i64 #{a}, #{b}")
  when BinOp.BitOr
    tmp(g, "or i64 #{a}, #{b}")
  when BinOp.BitXor
    tmp(g, "xor i64 #{a}, #{b}")
  when BinOp.Shl, BinOp.Shr
    # The processor's rule: the distance is taken modulo 64.
    by = tmp(g, "and i64 #{b}, 63")
    tmp(g, "#{of_two(op == BinOp.Shl, "shl", "ashr")} i64 #{a}, #{by}")
  else
    tmp(g, "icmp #{_compare(op)} #{reg(g, t)} #{a}, #{b}")
  end
end

def _widened?(m: Module, e: Int) -> Bool
  match m.exprs[e].form
    TForm.Builtin(op, _) => op == Builtin.Widen,
    _ => false,
  end
end

def _divide(g: Gen, op: BinOp, l: Int, r: Int, a: String, b: String, e: Int) -> String
  n = whole_of(g.m, r) ?? 0
  if n == 0 or n == -1
    ok = tmp(g, "icmp ne i64 #{b}, 0")
    at = error_at(g, e)
    guard(g, ok, "@zs_fail_zero(#{at})")
    # The one quotient that does not fit stops the processor itself, so it is
    # checked in every mode.
    x = tmp(g, "icmp ne i64 #{a}, -9223372036854775808")
    y = tmp(g, "icmp ne i64 #{b}, -1")
    ok = tmp(g, "or i1 #{x}, #{y}")
    guard(g, ok, "@zs_fail_overflow(#{at})")
  end
  return tmp(g, "sdiv#{without_rest(g, l, r)} i64 #{a}, #{b}") if op == BinOp.Div

  tmp(g, "srem i64 #{a}, #{b}")
end

# A number, and by how much it turns to the right. `of` is -1 without one.
struct Rotation
  of: Int
  by: Int
end

def nil_rotation -> Rotation
  Rotation.new(-1, -1)
end

# What `(x >> n | x << 32 - n)` turns, with a mask of 32 bits. The two sides can be
# in any order.
def _rotation(m: Module, l: Int, mask: Int) -> Rotation
  return nil_rotation() if whole_of(m, mask) != 0xffffffff

  s = sides_of(m, l)
  return nil_rotation() if s == nil
  return nil_rotation() if s.op != BinOp.BitOr and s.op != BinOp.BitXor and s.op != BinOp.Add

  a = sides_of(m, s.left)
  b = sides_of(m, s.right)
  return nil_rotation() if a == nil or b == nil

  right_ = a.right
  left_ = b.right
  if a.op == BinOp.Shl and b.op == BinOp.Shr
    right_ = b.right
    left_ = a.right
  elsif a.op != BinOp.Shr or b.op != BinOp.Shl
    return nil_rotation()
  end
  n = whole_of(m, right_)
  k = whole_of(m, left_)
  whole = false
  if n != nil and k != nil
    whole = n > 0 and k > 0 and n < 32 and n + k == 32
  else
    whole = _rest_of_32?(m, left_, right_) or _rest_of_32?(m, right_, left_)
  end
  return nil_rotation() if not whole or var_of(m, a.left) < 0 or not alike?(m, a.left, b.left)

  Rotation.new(a.left, right_)
end

def _rest_of_32?(m: Module, all: Int, part: Int) -> Bool
  s = sides_of(m, all)
  return false if s == nil

  s.op == BinOp.Sub and whole_of(m, s.left) == 32 and alike?(m, s.right, part)
end

# `(x >> n | x << 32 - n) & 0xffffffff`: one instruction for a number of 32 bits.
# Any other number hardly ever comes here, so it takes a jump, and LLVM knows on the
# short way that `x` has no more bits.
def _rotate(g: Gen, turned: Rotation, all: Int) -> String
  # What can be wrong in the two distances is so in the order of the source.
  s = sides_of(g.m, all)
  if s != nil
    for side in [s.left, s.right]
      one = sides_of(g.m, side)
      value(g, one.right) if one != nil
    end
  end
  out = slot(g, "i64")
  whole = value(g, turned.of)
  by = value(g, turned.by)
  a = tmp(g, "icmp ult i64 #{whole}, 4294967296")
  b = tmp(g, "icmp ult i64 #{by}, 32")
  small = tmp(g, "and i1 #{a}, #{b}")
  short = label(g, "turns")
  long = label(g, "shifts")
  stop = label(g, "end")
  likely(g, small, short, long)
  open_label(g, short)
  x = tmp(g, "trunc i64 #{whole} to i32")
  n = tmp(g, "trunc i64 #{by} to i32")
  v = tmp(g, "call i32 @llvm.fshr.i32(i32 #{x}, i32 #{x}, i32 #{n})")
  v = tmp(g, "zext i32 #{v} to i64")
  put(g, "store i64 #{v}, ptr #{out}")
  jump(g, stop)
  open_label(g, long)
  v = value(g, all)
  v = tmp(g, "and i64 #{v}, 4294967295")
  put(g, "store i64 #{v}, ptr #{out}")
  jump(g, stop)
  open_label(g, stop)
  tmp(g, "load i64, ptr #{out}")
end
