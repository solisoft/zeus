# The code of functions, of the blocks that become one, and of `try`, whose body is
# a function that the runtime calls.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./sources.zs"
import "./llvm.zs"
import "./debug.zs"
import "./gen.zs"
import "./turns.zs"
import "./emit.zs"
import "./lines.zs"
import "./held.zs"
import "./calls_card.zs"

# What a body that becomes a function is.
const BLOCK = 0
# The turns of a parallel loop.
const TURNS = 1
const TRY = 2

# How the body of a `try` ends.
const _RETURNS = 1
const _BREAKS = 2
const _NEXT = 3
const _FAILED = -1

struct InnerFn
  name: String
  # The list of what it uses.
  env: String
  # For a `try`: where the value to return is, and how it can end, one bit for each
  # way.
  back: String
  used: Int
end

# The code of a function, what C calls for an exported one, and its constants.
struct Written
  code: String
  bridge: String
  globals: String
  lines: Int
end

# What a library keeps: the variable, and its room.
def kept_value(maker: TFn) -> String
  "@\"value.#{maker.symbol}\""
end

def kept_room(maker: TFn) -> String
  "@\"room.#{maker.symbol}\""
end

def kept_type(maker: TFn) -> Int
  n = maker.keeps.length
  return VOID if n == 0

  maker.vars[maker.keeps[n - 1].field].ty
end

# ---- functions --------------------------------------------------------------

def write_function(g: Gen, id: Int) -> Written
  m = g.m
  f = m.fns[id]
  return Written.new("", "", "", 0) if f.generic

  ret = reg(g, f.ret)
  if f.kind == FnKind.Extern
    params = f.params.map { |p| reg(g, p.ty) + extended(p.ty) }
    return Written.new("declare #{ret} @#{f.name}(#{params.join(", ")}) nounwind\n", "", "", 1)
  end
  _start_function(g, id, f)
  attrs = "nounwind"
  stop = 0
  # The attributes let a profiler walk up the calls.
  if g.opts.debug
    attrs = "nounwind uwtable \"frame-pointer\"=\"all\" !dbg !#{debug_function(g.debug, f, g.src)}"
    stop = [f.at.stop - 1, 0].max
  elsif takes_block?(m, f) and not f.recursive
    # The block of a call is then copied where the function calls it.
    attrs = "nounwind alwaysinline"
  elsif _only_fails?(m, f)
    attrs = "nounwind cold noinline"
  elsif g.opts.wasm and _takes_time?(m, f.body)
    # V8 compiles in haste, then better, and a call that has begun ends in the first
    # code. So a long one has to call something.
    attrs = "nounwind noinline"
  end
  for i in 0...f.params.length
    # Without a position, so a breakpoint on the function comes after.
    g.now[0].here = -1
    write_mem(g, f.params[i].ty, "%a#{i}", where_is(g, i), "")
    mark(g, f.at.start)
    show_var(g, i, f.at)
  end
  mark(g, f.at.start)
  for k in f.keeps
    next if k.value == id

    _make_kept(g, k.value)
    show_var(g, k.field, f.vars[k.field].at)
  end
  store_params = cut(g.body, 0)
  g.now[0].lines = 0
  write_lines(g, f.body)
  unless g.now[0].done
    mark(g, stop)
    put(g, of_two(f.ret == VOID, "ret void", "unreachable"))
  end
  blocks = cut(g.blocks, 0)
  lines = g.now[0].lines
  body = cut(g.body, 0)
  slots = cut(g.slots, 0)
  if id + 1 == m.fns.length
    return _written(g, "\ndefine hidden void @zs_main(ptr %arena) #{attrs} {\nentry:\n#{slots}#{card_start(g)}#{body}}\n#{blocks}", "")
  end
  # An engine of WebAssembly stops a recursion without end by itself, but knows
  # nothing of the stacks of the workers.
  if f.recursive and (g.opts.threads or not g.opts.wasm)
    mark(g, f.at.start)
    _stack_check(g, f.at)
  end
  check = cut(g.body, 0)
  # Its slots come with the others, and it has none.
  let list: String[] = []
  for i in 0...f.params.length
    list.push(", #{reg(g, f.params[i].ty)} %a#{i}")
  end
  params = list.join("")
  me = "@\"z.#{f.symbol}\"("
  copies = 0
  copies = _copies(lines, body.count(me)) unless g.opts.debug or _loops?(m, f.body, id)
  let names: String[] = []
  for i in 1..copies
    names.push("@\"z.#{f.symbol}.#{i}\"(")
  end
  names.push(me)
  # The steps of a reader are many and short. LLVM would copy them in one program
  # and not in another. Without optimisation, the variables of each copy would stay
  # apart, and take room at every level of a deep value.
  short = g.opts.fast and g.src.files[g.now[0].home].own and not f.recursive and not _takes_time?(m, f.body)
  attrs = "nounwind alwaysinline" if short and lines < 200 and attrs == "nounwind"
  first = body
  first = body.replace(me, names[0]) if copies > 0
  let out: String[] = []
  out.push("\ndefine internal fastcc #{ret} #{me}ptr %arena#{params}) #{attrs} {\nentry:\n")
  out.push("#{slots}#{check}#{store_params}#{first}}\n")
  # Each copy calls the next, and the last one the function itself.
  for i in 0...copies
    out.push("\ndefine internal fastcc #{ret} #{names[i]}ptr %arena#{params}) nounwind alwaysinline {\nentry:\n")
    out.push("#{slots}#{store_params}#{body.replace(me, names[i + 1])}}\n")
  end
  out.push(blocks)
  bridge = ""
  if f.kind == FnKind.Export
    bridge = _bridge(g, f)
  elsif f.kind == FnKind.Keep
    bridge = "#{kept_value(f)} = hidden global #{mem(g, kept_type(f))} zeroinitializer\n" +
    "#{kept_room(f)} = hidden global #{ROOM} zeroinitializer\n"
  end
  _written(g, out.join(""), bridge)
