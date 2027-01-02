# What the checker knows while it goes through a program, and the small things
# that all its parts need.
#
# As in the parser, a function gets a copy of `Checker`, whose arrays are shared.
# So what changes is in arrays: `c.now[0]` has the rest.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./sources.zs"
import "./natives.zs"
import "./names.zs"
import "./notes.zs"

# A name that stands for a type, or for NONE while nobody knows it.
struct Named
  name: String
  ty: Int
end

# Where the value of a block goes. It must live as long as `level`.
enum Give
  # There is no block around.
  Away
  # A variable, made for the first value when there are several, or -1.
  Var(var: Int, want: Int, level: Int)
  # The function that called the block. `reg` covers all that it was given.
  # Nobody knows the type `ret` before the first value when a generic function
  # leaves it to its block.
  Caller(ret: Int, level: Int, reg: Region)
  # The value of an `if` or of a `match`, which nothing changes after.
  Choice(var: Int, want: Int)
  # Nothing wants it.
  Nobody
end

struct Sig
  # `Type.name` for a method, which no call to a function can write.
  name: String
  # Its name starts with `_`, and C does not know it.
  private: Bool
  params: Slot[]
  ret: Int
  at: Span
  generic: Bool
  # The type it is a method of, or NONE.
  owner: Int
  # The fields of its value that it may write.
  changes: Int[]
  # What it returns with these fields.
  packed: Int
end

# A generic function with its types.
struct Version
  # Its place in the program.
  of: Int
  types: Int[]
  # The call that needed it first, and the version that has this call, or -1.
  call: Span
  from: Int
end

struct Constant
  name: String
  at: Span
  value: Int
end

# A method: the number of its struct, its name, and its place in `sigs`.
struct MethodName
  owner: Int
  name: String
  sig: Int
end

# A name that now stands for a variable, and the one that it had before, or -1.
struct Bound
  name: String
  before: Int
end

# Why a struct does not work with its types.
struct Broken
  id: Int
  message: String
  help: String
end

# A struct that a declaration uses, and where.
struct Asked
  id: Int
  at: Span
end

# A value that a function puts in an array it did not make.
struct Keep
  fn_: Int
  value: Span
  # The name `push`, when `push_copy` would do.
  push: Span?
end

struct Call
  # The function that has the call, or -1 for the program itself.
  from: Int
  to: Int
  name: String
  at: Span
  # What ends before the arrays.
  ends: String
  # The arrays may come from the caller of `from`, which then has to check.
  passes: Bool
end

# What a library keeps from one call to the next.
struct Kept
  name: String
  at: Span
  ty: Int
  # The function that makes it.
  maker: Int
end

# A call to an exported function.
struct KeptCall
  fn_: Int
  at: Span
end

struct Now
  # The function being checked, or -1 for the program itself.
  here: Int
  # The version being checked, or -1.
  current: Int
  # How deep the arenas are.
  level: Int
  ret: Int
  ret_ok: Bool
  # These are the lines of a test, which gives no value.
  in_test: Bool
  # How deep the parallel loop around is, or -1.
  turn: Int
  # The function being checked is one that the host calls, or makes what the
  # library keeps.
  host: Bool
  # What a method returns with the fields that it changes. `me` is -1 in another
  # function.
  me: Int
  changes: Int[]
  packed: Int
  # The loops around, and whether a `break` leaves them.
  loops: Bool[]
  # The variables of a type such as `Int?` that hold a value here.
  known: Int[]
  # Where the value of the block around goes.
  give: Give
  # The types behind the names of the current generic function.
  generics: Named[]
  effects: Effects
  # While the declarations are read: the structs that they use are noted.
  asking: Bool
end

# Where the declarations of each name are in a list, in their order: the first one,
# the last one, and after each place the next one of the same name, or -1. A
# program of 500,000 lines has too many to go through the list each time.
struct Places
  first: Hash<String, Int>
  last: Hash<String, Int>
  next: Int[]

  # Adds the name of what comes at the end of the list.
  def add(name: String)
    at = @next.length
    @next.push(-1)
    before = @last.get(name, -1)
    if before >= 0
      @next[before] = at
    else
      @first[name] = at
    end
    @last[name] = at
  end

  def first_of(name: String) -> Int
    @first.get(name, -1)
  end
end

def no_places -> Places
  Places.new({}, {}, [])
end

