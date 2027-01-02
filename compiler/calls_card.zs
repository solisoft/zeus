# The code that gives a loop to the graphics card, and that asks for the arrays it
# holds before the cores touch them: see `held.zs`.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./sources.zs"
import "./gen.zs"
import "./emit.zs"
import "./shader.zs"
import "./shader_lines.zs"
import "./card.zs"
import "./held.zs"
import "./strides.zs"

# ---- what the lines ask for -------------------------------------------------

# What the lines do about the arrays that the card holds. It holds none, or it gave
# back those of these lines.
const ASKS_NOTHING = 0
# Each line asks for what it touches.
const ASKS_EACH = 1
# They touch arrays all along: they ask again after each loop. `after` has what they
# touch.
const ASKS_AGAIN = 2
# The loops are in blocks that this line gives, whose lines ask for themselves.
const ASKS_IN_BLOCKS = 3
# The same in a line that touches arrays after such a block.
const ASKS_AFTER_BLOCKS = 4

# The cores are about to touch these arrays: the card gives them back.
def touch(g: Gen, what: Touched)
  if what.how == ANY_ARRAY
    put(g, "call void @zs_card_back()")
    return
  end
  put(g, "call void @zs_card_look()") if what.how == READS
  for i in 0...what.vars.length / 2
    v = what.vars[2 * i]
    next unless array_ty?(g.m.types, var_ty(g, v))

    _touch_one(g, tmp(g, "load ptr, ptr #{where_is(g, v)}"), var_ty(g, v), what.vars[2 * i + 1])
  end
  i = 0
  while i < what.fields.length
    v = what.fields[i]
    writes = what.fields[i + 1]
    ty = what.fields[i + 2]
    here = g.now[0].here
    mark(g, what.fields[i + 3])
    from = i + 5
    i = from + what.fields[i + 4]
    p = field_ptr(g, var_ty(g, v), where_is(g, v), what.fields.slice(from, i))
    array = read_mem(g, ty, p.at, "")
    g.now[0].here = here
    _touch_one(g, array, ty, writes)
  end
end

def _touch_one(g: Gen, array: String, ty: Int, writes: Int)
  size = size_text(g, item_ty(g.m.types, ty))
  put(g, "call void @zs_card_touch(ptr #{array}, i64 #{size}, i32 #{writes})")
end

# What the lines touch after each loop: `g` has it as numbers, which stay when the code
# of the function is thrown away.
def after_now(g: Gen) -> Touched
  Touched.new(g.now[0].after, g.now[0].given, g.after_vars.slice(0), g.after_fields.slice(0))
end

def set_after(g: Gen, what: Touched)
  g.now[0].after = what.how
  g.now[0].given = what.given
  g.after_vars.clear
  for n in what.vars
    g.after_vars.push(n)
  end
  g.after_fields.clear
  for n in what.fields
    g.after_fields.push(n)
  end
end

# Before some code: asks for what it touches, and says what the lines inside have to
# do. `split` when each line inside asks for itself. Gives what was before.
def _ask(g: Gen, part: CodePart, split: Bool) -> Int
  before = g.now[0].asks
  return before if before != ASKS_EACH or not g.held.there

  inside = card_inside?(g.held, part)
  # The lines of an `if` may not run: each one asks for itself then.
  return before if split and (inside or _if_line?(g.m, part))

  id = g.now[0].fn_
  if inside and in_blocks?(g.held, part)
    # The one that runs the block asks after it, if it touches arrays.
    call = only_call(g.held, part)
    if call == nil
      touch(g, any_array())
      g.now[0].asks = ASKS_AFTER_BLOCKS
    else
      what = any_array()
      what = touched_by(g.held, id, call.others) if blind?(g.held, call.fn_)
      touch(g, what)
      g.now[0].asks = ASKS_IN_BLOCKS
    end
    return before
  end
  what = touched_by(g.held, id, part)
  return before if inside and touches_nothing?(what)

  touch(g, what)
  g.now[0].asks = ASKS_NOTHING
  g.now[0].asks = ASKS_AGAIN if inside
  set_after(g, what)
  before
end

def _if_line?(m: Module, part: CodePart) -> Bool
  return false if part.lines.length != 1

  match m.stmts[part.lines[0]]
    TStmtForm.If(_, _, _) => true,
    _ => false,
  end
end