end

def _written(g: Gen, code: String, bridge: String) -> Written
  globals = cut(g.globals, 0) + cut(g.debug.nodes, 0)
  Written.new(code, bridge, globals, code.count("\n"))
end

def _start_function(g: Gen, id: Int, f: TFn)
  p = place(g.src, f.at.start)
  now = g.now[0]
  now.fn_ = id
  now.home = p.file
  now.first = p.line
  now.strings = 0
  now.next = 0
  now.done = false
  now.here = -1
  now.lines = 0
  now.ret = f.ret
  now.arenas = 0
  now.loops = 0
  now.tries = false
  now.slot = -1
  now.used = 0
  g.now[0] = now
  g.names.clear
  g.arenas.clear
  g.vars.clear
  for v in 0...f.vars.length
    k = f.keeps.find { |one| one.field == v }
    if k == nil
      g.vars.push(named(g, slot(g, mem(g, f.vars[v].ty))))
    else
      g.vars.push(named(g, kept_value(g.m.fns[k.value])))
    end
  end
  return unless g.held.there

  g.now[0].asks = ASKS_NOTHING
  g.now[0].asks = ASKS_EACH if g.held.comes[id]
  for v in 0...f.vars.length
    no_array(g, v) unless f.keeps.any? { |k| k.field == v }
  end
end

# The first call that needs what the library keeps makes it.
def _make_kept(g: Gen, maker: Int)
  f = g.m.fns[maker]
  room = kept_room(f)
  new = tmp(g, "call i32 @zs_keep_open(ptr #{room})")
  new = tmp(g, "icmp ne i32 #{new}, 0")
  make = label(g, "make")
  there = label(g, "there")
  branch(g, new, make, there)
  open_label(g, make)
  put(g, "call fastcc void @\"z.#{f.symbol}\"(ptr #{room})")
  put(g, "call void @zs_keep_done(ptr #{room})")
  jump(g, there)
  open_label(g, there)
end

