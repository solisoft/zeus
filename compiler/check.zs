# The checker: it gives a type to all that a program does, and refuses what
# could go wrong. What it makes is in `ir.zs`.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./sources.zs"
import "./state.zs"
import "./walk.zs"
import "./exprs.zs"
import "./stmts.zs"
import "./blocks.zs"
import "./places.zs"
import "./structs.zs"
import "./methods.zs"
import "./generics.zs"
import "./kept.zs"
import "./writes.zs"
import "./card.zs"
import "./lexer.zs"
import "./notes.zs"
import "./names.zs"

struct Checked
  m: Module
  # When there are some, `m` is not complete.
  diags: Diag[]
end

# With `card`, the loops that the graphics card refuses are mistakes too.
def check(src: Sources, tree: Tree, prog: Program, card: Bool) -> Checked
  check_noting(src, tree, prog, card, no_notes())
end

# The same, and `notes` gets what each name stands for, if it wants it. A part of the
# program can be missing.
def check_noting(src: Sources, tree: Tree, prog: Program, card: Bool, notes: Notes) -> Checked
  c = new_checker(src, tree, prog, notes)
  note_declarations(c, prog) if notes.on
  _declare(c, prog)
  # The functions that make what a library keeps come first: the others need
  # the types.
  first = _no_functions(c)
  for i in makers(c)
    f = check_function(c, i, prog.fns[i])
    ty = WRONG
    ty = f.vars[f.keeps[-1].field].ty unless f.keeps.empty?
    now_kept(c, i, ty)
    first[i] = f
  end
  m = c.m
  fns = m.fns
  for i in 0...prog.fns.length
    made = first.get(i)
    if made == nil
      c.now[0].generics = unknown_types(prog.fns[i])
      made = check_function(c, i, prog.fns[i])
      c.now[0].generics = []
    end
    fns.push(made)
  end
  main = _check_main(c, prog.main)
  check_versions(c, fns)
  check_keeps(c)
  check_kept(c, fns)
  fns.push(main)
  too_many(c)
  return Checked.new(m, c.diags.sort_by { |d| d.start }) unless c.diags.empty?

  _spread_effects(fns)
  _find_recursion(fns)
  errs = _check_pure(m) + races(m)
  errs = errs + refused_loops(m) if card
  errs = errs.sort_by { |d| d.start }
  # The versions of a function have the same ones.
  let out: Diag[] = []
  for d in errs
    unless out.empty?
      last = out[-1]
      next if last.start == d.start and last.stop == d.stop and last.message == d.message
    end
    out.push(d)
  end
  Checked.new(m, out)
end

# An empty hash, for functions that have parts of the program.
def _no_functions(c: Checker) -> Hash<Int, TFn>
  {}
end

# ---- declarations -----------------------------------------------------------

def _declare(c: Checker, prog: Program)
  for s in prog.structs
    _declare_struct(c, s)
  end
  fill_structs(c)
  _declare_constants(c, prog.consts)
  for f in prog.fns
    _declare_function(c, f)
  end
  find_changes(c)
  for i in 0...c.sigs.length
    s = c.sigs[i]
    c.sigs[i].packed = packed_of(c, s.owner, s.changes, s.name, s.ret, s.at) unless s.changes.empty?
  end
end

def _declare_struct(c: Checker, s: StructDecl)
  name = s.name.text
  at = name_at(s.name)
  first = c.struct_names.first_of(name)
  if type_taken?(name)
    err(c, "E0207", at, "the type `#{name}` already exists")
  elsif first >= 0
    twice(c, "the type `#{name}` already exists", at, c.m.structs[first].at)
  elsif not capital?(name)
    what = "a struct"
    what = "an enum" if s.variants != nil
    err(c, "E0207", at, "the name of #{what} starts with a capital letter")
  end
  # The types of `struct Stack<T>` are not known in its declaration.
  generics = s.generics.map { |g| g.text }
  open = not generics.empty?
  of = -1
  of = c.m.structs.length if open
  types = Array.new(generics.length, WRONG)
  add_struct(c, TStruct.new(name, generics, of, types, open, [], [], Span.new(s.start, s.stop)))