# Before a line.
def ask_line(g: Gen, s: Int) -> Int
  return g.now[0].asks if g.now[0].asks != ASKS_EACH

  split = match g.m.stmts[s]
    TStmtForm.Set(_, _, _) => false,
    TStmtForm.Store(_, _, _, _, _) => false,
    TStmtForm.Value(_) => false,
    TStmtForm.Return(_) => false,
    _ => true,
  end
  _ask(g, CodePart.new([s], []), split)
end

# Before a value.
def ask_value(g: Gen, e: Int) -> Int
  return g.now[0].asks if g.now[0].asks != ASKS_EACH

  _ask(g, CodePart.new([], [e]), false)
end

# A value, and what it asks for.
def asked(g: Gen, e: Int) -> String
  asks = ask_value(g, e)
  v = value(g, e)
  g.now[0].asks = asks
  v
end

# A line can ask for an array before the variable has one.
def no_array(g: Gen, v: Int)
  return if g.now[0].asks == ASKS_NOTHING or not array_ty?(g.m.types, var_ty(g, v))

  add(g.slots, "  store ptr null, ptr #{where_is(g, v)}\n")
end

# After a loop for the card, or a call that may run one.
def settle(g: Gen)
  touch(g, after_now(g)) if g.now[0].asks == ASKS_AGAIN
end

# What such a call gives comes back too, when the line touches it.
def settle_value(g: Gen, v: String, ty: Int)
  now = g.now[0]
  return if now.asks != ASKS_AGAIN or now.after == ANY_ARRAY or not g.held.there

  if card_has?(g.held, ty)
    _touch_one(g, v, ty, now.given) if now.given >= 0
  elsif card_deep?(g.held, ty)
    touch(g, any_array())
  end
end

# After a block of the caller, which may have run a loop for the card.
def after_block(g: Gen)
  return unless g.held.there

  touch(g, any_array()) if asks_after?(g.held, g.now[0].fn_)
end

# What starts the card, in a function that is called from outside.
def card_start(g: Gen) -> String
  return "" if g.opts.wasm or not g.held.there or not g.held.comes[g.now[0].fn_]

  count = g.cards.length + g.small.filter { |n| n > 0 }.length
  "  call void @zs_card_start(ptr @zs_cards, i32 #{count})\n"
end

# ---- the loops --------------------------------------------------------------

# A number on 32 bits. `fits` gets what has to be true of it, as one of `names`.
def _small(g: Gen, fits: Int[], x: String) -> String
  short = tmp(g, "trunc i64 #{x} to i32")
  again = tmp(g, "sext i32 #{short} to i64")
  fits.push(named(g, tmp(g, "icmp eq i64 #{again}, #{x}")))
  short
end

# Where the turns of a loop inside start, and how many there are.
struct TurnsOf
  from: String
  count: String
  # All of them, with those around.
  all: String
end

def _ends(g: Gen, fits: Int[], e: TurnEnds, turns: String) -> TurnsOf
  from = value(g, e.from)
  to = value(g, e.to)
  some = tmp(g, "icmp #{of_two(e.inclusive, "sle", "slt")} i64 #{from}, #{to}")
  count = tmp(g, "sub i64 #{to}, #{from}")
  count = tmp(g, "add i64 #{count}, #{of_two(e.inclusive, "1", "0")}")
  count = tmp(g, "select i1 #{some}, i64 #{count}, i64 0")
  _small(g, fits, to)
  all = tmp(g, "mul i64 #{turns}, #{count}")
  first = _small(g, fits, from)
  TurnsOf.new(first, _small(g, fits, count), all)
end

# The number of a loop among those for the card, or -1.
def card_number(g: Gen, loop: Int) -> Int
  for i in 0...g.cards.length
    return i if g.cards[i].fn_ == g.now[0].fn_ and g.cards[i].loop == loop
  end
  -1
end

