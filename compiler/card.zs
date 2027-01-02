# `gpu for`: the turns of a loop as a program for the graphics card, in WGSL. Its
# values are in `shader.zs`, and its lines in `shader_lines.zs`.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./gen.zs"
import "./even.zs"
import "./tiles.zs"
import "./grids.zs"
import "./strides.zs"
import "./shader.zs"
import "./shader_lines.zs"
import "./shader_grid.zs"
import "./spirv.zs"

# A loop for the card. The code finds its numbers in `u`: where the turns start, how
# many there are, how wide a row of them is, the same for the loop inside when it runs
# `across`, then the `scalars`, then the length of each array. For tables, those are
# their rows, and the third number says how many tables there are.
struct Kernel
  code: String
  # The same for a card that reads and writes numbers of 16 bits in its memory, when an
  # array has some, or "".
  halves: String
  # And for one that multiplies matrices: at least 16 rows and columns, by groups of
  # `LANES` turns, no more and no less. "" for none.
  grid: String
  scalars: Scalar[]
  arrays: OnCard[]
  across: Across?
  # Nothing in the code can fail if this is good, and the cores look at it before. The
  # program then has no need to wait for the card.
  check: Nest?
end

# The loop inside a turn whose turns run at the same time too, by tiles of `size` by
# `size`. With `rows`, the turns are tables of so many rows.
struct Across
  rows: TurnEnds?
  columns: TurnEnds
  size: Int
end

struct TurnEnds
  from: Int
  to: Int
  inclusive: Bool
end

# A loop for the card, or why it has none.
struct TriedLoop
  kernel: Kernel?
  errors: Diag[]
end

# The arrays that the card receives: of the others, it only has the length.
def given_arrays(k: Kernel) -> OnCard[]
  k.arrays.filter { |a| used?(a) }
end

# How many turns a group has, which a card runs together, and the same number in rows
# and columns.
const GROUP = 64
const GROUP_SIDE = 8

# How many loops, one in the other, the cores look at before the first turn.
const _DEEP = 4

# ---- the loops of a program -------------------------------------------------

# A loop for the card, and the function that has it.
struct CardLoop
  fn_: Int
  loop: Int
end

# Where these loops are.
def card_loops(m: Module) -> CardLoop[]
  let out: CardLoop[] = []
  for i in 0...m.fns.length
    next if m.fns[i].generic

    walk(m, m.fns[i].body) do |n|
      match n
        Node.Parallel(p) => out.push(CardLoop.new(i, p)) if m.loops[p].card,
        _ => begin
        end
      end
    end
  end
  out
end

# The errors of the loops that a card cannot run.
def refused_loops(m: Module) -> Diag[]
  let out: Diag[] = []
  for one in card_loops(m)
    for d in card_kernel(m, one.fn_, one.loop).errors
      out.push(d)
    end
  end
  out
end

# A loop as the program has it: how many numbers `u` has, the side of its tiles or 0,
# and which of its arrays it writes.
struct ReadyLoop
  kernel: Kernel
  words: Int
  tile: Int
  sure: Bool
  writes: Bool[]
  at: Span
  # Is there another one that does the same without tiles?
  other: Bool
  # Its number in `card_loops`, or -1 for that other one.
  from: Int
end

def _ready(k: Kernel, at: Span, other: Bool, from: Int) -> ReadyLoop
  tile = 0
  across = k.across
  tile = across.size if across != nil
  writes = given_arrays(k).map { |a| a.writes }
  ReadyLoop.new(k, 5 + k.scalars.length + k.arrays.length, tile, k.check != nil, writes, at, other, from)
end

def _no_ready(m: Module) -> ReadyLoop[]
  []
end

# In the order of `card_loops`, then those that do the same as one of them without
# tiles.
def ready_loops(m: Module) -> ReadyLoop[]
  out = _no_ready(m)
  small = _no_ready(m)
  loops = card_loops(m)
  for i in 0...loops.length
    one = loops[i]
    k = card_kernel(m, one.fn_, one.loop).kernel
    next if k == nil

    at = m.loops[one.loop].at
    first = _ready(k, at, false, i)
    other = _without_tiles(m, one, k)
    if other != nil
      small.push(_ready(other, at, false, -1))
      first = _ready(k, at, true, i)
    end
    out.push(first)
  end
  for x in small
    out.push(x)
  end
  out
