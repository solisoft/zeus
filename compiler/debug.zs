# What a debugger or a profiler reads: which line an instruction comes from, and
# where the variables are. LLVM turns these nodes into DWARF.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./sources.zs"
import "./bits.zs"

# The one of `Cargo.toml`.
const VERSION = "1.4.1"

# The first numbers are for the kinds of memory, see `TBAA`.
const _UNIT = 100
const _NO_TYPES = 101
const _FILES = 110

# Where things are in `n`: the last number that a node has, the block that the
# lines are in, and how many of the variables are arguments.
const _NEXT = 0
const _SCOPE = 1
const _ARGS = 2

struct Debug
  n: Int[]
  # Nodes for every unit: the files and the types.
  shared: String[]
  types: Hash<String, Int>
  # The nodes of the function being written.
  nodes: Byte[]
  places: Hash<String, Int>
  declared: Bool[]
end

# What a block interrupts.
struct Outer_
  scope: Int
  args: Int
  declared: Bool[]
end

# A field of a type: its type, its size and its place in bytes.
struct Member
  name: String
  ty: Int
  size: Int
  at: Int
end

# Empty for a program without them.
def new_debug(src: Sources, wanted: Bool) -> Debug
  return Debug.new([0, 0, 0], [], {}, [], {}, []) unless wanted

  folder = quoted_name(getenv("PWD") ?? "")
  shared = [
    "!llvm.dbg.cu = !{!100}\n!llvm.module.flags = !{!102, !103}\n",
    "!#{_UNIT} = distinct !DICompileUnit(language: DW_LANG_C99, file: !#{_FILES}, producer: \"zeus #{VERSION}\", ",
    "isOptimized: true, runtimeVersion: 0, emissionKind: FullDebug, nameTableKind: None)\n",
    "!#{_NO_TYPES} = !DISubroutineType(types: !{null})\n",
    "!102 = !{i32 2, !\"Debug Info Version\", i32 3}\n!103 = !{i32 7, !\"Dwarf Version\", i32 5}\n"
  ]
  for i in 0...src.files.length
    shared.push("!#{_FILES + i} = !DIFile(filename: #{quoted_name(src.files[i].path)}, directory: #{folder})\n")
  end
  Debug.new([_FILES + src.files.length, 0, 0], shared, {}, [], {}, [])
end

def _node(d: Debug, text: String) -> Int
  d.n[_NEXT] += 1
  line = "!#{d.n[_NEXT]} = #{text}\n"
  for i in 0...line.bytesize
    d.nodes.push(line.byte(i).to_byte)
  end
  d.n[_NEXT]
end

# The program of a function or of a block, in the debugger.
def _program(d: Debug, src: Sources, name: String, offset: Int, local: String) -> Int
  at = place(src, offset)
  file = _FILES + at.file
  _node(
    d,
    "distinct !DISubprogram(name: #{quoted_name(name)}, scope: !#{file}, file: !#{file}, line: #{at.line}, " +
    "type: !#{_NO_TYPES}, scopeLine: #{at.line}, spFlags: #{local}DISPFlagDefinition | DISPFlagOptimized, " +
    "unit: !#{_UNIT})"
  )
end

def _declare_none(d: Debug, count: Int)
  d.declared.clear
  for i in 0...count
    d.declared.push(false)
  end
end

# Starts a function, and gives the node to attach to it.
def debug_function(d: Debug, f: TFn, src: Sources) -> Int
  d.n[_SCOPE] = _program(d, src, f.name, f.at.start, "")
  _declare_none(d, f.vars.length)
  d.n[_ARGS] = f.params.length
  d.n[_SCOPE]
end

# What a block that is compiled as a function interrupts. Give it to
# `debug_back`.
def debug_outer(d: Debug) -> Outer_
  Outer_.new(d.n[_SCOPE], d.n[_ARGS], d.declared.slice(0))
end

def debug_block(d: Debug, f: TFn, at: Span, src: Sources) -> Int
  node = _program(d, src, "block in #{f.name}", at.start, "DISPFlagLocalToUnit | ")
  d.n[_SCOPE] = node
  d.n[_ARGS] = 0
  _declare_none(d, f.vars.length)
  node
end

def debug_back(d: Debug, outer: Outer_)
  d.n[_SCOPE] = outer.scope
  d.n[_ARGS] = outer.args
  for i in 0...outer.declared.length
    d.declared[i] = outer.declared[i]
  end
end

