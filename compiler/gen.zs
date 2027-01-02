# The generator of LLVM IR: what it knows while it writes a function, and the
# small things that all its parts need. Variables are stack slots, which LLVM
# turns into registers.
#
# As in the checker, a function gets a copy of `Gen`, whose arrays are shared. So
# what changes is in arrays: `g.now[0]` has the rest.
#
# Each function is written in an `arena`, and nothing here keeps a text of it. The
# lines are added to arrays of bytes, and the names that are needed later are
# copied in `names`, where `named` gives them a number.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./sources.zs"
import "./natives.zs"
import "./bits.zs"
import "./debug.zs"
import "./lines.zs"
import "./card.zs"
import "./held.zs"
import "./calls_card.zs"

struct Options
  # Integer overflow stops the program, as in Soli. Without it, it wraps.
  overflow: Bool
  debug: Bool
  # LLVM will optimise.
  fast: Bool
  wasm: Bool
  # With `wasm`: the program has a parallel loop, so perhaps several threads.
  threads: Bool
  # For a 64-bit ARM processor.
  arm: Bool
end

# The loop that the lines are in: where its next turn starts, where it ends, and
# how many arenas are open around it.
struct LoopEnds
  # Two of `names`.
  next: Int
  stop: Int
  arenas: Int
end

# What needs no check any more: expressions, by their numbers. An addition can
# fit and be a wrong index.
struct Sure
  # The indexes that are right, and the pushes that have their place.
  right: Hash<Int, Bool>
  # The operations whose result has room in 64 bits.
  fits: Hash<Int, Bool>
  # The variables that fit in 32 bits without a sign, and the most they are.
  narrow: Hash<Int, Int>
end

# A hash, a key, and where the pair is, or null, as one of `names`. `hash` is -1
# without one.
struct Looked
  hash: Int
  key: Int
  entry: Int
end

# A total that a loop adds up apart: where, as one of `names`, and on 32 bits or
# 64.
struct Apart
  slot: Int
  short: Bool
end

# Where a function starts: a file, and a line in it.
struct Start
  file: Int
  line: Int
end

struct Doing
  # The function being written, the file it is in, and its first line there.
  fn_: Int
  home: Int
  first: Int
  strings: Int
  next: Int
  # The current block already ended with a jump.
  done: Bool
  # The position of the next instructions, for the debugger, or -1.
  here: Int
  # How many are written.
  lines: Int
  ret: Int
  # Where the arenas and the loops of the function or of the block being written
  # start in `arenas` and in `loops`.
  arenas: Int
  loops: Int
  # In the body of a `try`: where the value to return goes, as one of `names`, or
  # -1, and the answers that it gives, one bit for each.
  tries: Bool
  slot: Int
  used: Int
  # A variable, and a number that divides it on this side of an `if`, or 0.
  exact: Int
  by: Int
  # Two functions have the same number.
  clash: Bool
  # What the lines do about the arrays that the graphics card holds, and what they
  # touch after each loop, whose arrays are in `after_vars` and in `after_fields`: see
  # `calls_card.zs`.
  asks: Int
  after: Int
  given: Int
end

struct Gen
  m: Module
  src: Sources
  opts: Options
  natives: Native[]
  # The place of each in `natives`.
  by_name: Hash<String, Int>
  debug: Debug
  now: Doing[]
  globals: Byte[]
  # The lines being written. Those of a block that becomes a function come after
  # those of the function around it, until they are in `blocks`.
  body: Byte[]
  slots: Byte[]
  blocks: Byte[]
  # What the function calls its variables, its arenas and its labels.
  names: String[]
  # Where each variable of the function is, and the arenas that are open.
  vars: Int[]
  arenas: Int[]
  loops: LoopEnds[]
  # For the turns of now.
  sure: Sure
  # The pair of a hash that the statement of now has looked for.
  looked: Looked[]
  apart: Hash<Int, Apart>
  # How LLVM writes each type in a register.
  regs: String[]
  # By the names that LLVM has for them: the structs, and the functions of C.
  structs: Hash<String, Int>
  externs: Hash<String, Int>
  # The loops for the graphics card, and for each the number of another one for few
  # turns, or 0.
  cards: CardLoop[]
  ready: ReadyLoop[]
  small: Int[]
  # As the program has them for Vulkan.
  card_text: String
  # Where the cores need what is there.
  held: CardUse
  after_vars: Int[]
  after_fields: Int[]
  # Where each function starts, by its number.
  starts: Hash<Int, Start>
  # How the code says a place: see `ZAt` in the runtime. -1 is by the number of
  # the file: these are short. Anything else goes with the name of the function in
  # a number for it: its code does not change when what comes before it does.
  salt: Int
