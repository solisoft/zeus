# The code of what comes with the language: what `print`, `xs.push(x)` or
# `s.length` become.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./natives.zs"
import "./llvm.zs"
import "./maths.zs"
import "./gen.zs"
import "./turns.zs"
import "./emit.zs"

def _stops(g: Gen, call: String) -> String
  put(g, "call void #{call}")
  put(g, "unreachable")
  g.now[0].done = true
  ""
end

def _text_ptr(g: Gen, text: String) -> String
  tmp(g, "extractvalue %str #{text}, 0")
end

def _text_len(g: Gen, text: String) -> String
  tmp(g, "extractvalue %str #{text}, 1")
end

# A text that the runtime writes where it is told to.
def _given_text(g: Gen, name: String, more: String) -> String
  out = slot(g, "%str")
  put(g, "call void @zs_#{name}(ptr #{out}, #{more})")
  tmp(g, "load %str, ptr #{out}")
end

def builtin(g: Gen, op: Builtin, args: Int[], e: Int) -> String
  at = error_at(g, e)
  if op == Builtin.Assert
    good = label(g, "ok")
    wrong = label(g, "bad")
    write_test(g, args[0], good, wrong)
    open_label(g, wrong)
    put(g, "call void @zs_fail_assert(#{at})")
    put(g, "unreachable")
    open_label(g, good)
    return ""
  end
  v = args.map { |a| value(g, a) }
  ty = type_of(g, e)
  of = VOID
  of = type_of(g, args[0]) unless args.empty?
  match op
    Builtin.Print => _print(g, args, v),
    Builtin.Swap => _swap(g, args, v),
    Builtin.Clock => tmp(g, "call double @zs_clock()"),
    Builtin.Assert => "",
    Builtin.Panic => begin
      p = spill(g, v[0])
      _stops(g, "@zs_fail_user(ptr #{p}, #{at})")
    end
    Builtin.Exit => _stops(g, "@zs_exit(i64 #{v[0]}, #{at})"),
    Builtin.ArrayLen => header(g, v[0], 1),
    Builtin.Push => _push(g, of, v[0], v[1], e),
    Builtin.PushCopy => begin
      home = header(g, v[0], 3)
      _push(g, of, v[0], copy_text(g, v[1], home), e)
    end
    Builtin.Append => _append(g, v[0], v[1]),
    Builtin.AsText => begin
      data = header(g, v[0], 0)
      len = header(g, v[0], 1)
      _part_of_text(g, data, len)
    end
    Builtin.Plain => _plain(g, v[0], v[1], at),
    Builtin.Here => at.delete_prefix("i64 "),
    Builtin.FailAt => begin
      p = spill(g, v[0])
      _stops(g, "@zs_fail_text(ptr #{p}, i64 #{v[1]})")
    end
    Builtin.SameArray => begin
      size = size_text(g, item_ty(g.m.types, of))
      tmp(g, "call i1 @zs_overlap(ptr #{v[0]}, ptr #{v[1]}, i64 #{size})")
    end
    Builtin.SetLen => begin
      p = tmp(g, "getelementptr %arr, ptr #{v[0]}, i32 0, i32 1")
      put(g, "store i64 #{v[1]}, ptr #{p}#{HDR}")
      ""
    end
    Builtin.Sort => _sort(g, args, v),
    Builtin.SortBy => _sort(g, args, v),
    Builtin.HashLen => counter(g, v[0], LIVE),
    Builtin.HashHas => begin
      pair = find_pair(g, v[0], of, v[1])
      tmp(g, "icmp ne ptr #{pair}, null")
    end
    Builtin.HashDelete => begin
      pair = find_pair(g, v[0], of, v[1])
      put(g, "call void @zs_hash_delete(ptr #{v[0]}, ptr #{pair})")
      ""
    end
    Builtin.HashGet => _hash_get(g, args, v, ty),
    Builtin.HashKeys => _hash_list(g, of, v[0], ty, 1),
    Builtin.HashValues => _hash_list(g, of, v[0], ty, 2),
    Builtin.Pop => begin
      t = item_ty(g.m.types, of)
      len = header(g, v[0], 1)
      ok = tmp(g, "icmp ne i64 #{len}, 0")
      guard(g, ok, "@zs_fail_empty(#{at})")
      set_length(g, v[0], len, -1)
      i = tmp(g, "sub i64 #{len}, 1")
      p = item_ptr(g, v[0], i, t)
      read_mem(g, t, p, tag(t))
    end
    Builtin.StrByteSize => _text_len(g, v[0]),
    Builtin.StrLen => begin
      p = spill(g, v[0])
      tmp(g, "call i64 @zs_str_chars(ptr #{p})")
    end
    Builtin.StrByte => begin
      len = _text_len(g, v[0])
      ok = tmp(g, "icmp ult i64 #{v[1]}, #{len}")
      guard(g, ok, "@zs_fail_index(i64 #{v[1]}, i64 #{len}, #{error_at(g, args[1])})")
      data = _text_ptr(g, v[0])
      p = tmp(g, "getelementptr inbounds i8, ptr #{data}, i64 #{v[1]}")
      b = tmp(g, "load i8, ptr #{p}#{tag(BYTE)}")
      tmp(g, "zext i8 #{b} to i64")
    end
    Builtin.StrByteSlice => _byteslice(g, v, at),
    Builtin.StrBytes => begin
      p = spill(g, v[0])
      tmp(g, "call ptr @zs_str_bytes(ptr #{arena_now(g)}, ptr #{p})")
    end
    Builtin.BytesToStr => _given_text(g, "bytes_str", "ptr #{arena_now(g)}, ptr #{v[0]}"),
    Builtin.Sqrt => _float_call(g, "sqrt", of, v[0]),
    Builtin.Abs => begin
      return _float_call(g, "fabs", of, v[0]) if of != INT

      if g.opts.overflow
        ok = tmp(g, "icmp ne i64 #{v[0]}, -9223372036854775808")
        guard(g, ok, "@zs_fail_overflow(#{at})")
      end
      tmp(g, "call i64 @llvm.abs.i64(i64 #{v[0]}, i1 false)")
    end
    Builtin.Math(name) => _maths(g, name, of, v),
    Builtin.Power => _power(g, args, v, e, at),
    # The oldest processors have no instruction for these, only the one that drops
    # the decimals.
    Builtin.Round => begin
      # Just under 0.5, or the number before it would become 1.
      half = of_two(of == FLOAT32, "0x3FDFFFFFE0000000", "0x3FDFFFFFFFFFFFFF")
      size = of_two(of == FLOAT32, "f32", "f64")
      t = of_two(of == FLOAT32, "float", "double")
      by = tmp(g, "call #{t} @llvm.copysign.#{size}(#{t} #{half}, #{t} #{v[0]})")
      _whole(g, of, tmp(g, "fadd #{t} #{v[0]}, #{by}"))
    end
    Builtin.Floor => _floor(g, of, v[0], true),
    Builtin.Ceil => _floor(g, of, v[0], false),
    Builtin.ToStr => _to_text(g, of, v[0]),
    Builtin.IntToFloat => tmp(g, "sitofp i64 #{v[0]} to #{reg(g, ty)}"),
    Builtin.ToFloat => _resize(g, of, ty, v[0]),
    Builtin.FloatToInt => _whole(g, of, v[0]),
    Builtin.Recast => begin
      from = size_text(g, item_ty(g.m.types, of))
      to = size_text(g, item_ty(g.m.types, ty))
      tmp(g, "call ptr @zs_array_recast(ptr #{arena_now(g)}, ptr #{v[0]}, i64 #{from}, i64 #{to}, #{at})")
    end
    Builtin.Lanes => _lanes(g, ty, of, v),
    Builtin.Lane => _lane(g, of, args[1], v),
    Builtin.LanesSame => begin
      count = lane_count(of)
      same = tmp(g, "fcmp oeq #{reg(g, of)} #{v[0]}, #{v[1]}")
      bits = tmp(g, "bitcast <#{count} x i1> #{same} to i#{count}")
      tmp(g, "icmp eq i#{count} #{bits}, -1")
    end
    # What a loop with `if x < best` finds, lane by lane.
    Builtin.LanesLeast => _lanes_best(g, ty, v, "olt"),
    Builtin.LanesMost => _lanes_best(g, ty, v, "ogt"),
    Builtin.LanesMin => _lanes_end(g, of, v[0], "olt"),
    Builtin.LanesMax => _lanes_end(g, of, v[0], "ogt"),
    Builtin.LanesSum => _lanes_sum(g, of, v[0]),
    Builtin.Load => begin
      p = _lanes_at(g, ty, args[1], v)
      read_mem(g, ty, p, tag(ty))
    end
    Builtin.Store => begin
      wide = type_of(g, args[2])
      p = _lanes_at(g, wide, args[1], v)
      write_mem(g, wide, v[2], p, tag(wide))
      ""
    end
    Builtin.Min => tmp(g, "call #{reg(g, ty)} @zs_min_#{_end_name(ty)}(ptr #{v[0]})"),
    Builtin.Max => tmp(g, "call #{reg(g, ty)} @zs_max_#{_end_name(ty)}(ptr #{v[0]})"),
    Builtin.View => _view(g, item_ty(g.m.types, ty), v),
    Builtin.Sum => _sum(g, item_ty(g.m.types, of), v, at, false),
    Builtin.Dot => _sum(g, item_ty(g.m.types, of), v, at, true),
    Builtin.Widen => tmp(g, "#{of_two(of == BYTE, "zext", "sext")} #{reg(g, of)} #{v[0]} to i64"),
    Builtin.Narrow => begin
      t = reg(g, ty)
      small = tmp(g, "trunc i64 #{v[0]} to #{t}")
      if ty != BYTE and g.opts.overflow
        back = tmp(g, "sext #{t} #{small} to i64")
        ok = tmp(g, "icmp eq i64 #{back}, #{v[0]}")
        guard(g, ok, "@zs_fail_fit(i64 #{v[0]}, i32 #{t.delete_prefix("i")}, #{at})")
      end
      small
    end
    Builtin.Native(name) => begin
      # A program without a loop for the graphics card does not look for one.
      return "0" if name == "card_ready" and g.cards.empty?

      _native(g, native_of(g, name), args, v, at, ty)
    end
  end
