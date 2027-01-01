# The whole program as LLVM IR: one text, or several for as many clangs at once.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./sources.zs"
import "./natives.zs"
import "./bits.zs"
import "./llvm.zs"
import "./maths.zs"
import "./gen.zs"
import "./builtins.zs"
import "./calls.zs"

# A program of fewer lines is one module.
const _ALONE = 5000
# A unit ends at some functions when it has that many lines, and at any with
# `_LONGEST`.
const _LEAST = 2500
const _EVERY = 1000
const _LONGEST = 6000
# A unit has a copy of the functions of the others that it calls, when they are
# that short: LLVM can then inline them. A block costs more when it is not.
const _SMALL = 100
const _WITH_BLOCK = 1000

const _ANY = 0x7fffffffffffffff

# The functions of C that `Math` calls, and how many numbers they take.
const _ONE_NUMBER = "tan asin acos atan sinh cosh tanh"
const _TWO_NUMBERS = "atan2 hypot"

# All the functions, or none when there are more lines than that.
def _pieces(g: Gen, most: Int) -> Written[]
  let all: Written[] = []
  size = 0
  for id in 0...g.m.fns.length
    w = write_function(g, id)
    size += w.lines
    if size > most
      all.clear
      return all
    end
    all.push(w)
  end
  all
end

# The whole program as one module, to read.
def generate(m: Module, src: Sources, opts: Options) -> String
  g = new_gen(m, src, opts, -1)
  pieces = _pieces(g, _ANY)
  _unit(g, pieces, _all_of(pieces), true)
end

def _all_of(pieces: Written[]) -> Int[]
  let ids: Int[] = []
  for i in 0...pieces.length
    ids.push(i)
  end
  ids
end

# The program as LLVM modules, for as many clangs at once. The cut depends on the
# program only, so every machine makes the same file. A short program is one
# module.
#
# A change in a function changes its unit, and those with a copy of it. The name
# and the size of a function decide whether a unit ends there, and not what comes
# before: so after a change, the next cuts are where they were.
def units(m: Module, src: Sources, opts: Options) -> String[]
  g = new_gen(m, src, opts, -1)
  pieces = _pieces(g, _ALONE)
  return [_unit(g, pieces, _all_of(pieces), true)] unless pieces.empty?

  # Two functions have the same number about once in 10,000 programs of 1,000
  # functions. Another salt then gives other numbers.
  salt = 0
  g = new_gen(m, src, opts, salt)
  pieces = _pieces(g, _ANY)
  while g.now[0].clash
    salt += 1
    g = new_gen(m, src, opts, salt)
    pieces = _pieces(g, _ANY)
  end
  let out: String[] = []
  let ids: Int[] = []
  size = 0
  for id in 0...pieces.length
    lines = pieces[id].lines
    size += lines
    ids.push(id)
    ends = _rest_of(mix(0, m.fns[id].symbol), _EVERY) < lines
    if id + 1 < pieces.length and (size >= _LONGEST or size >= _LEAST and ends)
      out.push(_unit(g, pieces, ids, false))
      ids.clear
      size = 0
    end
  end
  out.push(_unit(g, pieces, ids, false))
  # What moves with the lines is apart, and quick to compile.
  out.push(_starts(g))
  out
end

# The rest of a number without a sign.
def _rest_of(n: Int, by: Int) -> Int
  high = (n >> 1) & _ANY
  (high % by * 2 + (n & 1)) % by
end

def _c_declaration(g: Gen, pieces: Written[], name: String, ty: String, count: Int) -> String
  # A program can declare them too, with `extern def`. Then its line is the one.
  for i in 0...pieces.length
    f = g.m.fns[i]
    return pieces[i].code if f.kind == FnKind.Extern and f.name == name
  end
  "declare #{ty} @#{name}(#{Array.new(count, ty).join(", ")}) nounwind\n"
end

def _of_c?(f: TFn, names: String[]) -> Bool
  f.kind == FnKind.Extern and names.includes?(f.name.delete_suffix("f"))
end

# The functions `ids` as a module. Unless it is the `whole` program, it also
# declares what it calls elsewhere, and carries a copy of the small ones for LLVM
# to inline.
def _unit(g: Gen, pieces: Written[], ids: Int[], whole: Bool) -> String
  m = g.m
  let out: String[] = []
  for n in g.natives
    # `File.lines` is `File.read`, then `lines`.
    out.push(native_declaration(n)) unless n.table == "FILE" and n.names[0] == "lines"
  end
  ones = _ONE_NUMBER.split(" ")
  names = ones + _TWO_NUMBERS.split(" ")
  for name in names
    count = 2
    count = 1 if ones.includes?(name)
    out.push(_c_declaration(g, pieces, name, "double", count))
    out.push(_c_declaration(g, pieces, name + "f", "float", count))
  end
  seen = Array.new(pieces.length, false)
  for id in ids
    seen[id] = true
  end
  let next_: Int[] = []
  let globals: String[] = []
  for id in ids
    f = m.fns[id]
    next if f.generic or _of_c?(f, names)

    p = pieces[id]
    globals.push(p.globals)
    if whole
      out.push(p.code)
    else
      _push_changed(out, p.code, "define internal fastcc", "define hidden fastcc")
    end
    out.push(p.bridge)
    for c in f.calls
      next_.push(c)
    end
  end
  while not next_.empty?
    id = next_.pop
    next if seen[id]

    seen[id] = true
    f = m.fns[id]
    next if _of_c?(f, names)

    p = pieces[id]
    if f.kind == FnKind.Keep
      out.push("#{kept_value(f)} = external hidden global #{mem(g, kept_type(f))}\n")
      out.push("#{kept_room(f)} = external hidden global #{ROOM}\n")
    end
    most = _SMALL
    most = _WITH_BLOCK if takes_block?(m, f)
    if f.kind == FnKind.Extern
      out.push(p.code)
    elsif p.lines <= most and not f.recursive
      _push_changed(out, p.code, "define internal", "define available_externally hidden")
      globals.push(p.globals)
      for c in f.calls
        next_.push(c)
      end
    else
      types = f.params.map { |x| ", #{reg(g, x.ty)}" }.join("")
      out.push("declare hidden fastcc #{reg(g, f.ret)} @\"z.#{f.symbol}\"(ptr#{types}) nounwind\n")
    end
  end
  _module_text(g, out, globals, whole)