struct Checker
  src: Sources
  tree: Tree
  fns: FnDecl[]
  decls: StructDecl[]
  m: Module
  now: Now[]
  diags: Diag[]
  vars: Var[]
  calls: Int[]
  # The variable that each name stands for, the names to put back, and where each
  # scope starts in these.
  names: Hash<String, Int>
  bound: Bound[]
  scopes: Int[]
  sigs: Sig[]
  sig_names: Places
  struct_names: Places
  versions: Version[]
  # By name: two files can have a private one of the same name.
  consts: Constant[]
  const_names: Places
  methods: MethodName[]
  by_name: Hash<String, Int>
  # The structs made for a use, such as `Stack<Int>`, by declaration and types.
  made: Hash<String, Int>
  # Those that have no fields yet.
  unfilled: Int[]
  asked: Asked[]
  broken: Broken[]
  # The declarations that have no end, and those among them that grow.
  endless: Int[]
  growing: Int[]
  # The functions that keep a value in an array they are given, and the calls
  # that would be wrong then.
  found: Keep[]
  keep_calls: Call[]
  kept: Kept[]
  # What the function being checked uses: the variable, and who makes it.
  kept_here: Filled[]
  # The calls to an exported function that would be wrong if it kept something.
  kept_calls: KeptCall[]
  # The functions of the runtime.
  natives: Native[]
  # What an editor asks.
  notes: Notes
end

def no_effects -> Effects
  Effects.new(false, false, false, false, false, false, false, false)
end

def new_checker(src: Sources, tree: Tree, prog: Program, notes: Notes) -> Checker
  now = Now.new(
    here: -1,
    current: -1,
    level: 1,
    ret: VOID,
    ret_ok: false,
    in_test: false,
    turn: -1,
    host: false,
    me: -1,
    changes: [],
    packed: VOID,
    loops: [],
    known: [],
    give: Give.Away,
    generics: [],
    effects: no_effects(),
    asking: false
  )
  Checker.new(
    src: src,
    tree: tree,
    fns: prog.fns,
    decls: prog.structs,
    m: new_module(),
    now: [now],
    diags: [],
    vars: [],
    calls: [],
    names: {},
    bound: [],
    scopes: [],
    sigs: [],
    sig_names: no_places(),
    struct_names: no_places(),
    versions: [],
    consts: [],
    const_names: no_places(),
    methods: [],
    by_name: {},
    made: {},
    unfilled: [],
    asked: [],
    broken: [],
    endless: [],
    growing: [],
    found: [],
    keep_calls: [],
    kept: [],
    kept_here: [],
    kept_calls: [],
    natives: new_natives(),
    notes: notes
  )
end

# ---- mistakes ---------------------------------------------------------------

def err(c: Checker, code: String, at: Span, message: String)
  c.diags.push(mistake(code, at.start, at.stop, message))
end

def err_help(c: Checker, code: String, at: Span, message: String, help: String)
  c.diags.push(helped(mistake(code, at.start, at.stop, message), help))
end

def bad(c: Checker, at: Span) -> Int
  add_expr(c, TForm.Error, WRONG, nowhere(), at)
end

# Reports a mistake, and gives what stands for the value.
def refuse(c: Checker, code: String, at: Span, message: String) -> Int
  err(c, code, at, message)
  bad(c, at)
end

def refuse_help(c: Checker, code: String, at: Span, message: String, help: String) -> Int
  err_help(c, code, at, message, help)
  bad(c, at)
end

# Forgets the mistakes that came after the first ones.
def cut_diags(c: Checker, size: Int)
  while c.diags.length > size
    c.diags.pop
  end
end

# ---- places and names -------------------------------------------------------

def no_span -> Span
  Span.new(0, 0)
end

def expr_at(c: Checker, id: Int) -> Span
  Span.new(c.tree.exprs[id].start, c.tree.exprs[id].stop)
end

def stmt_at(c: Checker, id: Int) -> Span
  Span.new(c.tree.stmts[id].start, c.tree.stmts[id].stop)
end

def type_at(c: Checker, id: Int) -> Span
  Span.new(c.tree.types[id].start, c.tree.types[id].stop)
end

def name_at(n: Name) -> Span
  Span.new(n.start, n.stop)
end

def same_span?(a: Span, b: Span) -> Bool
  a.start == b.start and a.stop == b.stop
end

def text_at(c: Checker, at: Span) -> String
  c.src.text.byteslice(at.start, at.stop - at.start)
end

# Can the code at `from` use what is declared at `decl`?
def sees?(c: Checker, from: Span, decl: Span, private: Bool) -> Bool
  a = file_at(c.src, from.start)
  b = file_at(c.src, decl.start)
  a == b or not private and c.src.files[a].imports.includes?(b)
end

# The function of this name that the code at `from` can use, or -1.
def sig_named(c: Checker, name: String, from: Span) -> Int
  i = c.sig_names.first_of(name)
  while i >= 0
    return i if sees?(c, from, c.sigs[i].at, c.sigs[i].private)

    i = c.sig_names.next[i]
  end
  -1
end

