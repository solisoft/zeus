# The code of the graphics card for a program without a browser: Vulkan takes SPIR-V,
# a binary form, where a browser takes the text that `card.zs` writes.
#
# This reads that text, which is a small part of WGSL, and only that: what it does not
# know is a bug here. It also knows a few things that WGSL has not, for the cards that
# multiply matrices: numbers of 16 bits, matrices of 16 by 16, and what the turns of a
# group share.
import "./gen.zs"

# The types of the text, by their place in `kinds`. The one of a variable in memory is
# what it holds. The bytes are only in a matrix.
const _VOID = 0
const _BOOL = 1
const _I32 = 2
const _U32 = 3
const _F32 = 4
const _F16 = 5
const _I8 = 6

# What the others are made of: a matrix of 16 by 16, whose parts are in the turns of a
# group, and that is on the left of a product, on its right, or in its sums (`n`);
# `vec2u`, `vec2f` and `vec3u`; an array; a structure, by its number.
const _BASIC = 0
const _GRID = 1
const _VECTOR = 2
const _ARRAY = 3
const _STRUCT = 4

struct CardKind
  what: Int
  of: Int
  n: Int
end

# A value, by its number in the binary.
struct CardValue
  id: Int
  kind: Int
end

# Where a variable is.
const _INPUT = 1
const _UNIFORM = 2
const _GROUP = 4
const _PRIVATE = 6
const _LOCAL = 7
const _STORAGE = 12

# A name: a `let` or a parameter, whose `class_` is 0, or a variable. For an array of
# the program, `kind` is the one of an element, and the variable a structure with the
# array in it.
struct CardName
  word: Int
  id: Int
  kind: Int
  class_: Int
  # The one that had this name around it, or -1.
  before: Int
end

# A place to read or to write, with the numbers of indexes from what `id` is to what is
# meant.
struct CardPlace
  id: Int
  kind: Int
  class_: Int
  path: Int[]
end

struct CardFunction
  id: Int
  params: Int[]
  kinds: Int[]
  back: Int
  # Where its body starts in the text.
  body: Int
end

struct CardStruct
  names: Int[]
  kinds: Int[]
end

# ---- the names of the instructions ------------------------------------------

const _EXTENSION = 10
const _EXT_INST_IMPORT = 11
const _EXT_INST = 12
const _MEMORY_MODEL = 14
const _ENTRY_POINT = 15
const _EXECUTION_MODE = 16
const _CAPABILITY = 17
const _TYPE_VOID = 19
const _TYPE_BOOL = 20
const _TYPE_INT = 21
const _TYPE_FLOAT = 22
const _TYPE_VECTOR = 23
const _TYPE_ARRAY = 28
const _TYPE_RUNTIME_ARRAY = 29
const _TYPE_STRUCT = 30
const _TYPE_POINTER = 32
const _TYPE_FUNCTION = 33
const _CONSTANT_TRUE = 41
const _CONSTANT_FALSE = 42
const _CONSTANT = 43
const _CONSTANT_NULL = 46
const _FUNCTION = 54
const _FUNCTION_PARAMETER = 55
const _FUNCTION_END = 56
const _FUNCTION_CALL = 57
const _VARIABLE = 59
const _LOAD = 61
const _STORE = 62
const _ACCESS_CHAIN = 65
const _DECORATE = 71
const _MEMBER_DECORATE = 72
const _COMPOSITE_CONSTRUCT = 80
const _COMPOSITE_EXTRACT = 81
const _CONVERT_F_TO_S = 110
const _CONVERT_S_TO_F = 111
const _CONVERT_U_TO_F = 112
const _CONVERT_F = 115
const _QUANTIZE_TO_F16 = 116
const _BITCAST = 124
const _S_NEGATE = 126
const _F_NEGATE = 127
const _I_ADD = 128
const _I_SUB = 130
const _I_MUL = 132
const _S_DIV = 135
const _LOGICAL_EQUAL = 164
const _LOGICAL_NOT_EQUAL = 165
const _LOGICAL_OR = 166
const _LOGICAL_AND = 167
const _LOGICAL_NOT = 168
const _SELECT = 169
const _BIT_NOT = 200
const _BITS_SIGNED = 202
const _BITS_UNSIGNED = 203
const _BARRIER = 224
const _ATOMIC_LOAD = 227
const _ATOMIC_STORE = 228
const _ATOMIC_AND = 240
const _ATOMIC_OR = 241
const _PHI = 245
const _LOOP_MERGE = 246
const _SELECTION_MERGE = 247
const _LABEL = 248
const _BRANCH = 249
const _BRANCH_CONDITIONAL = 250
const _RETURN = 253
const _RETURN_VALUE = 254
const _UNREACHABLE = 255
const _S_DOT = 4450
const _U_DOT = 4451
const _TYPE_GRID = 4456
const _LOAD_GRID = 4457
const _STORE_GRID = 4458
const _MULTIPLY_GRIDS = 4459

# The functions of `GLSL.std.450` that take numbers with a point, and give one, or 0.
def _maths(name: String) -> Int
  case name
  when "floor" then 8
  when "ceil" then 9
  when "sin" then 13
  when "cos" then 14
  when "tan" then 15
  when "asin" then 16
  when "acos" then 17
  when "atan" then 18
  when "sinh" then 19
  when "cosh" then 20
  when "tanh" then 21
  when "atan2" then 25
  when "pow" then 26
  when "exp" then 27
  when "log" then 28
  when "log2" then 30
  when "sqrt" then 31
  when "length" then 66
  else 0
  end
end

const _F_ABS = 4
const _S_ABS = 5
const _U_MIN = 38
const _S_MIN = 39
const _PACK_HALVES = 58
const _UNPACK_HALVES = 62

# The operators of two sides, from those that hold the least to the most.
const _LEVELS = 9

def _signs(level: Int) -> String[]
  case level
  when 0 then["||"]
  when 1 then["&&"]
  when 2 then["|"]
  when 3 then["^"]
  when 4 then["&"]
  when 5 then["==", "!="]
  when 6 then["<", "<=", ">", ">="]
  when 7 then["<<", ">>"]
  else ["+", "-"]
  end
end

# ---- the writer -------------------------------------------------------------