end

# Adds a text with the first place of another changed.
def _push_changed(out: String[], text: String, old: String, new: String)
  at = text.index_of(old)
  if at < 0
    out.push(text)
  else
    first = text.byteslice(0, at)
    last = text.byteslice(at + old.bytesize, text.bytesize)
    out.push("#{first}#{new}#{last}")
  end
end

def _module_text(g: Gen, out: String[], globals: String[], whole: Bool) -> String
  text = out.join("")
  half = text.includes?("@half.")
  let more: String[] = []
  more.push(HALF) if half
  for lanes in [1, 8]
    more.push(maths_text(lanes)) if maths_used?(text, lanes)
  end
  more.push("@.true = private unnamed_addr constant [4 x i8] c\"true\"\n")
  more.push("@.false = private unnamed_addr constant [5 x i8] c\"false\"\n")
  more.push(globals.join(""))
  more.push(TBAA)
  # A length is never negative, nor larger than what a memory holds: with that,
  # LLVM sees that much of the arithmetic on indexes cannot overflow.
  most = 1 << 56
  most = 1 << 31 if g.opts.wasm
  more.push("!17 = !{i64 0, i64 #{most}}\n!18 = !{}\n")
  # A jump that nearly always goes the first way.
  more.push("!19 = !{!\"branch_weights\", i32 2000, i32 1}\n")
  if g.opts.debug
    more.push("declare void @llvm.dbg.declare(metadata, metadata, metadata)\n")
    more.push(g.debug.shared.join(""))
  end
  more.push(_starts(g)) if whole
  # clang has only the usual way to call there.
  header_ = HEADER
  header_ = HEADER.replace("preserve_mostcc ", "") if g.opts.wasm
  text = text + more.join("")
  header_ + _struct_types(g, text) + text
end

# Where each function starts: see `ZStart` in the runtime.
def _starts(g: Gen) -> String
  # The first one is for a failure without a place.
  g.starts[0] = Start.new(0, 0) unless g.starts.has_key(0)
  numbers = g.starts.keys.sort
  files = Array.new(g.src.files.length, false)
  for n in numbers
    files[g.starts[n].file] = true
  end
  let out: String[] = []
  for i in 0...files.length
    next unless files[i]

    path = g.src.files[i].path
    size = path.bytesize + 1
    out.push("@zs_file#{i} = private unnamed_addr constant [#{size} x i8] #{quoted_bytes(path, true)}\n")
  end
  table = numbers.map do |n|
    s = g.starts[n]
    "{ ptr, i32, i32 } { ptr @zs_file#{s.file}, i32 #{n}, i32 #{s.line} }"
  end
  n = numbers.length
  out.push("@zs_starts = hidden constant [#{n} x { ptr, i32, i32 }] [#{table.join(", ")}]\n")
  out.push("@zs_start_count = hidden constant i64 #{n}\n")
  out.join("")
end

# The structs that a text uses, and those that are in them. The others are left
# out: they may change, and this text does not.
def _struct_types(g: Gen, text: String) -> String
  let names: Hash<String, Int> = {}
  for i in 0...g.m.structs.length
    names[struct_name(g.m, i)] = i unless g.m.structs[i].open
  end
  lines = Array.new(g.m.structs.length, "")
  let next_: Int[] = []
  _structs_in(text, names, next_)
  while not next_.empty?
    i = next_.pop
    next if lines[i] != ""

    fields = g.m.structs[i].fields.map { |f| mem(g, f.ty) }
    lines[i] = "#{struct_name(g.m, i)} = type { #{fields.join(", ")} }\n"
    _structs_in(lines[i], names, next_)
  end
  lines.join("")
end

# Adds the structs that a text names, as `%S.Point` or `%"S.a b"`.
def _structs_in(text: String, names: Hash<String, Int>, found: Int[])
  size = text.bytesize
  let seen: Hash<Int, Bool> = {}
  i = 0
  while i + 3 < size
    if text.byte(i) != 37
      i += 1
      next
    end
    stop = 0
    if text.byte(i + 1) == 83 and text.byte(i + 2) == 46
      stop = i + 3
      while stop < size and name_byte?(text.byte(stop))
        stop += 1
      end
    elsif text.byte(i + 1) == 34 and text.byte(i + 2) == 83 and text.byte(i + 3) == 46
      stop = i + 4
      while stop < size and text.byte(stop) != 34
        stop += 1
      end
      stop = [stop + 1, size].min
    end
    if stop > 0
      id = names.get(text.byteslice(i, stop - i), -1)
      if id >= 0 and not seen.has_key(id)
        seen[id] = true
        found.push(id)
      end
    end
    i += 1
  end
end