# Gives a loop to the card, and goes to `after` when it did it.
def give_to_card(g: Gen, number: Int, loop: Int, from: String, to: String, after: String)
  p = g.m.loops[loop]
  # The cores have those that it refuses: see `check_types`.
  ready = g.ready.find { |one| one.from == number }
  return if ready == nil

  k = ready.kernel
  count = tmp(g, "sub i64 #{to}, #{from}")
  count = tmp(g, "add i64 #{count}, #{of_two(p.inclusive, "1", "0")}")
  fits = [named(g, tmp(g, "icmp sgt i64 #{count}, 0"))]
  # Those of `u` in the code of the card.
  let numbers: String[] = []
  end_ = tmp(g, "add i64 #{from}, #{count}")
  _small(g, fits, end_)
  first = _small(g, fits, from)
  many = _small(g, fits, count)
  # The loop inside, when its turns run at the same time too.
  turns = count
  across = k.across
  if across == nil
    numbers = [first, many, "0", "0", "1"]
  else
    rows = across.rows
    tables = "0"
    if rows != nil
      one = _ends(g, fits, rows, turns)
      tables = many
      first = one.from
      many = one.count
      turns = one.all
    end
    columns = _ends(g, fits, across.columns, turns)
    turns = columns.all
    numbers = [first, many, tables, columns.from, columns.count]
  end
  for x in k.scalars
    numbers.push(_scalar_for_card(g, fits, x))
  end
  let arrays: String[] = []
  for a in k.arrays
    array = tmp(g, "load ptr, ptr #{where_is(g, a.var)}")
    data = header(g, array, 0)
    len = header(g, array, 1)
    numbers.push(_small(g, fits, len))
    next unless used?(a)

    arrays.push(tmp(g, "ptrtoint ptr #{data} to i64"))
    arrays.push(tmp(g, "mul i64 #{len}, #{size_text(g, a.item)}"))
    if a.whole > 0
      # The turns have all the elements, and each one its own.
      all = tmp(g, "mul i64 #{turns}, #{a.whole}")
      whole = tmp(g, "icmp eq i64 #{all}, #{len}")
      arrays.push(tmp(g, "select i1 #{whole}, i64 3, i64 1"))
    else
      arrays.push(of_two(a.writes, "1", "0"))
    end
  end
  check = k.check
  if check != nil
    last = tmp(g, "sub i64 #{end_}, 1")
    fits.push(named(g, _good(g, check, from, last, [])))
  end
  all = _all(g, fits)
  ask = label(g, "card")
  cores = label(g, "cores")
  branch(g, all, ask, cores)
  open_label(g, ask)
  u = _list(g, "i32", numbers)
  places = _list(g, "i64", arrays)
  given = given_arrays(k)
  which = number | g.small[number] << 16
  sure = of_two(check != nil, "1", "0")
  ran = tmp(g, "call i32 @zs_card(i32 #{which}, ptr #{u}, ptr #{places}, i32 #{given.length}, i32 #{sure})")
  ran = tmp(g, "icmp ne i32 #{ran}, 0")
  branch(g, ran, after, cores)
  open_label(g, cores)
  let vars: Int[] = []
  for v in given.map { |a| a.var }.sort
    vars.push(v)
    vars.push(0)
    for a in given
      vars[vars.length - 1] = 1 if a.var == v and a.writes
    end
  end
  touch(g, Touched.new(THESE, -1, vars, []))
end

def _scalar_for_card(g: Gen, fits: Int[], x: Scalar) -> String
  slot_ = field_ptr(g, var_ty(g, x.var), where_is(g, x.var), x.path)
  v = read_mem(g, x.ty, slot_.at, "")
  case x.ty
  when FLOAT32 then return tmp(g, "bitcast float #{v} to i32")
  when FLOAT16
    wide = tmp(g, "call float @half.to.float(i16 #{v})")
    return tmp(g, "bitcast float #{wide} to i32")
  when BOOL then return tmp(g, "zext i1 #{v} to i32")
  when INT then return _small(g, fits, v)
  end
  wide = tmp(g, "#{of_two(x.ty == BYTE, "zext", "sext")} #{reg(g, x.ty)} #{v} to i64")
  _small(g, fits, wide)
end

def _list(g: Gen, t: String, items: String[]) -> String
  kind = "[#{[items.length, 1].max} x #{t}]"
  where = slot(g, kind)
  for i in 0...items.length
    at = tmp(g, "getelementptr #{kind}, ptr #{where}, i32 0, i32 #{i}")
    put(g, "store #{t} #{items[i]}, ptr #{at}")
  end
  where
end

# Are they all true? They are some of `names`.
def _all(g: Gen, these: Int[]) -> String
  return "true" if these.empty?

  all = g.names[these[0]]
  for i in 1...these.length
    all = tmp(g, "and i1 #{all}, #{g.names[these[i]]}")
  end
  all
end

# What a variable stands for at one end of a loop: a number, as one of `names`, or the
# value that the turn gives it once.
struct StandsFor
  var: Int
  number: Int
  once: Int
end