end

def nothing_sure -> Sure
  Sure.new({}, {}, {})
end

# Puts what is `sure` in the place of what was, which it gives back.
def now_sure(g: Gen, sure: Sure) -> Sure
  old = nothing_sure()
  _all_sure(g.sure, old)
  for e in g.sure.right.keys
    g.sure.right.delete(e)
  end
  for e in g.sure.fits.keys
    g.sure.fits.delete(e)
  end
  for v in g.sure.narrow.keys
    g.sure.narrow.delete(v)
  end
  _all_sure(sure, g.sure)
  old
end

def _all_sure(from: Sure, to: Sure)
  for e in from.right
    to.right[e] = true
  end
  for e in from.fits
    to.fits[e] = true
  end
  for v in from.narrow
    to.narrow[v] = from.narrow[v]
  end
end

def not_looked -> Looked
  Looked.new(-1, -1, -1)
end

def _no_loops_yet -> CardLoop[]
  []
end

def new_gen(m: Module, src: Sources, opts: Options, salt: Int) -> Gen
  natives = new_natives()
  let by_name: Hash<String, Int> = {}
  for i in 0...natives.length
    by_name[natives[i].name] = i
  end
  debug = new_debug(src, opts.debug)
  now = Doing.new(
    fn_: 0,
    home: 0,
    first: 0,
    strings: 0,
    next: 0,
    done: false,
    here: -1,
    lines: 0,
    ret: VOID,
    arenas: 0,
    loops: 0,
    tries: false,
    slot: -1,
    used: 0,
    exact: -1,
    by: 0,
    clash: false,
    asks: ASKS_NOTHING,
    after: ANY_ARRAY,
    given: -1
  )
  cards = _no_loops_yet()
  cards = card_loops(m) if opts.threads or not opts.wasm
  ready = ready_if(m, not cards.empty?)
  let small: Int[] = []
  held = no_card_use(m)
  card_text = ""
  unless cards.empty?
    small = small_loops(ready, cards.length)
    held = card_use(m)
    card_text = card_constants(ready, src) unless opts.wasm
  end
  g = Gen.new(
    m: m,
    src: src,
    opts: opts,
    natives: natives,
    by_name: by_name,
    debug: debug,
    now: [now],
    globals: [],
    body: [],
    slots: [],
    blocks: [],
    names: [],
    vars: [],
    arenas: [],
    loops: [],
    sure: nothing_sure(),
    looked: [not_looked()],
    apart: {},
    regs: [],
    structs: {},
    externs: {},
    cards: cards,
    ready: ready,
    small: small,
    card_text: card_text,
    held: held,
    after_vars: [],
    after_fields: [],
    starts: {},
    salt: salt
  )
  for i in 0...m.structs.length
    g.structs[struct_name(m, i)] = i unless m.structs[i].open
  end
  for t in 0...m.types.forms.length
    g.regs.push("")
  end
  for t in 0...m.types.forms.length
    _find_reg(g, t)
  end
  for i in 0...m.fns.length
    next if m.fns[i].kind != FnKind.Extern or g.externs.has_key(m.fns[i].name)

    g.externs[m.fns[i].name] = i
  end
  # What a turn of a parallel loop allocates is freed with it.
  stmts = m.stmts.slice(0)
  for p in m.loops
    s = _loop_on(m, p.var, m.blocks[p.turns].body)
    next if s < 0

    match m.stmts[s]
      TStmtForm.ForRange(var, from, to, inclusive, body) => begin
        if allocates?(g, body)
          stmts.push(TStmtForm.Arena(body))
          stmts[s] = TStmtForm.ForRange(var, from, to, inclusive, [stmts.length - 1])
        end
      end
      _ => begin
      end
    end
  end
  g.m.stmts = stmts
  g
end

# The loop that sets a variable, which is there or in the first loop, or -1.
def _loop_on(m: Module, var: Int, body: Int[]) -> Int
  for s in body
    found = -1
    match m.stmts[s]
      TStmtForm.ForRange(v, _, _, _, inside) => begin
        return s if v == var

        found = _loop_on(m, var, inside)
      end
      _ => begin
      end
    end
    return found if found >= 0
  end
  -1