end

# ---- constants --------------------------------------------------------------

# A name with its value, which an other one may need.
struct Line
  name: String
  at: Span
  value: Int
end

# The next line of an order, or one that needs itself.
struct Next
  line: Int
  wrong: Bool
end

def _declare_constants(c: Checker, all: ConstDecl[])
  lines = all.map { |one| Line.new(one.name.text, name_at(one.name), one.value) }
  let ready: Int[] = []
  for next_ in in_order(c, lines)
    if next_.wrong
      _keep_constant(c, all[next_.line], bad(c, expr_at(c, all[next_.line].value)))
    else
      ready.push(next_.line)
    end
  end
  for i in ready
    one = all[i]
    e = expr(c, one.value, NONE)
    why = [""]
    form = compute(c, e, why)
    at = expr_at(c, one.value)
    if form != TForm.Error
      e = add_expr(c, form, ty_of(c, e), reg_of(c, e), at_of(c, e))
    else
      if why[0] != ""
        err(c, "E0210", at, why[0])
      elsif ty_of(c, e) != WRONG
        help = "use a function for a value computed while the program runs"
        err_help(c, "E0210", at, "a constant is a literal, or arithmetic on literals", help)
      end
      e = bad(c, at_of(c, e))
    end
    _keep_constant(c, one, e)
  end
end

def _keep_constant(c: Checker, one: ConstDecl, value: Int)
  name = one.name.text
  at = name_at(one.name)
  here = file_at(c.src, at.start)
  first = c.const_names.first_of(name)
  while first >= 0 and name.starts_with?("_") and file_at(c.src, c.consts[first].at.start) != here
    first = c.const_names.next[first]
  end
  c.const_names.add(name)
  c.consts.push(Constant.new(name, at, value))
  twice(c, "`#{name}` is declared twice", at, c.consts[first].at) if first >= 0
end

# The lines in an order where each comes after those that its value uses. Reports
# those that need themselves, and gives them as wrong.
def in_order(c: Checker, all: Line[]) -> Next[]
  let named: Hash<String, Int[]> = {}
  for i in 0...all.length
    same = named.get(all[i].name)
    if same == nil
      named[all[i].name] = [i]
    else
      same.push(i)
    end
  end
  let waits: Int[][] = []
  let used: Int[][] = []
  for i in 0...all.length
    let uses: Int[] = []
    visit_expr(c.tree, all[i].value) do |part|
      id = _named(part)
      if id >= 0
        name = _name_in(c.tree, id)
        at = expr_at(c, id)
        same = named.get(name)
        if same != nil
          for k in same
            if sees?(c, at, all[k].at, name.starts_with?("_"))
              uses.push(k) unless uses.includes?(k)
              break
            end
          end
        end
      end
    end
    waits.push(uses)
    used.push([])
  end
  for i in 0...all.length
    for u in waits[i]
      used[u].push(i)
    end
  end
  left = Array.new(all.length, true)
  let out: Next[] = []
  while out.length < all.length
    first = -1
    i = -1
    for k in 0...all.length
      next if not left[k]

      first = k if first < 0
      i = k if i < 0 and waits[k].empty?
    end
    wrong = i < 0
    if wrong
      # Each one waits for another: that leads to one that waits for itself.
      i = first
      for k in 0...all.length
        i = waits[i].sort[0] if left[k]
      end
      err(c, "E0210", expr_at(c, all[i].value), "the value of `#{all[i].name}` needs itself")
    end
    left[i] = false
    out.push(Next.new(i, wrong))
    for u in used[i]
      waits[u] = waits[u].filter { |w| w != i }
    end
  end
  out
end

# The expression of a part, or -1.
def _named(part: Piece) -> Int
  match part
    Piece.Expr(id) => id,
    _ => -1,
  end
end