# Is all right at both ends of a loop that has a turn, and at both ends of those inside
# each time?
def _good(g: Gen, c: Nest, first: String, last: String, around: StandsFor[]) -> String
  let good: Int[] = []
  for end_ in [first, last]
    known = around + [StandsFor.new(c.steps.var, named(g, end_), -1)]
    for x in c.steps.once
      known.push(StandsFor.new(x.var, -1, x.value))
    end
    for e in c.all
      _at_end(g, e, known, good)
    end
    for x in c.places
      i = _at_end(g, x.at, known, good)
      array = tmp(g, "load ptr, ptr #{where_is(g, var_of(g.m, x.arr))}")
      len = header(g, array, 1)
      good.push(named(g, tmp(g, "icmp ult i64 #{i}, #{len}")))
    end
    for i in c.inner
      from = _at_end(g, i.from, known, good)
      to = _at_end(g, i.to, known, good)
      stop = tmp(g, "add i64 #{to}, #{of_two(i.inclusive, "0", "-1")}")
      none = tmp(g, "icmp sgt i64 #{from}, #{stop}")
      more = tmp(g, "sub i64 #{stop}, #{from}")
      let inside: Int[] = []
      inside.push(named(g, tmp(g, "icmp slt i64 #{more}, #{i.most}")))
      inside.push(named(g, tmp(g, "icmp slt i64 #{stop}, 2147483647")))
      inside.push(named(g, _good(g, i.nest, from, stop, known)))
      ok = _all(g, inside)
      good.push(named(g, tmp(g, "or i1 #{none}, #{ok}")))
    end
  end
  _all(g, good)
end

# A whole number at one end of a loop. `good` gets whether it fits in 32 bits.
def _at_end(g: Gen, e: Int, known: StandsFor[], good: Int[]) -> String
  v = var_of(g.m, e)
  if v >= 0
    for i in 1..known.length
      one = known[known.length - i]
      next if one.var != v
      return g.names[one.number] if one.once < 0

      return _at_end(g, one.once, known, good)
    end
    return value(g, e)
  end
  sides = sides_of(g.m, e)
  return value(g, e) if sides == nil

  a = _at_end(g, sides.left, known, good)
  b = _at_end(g, sides.right, known, good)
  return tmp(g, "sdiv i64 #{a}, #{b}") if sides.op == BinOp.Div  # by a number that is not 0

  how = "mul"
  how = "add" if sides.op == BinOp.Add
  how = "sub" if sides.op == BinOp.Sub
  x = tmp(g, "#{how} i64 #{a}, #{b}")
  moved = tmp(g, "add i64 #{x}, #{1 << 31}")
  good.push(named(g, tmp(g, "icmp ult i64 #{moved}, #{1 << 32}")))
  x
end

# What stands for a `ZKernel` of the runtime.
const CARD_TYPE = "{ [4 x ptr], [4 x i32], i32, i32, i32, ptr }"

# The loops for the card, as Vulkan takes them. JavaScript has its own list.
def card_constants(all: ReadyLoop[], src: Sources) -> String
  let out: String[] = []
  let table: String[] = []
  names = ["zs_card", "zs_plain", "zs_halves", "zs_grid"]
  for i in 0...all.length
    k = all[i]
    codes = card_binary(k.kernel)
    let places: String[] = []
    for n in 0...4
      if codes[n].empty?
        places.push("ptr null")
      else
        words = codes[n].map { |w| "i32 #{w}" }.join(", ")
        out.push("@#{names[n]}#{i} = private unnamed_addr constant [#{codes[n].length} x i32] [#{words}]\n")
        places.push("ptr @#{names[n]}#{i}")
      end
    end
    sizes = codes.map { |code| "i32 #{4 * code.length}" }.join(", ")
    at = place(src, k.at.start)
    name = "#{src.files[at.file].path}:#{at.line}".replace("\\", "/").replace("\"", "/")
    out.push("@zs_loop#{i} = private unnamed_addr constant [#{name.bytesize + 1} x i8] c\"#{name}\\00\"\n")
    numbers = "i32 #{k.words}, i32 #{k.tile}, i32 #{k.writes.length}"
    table.push("#{CARD_TYPE} { [4 x ptr] [#{places.join(", ")}], [4 x i32] [#{sizes}], #{numbers}, ptr @zs_loop#{i} }")
  end
  out.push("@zs_cards = hidden constant [#{table.length} x #{CARD_TYPE}] [#{table.join(", ")}]\n")
  out.join("")
end