# A recursion that never ends stops here, and not on a memory fault.
def _stack_check(g: Gen, at: Span)
  here = tmp(g, "call ptr @llvm.stacksave()")
  limit = tmp(g, "getelementptr %arena, ptr %arena, i32 0, i32 4")
  limit = tmp(g, "load ptr, ptr #{limit}")
  ok = tmp(g, "icmp uge ptr #{here}, #{limit}")
  where = place_of_error(g, at)
  go = label(g, "ok")
  deep = label(g, "deep")
  branch(g, ok, go, deep)
  open_label(g, deep)
  put(g, "call #{of_two(g.opts.wasm, "", "preserve_mostcc ")}void @zs_deep(#{where})")
  jump(g, go)
  open_label(g, go)
end

# The same function with the C calling convention and its result behind a pointer,
# for the generated C wrapper.
def _bridge(g: Gen, f: TFn) -> String
  let params: String[] = []
  let code: String[] = []
  let args: String[] = []
  for i in 0...f.params.length
    t = f.params[i].ty
    r = reg(g, t)
    name = "a"
    if t == STR
      params.push(", ptr %a#{i}")
      code.push("  %v#{i} = load %str, ptr %a#{i}\n")
      name = "v"
    elsif t == BOOL
      params.push(", i8 %a#{i}")
      code.push("  %v#{i} = icmp ne i8 %a#{i}, 0\n")
      name = "v"
    else
      params.push(", #{r} %a#{i}")
    end
    args.push(", #{r} %#{name}#{i}")
  end
  ret = reg(g, f.ret)
  call = "call fastcc #{ret} @\"z.#{f.name}\"(ptr %arena#{args.join("")})"
  # A library takes a lock around the call: see the wrappers in C.
  code.push("  call void @zs_keep_enter()\n") if g.opts.wasm and not f.keeps.empty?
  code.push(card_start(g))
  back = _back_from_card(g, f)
  if f.ret == VOID
    code.push("  #{call}\n#{back}\n")
  else
    code.push("  %r = #{call}\n#{back}\n")
    if f.ret == BOOL
      code.push("  %b = zext i1 %r to i8\n  store i8 %b, ptr %out\n")
    else
      code.push("  store #{ret} %r, ptr %out\n")
    end
  end
  start = "define hidden void @\"zx_#{f.name}\"(ptr %arena#{params.join("")}, ptr %out) nounwind {\n"
  "#{start}#{code.join("")}  ret void\n}\n"
end

# Who called looks at the arrays when this ends. What the library keeps can stay on the
# graphics card.
def _back_from_card(g: Gen, f: TFn) -> String
  return "" if not g.held.there or not g.held.comes[g.now[0].fn_]

  back = ""
  if not f.keeps.empty? and card_has?(g.held, f.ret)
    size = size_text(g, item_ty(g.m.types, f.ret))
    back = "  call void @zs_card_touch(ptr %r, i64 #{size}, i32 0)\n"
  end
  keeps = g.m.fns.any? { |one| one.kind == FnKind.Keep }
  "#{back}  call void @zs_card_#{of_two(keeps, "leave", "back")}()\n"
end

# ---- blocks -----------------------------------------------------------------

# The variables that a block creates, among those of the function.
def own_flags(g: Gen, b: TBlock) -> Bool[]
  mine = Array.new(now_fn(g).vars.length, false)
  for v in b.own...b.own_end
    mine[v] = true
  end
  mine
end

# A block as a function, and the pair that stands for it: the address of that
# function, and the one of a list with the arena of the block and the variables it
# uses.
def block_value(g: Gen, id: Int, at: Span) -> String
  b = g.m.blocks[id]
  asks = g.now[0].asks
  g.now[0].asks = ASKS_EACH if asks == ASKS_IN_BLOCKS or asks == ASKS_AFTER_BLOCKS
  made = write_inner(g, b.body, b.params, b.ret, own_flags(g, b), at, BLOCK)
  g.now[0].asks = asks
  tmp(g, "insertvalue %fn { ptr #{made.name}, ptr undef }, ptr #{made.env}, 1")
