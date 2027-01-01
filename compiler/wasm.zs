# WebAssembly: from the object file that clang writes to a module that an engine
# loads.
#
# clang already put the program and the runtime in one object, so there is nothing
# to link: the addresses move to leave room for the stack, and the memory, the
# table and the stack pointer that the object asks for become its own.

# The stack is at the start of the memory: past its end, an engine stops.
const WASM_STACK = 1 << 20
const _PAGE = 1 << 16
# The most pages that 32 bits can tell apart.
const _PAGES = 1 << 16
const _END = 0x0b
const _WORD = 0xffffffff

# ---- the format -------------------------------------------------------------

# Reads an object. Past the end it gives zeros, which no check accepts.
struct ObjectText
  b: String
  at: Int[]

  def done? -> Bool
    @at[0] >= @b.bytesize
  end

  def byte -> Int
    i = @at[0]
    @at[0] = i + 1
    return 0 if i >= @b.bytesize

    @b.byte(i)
  end

  # A number in groups of 7 bits, from the lowest.
  def number -> Int
    n = 0
    for i in 0...5
      b = self.byte
      n |= (b & 127) << (7 * i)
      break if b < 128
    end
    n & _WORD
  end

  def signed -> Int
    from = @at[0]
    n = self.number
    bits = [7 * (@at[0] - from), 32].min
    return n - (1 << bits) if (n >> (bits - 1)) & 1 == 1

    n
  end

  def take(count: Int) -> String
    from = [@at[0], @b.bytesize].min
    @at[0] = [from + count, @b.bytesize].min
    @b.byteslice(from, @at[0] - from)
  end

  def list -> String
    self.take(self.number)
  end

  # What was read from there on.
  def since(from: Int) -> String
    @b.byteslice(from, [@at[0], @b.bytesize].min - from)
  end

  def rest -> String
    from = [@at[0], @b.bytesize].min
    @b.byteslice(from, @b.bytesize - from)
  end
end

def _reads(b: String) -> ObjectText
  ObjectText.new(b, [0])
end

def _put(out: Byte[], text: String)
  for i in 0...text.bytesize
    out.push(text.byte(i).to_byte)
  end
end

def _put_all(out: Byte[], bytes: Byte[])
  for b in bytes
    out.push(b)
  end
end

def _put_bytes(out: Byte[], bytes: Int[])
  for b in bytes
    out.push(b.to_byte)
  end
end

def _put_number(out: Byte[], n: Int)
  while n > 127
    out.push((n & 127 | 128).to_byte)
    n = n >> 7
  end
  out.push(n.to_byte)
end

def _put_list(out: Byte[], text: String)
  _put_number(out, text.bytesize)
  _put(out, text)
end

# `i32.const n`. No address reaches the sign bit.
def _put_constant(out: Byte[], n: Int)
  out.push(0x41.to_byte)
  while n > 63
    out.push((n & 127 | 128).to_byte)
    n = n >> 7
  end
  out.push(n.to_byte)
end

def _number_at(b: Byte[], at: Int) -> Int
  n = 0
  for i in 0...5
    break if at + i >= b.length

    n |= (b[at + i].to_i & 127) << (7 * i)
    break if b[at + i].to_i < 128
  end
  n & _WORD
end

# Adds `base` to the addresses that a `reloc` section lists.
def _relocate(section: Byte[], relocations: String, base: Int)
  r = _reads(relocations)
  # The section, that its name gives too.
  r.number
  for _ in 0...r.number
    kind = r.byte
    at = r.number
    r.number
    # Which ones have something to add: addresses, and places in a section.
    r.signed if kind >= 3 and kind <= 5 or kind == 8 or kind == 9 or kind == 21
    throw "an address is out of place" if at > section.length

    if kind == 3 or kind == 4
      # In code: a number on 5 bytes, without or with a sign.
      n = (_number_at(section, at) + base) & _WORD
      for i in 0...5
        break if at + i >= section.length

        more = 0
        more = 128 if i < 4
        section[at + i] = (n & 127 | more).to_byte
        n = n >> 7
      end
    elsif kind == 5
      throw "an address is out of place" if at + 4 > section.length

      n = base
      for i in 0...4
        n += section[at + i].to_i << (8 * i)
      end
      for i in 0...4
        section[at + i] = ((n >> (8 * i)) & 255).to_byte
      end
    elsif not [0, 1, 2, 6, 7, 20, 21, 26].includes?(kind)
      # Functions, types, globals and tables stay where they are. So do the
      # variables that each thread has (21), see `WasmThreads`.
      throw "relocation #{kind} is not known"
    end
  end