end

# ---- what the program has ---------------------------------------------------

def form(g: Gen, e: Int) -> TForm
  g.m.exprs[e].form
end

def type_of(g: Gen, e: Int) -> Int
  g.m.exprs[e].ty
end

# The variable that an expression is, or -1.
def var_of(m: Module, e: Int) -> Int
  match m.exprs[e].form
    TForm.Var(v) => v,
    _ => -1,
  end
end

# The number that the program writes there.
def whole_of(m: Module, e: Int) -> Int?
  match m.exprs[e].form
    TForm.Int(n) => n,
    _ => nil,
  end
end

# An operation with two sides.
struct Sides
  op: BinOp
  left: Int
  right: Int
end

def sides_of(m: Module, e: Int) -> Sides?
  match m.exprs[e].form
    TForm.Bin(op, a, b) => Sides.new(op, a, b),
    _ => nil,
  end
end

# The first argument of a builtin, or -1 for anything else.
def first_of(m: Module, e: Int) -> Int
  match m.exprs[e].form
    TForm.Builtin(_, args) => args[0],
    _ => -1,
  end
end

def now_fn(g: Gen) -> TFn
  g.m.fns[g.now[0].fn_]
end

def var_ty(g: Gen, v: Int) -> Int
  now_fn(g).vars[v].ty
end

def native_of(g: Gen, name: String) -> Native
  g.natives[g.by_name[name]]
end

def of_two(yes: Bool, a: String, b: String) -> String
  return a if yes

  b
end

# ---- types ------------------------------------------------------------------

# The type of a value in a register.
def reg(g: Gen, t: Int) -> String
  g.regs[t]
end

# All of them are written at the start, those inside first.
def _find_reg(g: Gen, t: Int)
  return if g.regs[t] != ""

  inside = inner_ty(g.m.types, t)
  _find_reg(g, inside) if inside >= 0
  g.regs[t] = _reg_text(g, t)
end

def _reg_text(g: Gen, t: Int) -> String
  match g.m.types.forms[t]
    TyForm.Basic => begin
      case t
      when INT then "i64"
      when FLOAT then "double"
      when FLOAT32 then "float"
      when BOOL then "i1"
      when BYTE, INT8 then "i8"
        # The bits: the few processors that compute with them are not asked to.
      when INT16, FLOAT16 then "i16"
      when INT32 then "i32"
      when FLOAT32X8 then "<8 x float>"
      when FLOATX4 then "<4 x double>"
      when STR then "%str"
      else "void"
      end
    end
    TyForm.Array(_) => "ptr",
    TyForm.Hash(_, _) => "ptr",
    TyForm.Fn(_, _) => "%fn",
    TyForm.Struct(i) => struct_name(g.m, i),
    TyForm.Opt(of) => "{ i8, #{mem(g, of)} }",
  end
end

# The type of a value in memory, where a Bool takes a byte, and a vector needs no
# more room between two of them than its floats do.
def mem(g: Gen, t: Int) -> String
  return "i8" if t == BOOL
  return "[8 x float]" if t == FLOAT32X8
  return "[4 x double]" if t == FLOATX4

  reg(g, t)
end

def struct_name(m: Module, i: Int) -> String
  name = m.structs[i].name
  for k in 0...name.bytesize
    return "%\"S.#{name}\"" unless name_byte?(name.byte(k))
  end
  "%S.#{name}"
end

# A letter, a digit, `_` or a point.
def name_byte?(b: Int) -> Bool
  b >= 97 and b <= 122 or b >= 65 and b <= 90 or b >= 48 and b <= 57 or b == 95 or b == 46
end

def size_text(g: Gen, t: Int) -> String
  "ptrtoint (ptr getelementptr (#{mem(g, t)}, ptr null, i64 1) to i64)"
end

# What kind of memory it is.
def tag(t: Int) -> String
  case t
  when INT then ", !tbaa !13"
  when FLOAT, FLOATX4 then ", !tbaa !14"
  when FLOAT32, FLOAT32X8 then ", !tbaa !16"
  when BOOL, BYTE, INT8 then ", !tbaa !15"
  when INT16 then ", !tbaa !22"
  when INT32 then ", !tbaa !24"
  when FLOAT16 then ", !tbaa !26"
  else ", !tbaa !12"
  end