end

# A type and a value of it.
struct Held
  ty: String
  value: String
end

# Writes a body as a function, and the list of what it uses. The one of a parallel
# loop is called by the runtime, with an arena of its own, and copies the
# variables: no turn changes them. The one of a `try` is given the values that it
# does not change, so that the function around can keep them in registers.
def write_inner(g: Gen, body: Int[], params: Int[], ret: Int, mine: Bool[], at: Span, what: Int) -> InnerFn
  f = now_fn(g)
  count = f.vars.length
  used = Array.new(count, false)
  changed = Array.new(count, false)
  walk(g.m, body) do |n|
    match n
      Node.Sets(v, _) => begin
        used[v] = true
        changed[v] = true
      end
      Node.Expr(e) => begin
        v = var_of(g.m, e)
        used[v] = true if v >= 0
      end
      _ => begin
      end
    end
  end
  for v in params
    used[v] = true
  end
  given = Array.new(count, false)
  let taken: Int[] = []
  for v in 0...count
    next if not used[v] or mine[v]

    taken.push(v)
    given[v] = what == TRY and not changed[v]
  end

  held = [Held.new("ptr", arena_now(g))]
  for v in taken
    if given[v]
      t = mem(g, f.vars[v].ty)
      held.push(Held.new(t, tmp(g, "load #{t}, ptr #{where_is(g, v)}")))
    else
      held.push(Held.new("ptr", where_is(g, v)))
    end
  end
  # Where the value of a `return` goes: in the function, not in a `try` around.
  back = ""
  if what == TRY and g.now[0].ret != VOID
    back = slot(g, mem(g, g.now[0].ret)) if g.now[0].slot < 0
    back = g.names[g.now[0].slot] if g.now[0].slot >= 0
    held.push(Held.new("ptr", back))
  end
  list = "{ #{held.map { |h| h.ty }.join(", ")} }"
  env = slot(g, list)
  for i in 0...held.length
    p = tmp(g, "getelementptr #{list}, ptr #{env}, i32 0, i32 #{i}")
    put(g, "store #{held[i].ty} #{held[i].value}, ptr #{p}")
  end

  # The function around waits while the block is written. This does not have all the
  # variables of the line around it.
  after = after_now(g)
  outer = g.now[0]
  vars = g.vars.slice(0)
  first_line = g.body.length
  first_slot = g.slots.length
  now = g.now[0]
  now.arenas = g.arenas.length
  now.loops = g.loops.length
  now.tries = what == TRY
  now.slot = -1
  now.used = 0
  now.ret = ret if what != TRY
  now.here = -1
  now.after = ANY_ARRAY
  g.now[0] = now
  attrs = of_two(what == BLOCK, "nounwind alwaysinline", "nounwind")
  around = debug_outer(g.debug)
  if g.opts.debug
    attrs = "nounwind uwtable \"frame-pointer\"=\"all\" !dbg !#{debug_block(g.debug, f, at, g.src)}"
  end
  mark(g, at.start)
  if what != TURNS
    first = tmp(g, "getelementptr #{list}, ptr %env, i32 0, i32 0")
    put(g, "%arena = load ptr, ptr #{first}")
  end
  for i in 0...taken.length
    _take(g, taken[i], i + 1, list, given[taken[i]], at, what)
  end
  for v in 0...count
    g.vars[v] = named(g, slot(g, mem(g, f.vars[v].ty))) if used[v] and mine[v]
  end
  for v in 0...count
    no_array(g, v) if used[v] and mine[v]
  end
  if back != ""
    p = tmp(g, "getelementptr #{list}, ptr %env, i32 0, i32 #{taken.length + 1}")
    g.now[0].slot = named(g, tmp(g, "load ptr, ptr #{p}"))
  end
  let taking: String[] = []
  for i in 0...params.length
    v = params[i]
    taking.push(", #{reg(g, f.vars[v].ty)} %a#{i}")
    write_mem(g, f.vars[v].ty, "%a#{i}", where_is(g, v), "")
    show_var(g, v, at)
  end
  write_block(g, body)
  unless g.now[0].done
    end_ = "unreachable"
    end_ = "ret void" if ret == VOID
    end_ = "ret i32 0" if what == TRY
    put(g, end_)
  end
  g.now[0].next += 1
  name = "@\"z.#{f.symbol}.b#{g.now[0].next}\""
  gives = case what
  when BLOCK then "fastcc #{reg(g, ret)}"
  when TURNS then "void"
  else "i32"
  end
  with_arena = of_two(what == TURNS, ", ptr %arena", "")
  head = "\ndefine internal #{gives} #{name}(ptr %env#{with_arena}#{taking.join("")}) #{attrs} {\nentry:\n"
  slots = cut(g.slots, first_slot)
  add(g.blocks, "#{head}#{slots}#{cut(g.body, first_line)}}\n")
  # It goes on where it was, but for what counts through all of it.
  now = g.now[0]
  outer.next = now.next
  outer.strings = now.strings
  outer.clash = now.clash
  outer.exact = now.exact
  outer.by = now.by
  outer.done = false
  g.now[0] = outer
  set_after(g, after)
  for v in 0...count
    g.vars[v] = vars[v]
  end
  debug_back(g.debug, around) if g.opts.debug
  InnerFn.new(name, env, back, now.used)