end

# The limits of a memory or of a table, which are not kept.
def _limits(r: ObjectText)
  r.number if r.number & 1 == 1
  r.number
end

# The room for the functions that are called by their address.
def _table_size(elements: String) -> Int
  r = _reads(elements)
  size = 1
  for _ in 0...r.number
    flags = r.number
    r.number if flags & 2 != 0
    r.byte
    from = r.signed
    r.byte
    r.byte if flags & 2 != 0
    count = r.number
    size = [size, from + count].max
    for _ in 0...count
      r.number
    end
  end
  size
end

# The pieces of data for the variables that each thread has.
def _own_variables(linking: String) -> Int[]
  all = _reads(linking)
  all.number
  let out: Int[] = []
  while not all.done?
    id = all.byte
    r = _reads(all.list)
    next if id != 5

    for i in 0...r.number
      r.list
      # The alignment.
      r.number
      out.push(i) if r.number & 2 != 0
    end
  end
  out
end

# What a module with a parallel loop needs. Each of its threads is an instance of
# it, and JavaScript gives them the same memory.
#
# The variables that each thread has are at the address `own`, a global, plus
# their place in the object. The first thread has them in its data, like the
# others: only the workers need room for them.
struct WasmThreads
  # Where the module says if its memory is shared, or not as it is written.
  kind: Int
  # The pages it starts with.
  pages: Int
  # From where to where the variables of a thread are, in the object.
  from: Int
  to: Int
end

struct Linked
  module_: Byte[]
  # The functions of C that it calls.
  wanted: String[]
  # It has a `try`.
  tries: Bool
  threads: WasmThreads?
end

# Adds an item to a section, and answers how many there were.
def _append(section: Byte[], item: Byte[]) -> Int
  r = _reads(section.to_s)
  count = r.number
  rest = r.rest
  section.clear
  _put_number(section, count + 1)
  _put(section, rest)
  _put_all(section, item)
  count
end

# A name that the module gives to JavaScript: what it is, and its number.
struct WasmExport
  name: String
  kind: Int
  index: Int
end

struct WasmName
  index: Int
  name: String
end

# The functions that the object imports, and what it asks for.
struct Imported
  functions: Byte[]
  count: Int
  wanted: String[]
  tries: Bool
  globals: String[]
end

# Only functions are still imported. The table becomes the one of the module.
def _imports(sections: Byte[][]) -> Imported
  let functions: Byte[] = []
  let wanted: String[] = []
  let globals: String[] = []
  tries = false
  count = 0
  r = _reads(sections[2].to_s)
  for _ in 0...r.number
    from = r.at[0]
    module_ = r.list
    name = r.list
    kind = r.byte
    if kind == 0
      r.number
      _put(functions, r.since(from))
      count += 1
      if module_ == "env"
        wanted.push(name)
      elsif name == "attempt"
        tries = true
      end
    elsif kind == 1
      of = r.byte
      _limits(r)
      sections[4].clear
      _put_bytes(sections[4], [1, of, 0])
      _put_number(sections[4], _table_size(sections[9].to_s))
    elsif kind == 2
      _limits(r)
    elsif kind == 3 and (name == "__stack_pointer" or name == "__tls_base") and r.byte == 0x7f and r.byte == 1
      globals.push(name)
    else
      throw "it needs `#{name}`"
    end
  end
  Imported.new(functions, count, wanted, tries, globals)
end

# The data once in place: how far it goes, and the variables of each thread.
struct Placed
  top: Int
  from: Int
  to: Int
end