# Enters a block, whose variables end with it. Give back what this returns to
# `debug_leave`.
def debug_enter(d: Debug, at: Span, src: Sources) -> Int
  p = place(src, at.start)
  outer = d.n[_SCOPE]
  file = _FILES + p.file
  text = "distinct !DILexicalBlock(scope: !#{outer}, file: !#{file}, line: #{p.line}, column: #{p.column})"
  d.n[_SCOPE] = _node(d, text)
  outer
end

def debug_leave(d: Debug, outer: Int)
  d.n[_SCOPE] = outer
end

# The node of a position in the current block.
def debug_place(d: Debug, offset: Int, src: Sources) -> Int
  p = place(src, offset)
  scope = d.n[_SCOPE]
  key = "#{p.line}:#{p.column}:#{scope}"
  old = d.places.get(key)
  return old if old != nil

  n = _node(d, "!DILocation(line: #{p.line}, column: #{p.column}, scope: !#{scope})")
  d.places[key] = n
  n
end

# The node of a variable, the first time the variable is met, or -1.
def debug_variable(d: Debug, m: Module, f: TFn, v: Int, at: Span, src: Sources) -> Int
  return -1 if d.declared[v]

  d.declared[v] = true
  p = place(src, at.start)
  ty = _debug_ty(d, m, f.vars[v].ty)
  arg = ""
  arg = "arg: #{v + 1}, " if v < d.n[_ARGS]
  _node(
    d,
    "!DILocalVariable(name: #{quoted_name(f.vars[v].name)}, #{arg}scope: !#{d.n[_SCOPE]}, " +
    "file: !#{_FILES + p.file}, line: #{p.line}, type: !#{ty})"
  )
end

# ---- types ------------------------------------------------------------------

def _shared_node(d: Debug, id: Int, text: String) -> Int
  d.shared.push_copy("!#{id} = #{text}\n")
  id
end

def _new_id(d: Debug) -> Int
  d.n[_NEXT] += 1
  d.n[_NEXT]
end

def _pointer(d: Debug, to: Int) -> Int
  _shared_node(d, _new_id(d), "!DIDerivedType(tag: DW_TAG_pointer_type, baseType: !#{to}, size: 64)")
end

# A type made of these members.
def _composite(d: Debug, id: Int, name: String, size: Int, members: Member[]) -> Int
  let list: String[] = []
  for one in members
    member = _new_id(d)
    _shared_node(
      d,
      member,
      "!DIDerivedType(tag: DW_TAG_member, name: #{quoted_name(one.name)}, scope: !#{id}, baseType: !#{one.ty}, " +
      "size: #{one.size * 8}, offset: #{one.at * 8})"
    )
    list.push("!#{member}")
  end
  _shared_node(
    d,
    id,
    "distinct !DICompositeType(tag: DW_TAG_structure_type, name: #{quoted_name(name)}, size: #{size * 8}, " +
    "elements: !{#{list.join(", ")}})"
  )
end

def _basic(name: String, bits: Int, code: String) -> String
  "!DIBasicType(name: \"#{name}\", size: #{bits}, encoding: DW_ATE_#{code})"
end

def _debug_ty(d: Debug, m: Module, t: Int) -> Int
  name = ty_name(m, t)
  old = d.types.get(name)
  return old if old != nil

  # Known before its parts are: an array of a struct can be inside it.
  id = _new_id(d)
  d.types[name] = id
  match m.types.forms[t]
    TyForm.Basic => _debug_basic(d, m, t, id, name),
    TyForm.Array(item) => begin
      of = _debug_ty(d, m, item)
      int = _debug_ty(d, m, INT)
      data = _pointer(d, of)
      header = _new_id(d)
      _composite(d, header, name, 32, [Member.new("data", data, 8, 0), Member.new("length", int, 8, 8)])
      _shared_node(d, id, "!DIDerivedType(tag: DW_TAG_pointer_type, baseType: !#{header}, size: 64)")
    end
    TyForm.Hash(k, v) => begin
      pair = _new_id(d)
      header = _new_id(d)
      _fields(d, m, pair, "pair", [Slot.new("there", INT), Slot.new("key", k), Slot.new("value", v)], -1)
      pairs = _pointer(d, pair)
      int = _debug_ty(d, m, INT)
      members = [Member.new("pairs", pairs, 8, 0), Member.new("used", int, 8, 8), Member.new("length", int, 8, 48)]
      _composite(d, header, name, 64, members)
      _shared_node(d, id, "!DIDerivedType(tag: DW_TAG_pointer_type, baseType: !#{header}, size: 64)")
    end
    TyForm.Struct(s) => begin
      decl = m.structs[s]
      kind = -1
      kind = _debug_variants(d, m, name, decl) unless decl.variants.empty?
      _fields(d, m, id, name, decl.fields, kind)
    end
    TyForm.Opt(of) => _fields(d, m, id, name, [Slot.new("there", BOOL), Slot.new("value", of)], -1),
    TyForm.Fn(_, _) => _shared_node(d, id, _basic(name, 64, "signed")),
  end