end

# The same when there are `some`.
def ready_if(m: Module, some: Bool) -> ReadyLoop[]
  return _no_ready(m) unless some

  ready_loops(m)
end

# For each of the `count` loops, the number of the one that does the same without tiles,
# or 0.
def small_loops(ready: ReadyLoop[], count: Int) -> Int[]
  next_ = count
  let out: Int[] = []
  for one in ready
    next if one.from < 0

    if one.other
      out.push(next_)
      next_ += 1
    else
      out.push(0)
    end
  end
  out
end

# The same loop with a turn of the card for each of its own, or for each row of its
# tables. Few tiles would leave most of the card without work.
def _without_tiles(m: Module, one: CardLoop, k: Kernel) -> Kernel?
  across = k.across
  return nil if across == nil
  return nil if across.size <= 1

  other = _write(m, one.fn_, one.loop, k.check != nil, k).kernel
  return nil if other == nil
  # It gets the same numbers and the same arrays.
  return nil if other.scalars != k.scalars or (other.check == nil) != (k.check == nil)
  return nil if other.arrays.length != k.arrays.length

  for i in 0...k.arrays.length
    a = other.arrays[i]
    b = k.arrays[i]
    return nil if a.var != b.var or used?(a) != used?(b) or a.writes != b.writes
  end
  other
end

# The loops for JavaScript.
def javascript_loops(all: ReadyLoop[]) -> String
  out = "["
  for k in all
    code = k.kernel.code.replace("\\", "\\\\").replace("`", "\\`").replace("${", "\\${")
    writes = k.writes.map { |w| of_two(w, "true", "false") }.join(", ")
    out += "\n  { words: #{k.words}, tile: #{k.tile}, sure: #{k.sure}, writes: [#{writes}], code: `\n#{code}` },"
  end
  out + "\n]"
end

# A loop for Vulkan: its code, the same without the instructions that some cards do not
# have, if it has any, the one with numbers of 16 bits as they are, if it has some, and
# the one that multiplies matrices, if that is what it does.
def card_binary(k: Kernel) -> Int[][]
  plain_ = without_fours(k.code)
  plain_ = "" if plain_ == k.code
  [k.code, plain_, k.halves, k.grid].map { |code| spirv_words(code) }
end

def card_kernel(m: Module, f: Int, loop: Int) -> TriedLoop
  one = _write(m, f, loop, true, nil)
  k = one.kernel
  return one if k != nil and k.check != nil

  _write(m, f, loop, false, nil)
end

# ---- a loop -----------------------------------------------------------------

def _new_shader(m: Module, ahead: Bool) -> Shader
  Shader.new(
    m: m,
    errors: [],
    scalars: [],
    arrays: [],
    structs: [],
    struct_texts: [],
    fns: [],
    sure: {},
    inside: {},
    seen: {},
    ahead: ahead
  )
end

# The numbers that are not 0: there is a turn, and the program stopped before if one of
# these is.
def _not_zero(m: Module, p: Parallel) -> Int[]
  let some: Int[] = []
  some.push(p.wide) if p.wide >= 0
  for guard_ in p.guards
    match m.stmts[guard_]
      TStmtForm.If(cond, _, _) => begin
        sides = sides_of(m, cond)
        next if sides == nil

        some.push(sides.left) if sides.op == BinOp.Eq and whole_of(m, sides.right) == 0
      end
      _ => begin
      end
    end
  end
  some
end