struct WordsNow
  at: Int
  # How many numbers are taken.
  next_: Int
  # The block of the lines, or -1 after a jump.
  block: Int
  # How many things were done that count even if nothing uses their value.
  acts: Int
  # It multiplies four numbers of 8 bits at a time.
  fours: Bool
  # It has numbers of 16 bits, and of 8 bits in matrices.
  halves: Bool
  bytes: Bool
  grids: Bool
  # What the card gives: the function that has it, its name there, and the variable.
  input: Int
  input_name: Int
  input_id: Int
  input_kind: Int
end

struct Words
  # The text: the number of each word, and is nothing between it and the one before?
  tokens: Int[]
  close: Bool[]
  texts: String[]
  numbers_of: Hash<String, Int>
  decorations: Int[]
  # The types, the constants and the variables of the module.
  globals: Int[]
  # What `globals` has, by all of it but its own number.
  known: Hash<String, Int>
  # The whole numbers of the text.
  numbers: Hash<Int, Int>
  kinds: CardKind[]
  structs: CardStruct[]
  struct_of: Hash<Int, Int>
  # The names, each after those around it, and the last one of each word.
  names: CardName[]
  last: Hash<Int, Int>
  fns: Hash<Int, CardFunction>
  # The functions that something calls, to write.
  called: Int[]
  out: Int[]
  # The variables of the function, and its lines.
  locals: Int[]
  body: Int[]
  # Where `break` and `continue` go.
  ends: Int[]
  nexts: Int[]
  now: WordsNow[]
end

# The binary of a loop that `card.zs` wrote, or nothing.
def spirv_words(code: String) -> Int[]
  return [] if code == ""

  try
    return _all_words(code)
  catch
    return []
  end
end

def _new_words -> Words
  w = Words.new(
    tokens: [],
    close: [],
    texts: [],
    numbers_of: {},
    decorations: [],
    globals: [],
    known: {},
    numbers: {},
    kinds: [],
    structs: [],
    struct_of: {},
    names: [],
    last: {},
    fns: {},
    called: [],
    out: [],
    locals: [],
    body: [],
    ends: [],
    nexts: [],
    now: [WordsNow.new(0, 1, -1, 0, false, false, false, false, -1, -1, 0, 0)]
  )
  for i in _VOID.._I8
    w.kinds.push(CardKind.new(_BASIC, i, 0))
  end
  w
end

def _all_words(code: String) -> Int[]
  w = _new_words()
  _read(w, code)
  maths = _fresh(w)
  size = _module(w)
  main = _call_later(w, _word(w, "main"))
  n = 0
  while n < w.called.length
    _function(w, w.called[n], maths)
    n += 1
  end

  # The version 1.3, that Vulkan 1.1 takes.
  let all: Int[] = [0x07230203, 0x00010300, 0, w.now[0].next_, 0]
  let needs: Int[] = [1]  # Shader
  let names: String[] = []
  if w.now[0].fours
    needs = needs + [6019, 6018]  # DotProduct, DotProductInput4x8BitPacked
    names.push("SPV_KHR_integer_dot_product")
  end
  if w.now[0].halves
    needs = needs + [9, 4433]  # Float16, StorageBuffer16BitAccess
    names.push("SPV_KHR_16bit_storage")
  end
  needs.push(39) if w.now[0].bytes  # Int8
  if w.now[0].grids
    needs = needs + [6022, 5345]  # CooperativeMatrixKHR, VulkanMemoryModel
    names.push("SPV_KHR_cooperative_matrix")
    names.push("SPV_KHR_vulkan_memory_model")
  end
  for x in needs
    _put(all, _CAPABILITY, [x])
  end
  for name in names
    _put(all, _EXTENSION, _letters(name))
  end
  _put(all, _EXT_INST_IMPORT, [maths] + _letters("GLSL.std.450"))
  model = 1
  model = 3 if w.now[0].grids
  _put(all, _MEMORY_MODEL, [0, model])  # Logical, then Vulkan or GLSL450
  entry = [5, main] + _letters("main")  # GLCompute
  entry.push(w.now[0].input_id) if w.now[0].input == _word(w, "main")
  _put(all, _ENTRY_POINT, entry)
  _put(all, _EXECUTION_MODE, [main, 17, size[0], size[1], 1])  # LocalSize
  _append(all, w.decorations)
  _append(all, w.globals)
  _append(all, w.out)
  all
end

def _put(to: Int[], code: Int, with: Int[])
  to.push((with.length + 1) << 16 | code)
  for x in with
    to.push(x)
  end
end

def _append(to: Int[], more: Int[])
  for x in more
    to.push(x)
  end
end

# A name in the binary: its letters by four, and a zero at the end.
def _letters(s: String) -> Int[]
  let out: Int[] = []
  for i in 0..s.bytesize / 4
    word = 0
    for k in 0...4
      at = 4 * i + k
      word = word | s.byte(at) << 8 * k if at < s.bytesize
    end
    out.push(word)
  end
  out
end

# The number of a word of the text.
def _word(w: Words, text: String) -> Int
  n = w.numbers_of.get(text, -1)
  return n if n >= 0

  n = w.texts.length
  w.texts.push_copy(text)
  w.numbers_of[w.texts[n]] = n
  n
end

def _digit?(c: Int) -> Bool
  c >= 48 and c <= 57
end

def _letter?(c: Int) -> Bool
  _digit?(c) or c >= 97 and c <= 122 or c >= 65 and c <= 90 or c == 95
end

# Those that have two signs. `>` is always alone: two of them can end a type.
def _two_signs?(a: Int, b: Int) -> Bool
  case a
  when 45 then b == 62 or b == 45
  when 60 then b == 61 or b == 60
  when 61, 33 then b == 61
  when 38 then b == 38
  when 124 then b == 124
  when 43 then b == 43
  else false
  end
end

def _read(w: Words, code: String)
  at = 0
  close = false
  while at < code.bytesize
    c = code.byte(at)
    stop = at
    if c == 32 or c == 10
      at += 1
      close = false
      next
    end
    if _digit?(c)
      # `1.5e-7f` is one number, and `x-7` is not.
      before = 32
      while stop < code.bytesize
        x = code.byte(stop)
        sign = (x == 45 or x == 43) and before == 101
        break unless _letter?(x) or x == 46 or sign

        before = x
        stop += 1
      end
    elsif _letter?(c)
      while stop < code.bytesize and _letter?(code.byte(stop))
        stop += 1
      end
    else
      stop += 1
      stop += 1 if stop < code.bytesize and _two_signs?(c, code.byte(stop))
    end
    arena
      w.tokens.push(_word(w, code.byteslice(at, stop - at)))
    end
    w.close.push(close)
    at = stop
    close = true
  end