end

# How the runtime calls the type of the items of an array: see `KIND_INT`.
def kind_of(t: Int) -> Int
  case t
  when INT then 0
  when FLOAT then 1
  when FLOAT32 then 2
  when BYTE then 3
  when STR then 4
  when BOOL then 5
  when INT8 then 6
  when INT16 then 7
  when INT32 then 8
  when FLOAT16 then 9
  else -1
  end
end

# How a small value is given to C: the rest of its register is filled, since some
# systems ask for it. Others, as Linux on ARM, do not. So nothing is said of the
# small values that come from C: what reads them fills the rest itself.
def extended(t: Int) -> String
  return " zeroext" if t == BOOL or t == BYTE
  return " signext" if t == INT8 or t == INT16

  ""
end

# ---- instructions -----------------------------------------------------------

# Adds a text to those of `out`.
def add(out: Byte[], text: String)
  for i in 0...text.bytesize
    out.push(text.byte(i).to_byte)
  end
end

# What `all` has from a byte on, which leaves it.
def cut(all: Byte[], from: Int) -> String
  text = all.slice(from).to_s
  while all.length > from
    all.pop
  end
  text
end

# Keeps a copy of a name, and gives its place in `names`.
def named(g: Gen, name: String) -> Int
  g.names.push_copy(name)
  g.names.length - 1
end

# Where a variable of the function is.
def where_is(g: Gen, v: Int) -> String
  g.names[g.vars[v]]
end

def put(g: Gen, text: String)
  add(g.body, "  ")
  add(g.body, text)
  _end_line(g)
end

def _end_line(g: Gen)
  here = g.now[0].here
  add(g.body, ", !dbg !#{here}") if here >= 0
  g.body.push(10)
  g.now[0].lines += 1
end

def tmp(g: Gen, text: String) -> String
  g.now[0].next += 1
  name = "%t#{g.now[0].next}"
  add(g.body, "  ")
  add(g.body, name)
  add(g.body, " = ")
  add(g.body, text)
  _end_line(g)
  name
end

def slot(g: Gen, ty: String) -> String
  g.now[0].next += 1
  name = "%s#{g.now[0].next}"
  add(g.slots, "  #{name} = alloca #{ty}\n")
  name
end

def label(g: Gen, name: String) -> String
  g.now[0].next += 1
  "#{name}#{g.now[0].next}"
end

def open_label(g: Gen, name: String)
  add(g.body, "#{name}:\n")
  g.now[0].lines += 1
  g.now[0].done = false
end

def jump(g: Gen, to: String)
  return if g.now[0].done

  put(g, "br label %#{to}")
  g.now[0].done = true
end

def branch(g: Gen, cond: String, yes: String, no: String)
  put(g, "br i1 #{cond}, label %#{yes}, label %#{no}")
  g.now[0].done = true
end

# The same, when it nearly always goes to `yes`.
def likely(g: Gen, cond: String, yes: String, no: String)
  put(g, "br i1 #{cond}, label %#{yes}, label %#{no}, !prof !19")
  g.now[0].done = true
end

# Goes on if `ok`, or calls a function that does not come back.
def guard(g: Gen, ok: String, fail: String)
  good = label(g, "ok")
  wrong = label(g, "bad")
  branch(g, ok, good, wrong)
  open_label(g, wrong)
  put(g, "call void #{fail}")
  put(g, "unreachable")
  open_label(g, good)
end

# ---- places -----------------------------------------------------------------

# A place as the runtime takes it: see `ZAt` there.
def place_number(g: Gen, at: Span) -> String
  p = place(g.src, at.start)
  now = g.now[0]
  first = 0
  first = now.first if p.file == now.home and g.salt >= 0
  # What is longer than that has several numbers.
  part = (p.line - first) >> 16
  from = first + (part << 16)
  number = (p.file + part * g.src.files.length) & 0xffffffff
  if g.salt >= 0
    elsewhere = 0
    elsewhere = p.file + 1 if p.file != now.home
    # A program can have its own `main`, beside the lines at its top.
    symbol = ""
    symbol = g.m.fns[now.fn_].symbol if now.fn_ + 1 != g.m.fns.length
    number = mix(g.salt, "#{symbol} #{part} #{elsewhere}") & 0xffffffff
  end
  known = g.starts.get(number)
  if known == nil
    g.starts[number] = Start.new(p.file, from)
  elsif known.file != p.file or known.line != from
    g.now[0].clash = true
  end
  g.now[0].clash = true if number == 0 and g.salt >= 0
  unsigned(number << 32 | (p.line - from) << 16 | [p.column, 0xffff].min)