# The name that an expression is, or "".
def _name_in(t: Tree, id: Int) -> String
  match t.exprs[id].form
    ExprForm.Name(n) => n,
    _ => "",
  end
end

# ---- functions --------------------------------------------------------------

# Is it only for the file that declares it?
def _private?(name: String, kind: FnKind) -> Bool
  match kind
    FnKind.Normal => name.starts_with?("_") or name.starts_with?("("),
    FnKind.Keep => name.starts_with?(maker("_")),
    _ => false,
  end
end

def _declare_function(c: Checker, f: FnDecl)
  generic_names(c, f)
  c.now[0].generics = unknown_types(f)
  params = shape_params(c, f)
  ret = shape_ret(c, f)
  c.now[0].generics = []
  owner = owner_of(c, f)
  private = _private?(f.name.text, f.kind)
  at = name_at(f.name)
  here = file_at(c.src, at.start)
  name = f.name.text
  of = f.owner
  name = "#{of.text}.#{name}" if of != nil
  first = c.sig_names.first_of(name)
  # Two files can have a private one of the same name.
  while first >= 0 and private and c.sigs[first].private and file_at(c.src, c.sigs[first].at.start) != here
    first = c.sig_names.next[first]
  end
  if owner >= 0 and method_name?(c, f, owner)
    s = struct_id(c, owner)
    key = "#{s}.#{f.name.text}"
    unless c.by_name.has_key(key)
      c.by_name[key] = c.sigs.length
      c.methods.push(MethodName.new(s, f.name.text, c.sigs.length))
    end
  end
  if of == nil and builtin?(f.name.text)
    err(c, "E0207", at, "`#{f.name.text}` is built in")
  elsif first >= 0
    what = "defined"
    what = "declared" if f.kind == FnKind.Keep
    twice(c, "`#{text_at(c, at)}` is #{what} twice", at, c.sigs[first].at)
  end
  of_c = f.kind == FnKind.Export or f.kind == FnKind.Extern
  err(c, "E0207", at, "a name in C cannot have a `?`") if of_c and f.name.text.ends_with?("?")
  if f.kind == FnKind.Export and (f.name.text == "error" or f.name.text == "free")
    err(c, "E0207", at, "every library already exports `#{f.name.text}`")
  end
  _c_types(c, f, params, ret) if of_c
  add_sig(c, Sig.new(name, private, params, ret, at, not f.generics.empty?, owner, [], ret))
end

# Can C hold one value of this type?
def _scalar?(ty: Int) -> Bool
  number_ty?(ty) and ty != FLOAT16 or ty == BOOL or ty == WRONG
end

# The types that can cross to C.
def _c_types(c: Checker, f: FnDecl, params: Slot[], ret: Int)
  exported = f.kind == FnKind.Export
  for i in 0...params.length
    t = params[i].ty
    of = item_of(c, t)
    next if _scalar?(t) or exported and (t == STR or of >= 0 and _scalar?(of))

    help = "the types allowed here are numbers and Bool"
    help = "the types allowed here are numbers, Bool, String and arrays of numbers" if exported
    if t == FLOAT16
      help = "C has no type for it everywhere: take a `Float32`"
    elsif of == FLOAT16
      help = "C has no type for its items everywhere: take a `Float32[]`"
    end
    err_help(c, "E0211", type_at(c, f.params[i].ty), "`#{called(c, t)}` cannot cross to C", help)
  end
  of = item_of(c, ret)
  return if _scalar?(ret) or ret == VOID or exported and (ret == STR or of >= 0 and _scalar?(of))

  written = f.ret
  return if written == nil

  what = "a number or a Bool"
  what = "a number, a Bool, a String or an array of numbers" if exported
  message = "`#{called(c, ret)}` cannot be returned to C"
  err_help(c, "E0211", type_at(c, written), message, "a function can return #{what} here")
end