end

# ---- the text ---------------------------------------------------------------

def _peek_word(w: Words) -> Int
  at = w.now[0].at
  return -1 if at >= w.tokens.length

  w.tokens[at]
end

def _text(w: Words, word: Int) -> String
  return "" if word < 0

  w.texts[word]
end

def _peek(w: Words) -> String
  _text(w, _peek_word(w))
end

def _take_word(w: Words) -> Int
  t = _peek_word(w)
  w.now[0].at += 1
  t
end

def _take(w: Words) -> String
  _text(w, _take_word(w))
end

def _eat?(w: Words, what: String) -> Bool
  return false if _peek(w) != what

  w.now[0].at += 1
  true
end

def _need(w: Words, what: String)
  _wrong(w, "`#{what}` is missing") unless _eat?(w, what)
end

def _wrong(w: Words, why: String)
  from = [w.now[0].at - 8, 0].max
  near = w.tokens.drop(from).take(12).map { |t| w.texts[t] }
  throw "#{why}, near `#{near.join(" ")}`"
end

# Goes after the `}` of the `{` that was just read.
def _skip(w: Words)
  depth = 1
  while depth > 0
    case _take(w)
    when "{" then depth += 1
    when "}" then depth -= 1
    when "" then _wrong(w, "a `}` is missing")
    end
  end
end

def _kind_of(w: Words, what: Int, of: Int, n: Int) -> Int
  one = CardKind.new(what, of, n)
  for i in 0...w.kinds.length
    return i if w.kinds[i] == one
  end
  w.kinds.push(one)
  w.kinds.length - 1
end

# A matrix, by the name of its type, or -1.
def _grid_kind(w: Words, name: String) -> Int
  case name
  when "left_f16" then _kind_of(w, _GRID, _F16, 0)
  when "right_f16" then _kind_of(w, _GRID, _F16, 1)
  when "sums_f16" then _kind_of(w, _GRID, _F16, 2)
  when "sums_f32" then _kind_of(w, _GRID, _F32, 2)
  when "left_i8" then _kind_of(w, _GRID, _I8, 0)
  when "right_i8" then _kind_of(w, _GRID, _I8, 1)
  when "sums_i32" then _kind_of(w, _GRID, _I32, 2)
  else -1
  end
end

# What its numbers are.
def _part(w: Words, kind: Int) -> Int
  k = w.kinds[kind]
  return k.of if k.what == _GRID

  kind
end

def _kind(w: Words) -> Int
  word = _take_word(w)
  name = _text(w, word)
  case name
  when "bool" then return _BOOL
  when "i32" then return _I32
  when "u32" then return _U32
  when "f32" then return _F32
  when "f16" then return _F16
  when "vec2u" then return _kind_of(w, _VECTOR, _U32, 2)
  when "vec2f" then return _kind_of(w, _VECTOR, _F32, 2)
  when "vec3u" then return _kind_of(w, _VECTOR, _U32, 3)
  when "atomic"
    # The operations on it are what makes the difference.
    _need(w, "<")
    of = _kind(w)
    _need(w, ">")
    return of
  when "array"
    _need(w, "<")
    of = _kind(w)
    count = 0
    count = _take(w).to_i if _eat?(w, ",")
    _need(w, ">")
    return _kind_of(w, _ARRAY, of, count)
  end
  i = w.struct_of.get(word, -1)
  return _kind_of(w, _STRUCT, i, 0) if i >= 0

  grid = _grid_kind(w, name)
  _wrong(w, "no type is called `#{name}`") if grid < 0
  grid
end

# Everything outside the functions. Gives the size of a group.
def _module(w: Words) -> Int[]
  size = [1, 1]
  while true
    # `@binding(2)`, `@workgroup_size(8, 8)`
    binding = 0
    while _eat?(w, "@")
      name = _take(w)
      let numbers: Int[] = []
      while _eat?(w, of_two(numbers.empty?, "(", ","))
        numbers.push(_take(w).to_i)
      end
      case name
      when "compute", "group" then binding = binding
      when "binding" then binding = numbers[0]
      when "workgroup_size"
        numbers.push(1) if numbers.length == 1
        size = [numbers[0], numbers[1]]
        numbers = size
      else _wrong(w, "this attribute is new")
      end
      _need(w, ")") unless numbers.empty?
    end
    case _take(w)
    when "" then return size
    when "struct" then _struct(w)
    when "var" then _variable(w, binding)
    when "fn" then _header(w)
    else _wrong(w, "this is not known outside a function")
    end
  end
  size
end

def _struct(w: Words)
  name = _take_word(w)
  let names: Int[] = []
  let kinds: Int[] = []
  _need(w, "{")
  while not _eat?(w, "}")
    names.push(_take_word(w))
    _need(w, ":")
    kinds.push(_kind(w))
    _eat?(w, ",")
  end
  w.struct_of[name] = w.structs.length
  w.structs.push(CardStruct.new(names, kinds))
end

def _variable(w: Words, binding: Int)
  _need(w, "<")
  class_ = 0
  case _take(w)
  when "uniform" then class_ = _UNIFORM
  when "storage" then class_ = _STORAGE
  when "private" then class_ = _PRIVATE
  when "workgroup" then class_ = _GROUP
  else _wrong(w, "this kind of variable is new")
  end
  reads = _eat?(w, ",") and _take(w) == "read"
  _need(w, ">")
  name = _take_word(w)
  _need(w, ":")
  kind = _kind(w)
  _need(w, ";")
  _name(w, name, _shared(w, kind, class_, binding, reads), kind, class_)
end

# The first line of a function, whose body waits until something calls it.
def _header(w: Words)
  name = _take_word(w)
  let params: Int[] = []
  let kinds: Int[] = []
  _need(w, "(")
  while not _eat?(w, ")")
    input = _eat?(w, "@")
    if input
      while _take(w) != ")"
        _wrong(w, "a `)` is missing") if _peek(w) == ""
      end
    end
    param = _take_word(w)
    _need(w, ":")
    kind = _kind(w)
    if input
      ty = _pointer(w, _INPUT, kind)
      id = _fresh(w)
      _put(w.globals, _VARIABLE, [ty, id, _INPUT])
      _put(w.decorations, _DECORATE, [id, 11, 28])  # BuiltIn GlobalInvocationId
      w.now[0].input = name
      w.now[0].input_name = param
      w.now[0].input_id = id
      w.now[0].input_kind = kind
    else
      params.push(param)
      kinds.push(kind)
    end
    _eat?(w, ",")
  end
  back = _VOID
  back = _kind(w) if _eat?(w, "->")
  _need(w, "{")
  id = _fresh(w)
  w.fns[name] = CardFunction.new(id, params, kinds, back, w.now[0].at)
  _skip(w)