# With `ahead`, what the turns have to check is for the cores, before the loop. With
# `like`, it gets the same numbers and arrays as this one, and has no tiles.
def _write(m: Module, f: Int, loop: Int, ahead: Bool, like: Kernel?) -> TriedLoop
  p = m.loops[loop]
  own = m.blocks[p.turns]
  s = _new_shader(m, ahead)
  if like != nil
    for x in like.scalars
      s.scalars.push(x)
    end
    for a in like.arrays
      s.arrays.push(on_card(a.var, a.item))
    end
  end
  b = new_pen(m, f, own.own, own.own_end, 2)
  turn = p.var
  turn = p.part if p.part >= 0
  b.now[0].total = p.part >= 0
  lines = turns_of(m, turn, own.body) ?? []
  let check: Nest? = nil
  if ahead and p.part < 0
    nest = nest_of(s, stride_of(m, turn, lines), lines, _DEEP)
    trust(s, nest)
    check = nest
  end
  some = _not_zero(m, p)
  let tiles: Tiles? = nil
  tiles = find_tiles(m, turn, own, some, lines) if p.part < 0
  # Three loops, when the last two are worth tiles: the card runs all the tables of the
  # first one together.
  let deep: Tiles? = nil
  let shared: SharedTile? = nil
  if tiles != nil and like == nil
    shared = tiles.shared
    if whole_of(m, p.from) == 0
      inner = tiles_inside(m, tiles, own, some)
      if inner != nil
        deep = tiles
        tiles = inner
        shared = inner.shared
      end
    end
  end
  let start: String[] = []
  let grid: Grid? = nil
  row = turn
  let first: Int[] = []
  if tiles == nil
    start.push("#{card_var(b, turn)} = u.start + i32(turn);")
    card_lines(s, b, lines)
    note_filled(s, lines)
  else
    if shared != nil
      b.now[0].tiled = true
      for v in shared.on
        b.on[v] = shared.on[v]
      end
    end
    if deep != nil
      start.push("#{card_var(b, turn)} = deep;")
      row = deep.var
      first = deep.before
    end
    lanes = 1
    lanes = TILE if shared != nil
    for d in 0...lanes
      stand(b, d * TILE + d)
      start.push("#{card_var(b, row)} = u.start + min(row + #{d}, i32(u.turns) - 1);")
      start.push("#{card_var(b, tiles.var)} = u.start2 + min(column + #{d}, i32(u.turns2) - 1);")
    end
    if shared == nil
      card_lines(s, b, first)
      card_lines(s, b, tiles.before)
      card_lines(s, b, tiles.body)
    else
      grid = find_grid(m, shared, first + tiles.before)
      card_tile(s, b, first)
      card_tile(s, b, tiles.before)
      card_tile(s, b, shared.first)
      one_by_one(s, b, row, tiles.var, first + tiles.before + shared.first, shared.after)
    end
    note_filled(s, tiles.body)
  end
  return TriedLoop.new(nil, s.errors) unless s.errors.empty?

  given = _given_numbers(s)
  head = given + _accesses(s, false)
  code = head + HELP_LINES
  code += FOUR_LINES if s.arrays.any? { |a| a.fours }
  code += s.struct_texts.join("")
  code += s.fns.map { |one| one.text }.join("")
  size = 1
  size = TILE if b.now[0].tiled
  code += "@compute @workgroup_size(#{_group(tiles != nil)})\nfn main(@builtin(global_invocation_id) id: vec3u) {\n"
  code += "  #{_which_turn(tiles != nil, deep != nil, size)}\n#{pen_vars(s, b)}  #{start.join("\n  ")}\n"
  code += "  loop {\n#{b.text.to_s}    break;\n  }\n"
  code = _read_once(code)
  check = nil if check != nil and (_can_fail?(code) or not even_lines?(m, lines))
  code += "  if (bad) { atomicStore(&flag, 1u); }\n" if check == nil
  code += "}\n"

  # The same lines, on arrays that have their numbers of 16 bits as they are.
  other = given + _accesses(s, true)
  rest = code.byteslice(head.bytesize, code.bytesize - head.bytesize)
  halves = ""
  halves = other + rest if s.arrays.any? { |a| used?(a) and a.item == FLOAT16 }
  products = ""
  if grid != nil and check != nil and size == TILE and shared != nil and tiles != nil
    table = -1
    table = turn if deep != nil
    body = card_grid(s, new_pen(m, f, own.own, own.own_end, 1), grid, table, row, tiles.var, shared.after)
    main_at = rest.index_of("@compute")
    products = other + rest.byteslice(0, main_at) + _read_once(body) if body != ""
  end
  let across: Across? = nil
  if tiles != nil
    let rows: TurnEnds? = nil
    rows = TurnEnds.new(deep.from, deep.to, deep.inclusive) if deep != nil
    across = Across.new(rows, TurnEnds.new(tiles.from, tiles.to, tiles.inclusive), size)
  end
  TriedLoop.new(Kernel.new(code, halves, products, s.scalars, s.arrays, across, check), [])
end

def _group(tiles: Bool) -> String
  return "#{GROUP_SIDE}, #{GROUP_SIDE}" if tiles

  GROUP.to_s