# Forgets the function that was checked before.
def _enter(c: Checker, ret: Int, ret_ok: Bool)
  c.vars.clear
  for name in c.names.keys
    c.names.delete(name)
  end
  c.bound.clear
  c.scopes.clear
  c.calls.clear
  c.now[0].known = []
  c.now[0].level = 1
  c.now[0].loops = []
  c.now[0].ret = ret
  c.now[0].ret_ok = ret_ok
  c.now[0].effects = no_effects()
end

# The body of the function `i` of `sigs`.
def check_function(c: Checker, i: Int, f: FnDecl) -> TFn
  sig = c.sigs[i]
  _enter(c, sig.ret, true)
  c.now[0].in_test = f.name.text.starts_with?("test ")
  open_scope(c)
  for k in 0...f.params.length
    p = f.params[k]
    at = Span.new(p.start, p.stop)
    err(c, "E0207", at, "the parameter `#{p.name}` is declared twice") if lookup(c, p.name) >= 0
    ty = sig.params[k].ty
    set_by = SetBy.Caller
    if fn_ty?(c.m.types, ty)
      set_by = SetBy.Loop
      c.now[0].effects.runs_block = true
    end
    bind(c, p.name, at, ty, Region.new(0, 1), set_by)
  end
  receive(c, i)
  c.now[0].here = i
  bind_kept(c, f)
  # One of the compiler has no error to find before a call decides its types.
  whole = Span.new(f.start, f.stop)
  later = c.now[0].current < 0 and own?(c, whole)
  lines = f.body
  lines = [] if later
  lines = returning(c.tree, lines) if sig.ret != VOID
  body = block(c, lines)
  if c.now[0].me >= 0 and sig.ret == VOID and not returns?(c, body)
    body.push(add_stmt(c, TStmtForm.Return(pack(c, nil, Span.new([f.stop - 3, 0].max, f.stop)))))
  end
  gives = sig.ret != VOID and sig.ret != WRONG
  if gives and not later and f.kind != FnKind.Extern and not returns?(c, body)
    help = "every path must end with a value: an `if` needs an `else`, or put the value after it"
    err_help(c, "E0205", sig.at, "`#{f.name.text}` can end without returning its #{called(c, sig.ret)}", help)
  end
  close_scope(c)
  c.now[0].effects.calls_c = true if f.kind == FnKind.Extern
  params = sig.params.slice(0)
  let changes: String[] = []
  if sig.owner >= 0
    params.push(Slot.new("self", sig.owner))
    s = struct_id(c, sig.owner)
    for k in sig.changes
      changes.push(c.m.structs[s].fields[k].name)
    end
  end
  keeps = c.kept_here.slice(0)
  if f.kind == FnKind.Keep
    # Its own is the last variable: the value may have others, in blocks.
    for s in body
      match c.m.stmts[s]
        TStmtForm.Set(v, _, _) => keeps.push(Filled.new(v, i)),
        _ => begin
        end
      end
    end
  end
  out = _leave(c, sig.name, f.kind, params, sig.packed, body, whole)
  out.pure = f.pure
  out.keeps = keeps
  out.method = sig.owner >= 0
  out.changes = changes
  out.own_ret = sig.ret
  out.generic = sig.generic
  out.head = f.head
  out
end

def _check_main(c: Checker, lines: Int[]) -> TFn
  _enter(c, VOID, false)
  c.now[0].in_test = false
  c.now[0].me = -1
  c.now[0].here = -1
  c.now[0].host = false
  c.kept_here.clear
  body = block(c, lines)
  at = no_span()
  at = stmt_at(c, lines[0]) unless lines.empty?
  _leave(c, "main", FnKind.Normal, [], VOID, body, at)
end

def _leave(c: Checker, name: String, kind: FnKind, params: Slot[], ret: Int, body: Int[], at: Span) -> TFn
  note_types(c)
  file = file_at(c.src, at.start)
  # A test has its title between quotes.
  symbol = name.replace("\\", "\\5C").replace("\"", "\\22")
  symbol = "#{file}.#{name}" if _private?(name, kind) and not name.starts_with?("(") and file > 0
  let calls: Int[] = []
  for f in c.calls.sort
    calls.push(f) if calls.empty? or calls[-1] != f
  end
  TFn.new(
    name: name,
    symbol: symbol,
    kind: kind,
    pure: false,
    keeps: [],
    generic: false,
    made_from: -1,
    method: false,
    changes: [],
    own_ret: ret,
    params: params,
    ret: ret,
    vars: c.vars.slice(0),
    body: body,
    calls: calls,
    recursive: false,
    effects: c.now[0].effects,
    at: at,
    head: at.stop
  )