end

# ---- the types and the constants --------------------------------------------

def _fresh(w: Words) -> Int
  w.now[0].next_ += 1
  w.now[0].next_ - 1
end

# A type, or a constant of the type `ty` when there is one: always the same number for
# the same one.
def _global(w: Words, code: Int, ty: Int, with: Int[]) -> Int
  key = "#{code} #{ty} #{with.join(" ")}"
  id = w.known.get(key, 0)
  return id if id > 0

  id = _fresh(w)
  if ty > 0
    _put(w.globals, code, [ty, id] + with)
  else
    _put(w.globals, code, [id] + with)
  end
  w.known[key] = id
  id
end

def _ty(w: Words, kind: Int) -> Int
  case kind
  when _VOID then return _global(w, _TYPE_VOID, 0, [])
  when _BOOL then return _global(w, _TYPE_BOOL, 0, [])
  when _I32 then return _global(w, _TYPE_INT, 0, [32, 1])
  when _U32 then return _global(w, _TYPE_INT, 0, [32, 0])
  when _F32 then return _global(w, _TYPE_FLOAT, 0, [32])
  when _F16
    w.now[0].halves = true
    return _global(w, _TYPE_FLOAT, 0, [16])
  when _I8
    w.now[0].bytes = true
    return _global(w, _TYPE_INT, 0, [8, 1])
  end
  k = w.kinds[kind]
  case k.what
  when _GRID
    w.now[0].grids = true
    of = _ty(w, k.of)
    group = _number(w, 3)  # Subgroup
    size = _number(w, 16)
    return _global(w, _TYPE_GRID, 0, [of, group, size, size, _number(w, k.n)])
  when _VECTOR then return _global(w, _TYPE_VECTOR, 0, [_ty(w, k.of), k.n])
  when _ARRAY
    of = _ty(w, k.of)
    return _global(w, _TYPE_ARRAY, 0, [of, _number(w, k.n)])
  end
  _global(w, _TYPE_STRUCT, 0, w.structs[k.of].kinds.map { |x| _ty(w, x) })
end

def _pointer(w: Words, class_: Int, to: Int) -> Int
  _global(w, _TYPE_POINTER, 0, [class_, _ty(w, to)])
end

def _constant(w: Words, kind: Int, bits: Int) -> CardValue
  id = _global(w, _CONSTANT, _ty(w, kind), [bits])
  w.numbers[id] = bits if kind == _I32
  CardValue.new(id, kind)
end

def _number(w: Words, n: Int) -> Int
  _constant(w, _U32, n).id
end

def _truth(w: Words, is: Bool) -> CardValue
  code = _CONSTANT_FALSE
  code = _CONSTANT_TRUE if is
  CardValue.new(_global(w, code, _ty(w, _BOOL), []), _BOOL)
end

# What a variable without a value has.
def _zero(w: Words, kind: Int) -> CardValue
  CardValue.new(_global(w, _CONSTANT_NULL, _ty(w, kind), []), kind)
end

# A variable of the module. What the program gives is in a structure, with the place of
# each thing in it.
def _shared(w: Words, kind: Int, class_: Int, binding: Int, reads: Bool) -> Int
  if class_ == _PRIVATE
    ty = _pointer(w, class_, kind)
    zero = _zero(w, kind).id
    id = _fresh(w)
    _put(w.globals, _VARIABLE, [ty, id, class_, zero])
    return id
  end
  if class_ == _GROUP
    ty = _pointer(w, class_, kind)
    id = _fresh(w)
    _put(w.globals, _VARIABLE, [ty, id, class_])
    return id
  end
  let fields: Int[] = []
  k = w.kinds[kind]
  case k.what
  when _STRUCT
    for x in w.structs[k.of].kinds
      fields.push(_ty(w, x))
    end
  when _ARRAY
    of = _ty(w, k.of)
    many = w.known.get("many #{of}", 0)
    if many == 0
      many = _fresh(w)
      _put(w.globals, _TYPE_RUNTIME_ARRAY, [many, of])
      size = 4
      size = 2 if k.of == _F16
      size = 4 * w.kinds[k.of].n if w.kinds[k.of].what == _VECTOR
      _put(w.decorations, _DECORATE, [many, 6, size])  # ArrayStride
      w.known["many #{of}"] = many
    end
    fields.push(many)
  else fields.push(_ty(w, kind))
  end
  whole = _fresh(w)
  _put(w.globals, _TYPE_STRUCT, [whole] + fields)
  _put(w.decorations, _DECORATE, [whole, 2])  # Block
  for i in 0...fields.length
    _put(w.decorations, _MEMBER_DECORATE, [whole, i, 35, 4 * i])  # Offset
  end
  ty = _global(w, _TYPE_POINTER, 0, [class_, whole])
  id = _fresh(w)
  _put(w.globals, _VARIABLE, [ty, id, class_])
  _put(w.decorations, _DECORATE, [id, 34, 0])  # DescriptorSet
  _put(w.decorations, _DECORATE, [id, 33, binding])
  # Restrict: no two are the same memory. Then NonWritable.
  _put(w.decorations, _DECORATE, [id, 19]) if class_ == _STORAGE
  _put(w.decorations, _DECORATE, [id, 24]) if reads
  id
end

# ---- the lines --------------------------------------------------------------

def _line(w: Words, code: Int, with: Int[])
  # Nothing comes here after a jump, and the lines need a block all the same.
  _label(w, _fresh(w)) if w.now[0].block < 0
  _put(w.body, code, with)
end

def _value(w: Words, code: Int, kind: Int, with: Int[]) -> CardValue
  ty = _ty(w, kind)
  id = _fresh(w)
  _line(w, code, [ty, id] + with)
  CardValue.new(id, kind)
end

def _label(w: Words, id: Int)
  _put(w.body, _LABEL, [id])
  w.now[0].block = id
end

# The last line of a block.
def _end(w: Words, code: Int, with: Int[])
  _line(w, code, with)
  w.now[0].block = -1
end

# Goes there, unless the lines already went elsewhere.
def _jump(w: Words, to: Int)
  _end(w, _BRANCH, [to]) if w.now[0].block >= 0
end