end

def place_of_error(g: Gen, at: Span) -> String
  "i64 #{place_number(g, at)}"
end

# The next instructions come from here.
def mark(g: Gen, offset: Int)
  g.now[0].here = debug_place(g.debug, offset, g.src) if g.opts.debug
end

# Says where a variable is, the first time it gets a value.
def show_var(g: Gen, v: Int, at: Span)
  show_var_in(g, v, at, where_is(g, v), "")
end

def show_var_in(g: Gen, v: Int, at: Span, where: String, how: String)
  return unless g.opts.debug

  f = now_fn(g)
  name = f.vars[v].name
  # One that the compiler made has no name, or a name with a space.
  return if name == "" or name.ends_with?(" ")

  n = debug_variable(g.debug, g.m, f, v, at, g.src)
  return if n < 0

  how_to = "metadata !DIExpression(#{how})"
  put(g, "call void @llvm.dbg.declare(metadata ptr #{where}, metadata !#{n}, #{how_to})")
end

# ---- memory -----------------------------------------------------------------

# A value from what a struct holds.
def loaded(g: Gen, t: Int, v: String) -> String
  return tmp(g, "trunc i8 #{v} to i1") if t == BOOL
  return v unless lanes_ty?(t)

  lane = reg(g, lane_ty(t))
  count = lane_count(t)
  all = "undef"
  for i in 0...count
    x = tmp(g, "extractvalue #{mem(g, t)} #{v}, #{i}")
    all = tmp(g, "insertelement <#{count} x #{lane}> #{all}, #{lane} #{x}, i64 #{i}")
  end
  all
end

def stored(g: Gen, t: Int, v: String) -> String
  return tmp(g, "zext i1 #{v} to i8") if t == BOOL
  return v unless lanes_ty?(t)

  lane = reg(g, lane_ty(t))
  count = lane_count(t)
  all = "undef"
  for i in 0...count
    x = tmp(g, "extractelement <#{count} x #{lane}> #{v}, i64 #{i}")
    all = tmp(g, "insertvalue #{mem(g, t)} #{all}, #{lane} #{x}, #{i}")
  end
  all
end

# An array gives a vector no more than the place of a float.
def _align(t: Int) -> String
  return ", align 4" if t == FLOAT32X8

  ", align 8"
end

def read_mem(g: Gen, t: Int, from: String, kind: String) -> String
  return tmp(g, "load #{reg(g, t)}, ptr #{from}#{_align(t)}#{kind}") if lanes_ty?(t)

  loaded(g, t, tmp(g, "load #{mem(g, t)}, ptr #{from}#{kind}"))
end

def write_mem(g: Gen, t: Int, v: String, to: String, kind: String)
  if lanes_ty?(t)
    put(g, "store #{reg(g, t)} #{v}, ptr #{to}#{_align(t)}#{kind}")
  else
    x = stored(g, t, v)
    put(g, "store #{mem(g, t)} #{x}, ptr #{to}#{kind}")
  end
end

def arena_now(g: Gen) -> String
  return "%arena" if g.arenas.length == g.now[0].arenas

  g.names[g.arenas[g.arenas.length - 1]]
end

# A string value in memory, for the runtime to read.
def spill(g: Gen, v: String) -> String
  p = slot(g, "%str")
  put(g, "store %str #{v}, ptr #{p}")
  p
end

# The address of a field inside a value, and its type.
struct FieldAt
  ty: Int
  at: String
end

def field_ptr(g: Gen, ty: Int, from: String, path: Int[]) -> FieldAt
  t = ty
  at = from
  for i in path
    of = inner_ty(g.m.types, t)
    if of >= 0
      at = tmp(g, "getelementptr #{reg(g, t)}, ptr #{at}, i32 0, i32 #{i}")
      t = of
      t = BOOL if i == 0
      next
    end
    s = struct_of(g.m.types, t)
    break if s < 0

    at = tmp(g, "getelementptr #{struct_name(g.m, s)}, ptr #{at}, i32 0, i32 #{i}")
    t = g.m.structs[s].fields[i].ty
  end
  FieldAt.new(t, at)
end