end

# ---- the whole program ------------------------------------------------------

# A function has the effects of everything it calls.
def _spread_effects(fns: TFn[])
  more = true
  while more
    more = false
    for i in 0...fns.length
      e = fns[i].effects
      for j in fns[i].calls
        o = fns[j].effects
        e.prints = e.prints or o.prints
        e.allocates = e.allocates or o.allocates
        e.calls_c = e.calls_c or o.calls_c
        e.reads_system = e.reads_system or o.reads_system
        e.changes_system = e.changes_system or o.changes_system
        e.shortens = e.shortens or o.shortens
        e.keeps = e.keeps or o.keeps
      end
      more = true if e != fns[i].effects
      fns[i].effects = e
    end
  end
end

# The functions that can come back to themselves. Most cannot, and go first: those
# that only call such functions.
def _find_recursion(fns: TFn[])
  arena
    count = fns.length
    may = Array.new(count, true)
    more = true
    while more
      more = false
      # A function is often after those that it calls, or before.
      for k in 0...2 * count
        i = k
        i = 2 * count - 1 - k if k >= count
        next if not may[i] or fns[i].calls.any? { |j| may[j] }

        may[i] = false
        more = true
      end
    end
    # The last function that looked at each one.
    seen = Array.new(count, -1)
    for i in 0...count
      next unless may[i]

      next_ = fns[i].calls.slice(0)
      while not next_.empty?
        j = next_.pop
        next if seen[j] == i or not may[j]

        seen[j] = i
        for k in fns[j].calls
          next_.push(k)
        end
      end
      fns[i].recursive = seen[i] == i
    end
  end
end

# Refuses the external side effects of a function declared `pure`, and the
# changes of what it receives.
def _check_pure(m: Module) -> Diag[]
  let errs: Diag[] = []
  return errs unless m.fns.any? { |f| f.pure }

  all = details(m)
  let seen: Int[] = []
  for i in 0...m.fns.length
    f = m.fns[i]
    next if not f.pure

    e = f.effects
    let what: String[] = []
    what.push("prints") if e.prints
    what.push("reads the system") if e.reads_system
    what.push("changes the system") if e.changes_system
    what.push("uses `keep` state") if e.keeps
    what.push("calls C (`extern`)") if e.calls_c
    written = -1
    lost = -1
    for p in 0...all[i].length
      written = p if written < 0 and wrote?(all[i][p].how)
      lost = p if lost < 0 and lost?(all[i][p].how)
    end
    what.push("changes what it receives") if written >= 0 or not f.changes.empty?
    name = f.name
    name = m.fns[f.made_from].name if f.made_from >= 0
    next if seen.includes?(f.at.start)

    head = Span.new(f.at.start, f.head)
    if not what.empty?
      seen.push(f.at.start)
      at = head
      at = all[i][written].at if written >= 0 and what.length == 1
      message = "`#{name}` is marked `pure`, but it #{what.join(", ")}"
      help = "remove `pure`, or move the side effect to its caller"
      errs.push(helped(mistake("E0218", at.start, at.stop, message), help))
    elsif lost >= 0
      seen.push(f.at.start)
      at = all[i][lost].at
      message = "`#{name}` is marked `pure`, and puts a received value where Zeus cannot follow it"
      help = "copy it before storing it, or remove `pure`"
      if array_ty?(m.types, f.params[lost].ty)
        help = "copy it with `.slice(0, x.length)` before storing it, or remove `pure`"
      end
      errs.push(helped(mistake("E0218", at.start, at.stop, message), help))
    end
  end
  errs
end