# The number of a function, which will be written.
def _call_later(w: Words, name: Int) -> Int
  _wrong(w, "no function is called `#{_text(w, name)}`") unless w.fns.has_key(name)
  w.called.push(name) unless w.called.includes?(name)
  w.fns[name].id
end

def _name(w: Words, word: Int, id: Int, kind: Int, class_: Int)
  before = w.last.get(word, -1)
  w.last[word] = w.names.length
  w.names.push(CardName.new(word, id, kind, class_, before))
end

# Forgets the names after the first ones.
def _forget(w: Words, count: Int)
  while w.names.length > count
    one = w.names.pop
    w.last[one.word] = one.before
  end
end

def _function(w: Words, name: Int, maths: Int)
  f = w.fns[name]
  w.now[0].at = f.body
  outside = w.names.length
  if w.now[0].input == name
    _name(w, w.now[0].input_name, w.now[0].input_id, w.now[0].input_kind, _INPUT)
  end
  result = _ty(w, f.back)
  types = f.kinds.map { |k| _ty(w, k) }
  whole = _global(w, _TYPE_FUNCTION, 0, [result] + types)
  _put(w.out, _FUNCTION, [result, f.id, 0, whole])
  for i in 0...types.length
    id = _fresh(w)
    _put(w.out, _FUNCTION_PARAMETER, [types[i], id])
    _name(w, f.params[i], id, f.kinds[i], 0)
  end
  first = _fresh(w)
  _put(w.out, _LABEL, [first])
  w.now[0].block = first
  _lines(w, maths)
  _forget(w, outside)
  if w.now[0].block >= 0
    # A function with a result has returned before.
    code = _UNREACHABLE
    code = _RETURN if f.back == _VOID
    _end(w, code, [])
  end
  _append(w.out, w.locals)
  _append(w.out, w.body)
  w.locals.clear
  w.body.clear
  _put(w.out, _FUNCTION_END, [])
end

# Lines until their `}`, with their own names.
def _lines(w: Words, maths: Int)
  outside = w.names.length
  while not _eat?(w, "}")
    _statement(w, maths)
  end
  _forget(w, outside)
end

def _statement(w: Words, maths: Int)
  what = _peek(w)
  case what
  when "" then _wrong(w, "a `}` is missing")
  when "let"
    w.now[0].at += 1
    name = _take_word(w)
    _need(w, "=")
    x = _expr(w, maths)
    _name(w, name, x.id, x.kind, 0)
  when "var"
    w.now[0].at += 1
    name = _take_word(w)
    kind = -1
    kind = _kind(w) if _eat?(w, ":")
    x = CardValue.new(0, 0)
    if kind >= 0 and _peek(w) != "="
      x = _zero(w, kind)
    else
      _need(w, "=")
      x = _expr(w, maths)
    end
    ty = _pointer(w, _LOCAL, x.kind)
    id = _fresh(w)
    _put(w.locals, _VARIABLE, [ty, id, _LOCAL])
    _line(w, _STORE, [id, x.id])
    _name(w, name, id, x.kind, _LOCAL)
  when "{"
    w.now[0].at += 1
    _lines(w, maths)
    return
  when "if"
    _choice(w, maths)
    return
  when "loop"
    w.now[0].at += 1
    _need(w, "{")
    _repeat(w, maths)
    return
  when "for"
    _count(w, maths)
    return
  when "return"
    w.now[0].at += 1
    if _peek(w) == ";"
      _end(w, _RETURN, [])
    else
      x = _expr(w, maths)
      _end(w, _RETURN_VALUE, [x.id])
    end
  when "break", "continue"
    w.now[0].at += 1
    _wrong(w, "no loop is around it") if w.ends.empty?
    to = w.nexts[-1]
    to = w.ends[-1] if what == "break"
    _end(w, _BRANCH, [to])
  else _simple(w, maths)
  end
  _need(w, ";")
end

# What can also be the step of a `for`: an assignment, or a call.
def _simple(w: Words, maths: Int)
  if _eat?(w, "_")
    _need(w, "=")
    _expr(w, maths)
    return
  end
  at = w.now[0].at
  if at + 1 < w.tokens.length and _text(w, w.tokens[at + 1]) == "("
    _expr(w, maths)
    return
  end
  place = _place(w, maths)
  id = _address(w, place)
  x = CardValue.new(0, 0)
  if _eat?(w, "++")
    now = _value(w, _LOAD, place.kind, [id])
    one = _constant(w, place.kind, 1)
    x = _value(w, _I_ADD, place.kind, [now.id, one.id])
  else
    _need(w, "=")
    x = _expr(w, maths)
  end
  _wrong(w, "a value of an other type") if x.kind != place.kind
  _line(w, _STORE, [id, x.id] + _seen(w, place, true))
end

def _choice(w: Words, maths: Int)
  _need(w, "if")
  test = _expr(w, maths)
  yes = _fresh(w)
  no = _fresh(w)
  end_ = _fresh(w)
  _line(w, _SELECTION_MERGE, [end_, 0])
  _end(w, _BRANCH_CONDITIONAL, [test.id, yes, no])
  goes = w.body.length - 1
  _label(w, yes)
  _need(w, "{")
  _lines(w, maths)
  _jump(w, end_)
  if _eat?(w, "else")
    _label(w, no)
    _need(w, "{")
    _lines(w, maths)
    _jump(w, end_)
  else
    w.body[goes] = end_
  end
  _label(w, end_)
end

# The start of a loop: gives its first block. The one before the next turn and the one
# after the loop are the last ones of `nexts` and `ends`.
def _start(w: Words) -> Int
  head = _fresh(w)
  next_ = _fresh(w)
  end_ = _fresh(w)
  _end(w, _BRANCH, [head])
  _label(w, head)
  _line(w, _LOOP_MERGE, [end_, next_, 0])
  first = _fresh(w)
  _end(w, _BRANCH, [first])
  _label(w, first)
  w.ends.push(end_)
  w.nexts.push(next_)
  head
end

def _repeat(w: Words, maths: Int)
  head = _start(w)
  next_ = w.nexts[-1]
  _lines(w, maths)
  _jump(w, next_)
  _label(w, next_)
  _end(w, _BRANCH, [head])
  w.nexts.pop
  _label(w, w.ends.pop)
end