end

# Which turn is it, or which tile, and is there one?
def _which_turn(tiles: Bool, tables: Bool, size: Int) -> String
  return "let turn = id.y * u.wide + id.x;\n  if (turn >= u.turns) { return; }" unless tiles

  row = "let row = i32(id.y)"
  if tables
    side = GROUP_SIDE * size
    row = "let high = (u.turns + #{side - 1}u) / #{side}u * #{GROUP_SIDE}u;\n  let deep = i32(id.y / high);\n"
    row += "  let row = i32(id.y % high)"
  end
  row += " * #{size};\n  let column = i32(id.x) * #{size};\n"
  row + "  if (row >= i32(u.turns) || column >= i32(u.turns2)) { return; }"
end

# The numbers that the code gets.
def _given_numbers(s: Shader) -> String
  out = "struct U {\n  start: i32,\n  turns: u32,\n  wide: u32,\n  start2: i32,\n  turns2: u32,\n"
  for x in s.scalars
    kind = of_two(x.ty == FLOAT32 or x.ty == FLOAT16, "f32", "i32")
    out += "  #{scalar_name(x)}: #{kind},\n"
  end
  for i in 0...s.arrays.length
    out += "  len#{i}: u32,\n"
  end
  out += "}\n@group(0) @binding(0) var<uniform> u: U;\n"
  out + "@group(0) @binding(1) var<storage, read_write> flag: atomic<u32>;\n"
end

def _name_byte?(b: Int) -> Bool
  b >= 97 and b <= 122 or b >= 65 and b <= 90 or b >= 48 and b <= 57 or b == 95
end

# The numbers of the loop, at the start of `main`: a card reads them each time they are
# used.
def _read_once(code: String) -> String
  at = code.index_of("\nfn main(")
  return code if at < 0

  let out: Byte[] = []
  let names: Hash<String, Bool> = {}
  while code.byte(at) != 123 or code.byte(at + 1) != 10
    at += 1
  end
  at += 2
  head = code.byteslice(0, at)
  last = 32
  while at < code.bytesize
    c = code.byte(at)
    if c == 117 and at + 1 < code.bytesize and code.byte(at + 1) == 46 and not _name_byte?(last)
      from = at + 2
      at = from
      while at < code.bytesize and _name_byte?(code.byte(at))
        at += 1
      end
      name = code.byteslice(from, at - from)
      names[name] = true
      add(out, "u_")
      add(out, name)
      last = 95
    else
      out.push(c.to_byte)
      last = c
      at += 1
    end
  end
  first = ""
  for name in names.keys.sort
    first += "  let u_#{name} = u.#{name};\n"
  end
  head + first + out.to_s
end

# Does the code come to `fail` in some way?
def _can_fail?(code: String) -> Bool
  # Where the body of each function starts and ends.
  let from: Hash<String, Int> = {}
  let to: Hash<String, Int> = {}
  let starts: Int[] = []
  for i in 0...code.bytesize - 2
    starts.push(i + 3) if code.byte(i) == 102 and code.byte(i + 1) == 110 and code.byte(i + 2) == 32
  end
  for k in 0...starts.length
    stop = code.bytesize
    stop = starts[k + 1] - 3 if k + 1 < starts.length
    at = starts[k]
    while at < stop and code.byte(at) != 40
      at += 1
    end
    next if at == stop

    name = code.byteslice(starts[k], at - starts[k])
    from[name] = at + 1
    to[name] = stop
  end
  let left: String[] = ["main"]
  let seen: Hash<String, Bool> = {}
  while not left.empty?
    name = left.pop
    return true if name == "fail"
    next if seen.has_key(name) or not from.has_key(name)

    seen[name] = true
    for i in from[name]...to[name]
      next if code.byte(i) != 40

      at = i
      while at > from[name] and _name_byte?(code.byte(at - 1))
        at -= 1
      end
      called = code.byteslice(at, i - at)
      left.push(called) unless seen.has_key(called)
    end
  end
  false
end

# ---- what the code starts with ----------------------------------------------