def add_sig(c: Checker, s: Sig)
  c.sig_names.add(s.name)
  c.sigs.push(s)
end

def add_struct(c: Checker, s: TStruct)
  c.struct_names.add(s.name)
  c.m.structs.push(s)
end

# Is it in one of the files that come with the compiler?
def own?(c: Checker, at: Span) -> Bool
  c.src.files[file_at(c.src, at.start)].own
end

# A place for a message: `shapes.zs:12`.
def shown_at(c: Checker, offset: Int) -> String
  at = place(c.src, offset)
  "#{c.src.files[at.file].path}:#{at.line}"
end

def ends_s(n: Int) -> String
  return "" if n == 1

  "s"
end

# ---- typed expressions ------------------------------------------------------

def add_expr(c: Checker, form: TForm, ty: Int, reg: Region, at: Span) -> Int
  c.m.exprs.push(TExpr.new(form, ty, reg, at))
  c.m.exprs.length - 1
end

def add_stmt(c: Checker, form: TStmtForm) -> Int
  c.m.stmts.push(form)
  c.m.stmts.length - 1
end

def ty_of(c: Checker, e: Int) -> Int
  c.m.exprs[e].ty
end

def reg_of(c: Checker, e: Int) -> Region
  c.m.exprs[e].reg
end

def at_of(c: Checker, e: Int) -> Span
  c.m.exprs[e].at
end

def form_of(c: Checker, e: Int) -> TForm
  c.m.exprs[e].form
end

# The same expression for another piece of the source.
def moved(c: Checker, e: Int, at: Span) -> Int
  add_expr(c, form_of(c, e), ty_of(c, e), reg_of(c, e), at)
end

# A typed expression, whose region is cut down to what its type can reach.
def mk(c: Checker, form: TForm, ty: Int, reg: Region, at: Span) -> Int
  add_expr(c, form, ty, cut_region(c, ty, reg), at)
end

def cut_region(c: Checker, ty: Int, reg: Region) -> Region
  out = nowhere()
  out.hi = reg.hi if refs?(c, ty)
  out.lo = reg.lo if holds_refs?(c, ty)
  out
end

def plain(c: Checker, form: TForm, ty: Int, at: Span) -> Int
  add_expr(c, form, ty, nowhere(), at)
end

def int_value(c: Checker, n: Int, at: Span) -> Int
  plain(c, TForm.Int(n), INT, at)
end

def bool_value(c: Checker, yes: Bool, at: Span) -> Int
  plain(c, TForm.Bool(yes), BOOL, at)
end

def negation(c: Checker, e: Int, at: Span) -> Int
  plain(c, TForm.Not(e), BOOL, at)
end

def fresh(c: Checker) -> Region
  Region.new(c.now[0].level, c.now[0].level)
end

# What all these values can reach, with `first`.
def reach(c: Checker, first: Region, items: Int[]) -> Region
  out = first
  for e in items
    out = join_regions(out, reg_of(c, e))
  end
  out
end

def reach_fields(c: Checker, first: Region, fields: Filled[]) -> Region
  reach(c, first, fields.map { |f| f.value })
end

# ---- types ------------------------------------------------------------------

# A type as messages say it.
def called(c: Checker, ty: Int) -> String
  name = ty_name(c.m, ty)
  return name unless name.includes?(UNKNOWN)

  # A type that a call will decide has a name in the source.
  known = c.now[0].generics
  if not known.empty? and known[0].ty == WRONG and known.all? { |g| g.name == known[0].name }
    return name.replace(UNKNOWN, known[0].name)
  end
  name.replace(UNKNOWN, "?")
end

# Does a value of this type point at memory?
def refs?(c: Checker, ty: Int) -> Bool
  match c.m.types.forms[ty]
    TyForm.Basic => ty == STR,
    TyForm.Array(_) => true,
    TyForm.Hash(_, _) => true,
    TyForm.Struct(id) => begin
      for f in c.m.structs[id].fields
        return true if refs?(c, f.ty)
      end
      false
    end
    TyForm.Opt(of) => refs?(c, of),
    TyForm.Fn(_, _) => false,
  end
end

# Can a reference be stored through a value of this type?
def holds_refs?(c: Checker, ty: Int) -> Bool
  match c.m.types.forms[ty]
    TyForm.Basic => false,
    TyForm.Array(of) => refs?(c, of),
    TyForm.Hash(k, v) => refs?(c, k) or refs?(c, v),
    TyForm.Struct(id) => begin
      for f in c.m.structs[id].fields
        return true if holds_refs?(c, f.ty)
      end
      false
    end
    TyForm.Opt(of) => holds_refs?(c, of),
    TyForm.Fn(_, _) => false,
  end
end