def _count(w: Words, maths: Int)
  _need(w, "for")
  _need(w, "(")
  outside = w.names.length
  _statement(w, maths)
  head = _start(w)
  next_ = w.nexts[-1]
  test = _expr(w, maths)
  _need(w, ";")
  inside = _fresh(w)
  _end(w, _BRANCH_CONDITIONAL, [test.id, inside, w.ends[-1]])
  # The step comes before the lines in the text, and after them here.
  step = w.now[0].at
  while not ["{", ""].includes?(_peek(w))
    w.now[0].at += 1
  end
  w.now[0].at += 1
  _label(w, inside)
  _lines(w, maths)
  _jump(w, next_)
  _label(w, next_)
  after = w.now[0].at
  w.now[0].at = step
  _simple(w, maths)
  _need(w, ")")
  w.now[0].at = after
  _end(w, _BRANCH, [head])
  _forget(w, outside)
  w.nexts.pop
  _label(w, w.ends.pop)
end

# ---- the values -------------------------------------------------------------

# A variable, and what is meant in it.
def _place(w: Words, maths: Int) -> CardPlace
  word = _take_word(w)
  i = w.last.get(word, -1)
  _wrong(w, "no variable is called `#{_text(w, word)}`") if i < 0 or w.names[i].class_ == 0

  # What the program gives is the first thing of a structure, but for the one that is a
  # structure.
  let path: Int[] = []
  one = w.names[i]
  path.push(_number(w, 0)) if one.class_ == _STORAGE
  kind = one.kind
  while true
    if _eat?(w, "[")
      at = _expr(w, maths)
      _need(w, "]")
      k = w.kinds[kind]
      _wrong(w, "this is not an array") if k.what != _ARRAY and k.what != _GRID
      kind = k.of
      path.push(at.id)
    elsif _eat?(w, ".")
      n = _field(w, kind)
      kind = _field_kind(w, kind, n)
      path.push(_number(w, n))
    else
      return CardPlace.new(one.id, kind, one.class_, path)
    end
  end
  CardPlace.new(one.id, kind, one.class_, path)
end

# The name of a field, or `x` and `y`: its number.
def _field(w: Words, of: Int) -> Int
  word = _take_word(w)
  k = w.kinds[of]
  found = -1
  found = w.structs[k.of].names.index_of(word) if k.what == _STRUCT
  if k.what == _VECTOR
    found = ["x", "y", "z"].index_of(_text(w, word))
    found = -1 if found >= k.n
  end
  _wrong(w, "nothing is called `#{_text(w, word)}` there") if found < 0
  found
end

def _field_kind(w: Words, of: Int, n: Int) -> Int
  k = w.kinds[of]
  return w.structs[k.of].kinds[n] if k.what == _STRUCT

  k.of
end

def _address(w: Words, p: CardPlace) -> Int
  # An index out of an array has to stay behind the test before it.
  w.now[0].acts += 1 if p.class_ == _STORAGE
  return p.id if p.path.empty?

  ty = _pointer(w, p.class_, p.kind)
  id = _fresh(w)
  _line(w, _ACCESS_CHAIN, [ty, id, p.id] + p.path)
  id
end

def _expr(w: Words, maths: Int) -> CardValue
  _level(w, maths, 0)
end

# The operator that comes, if it is one of these, or "".
def _operator(w: Words, of: String[]) -> String
  at = w.now[0].at
  sign = _peek(w)
  size = 1
  if sign == ">" and at + 1 < w.tokens.length and w.close[at + 1]
    after = _text(w, w.tokens[at + 1])
    if after == ">" or after == "="
      sign = ">" + after
      size = 2
    end
  end
  return "" unless of.includes?(sign)

  w.now[0].at += size
  sign
end

def _level(w: Words, maths: Int, n: Int) -> CardValue
  return _products(w, maths) if n == _LEVELS

  signs = _signs(n)
  a = _level(w, maths, n + 1)
  while true
    sign = _operator(w, signs)
    return a if sign == ""

    if n < 2
      a = _logic(w, maths, n == 1, a)
    else
      a = _binary(w, sign, a, _level(w, maths, n + 1))
    end
  end
  a
end

def _products(w: Words, maths: Int) -> CardValue
  a = _unary(w, maths)
  while true
    sign = _operator(w, ["*", "/", "%"])
    return a if sign == ""

    a = _binary(w, sign, a, _unary(w, maths))
  end
  a
end

# `and` and `or`: the second side only runs when it counts.
def _logic(w: Words, maths: Int, both: Bool, a: CardValue) -> CardValue
  acts = w.now[0].acts
  start = w.body.length
  more = _fresh(w)
  from = w.now[0].block
  w.now[0].block = more
  level = 1
  level = 2 if both
  b = _level(w, maths, level)
  _wrong(w, "this needs two conditions") if a.kind != _BOOL or b.kind != _BOOL
  if from < 0 or w.now[0].acts == acts
    # To compute it for nothing costs less than to choose.
    w.now[0].block = from
    code = _LOGICAL_OR
    code = _LOGICAL_AND if both
    return _value(w, code, _BOOL, [a.id, b.id])
  end
  second = w.body.drop(start)
  while w.body.length > start
    w.body.pop
  end
  last = w.now[0].block
  last = more if last < 0
  end_ = _fresh(w)
  _line(w, _SELECTION_MERGE, [end_, 0])
  if both
    _end(w, _BRANCH_CONDITIONAL, [a.id, more, end_])
  else
    _end(w, _BRANCH_CONDITIONAL, [a.id, end_, more])
  end
  _label(w, more)
  _append(w.body, second)
  _end(w, _BRANCH, [end_])
  _label(w, end_)
  known = _truth(w, not both).id
  _value(w, _PHI, _BOOL, [known, from, b.id, last])
end

def _unary(w: Words, maths: Int) -> CardValue
  minus = _eat?(w, "-")
  text = _peek(w)
  return _literal(w, minus) if text != "" and _digit?(text.byte(0))

  if minus
    x = _unary(w, maths)
    code = _S_NEGATE
    code = _F_NEGATE if x.kind == _F32
    return _value(w, code, x.kind, [x.id])
  end
  if _eat?(w, "!")
    x = _unary(w, maths)
    return _value(w, _LOGICAL_NOT, x.kind, [x.id])
  end
  if _eat?(w, "~")
    x = _unary(w, maths)
    return _value(w, _BIT_NOT, x.kind, [x.id])
  end
  x = _primary(w, maths)
  while _eat?(w, ".")
    n = _field(w, x.kind)
    x = _value(w, _COMPOSITE_EXTRACT, _field_kind(w, x.kind, n), [x.id, n])
  end
  x
end