end

# ---- print and texts --------------------------------------------------------

def _print(g: Gen, args: Int[], v: String[]) -> String
  for i in 0...args.length
    put(g, "call void @zs_print_char(i32 32)") if i > 0
    _print_one(g, type_of(g, args[i]), v[i])
  end
  put(g, "call void @zs_print_char(i32 10)")
  ""
end

def _bool_text(g: Gen, v: String) -> String
  tmp(g, "select i1 #{v}, %str { ptr @.true, i64 4 }, %str { ptr @.false, i64 5 }")
end

def _print_one(g: Gen, t: Int, v: String)
  case t
  when STR, BOOL
    text = v
    text = _bool_text(g, v) if t == BOOL
    p = spill(g, text)
    put(g, "call void @zs_print_str(ptr #{p})")
  when FLOAT
    put(g, "call void @zs_print_float(double #{v})")
  when FLOAT32
    put(g, "call void @zs_print_float32(float #{v})")
  else
    put(g, "call void @zs_print_int(i64 #{v})")
  end
end

def _to_text(g: Gen, t: Int, v: String) -> String
  return _bool_text(g, v) if t == BOOL
  return _given_text(g, "float_str", "ptr #{arena_now(g)}, double #{v}") if t == FLOAT
  return _given_text(g, "float32_str", "ptr #{arena_now(g)}, float #{v}") if t == FLOAT32

  _given_text(g, "int_str", "ptr #{arena_now(g)}, i64 #{v}")