# The arithmetic of whole numbers, where what does not fit is `bad`. A `while` that
# turns more than 20 million times goes to the cores: a system resets a card that does
# not answer, and the screen with it.
const HELP_LINES = "var<private> bad: bool;
var<private> times: i32;
fn fail() { bad = true; }
fn endless() -> bool { times++; if (times > 20000000) { fail(); } return bad; }
fn add(a: i32, b: i32) -> i32 { let r = a + b; if (((a ^ r) & (b ^ r)) < 0) { fail(); } return r; }
fn sub(a: i32, b: i32) -> i32 { let r = a - b; if (((a ^ b) & (a ^ r)) < 0) { fail(); } return r; }
fn mul(a: i32, b: i32) -> i32 { if (abs(f32(a) * f32(b)) > 2147482600.0) { fail(); } return a * b; }
fn div(a: i32, b: i32) -> i32 { if (b == 0 || (b == -1 && a == i32(-2147483648))) { fail(); return 0; } return a / b; }
fn rem(a: i32, b: i32) -> i32 { if (b == 0 || (b == -1 && a == i32(-2147483648))) { fail(); return 0; } return a % b; }
fn shl(a: i32, b: i32) -> i32 { let n = u32(b & 63); if (n > 31) { if (a != 0) { fail(); } return 0; } let r = a << n; if ((r >> n) != a) { fail(); } return r; }
fn shr(a: i32, b: i32) -> i32 { return a >> min(u32(b & 63), 31u); }
fn size(a: i32) -> i32 { if (a == i32(-2147483648)) { fail(); } return abs(a); }
fn within(a: i32, low: i32, high: i32) -> i32 { if (a < low || a > high) { fail(); } return a; }
fn whole(x: f32) -> i32 { if (!(abs(x) < 2147483500.0)) { fail(); return 0; } return i32(x); }
fn near(x: f32) -> i32 { return i32(x + select(-0.49999997, 0.49999997, x >= 0.0)); }
fn nearest(x: f32) -> i32 { return whole(x + select(-0.49999997, 0.49999997, x >= 0.0)); }
fn power(x: f32, y: f32) -> f32 { if (x < 0.0) { fail(); return 0.0; } return pow(x, y); }
"

# Four products of two numbers of 8 bits, and their sum.
const FOUR_LINES = "fn dot4(a: u32, b: u32) -> i32 { return dot4I8Packed(a, b); }
fn udot4(a: u32, b: u32) -> i32 { return i32(dot4U8Packed(a, b)); }
"

# The same for the cards that do not have them.
def without_fours(code: String) -> String
  out = code
  pairs = four_pairs()
  for i in 0...pairs.length / 2
    out = out.replace(pairs[2 * i], pairs[2 * i + 1])
  end
  out
end

# Each of these instructions, and what does the same.
def four_pairs -> String[]
  signed = "extractBits(bitcast<i32>(a), 0u, 8u) * extractBits(bitcast<i32>(b), 0u, 8u) + extractBits(bitcast<i32>(a), 8u, 8u) * extractBits(bitcast<i32>(b), 8u, 8u) + extractBits(bitcast<i32>(a), 16u, 8u) * extractBits(bitcast<i32>(b), 16u, 8u) + extractBits(bitcast<i32>(a), 24u, 8u) * extractBits(bitcast<i32>(b), 24u, 8u)"
  plain_ = "(a & 255u) * (b & 255u) + ((a >> 8u) & 255u) * ((b >> 8u) & 255u) + ((a >> 16u) & 255u) * ((b >> 16u) & 255u) + (a >> 24u) * (b >> 24u)"
  ["dot4I8Packed(a, b)", signed, "dot4U8Packed(a, b)", plain_]
end

# The declarations of the arrays. With `halves`, the numbers of 16 bits are in the
# memory as they are.
def _accesses(s: Shader, halves: Bool) -> String
  out = ""
  binding = 2
  for i in 0...s.arrays.length
    next unless used?(s.arrays[i])

    out += _access(i, s.arrays[i], binding, halves)
    binding += 1
  end
  out
end