def _literal(w: Words, minus: Bool) -> CardValue
  text = _take(w)
  whole = text.delete_suffix("u")
  hex = text.starts_with?("0x")
  if hex or not whole.chars.any? { |c| not _digit?(c.byte(0)) }
    bits = 0
    if hex
      bits = whole.delete_prefix("0x").to_i(16)
    else
      bits = whole.to_i
    end
    bits = (0x100000000 - bits) & 0xffffffff if minus
    kind = _I32
    kind = _U32 if whole != text
    return _constant(w, kind, bits)
  end
  x = float(text.delete_suffix("f"))
  x = -x if minus
  bits = Int32.from_bytes([x.to_f32].to_bytes)[0].to_i & 0xffffffff
  _constant(w, _F32, bits)
end

def _primary(w: Words, maths: Int) -> CardValue
  if _eat?(w, "(")
    x = _expr(w, maths)
    _need(w, ")")
    return x
  end
  word = _peek_word(w)
  name = _text(w, word)
  if name == "true" or name == "false"
    w.now[0].at += 1
    return _truth(w, name == "true")
  end
  i = w.last.get(word, -1)
  return _call(w, maths) if i < 0

  one = w.names[i]
  if one.class_ == 0
    w.now[0].at += 1
    return CardValue.new(one.id, one.kind)
  end
  place = _place(w, maths)
  from = _address(w, place)
  seen = _seen(w, place, false)
  _value(w, _LOAD, place.kind, [from] + seen)
end

def _list(w: Words, maths: Int) -> CardValue[]
  let all: CardValue[] = []
  _need(w, "(")
  while not _eat?(w, ")")
    all.push(_expr(w, maths))
    _need(w, ",") if _peek(w) != ")"
  end
  all
end

# A function of the text, one that the card has, or a type.
def _call(w: Words, maths: Int) -> CardValue
  word = _peek_word(w)
  name = _text(w, word)
  if w.fns.has_key(word)
    f = w.fns[word]
    w.now[0].at += 1
    args = _list(w, maths)
    _wrong(w, "`#{name}` has other parameters") if args.map { |a| a.kind } != f.kinds
    id = _call_later(w, word)
    w.now[0].acts += 1
    return _value(w, _FUNCTION_CALL, f.back, [id] + args.map { |a| a.id })
  end
  return _atomic(w, maths) if name.starts_with?("atomic")
  return _store_grid(w, maths) if name == "store_sums"

  if name.starts_with?("load_")
    grid = _grid_kind(w, name.delete_prefix("load_"))
    return _load_grid(w, maths, grid) if grid >= 0
  end
  if name == "bitcast"
    w.now[0].at += 1
    _need(w, "<")
    to = _kind(w)
    _need(w, ">")
    args = _list(w, maths)
    _wrong(w, "this takes one value") if args.length != 1
    return args[0] if args[0].kind == to

    return _value(w, _BITCAST, to, [args[0].id])
  end
  types = ["i32", "u32", "f32", "f16", "bool", "vec2u", "vec2f", "array"]
  unless types.includes?(name) or _grid_kind(w, name) >= 0 or w.struct_of.has_key(word)
    w.now[0].at += 1
    args = _list(w, maths)
    return _known(w, maths, name, args)
  end
  to = _kind(w)
  args = _list(w, maths)
  return _zero(w, to) if args.empty?

  k = w.kinds[to]
  let wants: Int[] = []
  case k.what
  when _STRUCT then wants = w.structs[k.of].kinds
  when _ARRAY, _VECTOR then wants = Array.new(k.n, k.of)
  else
    _wrong(w, "this makes a number of one other") if args.length != 1
    return _convert(w, args[0], to)
  end
  _wrong(w, "it has other parts") if args.map { |a| a.kind } != wants
  _value(w, _COMPOSITE_CONSTRUCT, to, args.map { |a| a.id })
end

def _convert(w: Words, x: CardValue, to: Int) -> CardValue
  k = w.kinds[to]
  return _value(w, _COMPOSITE_CONSTRUCT, to, [x.id]) if k.what == _GRID and x.kind == k.of

  a = _part(w, x.kind)
  b = _part(w, to)
  return x if a == b

  code = 0
  code = _CONVERT_F if a == _F16 and b == _F32 or a == _F32 and b == _F16
  code = _BITCAST if a == _I32 and b == _U32 or a == _U32 and b == _I32
  code = _CONVERT_S_TO_F if a == _I32 and b == _F32
  code = _CONVERT_U_TO_F if a == _U32 and b == _F32
  # The text has made sure that it fits.
  code = _CONVERT_F_TO_S if a == _F32 and b == _I32
  _wrong(w, "this does not become that") if code == 0
  _value(w, code, to, [x.id])
end

def _atomic(w: Words, maths: Int) -> CardValue
  name = _take(w)
  _need(w, "(")
  _need(w, "&")
  place = _place(w, maths)
  at = _address(w, place)
  # Between all the turns of the loop, and in no order with the rest.
  all = _number(w, 1)
  free = _number(w, 0)
  let with: Int[] = []
  with.push(_expr(w, maths).id) if _eat?(w, ",")
  _need(w, ")")
  return _value(w, _ATOMIC_LOAD, place.kind, [at, all, free]) if name == "atomicLoad" and with.empty?

  _wrong(w, "`#{name}` is new") if with.empty?
  case name
  when "atomicAnd" then return _value(w, _ATOMIC_AND, place.kind, [at, all, free, with[0]])
  when "atomicOr" then return _value(w, _ATOMIC_OR, place.kind, [at, all, free, with[0]])
  when "atomicStore" then _line(w, _ATOMIC_STORE, [at, all, free, with[0]])
  else _wrong(w, "`#{name}` is new")
  end
  CardValue.new(0, _VOID)
end

# `&a[from], step`: where a matrix starts, and how far its rows or its columns are.
def _grid_start(w: Words, maths: Int) -> CardPlace
  w.now[0].at += 1
  _need(w, "(")
  _need(w, "&")
  _place(w, maths)
end

# The number that says that they are columns, or rows.
def _grid_side(w: Words) -> Bool
  _need(w, ",")
  down = _eat?(w, "0")
  _need(w, "1") unless down
  down
end

def _side_number(w: Words, down: Bool) -> Int
  return _number(w, 1) if down

  _number(w, 0)
end