end

# Where a body finds a variable of the function around it.
def _take(g: Gen, v: Int, i: Int, list: String, given: Bool, at: Span, what: Int)
  p = tmp(g, "getelementptr #{list}, ptr %env, i32 0, i32 #{i}")
  p = tmp(g, "load ptr, ptr #{p}") unless given
  if given or what == TURNS
    t = mem(g, var_ty(g, v))
    x = tmp(g, "load #{t}, ptr #{p}")
    g.vars[v] = named(g, slot(g, t))
    put(g, "store #{t} #{x}, ptr #{where_is(g, v)}")
    show_var(g, v, at)
    return
  end
  if g.opts.debug
    # The address stays in memory, for the debugger to find it.
    where = slot(g, "ptr")
    put(g, "store ptr #{p}, ptr #{where}")
    show_var_in(g, v, at, where, "DW_OP_deref")
  end
  g.vars[v] = named(g, p)
end

# ---- try --------------------------------------------------------------------

# Leaves the function, or the body of a `try`, with one of its answers.
def give_back(g: Gen, v: String)
  now = g.now[0]
  if now.tries
    write_mem(g, now.ret, v, g.names[now.slot], "") if v != "" and now.slot >= 0
    _answer(g, _RETURNS)
    return
  end
  close_arenas(g, now.arenas)
  if v == ""
    put(g, "ret void")
  else
    put(g, "ret #{reg(g, now.ret)} #{v}")
  end
  g.now[0].done = true
end

def _answer(g: Gen, what: Int)
  close_arenas(g, g.now[0].arenas)
  put(g, "ret i32 #{what}")
  g.now[0].done = true
  g.now[0].used |= 1 << what
end

# `break`, or `next`.
def leave_loop(g: Gen, stop: Bool)
  if g.loops.length == g.now[0].loops
    _answer(g, _BREAKS) if stop
    _answer(g, _NEXT) unless stop
    return
  end
  l = g.loops[g.loops.length - 1]
  close_arenas(g, l.arenas)
  to = l.next
  to = l.stop if stop
  jump(g, g.names[to])
end