def inner_or_self(c: Checker, ty: Int) -> Int
  of = inner_ty(c.m.types, ty)
  return of if of >= 0

  ty
end

def item_of(c: Checker, ty: Int) -> Int
  item_ty(c.m.types, ty)
end

def struct_id(c: Checker, ty: Int) -> Int
  struct_of(c.m.types, ty)
end

def enum?(c: Checker, ty: Int) -> Bool
  s = struct_id(c, ty)
  s >= 0 and not c.m.structs[s].variants.empty?
end

# ---- variables --------------------------------------------------------------

def open_scope(c: Checker)
  c.scopes.push(c.bound.length)
end

def close_scope(c: Checker)
  from = c.scopes.pop
  while c.bound.length > from
    b = c.bound.pop
    if b.before < 0
      c.names.delete(b.name)
    else
      c.names[b.name] = b.before
    end
  end
end

# The variable that a name stands for, or -1.
def lookup(c: Checker, name: String) -> Int
  c.names.get(name, -1)
end

def new_var(c: Checker, name: String, ty: Int, reg: Region, set_by: SetBy) -> Int
  c.vars.push(Var.new(name, ty, reg, set_by, no_span()))
  c.vars.length - 1
end

# `at` is where the program gives it this name.
def bind(c: Checker, name: String, at: Span, ty: Int, reg: Region, set_by: SetBy) -> Int
  v = new_var(c, name, ty, reg, set_by)
  c.vars[v].at = at
  note_variable(c, v, at)
  c.bound.push(Bound.new(name, lookup(c, name)))
  c.names[name] = v
  v
end

def read(c: Checker, v: Int, at: Span) -> Int
  note_variable(c, v, at)
  reg = c.vars[v].reg
  # Only nil so far, but a loop may come back here with an array.
  reg.lo = 0 if reg.lo == FAR
  mk(c, TForm.Var(v), c.vars[v].ty, reg, at)
end

def set_var(c: Checker, v: Int, value: Int) -> Int
  add_stmt(c, TStmtForm.Set(v, [], value))
end

# Names a value, so that it is computed once.
def hold(c: Checker, e: Int, out: Int[]) -> Int
  v = new_var(c, "", ty_of(c, e), reg_of(c, e), SetBy.Loop)
  out.push(set_var(c, v, e))
  read(c, v, at_of(c, e))
end

# Statements to run before a value.
def after(c: Checker, first: Int[], value: Int) -> Int
  mk(c, TForm.Do(first, value), ty_of(c, value), reg_of(c, value), at_of(c, value))
end

def literal(c: Checker, text: String, at: Span) -> Int
  mk(c, TForm.Str(text), STR, Region.new(0, 0), at)
end

# ---- sets of variables ------------------------------------------------------

# They are arrays that nothing changes: a new one replaces them.
def with_all(a: Int[], b: Int[]) -> Int[]
  out = a.slice(0)
  for v in b
    out.push(v) unless a.includes?(v)
  end
  out
end

def only_in(a: Int[], b: Int[]) -> Int[]
  a.filter { |v| b.includes?(v) }
end

def not_in(a: Int[], b: Int[]) -> Int[]
  a.filter { |v| not b.includes?(v) }
end

# Where a number is in an array, or -1.
def place_in(all: Int[], one: Int) -> Int
  for k in 0...all.length
    return k if all[k] == one
  end
  -1
end

# ---- a name for another -----------------------------------------------------

# The closest name, if it is close enough to be a slip of the hand, or "".
def nearest(name: String, names: String[]) -> String
  limit = 2
  limit = 1 if name.length <= 3
  best = ""
  least = limit + 1
  for other in names
    next if other == name or other.empty?

    d = distance(name, other)
    if d < least or d == least and d <= limit and other < best
      best = other
      least = d
    end
  end
  best
end

def distance(a: String, b: String) -> Int
  let letters: String[] = []
  for x in b
    letters.push(x)
  end
  let row: Int[] = Array.new(letters.length + 1, 0)
  for j in 0..letters.length
    row[j] = j
  end
  i = 0
  for x in a
    i += 1
    diag = row[0]
    row[0] = i
    for j in 0...letters.length
      cost = 1
      cost = 0 if x == letters[j]
      least = [diag + cost, row[j] + 1, row[j + 1] + 1].min
      diag = row[j + 1]
      row[j + 1] = least
    end
  end
  row[letters.length]
end

# A name that does not exist, and maybe the one that was meant.
def unknown(c: Checker, code: String, at: Span, message: String, near: String)
  if near.empty?
    err(c, code, at, message)
  else
    d = helped(mistake(code, at.start, at.stop, message), "did you mean `#{near}`?")
    c.diags.push(fixed(d, at.start, at.stop, near, false))
  end
end