# `load_left_f16(&a[from], step, 1)`: rows of 16 numbers that follow, `step` after each
# other. With a 0 they are columns.
def _load_grid(w: Words, maths: Int, kind: Int) -> CardValue
  place = _grid_start(w, maths)
  from = _address(w, place)
  _need(w, ",")
  step = _expr(w, maths)
  down = _grid_side(w)
  _need(w, ")")
  side = _side_number(w, down)
  seen = _seen(w, place, false)
  _value(w, _LOAD_GRID, kind, [from, side, step.id] + seen)
end

# `store_sums(&a[from], step, 1, x)`: writes them the same way.
def _store_grid(w: Words, maths: Int) -> CardValue
  place = _grid_start(w, maths)
  from = _address(w, place)
  _need(w, ",")
  step = _expr(w, maths)
  down = _grid_side(w)
  _need(w, ",")
  x = _expr(w, maths)
  _need(w, ")")
  side = _side_number(w, down)
  _line(w, _STORE_GRID, [from, x.id, side, step.id])
  CardValue.new(0, _VOID)
end

# What a line that reads or writes a place says more, when the other turns of the group
# have to see it after a barrier.
def _seen(w: Words, place: CardPlace, writes: Bool) -> Int[]
  return [] if place.class_ != _GROUP

  # NonPrivatePointer, and MakePointerAvailable or MakePointerVisible.
  how = 0x30
  how = 0x28 if writes
  [how, _number(w, 2)]
end

# A function that every card has.
def _known(w: Words, maths: Int, name: String, args: CardValue[]) -> CardValue
  ids = args.map { |a| a.id }
  kinds = args.map { |a| a.kind }
  first = -1
  first = kinds[0] unless kinds.empty?
  code = 0
  back = _F32
  case name
  when "select"
    if kinds.length == 3 and kinds[0] == kinds[1] and kinds[2] == _BOOL
      return _value(w, _SELECT, first, [ids[2], ids[1], ids[0]])
    end
  when "extractBits"
    if kinds.length == 3 and kinds[1] == _U32 and kinds[2] == _U32
      code = _BITS_UNSIGNED
      code = _BITS_SIGNED if first == _I32
      return _value(w, code, first, ids)
    end
  when "dot4I8Packed", "dot4U8Packed"
    if kinds == [_U32, _U32]
      w.now[0].fours = true
      # The last one says that a word has four numbers of 8 bits.
      return _value(w, _S_DOT, _I32, [ids[0], ids[1], 0]) if name == "dot4I8Packed"

      return _value(w, _U_DOT, _U32, [ids[0], ids[1], 0])
    end
  when "barrier"
    # The turns of the group wait for each other, and see what all wrote.
    if kinds.empty?
      group = _number(w, 2)
      _line(w, _BARRIER, [group, group, _number(w, 0x108)])
      return CardValue.new(0, _VOID)
    end
  when "add_products"
    if kinds.length == 3
      signs = 0
      signs = 15 if _part(w, kinds[2]) == _I32
      return _value(w, _MULTIPLY_GRIDS, kinds[2], ids + [signs])
    end
  when "quantizeToF16"
    return _value(w, _QUANTIZE_TO_F16, _F32, ids) if kinds == [_F32]
  when "abs"
    code = _F_ABS if kinds == [_F32]
    if kinds == [_I32]
      code = _S_ABS
      back = _I32
    end
  when "min"
    if kinds == [_I32, _I32] or kinds == [_U32, _U32]
      code = _U_MIN
      code = _S_MIN if first == _I32
      back = first
    end
  when "pack2x16float"
    if kinds.length == 1
      code = _PACK_HALVES
      back = _U32
    end
  when "unpack2x16float"
    if kinds == [_U32]
      code = _UNPACK_HALVES
      back = _kind_of(w, _VECTOR, _F32, 2)
    end
  else code = _maths(name)
  end
  _wrong(w, "the function `#{name}` is new") if code == 0
  _value(w, _EXT_INST, back, [maths, code] + ids)
end

# A number of the text without a `u`, on a side of one that has no sign.
def _unsigned(w: Words, x: CardValue, other: Int) -> CardValue
  return x if other != _U32 or not w.numbers.has_key(x.id)

  _constant(w, _U32, w.numbers[x.id])
end

# The instruction of an operator for numbers with a point, whole ones, and those without
# a sign. 0 for none.
def _codes(sign: String) -> Int[]
  case sign
  when "==" then[180, 170, 170]
  when "!=" then[183, 171, 171]  # true when one is not a number
  when "<" then[184, 177, 176]
  when "<=" then[188, 179, 178]
  when ">" then[186, 173, 172]
  when ">=" then[190, 175, 174]
  when "+" then[129, _I_ADD, _I_ADD]
  when "-" then[131, _I_SUB, _I_SUB]
  when "*" then[133, _I_MUL, _I_MUL]
  when "/" then[136, _S_DIV, 134]
  when "%" then[140, 0, 137]
  when "<<" then[0, 196, 196]
  when ">>" then[0, 195, 194]
  when "&" then[0, 199, 199]
  when "|" then[0, 197, 197]
  when "^" then[0, 198, 198]
  else [0, 0, 0]
  end
end

def _binary(w: Words, sign: String, left: CardValue, right: CardValue) -> CardValue
  a = left
  b = right
  # `<<` and `>>` take how far as a number without a sign.
  shifts = sign == "<<" or sign == ">>"
  if shifts
    b = _unsigned(w, b, _U32)
  else
    b = _unsigned(w, b, a.kind)
    a = _unsigned(w, a, b.kind)
  end
  _wrong(w, "`#{sign}` between two types") if a.kind != b.kind and not (shifts and b.kind == _U32)

  compares = ["==", "!=", "<", "<=", ">", ">="].includes?(sign)
  code = 0
  if a.kind == _BOOL
    code = _LOGICAL_EQUAL if sign == "=="
    code = _LOGICAL_NOT_EQUAL if sign == "!="
  elsif sign == "%" and a.kind == _I32
    # The sign of the rest is not sure on a card when a number is below 0.
    many = _value(w, _S_DIV, _I32, [a.id, b.id])
    all = _value(w, _I_MUL, _I32, [many.id, b.id])
    return _value(w, _I_SUB, _I32, [a.id, all.id])
  else
    codes = _codes(sign)
    part = _part(w, a.kind)
    code = codes[0] if part == _F32
    code = codes[1] if part == _I32
    code = codes[2] if part == _U32
  end
  _wrong(w, "`#{sign}` is not for these") if code == 0
  back = a.kind
  back = _BOOL if compares
  _value(w, code, back, [a.id, b.id])
end