def write_try(g: Gen, s: Int)
  match g.m.stmts[s]
    TStmtForm.Catch(body, own, var, after_, at) => begin
      made = write_inner(g, body, [], VOID, _own_list(g, own), at, TRY)
      failure = "null"
      failure = slot(g, "%failure") if var >= 0
      end_ = _call_try(g, made, failure, "1")
      later = label(g, "after")
      caught = label(g, "caught")
      went = label(g, "went")
      failed = tmp(g, "icmp eq i32 #{end_}, #{_FAILED}")
      branch(g, failed, caught, went)
      open_label(g, caught)
      if var >= 0
        message = tmp(g, "load %str, ptr #{failure}")
        show_var(g, var, at)
        put(g, "store %str #{message}, ptr #{where_is(g, var)}")
      end
      write_block(g, after_)
      jump(g, later)
      open_label(g, went)
      _go_on(g, end_, made, "", later)
      open_label(g, later)
    end
    TStmtForm.Finally(body, own, after_, at) => begin
      made = write_inner(g, body, [], VOID, _own_list(g, own), at, TRY)
      failure = slot(g, "%failure")
      end_ = _call_try(g, made, failure, "0")
      later = label(g, "after")
      write_block(g, after_)
      _go_on(g, end_, made, failure, later) unless g.now[0].done
      open_label(g, later)
    end
    _ => begin
    end
  end
end

def _own_list(g: Gen, own: Int[]) -> Bool[]
  mine = Array.new(now_fn(g).vars.length, false)
  for v in own
    mine[v] = true
  end
  mine
end

def _call_try(g: Gen, made: InnerFn, failure: String, shown: String) -> String
  arena_ = arena_now(g)
  tmp(g, "call i32 @zs_try(ptr #{made.name}, ptr #{made.env}, ptr #{arena_}, ptr #{failure}, i32 #{shown})")
end

# After the body of a `try`: what it answered.
def _go_on(g: Gen, end_: String, made: InnerFn, failure: String, later: String)
  let ways: String[] = []
  let whats: Int[] = []
  let labels: String[] = []
  for what in [_RETURNS, _BREAKS, _NEXT]
    next if (made.used >> what) & 1 == 0

    l = label(g, "way")
    ways.push("i32 #{what}, label %#{l} ")
    whats.push(what)
    labels.push(l)
  end
  again = ""
  if failure != ""
    again = label(g, "again")
    ways.push("i32 #{_FAILED}, label %#{again} ")
  end
  put(g, "switch i32 #{end_}, label %#{later} [ #{ways.join("")}]")
  for i in 0...whats.length
    open_label(g, labels[i])
    if whats[i] != _RETURNS
      leave_loop(g, whats[i] == _BREAKS)
    elsif g.now[0].tries
      # The value is already where the `try` around looks for it.
      _answer(g, _RETURNS)
    else
      v = ""
      v = read_mem(g, g.now[0].ret, made.back, "") if made.back != ""
      give_back(g, v)
    end
  end
  if again != ""
    open_label(g, again)
    put(g, "call void @zs_fail_again(ptr #{failure})")
    put(g, "unreachable")
  end
  g.now[0].done = true
end

# ---- reading a function -----------------------------------------------------

def takes_block?(m: Module, f: TFn) -> Bool
  f.params.any? { |p| fn_ty?(m.types, p.ty) }
end

def _calls?(m: Module, e: Int, me: Int) -> Bool
  match m.exprs[e].form
    TForm.Call(f, _) => f == me,
    _ => false,
  end
end

def _returns_call?(m: Module, s: Int, me: Int) -> Bool
  match m.stmts[s]
    TStmtForm.Return(e) => begin
      return false if e == nil

      _calls?(m, e, me)
    end
    _ => false,
  end
end

def _ends_on_call?(m: Module, body: Int[], me: Int) -> Bool
  not body.empty? and _returns_call?(m, body[body.length - 1], me)
end