# The memory starts with zeros, so what ends a piece with some is left out. With
# `threads`, `load` gets the code that puts the pieces in place.
def _place_data(sections: Byte[][], linking: String, threads: Bool, load: Byte[]) -> Placed
  own = _own_variables(linking)
  let data: Byte[] = []
  top = WASM_STACK
  from = -1
  to = 0
  pieces = 0
  r = _reads(sections[11].to_s)
  for i in 0...r.number
    throw "a piece of data is not known" if r.number != 0 or r.byte != 0x41

    place = r.signed
    r.byte
    bytes = r.list
    stop = place + bytes.bytesize
    top = [top, WASM_STACK + stop].max
    size = bytes.bytesize
    while size > 0 and bytes.byte(size - 1) == 0
      size -= 1
    end
    if own.includes?(i)
      throw "a variable that each thread has does not start with 0" if size > 0

      if from < 0
        from = place
        to = stop
      end
      from = [from, place].min
      to = [to, stop].max
    end
    next if size == 0

    if threads
      # It waits for `load`.
      data.push(1.to_byte)
      _put_constant(load, WASM_STACK + place)
      _put_constant(load, 0)
      _put_constant(load, size)
      _put_bytes(load, [0xfc, 8])
      _put_number(load, pieces)
      load.push(0.to_byte)
    else
      data.push(0.to_byte)
      _put_constant(data, WASM_STACK + place)
      data.push(_END.to_byte)
    end
    _put_list(data, bytes.byteslice(0, size))
    pieces += 1
  end
  sections[11].clear
  _put_number(sections[11], pieces)
  _put_all(sections[11], data)
  if threads or not sections[12].empty?
    sections[12].clear
    _put_number(sections[12], pieces)
  end
  return Placed.new(top, 0, 0) if from < 0

  # They start on 16 bytes, as in the object.
  Placed.new(top, from & -16, to)
end

# The names of the functions are in a table of the `linking` section. Those that
# start with `js:` are for JavaScript.
def _names_in(linking: String, shared: WasmExport[]) -> WasmName[]
  let all: WasmName[] = []
  r = _reads(linking)
  r.number
  while not r.done?
    id = r.byte
    t = _reads(r.list)
    next if id != 8

    for _ in 0...t.number
      kind = t.byte
      flags = t.number
      missing = flags & 0x10 != 0
      if [0, 2, 4, 5].includes?(kind)
        index = t.number
        name = ""
        name = t.list if not missing or flags & 0x40 != 0
        if kind == 0 and not name.empty?
          all.push(WasmName.new(index, name))
          shared.push(WasmExport.new(name.delete_prefix("js:"), 0, index)) if name.starts_with?("js:")
        end
      elsif kind == 1
        name = t.list
        throw "it needs `#{name}`" if missing

        for _ in 0...3
          t.number
        end
      else
        t.number
      end
    end
  end
  all
end

# What a profiler and the trace of an error show.
def _names_section(all: WasmName[]) -> Byte[]
  sorted = all.sort_by { |n| n.name }.sort_by { |n| n.index }
  let some: WasmName[] = []
  for n in sorted
    some.push(n) if some.empty? or some[-1].index != n.index
  end
  let map: Byte[] = []
  _put_number(map, some.length)
  for n in some
    _put_number(map, n.index)
    _put_list(map, n.name)
  end
  let out: Byte[] = []
  _put_list(out, "name")
  out.push(1.to_byte)
  _put_list(out, map.to_s)
  out
end