end

def _part_of_text(g: Gen, data: String, len: String) -> String
  s = tmp(g, "insertvalue %str undef, ptr #{data}, 0")
  tmp(g, "insertvalue %str #{s}, i64 #{len}, 1")
end

def _byteslice(g: Gen, v: String[], at: String) -> String
  from = v[1]
  count = v[2]
  data = _text_ptr(g, v[0])
  len = _text_len(g, v[0])
  inside = tmp(g, "icmp ule i64 #{from}, #{len}")
  some = tmp(g, "icmp sge i64 #{count}, 0")
  ok = tmp(g, "and i1 #{inside}, #{some}")
  guard(g, ok, "@zs_fail_slice(i64 #{from}, i64 #{len}, #{at})")
  left = tmp(g, "sub nuw nsw i64 #{len}, #{from}")
  less = tmp(g, "icmp slt i64 #{count}, #{left}")
  n = tmp(g, "select i1 #{less}, i64 #{count}, i64 #{left}")
  p = tmp(g, "getelementptr inbounds i8, ptr #{data}, i64 #{from}")
  _part_of_text(g, p, n)
end

# How many of 16 bytes are as they are in a JSON text.
def _plain(g: Gen, text: String, from: String, at: String) -> String
  len = _text_len(g, text)
  last = tmp(g, "sub i64 #{len}, 16")
  first = tmp(g, "icmp sge i64 #{from}, 0")
  end_ = tmp(g, "icmp sle i64 #{from}, #{last}")
  ok = tmp(g, "and i1 #{first}, #{end_}")
  guard(g, ok, "@zs_fail_index(i64 #{from}, i64 #{len}, #{at})")
  data = _text_ptr(g, text)
  p = tmp(g, "getelementptr inbounds i8, ptr #{data}, i64 #{from}")
  bytes = tmp(g, "load <16 x i8>, ptr #{p}, align 1#{tag(BYTE)}")
  quote = _each_byte(g, "eq", bytes, 34)
  slash = _each_byte(g, "eq", bytes, 92)
  low = _each_byte(g, "ult", bytes, 32)
  any = tmp(g, "or <16 x i1> #{quote}, #{slash}")
  any = tmp(g, "or <16 x i1> #{any}, #{low}")
  bits = tmp(g, "bitcast <16 x i1> #{any} to i16")
  n = tmp(g, "call i16 @llvm.cttz.i16(i16 #{bits}, i1 false)")
  tmp(g, "zext i16 #{n} to i64")