# Does this function end with a call to itself? LLVM then makes a loop of it, which
# is better than copies.
def _loops?(m: Module, body: Int[], me: Int) -> Bool
  for i in 0...body.length
    found = false
    match m.stmts[body[i]]
      TStmtForm.Return(_) => begin
        found = _returns_call?(m, body[i], me)
      end
      TStmtForm.Value(e) => begin
        found = i + 1 == body.length and _calls?(m, e, me)
      end
      TStmtForm.If(_, yes, no) => begin
        found = _loops?(m, yes, me) or _loops?(m, no, me)
      end
      TStmtForm.While(_, lines, _) => begin
        found = _ends_on_call?(m, lines, me)
      end
      TStmtForm.ForRange(_, _, _, _, lines) => begin
        found = _ends_on_call?(m, lines, me)
      end
      TStmtForm.ForEach(_, _, _, lines) => begin
        found = _ends_on_call?(m, lines, me)
      end
      TStmtForm.ForHash(_, _, _, lines) => begin
        found = _ends_on_call?(m, lines, me)
      end
      _ => begin
      end
    end
    return true if found
  end
  false
end

# Does each call of this function end with an error?
def _only_fails?(m: Module, f: TFn) -> Bool
  return false if f.body.empty?

  fails = false
  match m.stmts[f.body[f.body.length - 1]]
    TStmtForm.Value(e) => begin
      match m.exprs[e].form
        TForm.Builtin(op, _) => begin
          fails = op == Builtin.Panic or op == Builtin.FailAt
        end
        TForm.Call(other, _) => begin
          fails = not f.recursive and _only_fails?(m, m.fns[other])
        end
        _ => begin
        end
      end
    end
    _ => begin
    end
  end
  fails and not _comes_back?(m, f.body)
end

def _comes_back?(m: Module, body: Int[]) -> Bool
  for s in body
    found = false
    match m.stmts[s]
      TStmtForm.Return(_) => return true,
      TStmtForm.Catch(_, _, _, _, _) => return true,
      TStmtForm.Finally(_, _, _, _) => return true,
      TStmtForm.If(_, yes, no) => begin
        found = _comes_back?(m, yes) or _comes_back?(m, no)
      end
      TStmtForm.Arena(lines) => begin
        found = _comes_back?(m, lines)
      end
      TStmtForm.While(_, lines, _) => begin
        found = _comes_back?(m, lines)
      end
      TStmtForm.ForRange(_, _, _, _, lines) => begin
        found = _comes_back?(m, lines)
      end
      TStmtForm.ForEach(_, _, _, lines) => begin
        found = _comes_back?(m, lines)
      end
      TStmtForm.ForHash(_, _, _, lines) => begin
        found = _comes_back?(m, lines)
      end
      _ => begin
      end
    end
    return true if found
  end
  false
end

# Is there a loop in it? One of a few turns, always the same, does not count: LLVM
# unrolls it.
def _takes_time?(m: Module, body: Int[]) -> Bool
  for s in body
    found = false
    match m.stmts[s]
      TStmtForm.ForRange(_, from, to, _, lines) => begin
        a = whole_of(m, from)
        b = whole_of(m, to)
        return true if a == nil or b == nil

        # Their difference may not fit.
        return true if b > a and (b >= 0 and a < b - 8 or b < 0 and a + 8 < b)

        found = _takes_time?(m, lines)
      end
      TStmtForm.While(_, _, _) => return true,
      TStmtForm.ForEach(_, _, _, _) => return true,
      TStmtForm.ForHash(_, _, _, _) => return true,
      TStmtForm.If(_, yes, no) => begin
        found = _takes_time?(m, yes) or _takes_time?(m, no)
      end
      TStmtForm.Arena(lines) => begin
        found = _takes_time?(m, lines)
      end
      TStmtForm.Catch(lines, _, _, after_, _) => begin
        found = _takes_time?(m, lines) or _takes_time?(m, after_)
      end
      TStmtForm.Finally(lines, _, after_, _) => begin
        found = _takes_time?(m, lines) or _takes_time?(m, after_)
      end
      _ => begin
      end
    end
    return true if found
  end
  false
end

# How many times to copy a small recursive function into itself. LLVM never does
# it, and in a function like `fib` most of the time goes into calls.
def _copies(lines: Int, calls: Int) -> Int
  return 0 if calls == 0 or lines > 300 or calls > 300
  return 2 if lines * (1 + calls + calls * calls) <= 300
  return 1 if lines * (1 + calls) <= 300

  0
end