# The module in an object. `names` keeps those of the functions. With `threads`
# the memory comes from JavaScript, and the function `load` fills it: only one of
# the instances does.
def link(object: String, names: Bool, threads: Bool) -> Linked
  let sections: Byte[][] = []
  for _ in 0...14
    sections.push([])
  end
  linking = ""
  code = ""
  data = ""
  r = _reads(object)
  throw "this is not a WebAssembly object" if r.take(8) != "\u{0}asm\u{1}\u{0}\u{0}\u{0}"

  while not r.done?
    id = r.byte
    body = r.list
    if id > 0
      throw "a section is not known" if id >= 14

      sections[id] = body.bytes
      next
    end
    c = _reads(body)
    case c.list
    when "linking" then linking = c.rest
    when "reloc.CODE" then code = c.rest
    when "reloc.DATA" then data = c.rest
    end
  end
  _relocate(sections[10], code, WASM_STACK) unless code.empty?
  _relocate(sections[11], data, WASM_STACK) unless data.empty?

  asked = _imports(sections)
  functions = asked.functions
  count = asked.count
  kind = 0
  more = 0
  if threads
    _put_list(functions, "js")
    _put_list(functions, "memory")
    _put_bytes(functions, [2, 1])
    kind = functions.length - 1
    # See `WasmThreads`.
    _put_number(functions, 0)
    _put_number(functions, _PAGES)
    more = 1
  end
  sections[2].clear
  _put_number(sections[2], count + more)
  _put_all(sections[2], functions)
  from_end = functions.length - kind

  let load: Byte[] = [0.to_byte]
  placed = _place_data(sections, linking, threads, load)
  pages = (placed.top + _PAGE - 1) / _PAGE
  unless threads
    _put_number(sections[5], 1)
    sections[5].push(0.to_byte)
    _put_number(sections[5], pages)
  end
  # One for the stack, and one for the variables that each thread has.
  _put_number(sections[6], asked.globals.length)
  for _ in 0...asked.globals.length
    _put_bytes(sections[6], [0x7f, 1])
    _put_constant(sections[6], WASM_STACK)
    sections[6].push(_END.to_byte)
  end
  stack = asked.globals.index_of("__stack_pointer")
  throw "it has no stack" if stack < 0

  shared = [WasmExport.new("memory", 2, 0), WasmExport.new("stack", 3, stack)]
  # JavaScript calls the body.
  shared.push(WasmExport.new("table", 1, 0)) if asked.tries
  if threads
    load.push(_END.to_byte)
    # Nothing in, nothing out.
    of = _append(sections[1], [0x60.to_byte, 0.to_byte, 0.to_byte])
    let index: Byte[] = []
    _put_number(index, of)
    place = _append(sections[3], index)
    let body: Byte[] = []
    _put_list(body, load.to_s)
    _append(sections[10], body)
    shared.push(WasmExport.new("load", 0, count + place))
    own = asked.globals.index_of("__tls_base")
    throw "its threads have nothing of their own" if own < 0

    shared.push(WasmExport.new("own", 3, own))
  end
  all = _names_in(linking, shared)
  _put_number(sections[7], shared.length)
  for e in shared
    _put_list(sections[7], e.name)
    sections[7].push(e.kind.to_byte)
    _put_number(sections[7], e.index)
  end

  out = object.byteslice(0, 8).bytes
  for id in [1, 2, 3, 4, 5, 6, 7, 9, 12, 10, 11]
    unless sections[id].empty?
      out.push(id.to_byte)
      _put_number(out, sections[id].length)
      _put_all(out, sections[id])
    end
    kind = out.length - from_end if id == 2
  end
  if names
    body = _names_section(all)
    out.push(0.to_byte)
    _put_number(out, body.length)
    _put_all(out, body)
  end
  let help: WasmThreads? = nil
  help = WasmThreads.new(kind, pages, placed.from, placed.to) if threads
  Linked.new(out, asked.wanted, asked.tries, help)
end

# WebAssembly has no product with more than 64 bits, and LLVM calls a function to
# know that one overflows. Two numbers of 32 bits cannot, and they are most of
# them. This comes after LLVM has removed the checks it can, because it would not
# see through it.
def quick_products(optimised: String) -> String
  slow = "call { i64, i1 } @llvm.smul.with.overflow.i64("
  return optimised unless optimised.includes?(slow)

  optimised.replace(slow, "call { i64, i1 } @zs_mul(") + _PRODUCT
end

const _PRODUCT = "
define internal { i64, i1 } @zs_mul(i64 %a, i64 %b) alwaysinline nounwind {
  %a32 = trunc i64 %a to i32
  %b32 = trunc i64 %b to i32
  %a64 = sext i32 %a32 to i64
  %b64 = sext i32 %b32 to i64
  %asame = icmp eq i64 %a, %a64
  %bsame = icmp eq i64 %b, %b64
  %small = and i1 %asame, %bsame
  br i1 %small, label %fits, label %other
fits:
  %product = mul i64 %a, %b
  %yes = insertvalue { i64, i1 } { i64 undef, i1 false }, i64 %product, 0
  ret { i64, i1 } %yes
other:
  %maybe = call { i64, i1 } @llvm.smul.with.overflow.i64(i64 %a, i64 %b)
  ret { i64, i1 } %maybe
}
"