end

def _each_byte(g: Gen, how: String, bytes: String, n: Int) -> String
  tmp(g, "icmp #{how} <16 x i8> #{bytes}, <#{Array.new(16, "i8 #{n}").join(", ")}>")
end

# ---- arrays and hashes ------------------------------------------------------

def _swap(g: Gen, args: Int[], v: String[]) -> String
  t = item_ty(g.m.types, type_of(g, args[0]))
  p = checked_item(g, v[0], args[1], v[1], t)
  q = checked_item(g, v[0], args[2], v[2], t)
  x = read_mem(g, t, p, tag(t))
  y = read_mem(g, t, q, tag(t))
  write_mem(g, t, y, p, tag(t))
  write_mem(g, t, x, q, tag(t))
  ""
end

def _push(g: Gen, ty: Int, a: String, v: String, e: Int) -> String
  t = item_ty(g.m.types, ty)
  len = header(g, a, 1)
  # A loop may have made the room before its first turn.
  unless right?(g, e)
    cap = header(g, a, 2)
    full = tmp(g, "icmp eq i64 #{len}, #{cap}")
    grow = label(g, "grow")
    there = label(g, "push")
    branch(g, full, grow, there)
    open_label(g, grow)
    put(g, "call void @zs_array_grow(ptr #{a}, i64 #{size_text(g, t)}) cold")
    jump(g, there)
    open_label(g, there)
  end
  p = item_ptr(g, a, len, t)
  write_mem(g, t, v, p, tag(t))
  set_length(g, a, len, 1)
  ""
end

# Adds the bytes of a text to an array of them.
def _append(g: Gen, a: String, text: String) -> String
  len = header(g, a, 1)
  more = _text_len(g, text)
  stop = tmp(g, "add nuw nsw i64 #{len}, #{more}")
  look = label(g, "room")
  grow = label(g, "grow")
  there = label(g, "put")
  jump(g, look)
  open_label(g, look)
  cap = header(g, a, 2)
  fits = tmp(g, "icmp ule i64 #{stop}, #{cap}")
  branch(g, fits, there, grow)
  open_label(g, grow)
  put(g, "call void @zs_array_grow(ptr #{a}, i64 1) cold")
  jump(g, look)
  open_label(g, there)
  to = item_ptr(g, a, len, BYTE)
  from = _text_ptr(g, text)
  put(g, "call void @llvm.memcpy.p0.p0.i64(ptr #{to}, ptr #{from}, i64 #{more}, i1 false)")
  set_length(g, a, stop, 0)
  ""
end

def _sort(g: Gen, args: Int[], v: String[]) -> String
  last = args.length - 1
  size = size_text(g, item_ty(g.m.types, type_of(g, args[0])))
  kind = kind_of(item_ty(g.m.types, type_of(g, args[last])))
  tmp(g, "call ptr @zs_sort(ptr #{arena_now(g)}, ptr #{v[0]}, i64 #{size}, ptr #{v[last]}, i32 #{kind})")
end

def _hash_get(g: Gen, args: Int[], v: String[], ty: Int) -> String
  hash = type_of(g, args[0])
  t = value_ty(g.m.types, hash)
  # `h.get(k)` gives nil for a key that is not there.
  wrap = args.length == 2 and ty != t
  out = slot(g, mem(g, ty))
  other = "zeroinitializer"
  other = v[2] if v.length > 2
  write_mem(g, ty, other, out, "")
  pair = look_pair(g, v[0], args[0], v[1], args[1])
  there = tmp(g, "icmp ne ptr #{pair}, null")
  found = label(g, "found")
  stop = label(g, "end")
  branch(g, there, found, stop)
  open_label(g, found)
  p = pair_field(g, hash, pair, 2)
  x = read_mem(g, t, p, tag(t))
  x = some_value(g, ty, "true", x) if wrap
  write_mem(g, ty, x, out, "")
  jump(g, stop)
  open_label(g, stop)
  read_mem(g, ty, out, "")
end

def _hash_list(g: Gen, hash: Int, h: String, ty: Int, field: Int) -> String
  size = pair_size(g, hash)
  from = "ptrtoint (ptr getelementptr (#{pair_text(g, hash)}, ptr null, i32 0, i32 #{field}) to i64)"
  each = size_text(g, item_ty(g.m.types, ty))
  tmp(g, "call ptr @zs_hash_list(ptr #{arena_now(g)}, ptr #{h}, i64 #{size}, i64 #{from}, i64 #{each})")
end

def _view(g: Gen, t: Int, v: String[]) -> String
  len = header(g, v[0], 1)
  from = _view_end(g, v[1], len)
  to = _view_end(g, v[2], len)
  count = tmp(g, "sub i64 #{to}, #{from}")
  count = tmp(g, "call i64 @llvm.smax.i64(i64 #{count}, i64 0)")
  first = item_ptr(g, v[0], from, t)
  view = slot(g, "%arr")
  p = tmp(g, "getelementptr %arr, ptr #{view}, i32 0, i32 0")
  put(g, "store ptr #{first}, ptr #{p}#{HDR}")
  p = tmp(g, "getelementptr %arr, ptr #{view}, i32 0, i32 1")
  put(g, "store i64 #{count}, ptr #{p}#{HDR}")
  view
end

# A negative place counts from the end.
def _view_end(g: Gen, at: String, len: String) -> String
  back = tmp(g, "icmp slt i64 #{at}, 0")
  other = tmp(g, "add i64 #{at}, #{len}")
  x = tmp(g, "select i1 #{back}, i64 #{other}, i64 #{at}")
  x = tmp(g, "call i64 @llvm.smax.i64(i64 #{x}, i64 0)")
  tmp(g, "call i64 @llvm.smin.i64(i64 #{x}, i64 #{len})")
end

def _end_name(ty: Int) -> String
  return "int" if ty == INT
  return "float32" if ty == FLOAT32

  "float"
end

def _sum(g: Gen, t: Int, v: String[], at: String, dot: Bool) -> String
  name = case t
  when INT then "int"
  when BYTE then "byte"
  when INT8 then "int8"
  when INT16 then "int16"
  when INT32 then "int32"
  when FLOAT32 then "float32"
  when FLOAT16 then "float16"
  else "float"
  end
  ret = of_two(whole_ty?(t), "i64", "double")
  check = ""
  check = ", i1 zeroext #{g.opts.overflow}" if t == INT or t == INT32 and dot
  return tmp(g, "call #{ret} @zs_dot_#{name}(ptr #{v[0]}, ptr #{v[1]}#{check}, #{at})") if dot
  return tmp(g, "call #{ret} @zs_sum_#{name}(ptr #{v[0]})") if check == ""

  tmp(g, "call #{ret} @zs_sum_#{name}(ptr #{v[0]}#{check}, #{at})")
end

# ---- numbers ----------------------------------------------------------------

def _float_call(g: Gen, name: String, of: Int, v: String) -> String
  size = case of
  when FLOAT32X8 then "v8f32"
  when FLOATX4 then "v4f64"
  when FLOAT32 then "f32"
  else "f64"
  end
  t = reg(g, of)
  tmp(g, "call #{t} @llvm.#{name}.#{size}(#{t} #{v})")
end

# The functions of `Math` that LLVM knows by itself. It calls the others in the
# library of C.
const _KNOWN = "sin cos exp log log2 log10 pow"

def _maths(g: Gen, name: String, of: Int, v: String[]) -> String
  if of != FLOAT and maths_here?(name)
    lanes = 1
    lanes = lane_count(of) if lanes_ty?(of)
    t = reg(g, of)
    return tmp(g, "call #{t} @math.#{name}.#{maths_suffix(lanes)}(#{t} #{v[0]})")
  end
  t = of_two(of == FLOAT, "double", "float")
  list = v.map { |x| "#{t} #{x}" }.join(", ")
  if _KNOWN.split(" ").includes?(name)
    return tmp(g, "call #{t} @llvm.#{name}.#{of_two(of == FLOAT, "f64", "f32")}(#{list})")
  end
  tmp(g, "call #{t} @#{name}#{of_two(of == FLOAT, "", "f")}(#{list}) nounwind willreturn memory(none)")
end

# `x.pow(2)` is a product, and so are the others that are written.
def _power(g: Gen, args: Int[], v: String[], e: Int, at: String) -> String
  n = whole_of(g.m, args[1]) ?? 0
  if n < 1 or n > 62
    return tmp(g, "call i64 @zs_power(i64 #{v[0]}, i64 #{v[1]}, i1 zeroext #{g.opts.overflow}, #{at})")
  end
  out = ""
  square = v[0]
  left = n
  while left > 0
    if left & 1 == 1
      if out == ""
        out = square
      else
        out = arith(g, "mul", out, square, e)
      end
    end
    left >>= 1
    square = arith(g, "mul", square, square, e) if left > 0
  end
  out
end

# The whole number of a float. A float too large for it gives the largest one.
def _whole(g: Gen, t: Int, x: String) -> String
  return tmp(g, "call i64 @llvm.fptosi.sat.i64.f32(float #{x})") if t == FLOAT32

  tmp(g, "call i64 @llvm.fptosi.sat.i64.f64(double #{x})")
end

def _floor(g: Gen, of: Int, v: String, down: Bool) -> String
  t = of_two(of == FLOAT32, "float", "double")
  # One instruction there. The oldest x86 processors do not have it.
  if g.opts.wasm or g.opts.arm
    size = of_two(of == FLOAT32, "f32", "f64")
    return _whole(g, of, tmp(g, "call #{t} @llvm.#{of_two(down, "floor", "ceil")}.#{size}(#{t} #{v})"))
  end
  n = _whole(g, of, v)
  back = tmp(g, "sitofp i64 #{n} to #{t}")
  far = tmp(g, "fcmp #{of_two(down, "ogt", "olt")} #{t} #{back}, #{v}")
  one = tmp(g, "zext i1 #{far} to i64")
  tmp(g, "call i64 @llvm.#{of_two(down, "ssub", "sadd")}.sat.i64(i64 #{n}, i64 #{one})")
end

# A float in another size.
def _resize(g: Gen, from: Int, to: Int, v: String) -> String
  if from == FLOAT
    return tmp(g, "fptrunc double #{v} to float") if to == FLOAT32
    return tmp(g, "call i16 @half.of.double(double #{v})") if to == FLOAT16
  elsif from == FLOAT32
    return tmp(g, "fpext float #{v} to double") if to == FLOAT
    return tmp(g, "call i16 @half.of.float(float #{v})") if to == FLOAT16
  elsif from == FLOAT16
    return v if to == FLOAT16

    x = tmp(g, "call float @half.to.float(i16 #{v})")
    return _resize(g, FLOAT32, to, x)
  end
  v
end

# ---- vectors ----------------------------------------------------------------

def _lanes(g: Gen, ty: Int, of: Int, v: String[]) -> String
  t = reg(g, ty)
  lane = reg(g, of)
  count = lane_count(ty)
  if v.length == count
    all = "undef"
    for i in 0...count
      all = tmp(g, "insertelement #{t} #{all}, #{lane} #{v[i]}, i64 #{i}")
    end
    return all
  end
  first = tmp(g, "insertelement #{t} undef, #{lane} #{v[0]}, i64 0")
  tmp(g, "shufflevector #{t} #{first}, #{t} undef, <#{count} x i32> zeroinitializer")
end

def _lane(g: Gen, of: Int, at: Int, v: String[]) -> String
  count = lane_count(of)
  i = v[1]
  n = whole_of(g.m, at)
  if n != nil and n >= 0 and n < count
    i = n.to_s
  elsif n != nil and n < 0 and n >= -count
    i = (n + count).to_s
  else
    ok = tmp(g, "icmp ult i64 #{v[1]}, #{count}")
    guard(g, ok, "@zs_fail_index(i64 #{v[1]}, i64 #{count}, #{error_at(g, at)})")
  end
  tmp(g, "extractelement #{reg(g, of)} #{v[0]}, i64 #{i}")
end

def _lanes_best(g: Gen, ty: Int, v: String[], how: String) -> String
  t = reg(g, ty)
  better_ = tmp(g, "fcmp #{how} #{t} #{v[1]}, #{v[0]}")
  tmp(g, "select <#{lane_count(ty)} x i1> #{better_}, #{t} #{v[1]}, #{t} #{v[0]}")
end

# The lowest or the highest, in the order of the lanes, as in an array.
def _lanes_end(g: Gen, of: Int, v: String, how: String) -> String
  t = reg(g, of)
  lane = reg(g, lane_ty(of))
  best = tmp(g, "extractelement #{t} #{v}, i64 0")
  for i in 1...lane_count(of)
    x = tmp(g, "extractelement #{t} #{v}, i64 #{i}")
    better_ = tmp(g, "fcmp #{how} #{lane} #{x}, #{best}")
    best = tmp(g, "select i1 #{better_}, #{lane} #{x}, #{lane} #{best}")
  end
  best
end

# Half with half, until one lane is left.
def _lanes_sum(g: Gen, of: Int, v: String) -> String
  count = lane_count(of)
  x = v
  x = tmp(g, "fpext <#{count} x float> #{x} to <#{count} x double>") if of == FLOAT32X8
  while count > 1
    t = "<#{count} x double>"
    count /= 2
    low = _half_of(g, t, x, 0, count)
    high = _half_of(g, t, x, count, count)
    x = tmp(g, "fadd <#{count} x double> #{low}, #{high}")
  end
  tmp(g, "extractelement <1 x double> #{x}, i64 0")
end

def _half_of(g: Gen, t: String, x: String, from: Int, count: Int) -> String
  let list: String[] = []
  for i in from...from + count
    list.push("i32 #{i}")
  end
  tmp(g, "shufflevector #{t} #{x}, #{t} undef, <#{count} x i32> <#{list.join(", ")}>")
end

# The address of the elements of an array that a vector has.
def _lanes_at(g: Gen, ty: Int, at: Int, v: String[]) -> String
  count = lane_count(ty)
  len = header(g, v[0], 1)
  room = tmp(g, "call i64 @llvm.usub.sat.i64(i64 #{len}, i64 #{count - 1})")
  ok = tmp(g, "icmp ult i64 #{v[1]}, #{room}")
  guard(g, ok, "@zs_fail_lanes(i64 #{v[1]}, i64 #{count}, i64 #{len}, #{error_at(g, at)})")
  item_ptr(g, v[0], v[1], lane_ty(ty))
end

# ---- the runtime ------------------------------------------------------------

def _native_ty(kind: String) -> String
  case kind
  when "i" then "i64"
  when "f" then "double"
  when "b" then "i1 zeroext"
  else "ptr"
  end
end

# It writes its result where it is told to.
def _gives_text?(n: Native) -> Bool
  n.gives == "s" or n.gives == "p"
end

# Calls a function of the runtime with values as they are.
def _native(g: Gen, n: Native, args: Int[], v: String[], at: String, ty: Int) -> String
  out = ""
  let list: String[] = []
  if _gives_text?(n)
    out = slot(g, "%str")
    list.push("ptr #{out}")
  end
  list.push("ptr #{arena_now(g)}") if n.makes
  for i in 0...n.takes.length
    x = "null"
    x = v[i] if i < v.length
    x = spill(g, x) if i < v.length and n.takes[i] == "s"
    list.push("#{_native_ty(n.takes[i])} #{x}")
  end
  if n.takes.length > 0 and n.takes[0] == "x"
    list.push("i64 #{size_text(g, item_ty(g.m.types, type_of(g, args[0])))}")
  end
  list.push(at) if n.fails
  name = "@zs_#{n.name}(#{list.join(", ")})"
  if out != ""
    put(g, "call void #{name}")
    s = tmp(g, "load %str, ptr #{out}")
    return s if n.gives == "s"

    p = _text_ptr(g, s)
    there = tmp(g, "icmp ne ptr #{p}, null")
    return some_value(g, ty, there, s)
  end
  if n.gives == "n"
    put(g, "call void #{name}")
    return ""
  end
  tmp(g, "call #{of_two(n.gives == "b", "i1", _native_ty(n.gives))} #{name}")
end

# What is written once for each.
def native_declaration(n: Native) -> String
  let params: String[] = []
  params.push("ptr") if _gives_text?(n)
  params.push("ptr") if n.makes
  for k in n.takes
    params.push(_native_ty(k))
  end
  params.push("i64") if n.takes.length > 0 and n.takes[0] == "x"
  params.push("i64") if n.fails
  ret = case n.gives
  when "s", "p", "n" then "void"
  when "b" then "i1"
  when "a", "x" then "noalias nonnull ptr"
  else _native_ty(n.gives)
  end
  reads = ""
  reads = " memory(read)" unless n.makes or n.fails or _gives_text?(n) or n.reads or n.changes
  "declare #{ret} @zs_#{n.name}(#{params.join(", ")}) nounwind#{reads}\n"
end