end

def _debug_variants(d: Debug, m: Module, name: String, decl: TStruct) -> Int
  let list: String[] = []
  for k in 0...decl.variants.length
    text = "!DIEnumerator(name: #{quoted_name(decl.variants[k].name)}, value: #{k}, isUnsigned: true)"
    list.push("!#{_shared_node(d, _new_id(d), text)}")
  end
  byte = _debug_ty(d, m, BYTE)
  title = quoted_name("#{name}.variant")
  _shared_node(
    d,
    _new_id(d),
    "!DICompositeType(tag: DW_TAG_enumeration_type, name: #{title}, baseType: !#{byte}, size: 8, " +
    "elements: !{#{list.join(", ")}})"
  )
end

def _debug_basic(d: Debug, m: Module, t: Int, id: Int, name: String) -> Int
  if lanes_ty?(t)
    lane = _debug_ty(d, m, lane_ty(t))
    range = _new_id(d)
    _shared_node(d, range, "!DISubrange(count: #{lane_count(t)})")
    text = "!DICompositeType(tag: DW_TAG_array_type, baseType: !#{lane}, size: 256, flags: DIFlagVector, " +
    "elements: !{!#{range}})"
    return _shared_node(d, id, text)
  end
  if t == STR
    char = _new_id(d)
    _shared_node(d, char, "!DIBasicType(name: \"char\", size: 8, encoding: DW_ATE_signed_char)")
    text = _pointer(d, char)
    int = _debug_ty(d, m, INT)
    return _composite(d, id, name, 16, [Member.new("ptr", text, 8, 0), Member.new("length", int, 8, 8)])
  end
  text = case t
  when FLOAT then _basic(name, 64, "float")
  when FLOAT32 then _basic(name, 32, "float")
  when FLOAT16 then _basic(name, 16, "float")
  when BOOL then _basic(name, 8, "boolean")
  when BYTE then _basic(name, 8, "unsigned")
  when INT8 then _basic(name, 8, "signed")
  when INT16 then _basic(name, 16, "signed")
  when INT32 then _basic(name, 32, "signed")
  else _basic(name, 64, "signed")
  end
  _shared_node(d, id, text)
end

# `kind` is the type of the first one, for an enum, or -1.
def _fields(d: Debug, m: Module, id: Int, name: String, fields: Slot[], kind: Int) -> Int
  # How LLVM lays out a struct, in bytes.
  let members: Member[] = []
  stop = 0
  align = 1
  for i in 0...fields.length
    t = fields[i].ty
    a = _align_of(m, t)
    at = (stop + a - 1) / a * a
    size = _bytes_of(m, t)
    ty = kind
    ty = _debug_ty(d, m, t) if i > 0 or kind < 0
    members.push(Member.new(fields[i].name, ty, size, at))
    stop = at + size
    align = a if a > align
  end
  _composite(d, id, name, (stop + align - 1) / align * align, members)
end

def _bytes_of(m: Module, t: Int) -> Int
  match m.types.forms[t]
    TyForm.Struct(s) => _bytes_in(m, m.structs[s].fields.map { |f| f.ty }),
    TyForm.Opt(of) => _bytes_in(m, [BOOL, of]),
    TyForm.Basic => begin
      case t
      when FLOAT32, INT32 then 4
      when INT16, FLOAT16 then 2
      when BOOL, BYTE, INT8 then 1
      when STR then 16
      when FLOAT32X8, FLOATX4 then 32
      else 8
      end
    end
    _ => 8,
  end
end

def _bytes_in(m: Module, all: Int[]) -> Int
  stop = 0
  align = 1
  for t in all
    a = _align_of(m, t)
    stop = (stop + a - 1) / a * a + _bytes_of(m, t)
    align = a if a > align
  end
  (stop + align - 1) / align * align
end

def _align_of(m: Module, t: Int) -> Int
  match m.types.forms[t]
    TyForm.Struct(s) => begin
      most = 1
      for f in m.structs[s].fields
        a = _align_of(m, f.ty)
        most = a if a > most
      end
      most
    end
    TyForm.Opt(of) => _align_of(m, of),
    TyForm.Basic => begin
      return 4 if t == FLOAT32X8

      least = _bytes_of(m, t)
      least = 8 if least > 8
      least
    end
    _ => 8,
  end
end