# The declaration of an array, and how to read and write an element. The card has words
# of 32 bits: the small numbers share them.
def _access(i: Int, a: OnCard, binding: Int, halves: Bool) -> String
  kind = "u32"
  value = "i32"
  # How many of them a word has, with how many bits, or 0 when they do not share one.
  bits = 8
  case a.item
  when FLOAT32
    kind = "f32"
    value = "f32"
    bits = 0
  when INT32
    kind = "i32"
    bits = 0
  when INT
    kind = "vec2u"
    bits = 0
  when INT16
    bits = 16
  when FLOAT16
    value = "f32"
    bits = 16
    if halves
      kind = "f16"
      bits = 0
    end
  when BOOL
    value = "bool"
  end
  count = 1
  count = 32 / bits if bits > 0
  shared = bits > 0 and a.writes
  kind = "atomic<u32>" if shared
  out = "@group(0) @binding(#{binding}) var<storage, #{of_two(a.writes, "read_write", "read")}> a#{i}: array<#{kind}>;\n"
  if a.reads
    zero = "0"
    zero = "false" if value == "bool"
    zero = "0.0" if value == "f32"
    word = _word("a#{i}[u32(i) / #{count}u]", shared)
    at = "(u32(i) % #{count}u) * #{bits}u"
    get = "return a#{i}[i];"
    if bits > 0
      case a.item
      when BOOL
        get = "return extractBits(#{word}, #{at}, 8u) != 0u;"
      when BYTE
        get = "return i32(extractBits(#{word}, #{at}, 8u));"
      when FLOAT16
        get = "return unpack2x16float(extractBits(#{word}, #{at}, 16u)).x;"
      else
        get = "return extractBits(bitcast<i32>(#{word}), #{at}, #{bits}u);"
      end
    elsif a.item == INT
      get = "let w = a#{i}[i]; let n = bitcast<i32>(w.x); "
      get += "if (bitcast<i32>(w.y) != (n >> 31u)) { fail(); } return n;"
    elsif a.item == FLOAT16
      get = "return f32(a#{i}[i]);"
    end
    out += "fn at#{i}(i: i32) -> #{value} { #{get} }\n"
    out += "fn four#{i}(i: i32) -> u32 { return #{_word("a#{i}[u32(i) / 4u]", shared)}; }\n" if a.fours
    if a.twos
      # The element that comes `k` after an even one.
      word = _word("a#{i}[u32(i) / 2u + k / 2u]", shared)
      get = "return extractBits(bitcast<i32>(#{word}), k % 2u * 16u, 16u);"
      if a.item == FLOAT16
        get = "let w = unpack2x16float(#{word}); return select(w.x, w.y, k % 2u == 1u);"
        get = "return f32(a#{i}[u32(i) + k]);" if halves
      end
      out += "fn two#{i}(i: i32, k: u32) -> #{value} { #{get} }\n"
    end
    past = "if (u32(i) >= u.len#{i}) { fail(); return #{zero}; }"
    out += "fn get#{i}(i: i32) -> #{value} { #{past} return at#{i}(i); }\n"
  end
  return out unless a.writes

  set = "a#{i}[i] = x;"
  if bits > 0
    mask = of_two(bits == 8, "0xffu", "0xffffu")
    of = "(bitcast<u32>(x) & #{mask})"
    of = "select(0u, 1u, x)" if a.item == BOOL
    of = "(pack2x16float(vec2f(x, 0.0)) & 0xffffu)" if a.item == FLOAT16
    set = "let s = (u32(i) % #{count}u) * #{bits}u; let w = u32(i) / #{count}u; "
    set += "atomicAnd(&a#{i}[w], ~(#{mask} << s)); atomicOr(&a#{i}[w], #{of} << s);"
  elsif a.item == INT
    set = "a#{i}[i] = vec2u(bitcast<u32>(x), bitcast<u32>(x >> 31u));"
  elsif a.item == FLOAT16
    set = "a#{i}[i] = f16(x);"
  end
  out += "fn put#{i}(i: i32, x: #{value}) { #{set} }\n"
  past = "if (u32(i) >= u.len#{i}) { fail(); return; }"
  out += "fn set#{i}(i: i32, x: #{value}) { #{past} put#{i}(i, x); }\n"
  return out unless a.words

  let all: String[] = []
  names = ["x", "y", "z", "w"]
  for n in 0...4
    all.push("((bitcast<u32>(#{names[n]}) & 0xffu) << #{n * 8}u)")
  end
  out += "fn word#{i}(i: i32, x: i32, y: i32, z: i32, w: i32) "
  out + "{ atomicStore(&a#{i}[u32(i) / 4u], #{all.join(" | ")}); }\n"
end

def _word(text: String, shared: Bool) -> String
  return "atomicLoad(&#{text})" if shared

  text
end
