# Tokens to tree. Recursive descent for statements, precedence climbing for
# expressions. It stops at the first error, unless it `mends`: the indentation
# then tells where the next statement starts, and where a block that nothing ends
# should have ended.
import "./diag.zs"
import "./lexer.zs"
import "./tree.zs"

# What changes while a program is read is in `s`, which keeps it after an error.
const HERE = 0
# The blocks around that end with `}`.
const BRACES = 1
# The indentation of the statement that is read.
const MARGIN = 2
# How many levels are around.
const LEVEL = 3
# The errors that count: nothing is read after a program is too deep.
const LAST = 4

struct Parser
  src: String
  t: Token[]
  parts: Part[][]
  tree: Tree
  s: Int[]
  diags: Diag[]
  mends: Bool
end

# `t` changes while it is read.
def parser(src: String, t: Token[], parts: Part[][], tree: Tree, diags: Diag[], mends: Bool) -> Parser
  Parser.new(src, t, parts, tree, [0, 0, 0, 0, 0x7fffffffffffffff], diags, mends)
end

# What can be read of a program. Without `mends`, the first mistake throws.
def parse(p: Parser) -> Program
  prog = new_program()
  _lines(p)
  while p.t[p.s[HERE]].kind != Kind.End
    _or_skip(p) { _top(p, prog) }
    _lines(p)
  end
  prog
end

# ---- mistakes ---------------------------------------------------------------

# Writes down a mistake, and gives what to throw.
def _told(p: Parser, d: Diag) -> String
  p.diags.push(d)
  STOP
end

# Writes down a mistake after which the rest can be read as it is.
def _report(p: Parser, d: Diag)
  p.diags.push(d)
  throw STOP unless p.mends
end

def _wrong(p: Parser, t: Token, message: String) -> Diag
  mistake("E0101", t.start, t.stop, message)
end

def _unexpected(p: Parser, wanted: String) -> String
  t = _peek(p)
  found = case
  when t.kind == Kind.End then "the end of the file"
  when t.kind == Kind.Line then "the end of the line"
  when t.kind == Kind.Whole, t.kind == Kind.Real then "a number"
  when t.kind == Kind.Text then "a string"
  else "`#{t.text}`"
  end
  _told(p, _wrong(p, t, "expected #{wanted}, found #{found}"))
end

# Adds to the mistake that was just written down.
def _help_last(p: Parser, help: String)
  p.diags[p.diags.length - 1].help = help
end

# Each operator of a chain, as in `a + b + c`, puts what is before it one level
# deeper.
def _room(p: Parser, levels: Int)
  return if p.s[LEVEL] + levels <= DEEPEST

  t = _peek(p)
  p.s[LAST] = [p.s[LAST], p.diags.length + 1].min
  p.s[HERE] = p.t.length - 1
  throw _told(p, too_deep(t.start, t.stop))
end

# Goes one level deeper, and back with `_out`. After an error, what goes on puts
# the level back.
def _in(p: Parser)
  _room(p, 1)
  p.s[LEVEL] += 1
end

def _out(p: Parser)
  p.s[LEVEL] -= 1
end

# Reads something. If it cannot, and has to go on, goes to the next thing.
def _or_skip(p: Parser, read: Fn() -> Void)
  if not p.mends
    read()
    return
  end
  start = p.s[HERE]
  braces = p.s[BRACES]
  outer = p.s[MARGIN]
  level = p.s[LEVEL]
  margin = indent(p.src, _peek(p).start).spaces
  p.s[MARGIN] = margin
  good = true
  try
    read()
  catch e
    throw e if e != STOP

    good = false
  end
  p.s[MARGIN] = outer
  p.s[LEVEL] = level
  return if good

  p.s[BRACES] = braces
  p.s[HERE] = [p.s[HERE], start + 1].max
  # The next line that is not deeper than this one.
  while _peek(p).kind != Kind.End
    t = _peek(p)
    if p.t[p.s[HERE] - 1].kind == Kind.Line
      at = indent(p.src, t.start).spaces
      if at < margin or at == margin and not _rest_of?(t)
        break if at < margin or not key?(t, "end")

        while _peek(p).kind != Kind.Line and _peek(p).kind != Kind.End
          p.s[HERE] += 1
        end
        break
      end
    end
    p.s[HERE] += 1
  end
end

# Could this word be the rest of what could not be read?
def _rest_of?(t: Token) -> Bool
  return false if t.kind != Kind.Key

  case t.text
  when "else", "elsif", "catch", "finally", "when" then true
  else false
  end
end

# After a mistake in a line that what follows can do without.
def _skip_line(p: Parser, e: String)
  throw e if e != STOP or not p.mends

  while not _eat_line?(p) and _peek(p).kind != Kind.End
    p.s[HERE] += 1
  end
end

# A condition and the end of its line. `true` stands for one that could not be
# read.
def _condition(p: Parser) -> Int
  start = _peek(p)
  level = p.s[LEVEL]
  cond = -1
  try
    cond = _expr(p)
    _end_of_stmt(p)
  catch e
    _skip_line(p, e)
    p.s[LEVEL] = level
    cond = _node(p, ExprForm.Truth(true), start.start, start.stop)
  end
  cond
end

# Ends the block that starts at `opened`, if what comes next is outside it.
def _close(p: Parser, opened: Token)
  return if not p.mends

  margin = [indent(p.src, opened.start).spaces, p.s[MARGIN]].min
  t = _peek(p)
  here = indent(p.src, t.start)
  outside = t.kind == Kind.End
  if t.kind == Kind.Key and _declares?(t.text)
    outside = here.first and here.spaces <= margin
  elsif t.kind != Kind.End
    outside = here.first and here.spaces < margin
  end
  return unless outside

  p.diags.push(mistake("E0103", opened.start, opened.stop, "this block has no `end`"))
  # Makes room for two tokens.
  i = p.t.length - 1
  p.t.push(p.t[i])
  p.t.push(p.t[i])
  while i >= p.s[HERE]
    p.t[i + 2] = p.t[i]
    i -= 1
  end
  p.t[p.s[HERE]] = Token.new(Kind.Key, t.start, t.start, "end", 0)
  p.t[p.s[HERE] + 1] = Token.new(Kind.Line, t.start, t.start, "", 0)
end

def _declares?(word: String) -> Bool
  case word
  when "def", "struct", "enum", "export", "extern", "const", "import" then true
  else false
  end
end

# ---- tokens -----------------------------------------------------------------

def _peek(p: Parser) -> Token
  p.t[p.s[HERE]]
end

def _after(p: Parser) -> Token
  p.t[[p.s[HERE] + 1, p.t.length - 1].min]
end

# Where the last token ends.
def _stop(p: Parser) -> Int
  p.t[[p.s[HERE] - 1, 0].max].stop
end

def _op?(p: Parser, op: String) -> Bool
  op?(p.t[p.s[HERE]], op)
end

def _key?(p: Parser, word: String) -> Bool
  key?(p.t[p.s[HERE]], word)
end

def _eat?(p: Parser, op: String) -> Bool
  return false if not _op?(p, op)

  p.s[HERE] += 1
  true
end

def _eat_key?(p: Parser, word: String) -> Bool
  return false if not _key?(p, word)

  p.s[HERE] += 1
  true
end

def _eat_line?(p: Parser) -> Bool
  return false if _peek(p).kind != Kind.Line

  p.s[HERE] += 1
  true
end

def _lines(p: Parser)
  while _peek(p).kind == Kind.Line
    p.s[HERE] += 1
  end
end

def _op(p: Parser, op: String)
  throw _unexpected(p, "`#{op}`") unless _eat?(p, op)
end

# Goes past a `,`, unless what ends the list comes next.
def _comma(p: Parser, last: String)
  _op(p, ",") unless _op?(p, last)
end

def _ident(p: Parser, what: String) -> Name
  t = _peek(p)
  throw _unexpected(p, what) if t.kind != Kind.Name or t.text.byte(0) == 64

  p.s[HERE] += 1
  Name.new(t.text, t.start, t.stop)
end

# The name of a method. After a dot a keyword is a name, so `next` can be one.
def _method_name(p: Parser) -> Name
  t = _peek(p)
  after = _after(p)
  if t.kind == Kind.Key and (op?(after, "(") or op?(after, "->") or op?(after, "<") or after.kind == Kind.Line)
    p.s[HERE] += 1
    return Name.new(t.text, t.start, t.stop)
  end
  _ident(p, "the name of a method")
end

# A field name, which may be a keyword: `next` is a natural one, and after a dot
# or before a colon nothing else can be meant.
def _field_name(p: Parser, what: String) -> Name
  t = _peek(p)
  if t.kind == Kind.Key and op?(_after(p), ":")
    p.s[HERE] += 1
    return Name.new(t.text, t.start, t.stop)
  end
  _ident(p, what)
end

def _end_of_stmt(p: Parser)
  t = _peek(p)
  return if _eat_line?(p) or t.kind == Kind.End or p.s[BRACES] > 0 and op?(t, "}")

  # `each_line { |l| … }`
  before = p.t[[p.s[HERE] - 1, 0].max]
  if (op?(t, "{") or key?(t, "do")) and before.kind == Kind.Name
    d = _wrong(p, before, "a function keeps its parentheses before a block")
    d = helped(d, "write `#{before.text}() { … }`")
    throw _told(p, fixed(d, before.stop, before.stop, "()", false))
  end
  throw _unexpected(p, "the end of the line")
end

# ---- declarations -----------------------------------------------------------

def _pure?(p: Parser) -> Bool
  after = _after(p)
  name?(_peek(p), "pure") and (key?(after, "def") or key?(after, "export") or key?(after, "extern"))
end

# What stands at the top of a file.
def _top(p: Parser, prog: Program)
  t = _peek(p)
  if t.kind == Kind.Key
    case t.text
    when "def", "export", "extern"
      prog.fns.push(_function(p, nil))
      return
    when "struct"
      prog.structs.push(_structure(p, prog.fns))
      return
    when "enum"
      prog.structs.push(_enumeration(p, prog.fns))
      return
    when "import"
      p.s[HERE] += 1
      path = _peek(p)
      throw _unexpected(p, "a path, such as `\"./shapes.zs\"`") if path.kind != Kind.Text
      throw _told(p, _wrong(p, path, "the path of an import is written in full")) if path.value >= 0

      prog.imports.push(Name.new(path.text, path.start, path.stop))
      p.s[HERE] += 1
      _end_of_stmt(p)
      return
    when "const"
      p.s[HERE] += 1
      name = _ident(p, "a constant name")
      _op(p, "=")
      prog.consts.push(ConstDecl.new(name, _expr(p)))
      _end_of_stmt(p)
      return
    end
  elsif _pure?(p)
    prog.fns.push(_function(p, nil))
    return
  elsif name?(t, "keep") and _after(p).kind == Kind.Name
    # `keep` is a name like any other everywhere else.
    prog.fns.push(_kept(p))
    return
  end
  prog.main.push(_stmt(p))
end

# `keep NAME = value`, or `keep NAME: Type = value`.
def _kept(p: Parser) -> FnDecl
  start = _peek(p).start
  p.s[HERE] += 1
  name = _ident(p, "a name")
  let ty: Int? = nil
  ty = _type(p) if _eat?(p, ":")
  head = _stop(p)
  _op(p, "=")
  value = _expr(p)
  stop = _stop(p)
  _end_of_stmt(p)
  line = _line(p, StmtForm.Let(name, ty, value), start, stop)
  made = Name.new(maker(name.text), name.start, name.stop)
  FnDecl.new(FnKind.Keep, false, made, nil, [], 0, [], nil, head, [line], start, stop)
end

# A function, or a method of the type `owner`.
def _function(p: Parser, owner: Name?) -> FnDecl
  first = _peek(p)
  pure = _pure?(p)
  p.s[HERE] += 1 if pure
  kind = FnKind.Normal
  if _eat_key?(p, "export")
    kind = FnKind.Export
  elsif _eat_key?(p, "extern")
    kind = FnKind.Extern
  end
  if pure and kind == FnKind.Extern
    d = _wrong(p, first, "an `extern` function cannot be marked `pure`")
    throw _told(p, helped(d, "Zeus cannot check the side effects of C code"))
  end
  if kind == FnKind.Export and name?(_peek(p), "pure")
    stop = _peek(p).stop
    d = helped(mistake("E0101", first.start, stop, "`pure` comes before `export`"), "write `pure export def`")
    throw _told(p, fixed(d, first.start, stop, "pure export", true))
  end
  throw _unexpected(p, "`def`") unless _eat_key?(p, "def")

  name = Name.new("", 0, 0)
  if owner == nil
    name = _ident(p, "a function name")
  else
    name = _method_name(p)
  end
  generics = _generics(p)
  let params: Param[] = []
  let ret: Int? = nil
  head = name.stop
  level = p.s[LEVEL]
  try
    _params(p, params)
    let type: Int? = nil
    type = _type(p) if _eat?(p, "->")
    stop = _stop(p)
    _end_of_stmt(p)
    ret = type
    head = stop
  catch e
    _skip_line(p, e)
    p.s[LEVEL] = level
  end
  let body: Int[] = []
  stop = head
  if kind != FnKind.Extern
    body = _block(p, "end", first)
    p.s[HERE] += 1
    stop = _stop(p)
    _end_of_stmt(p)
  end
  FnDecl.new(kind, pure, name, owner, generics, 0, params, ret, head, body, first.start, stop)
end

# The parameters of a function, between their parentheses.
def _params(p: Parser, params: Param[])
  return unless _eat?(p, "(")

  while not _eat?(p, ")")
    name = _ident(p, "a parameter name")
    unless _op?(p, ":")
      d = mistake("E0102", name.start, name.stop, "the parameter `#{name.text}` needs a type")
      throw _told(p, helped(d, "write `#{name.text}: Int`, or the type it has"))
    end
    p.s[HERE] += 1
    params.push(Param.new(name.text, _type(p), name.start, name.stop))
    _comma(p, ")")
  end
end

# A method can use the types of its struct.
def _method(p: Parser, owner: Name, generics: Name[]) -> FnDecl
  f = _function(p, owner)
  f.outer = generics.length
  f.generics = generics + f.generics
  f
end

# Its methods go with the functions.
def _structure(p: Parser, fns: FnDecl[]) -> StructDecl
  first = _peek(p)
  p.s[HERE] += 1
  name = _ident(p, "a struct name")
  generics = _generics(p)
  _end_of_stmt(p)
  _lines(p)
  let fields: Param[] = []
  while true
    _close(p, first)
    t = _peek(p)
    field = op?(_after(p), ":")
    break if key?(t, "end") and not field
    throw _told(p, mistake("E0103", first.start, first.stop, "this struct has no `end`")) if t.kind == Kind.End

    if key?(t, "def") and not field or name?(t, "pure") and key?(_after(p), "def")
      _or_skip(p) { fns.push(_method(p, name, generics)) }
    else
      _or_skip(p) do
        if not field and _key?(p, "export")
          d = _wrong(p, _peek(p), "a method cannot be exported")
          throw _told(p, helped(d, "export a function outside the struct, and call the method in it"))
        end
        one = _field_name(p, "a field, a method or `end`")
        _op(p, ":")
        fields.push(Param.new(one.text, _type(p), one.start, one.stop))
        _end_of_stmt(p)
      end
    end
    _lines(p)
  end
  p.s[HERE] += 1
  stop = _stop(p)
  _end_of_stmt(p)
  StructDecl.new(name, generics, fields, nil, first.start, stop)
end

def _enumeration(p: Parser, fns: FnDecl[]) -> StructDecl
  first = _peek(p)
  p.s[HERE] += 1
  name = _ident(p, "the name of an enum")
  generics = _generics(p)
  _end_of_stmt(p)
  let variants: VariantDecl[] = []
  while true
    _lines(p)
    _close(p, first)
    t = _peek(p)
    break if key?(t, "end")
    throw _told(p, mistake("E0103", first.start, first.stop, "this enum has no `end`")) if t.kind == Kind.End

    if key?(t, "def") or name?(t, "pure") and key?(_after(p), "def")
      _or_skip(p) { fns.push(_method(p, name, generics)) }
    else
      _or_skip(p) do
        _variant(p, variants)
        _end_of_stmt(p) unless _eat?(p, ",")
      end
    end
  end
  p.s[HERE] += 1
  stop = _stop(p)
  _end_of_stmt(p)
  StructDecl.new(name, generics, [], variants, first.start, stop)
end

def _variant(p: Parser, variants: VariantDecl[])
  if _key?(p, "export")
    d = _wrong(p, _peek(p), "a method cannot be exported")
    throw _told(p, helped(d, "export a function outside the enum, and call the method in it"))
  end
  name = _ident(p, "a variant, a method or `end`")
  let fields: Param[] = []
  if _eat?(p, "(")
    while not _eat?(p, ")")
      one = _field_name(p, "the name of a value")
      unless _op?(p, ":")
        d = mistake("E0102", one.start, one.stop, "the value `#{one.text}` needs a type")
        throw _told(p, helped(d, "write `#{one.text}: Int`, or the type it has"))
      end
      p.s[HERE] += 1
      fields.push(Param.new(one.text, _type(p), one.start, one.stop))
      _comma(p, ")")
    end
  end
  variants.push(VariantDecl.new(name, fields))
end

# ---- types ------------------------------------------------------------------

def _type_node(p: Parser, form: TypeForm, start: Int) -> Int
  p.tree.types.push(TypeNode.new(form, start, _stop(p)))
  p.tree.types.length - 1
end

def _type(p: Parser) -> Int
  _in(p)
  ty = _any_type(p)
  _out(p)
  ty
end

def _any_type(p: Parser) -> Int
  name = _ident(p, "a type")
  start = name.start
  ty = -1
  if name.text == "Fn" and _eat?(p, "(")
    let params: Int[] = []
    while not _eat?(p, ")")
      params.push(_type(p))
      _comma(p, ")")
    end
    unless _op?(p, "->")
      d = _wrong(p, _peek(p), "a block says what it gives")
      throw _told(p, helped(d, "write `Fn(Int) -> Int`, or `Fn(Int) -> Void` when it gives nothing"))
    end
    p.s[HERE] += 1
    ret = _type(p)
    return _type_node(p, TypeForm.Fn(params, ret), start)
  elsif name.text == "Hash" and _eat?(p, "<")
    key = _type(p)
    _op(p, ",")
    value = _type(p)
    _shut(p)
    ty = _type_node(p, TypeForm.Hash(key, value), start)
  elsif _op?(p, "<")
    types = _types(p)
    ty = _type_node(p, TypeForm.Of(name, types), start)
  else
    ty = _type_node(p, TypeForm.Name(name.text), start)
  end
  chain = 1
  while true
    _room(p, chain)
    if _eat?(p, "[")
      _op(p, "]")
      ty = _type_node(p, TypeForm.Array(ty), start)
    elsif _eat?(p, "?")
      ty = _type_node(p, TypeForm.Opt(ty), start)
    else
      break
    end
    chain += 1
  end
  ty
end

# The `>` after types.
def _shut(p: Parser)
  # Two that close at once were read as a shift.
  if _op?(p, ">>")
    p.t[p.s[HERE]].text = ">"
    p.t[p.s[HERE]].start += 1
    return
  end
  _op(p, ">")
end

# `<Int, String>`, where types are used.
def _types(p: Parser) -> Int[]
  _op(p, "<")
  let out: Int[] = [_type(p)]
  while _eat?(p, ",")
    out.push(_type(p))
  end
  _shut(p)
  out
end

# `<T, U>`, where they get their names.
def _generics(p: Parser) -> Name[]
  let out: Name[] = []
  return out unless _eat?(p, "<")

  while true
    out.push(_ident(p, "the name of a type, such as `T`"))
    break unless _eat?(p, ",")
  end
  _op(p, ">")
  out
end

# ---- statements -------------------------------------------------------------

def _line(p: Parser, form: StmtForm, start: Int, stop: Int) -> Int
  p.tree.stmts.push(Stmt.new(form, start, stop))
  p.tree.stmts.length - 1
end

def _done(p: Parser, form: StmtForm, start: Int) -> Int
  _line(p, form, start, _stop(p))
end

# Statements up to one of `stops`, which is left for the caller.
def _block(p: Parser, stops: String, opened: Token) -> Int[]
  let out: Int[] = []
  while true
    _lines(p)
    _close(p, opened)
    t = _peek(p)
    return out if t.kind == Kind.Key and _stops?(stops, t.text)
    throw _told(p, mistake("E0103", opened.start, opened.stop, "this block has no `end`")) if t.kind == Kind.End

    _or_skip(p) { out.push(_stmt(p)) }
  end
  out
end

# Is this word in the list?
def _stops?(stops: String, word: String) -> Bool
  return word == "end" if stops == "end"

  stops.split(" ").includes?(word)
end

def _body(p: Parser, opened: Token) -> Int[]
  _end_of_stmt(p)
  body = _block(p, "end", opened)
  p.s[HERE] += 1
  body
end

def _stmt(p: Parser) -> Int
  s = _open_stmt_in(p)
  _end_of_stmt(p)
  s
end

def _open_stmt_in(p: Parser) -> Int
  _in(p)
  s = _open_stmt(p)
  _out(p)
  s
end

# A statement, before what ends its line.
def _open_stmt(p: Parser) -> Int
  first = _peek(p)
  start = first.start
  form = StmtForm.Break
  if first.kind == Kind.Key
    case first.text
    when "if", "unless"
      p.s[HERE] += 1
      form = _if_rest(p, first.text == "unless", first)
      return _done(p, form, start)
    when "match"
      p.s[HERE] += 1
      on = _expr(p)
      _end_of_stmt(p)
      form = StmtForm.Match(on, _arms(p, first))
      return _done(p, form, start)
    when "case"
      p.s[HERE] += 1
      form = _case(p, first)
      return _done(p, form, start)
    when "while"
      p.s[HERE] += 1
      cond = _condition(p)
      body = _block(p, "end", first)
      p.s[HERE] += 1
      return _done(p, StmtForm.While(cond, body), start)
    when "arena"
      p.s[HERE] += 1
      body = _body(p, first)
      return _done(p, StmtForm.Arena(body), start)
    when "try"
      p.s[HERE] += 1
      form = _attempt(p, first)
      return _done(p, form, start)
    when "for"
      p.s[HERE] += 1
      form = _for_rest(p, first)
      return _done(p, form, start)
    when "def", "struct", "enum", "export", "extern", "const"
      d = _wrong(p, first, "this can only be declared at the top of a file")
      throw _told(p, helped(d, "is an `end` missing above?"))
    when "let"
      p.s[HERE] += 1
      name = _ident(p, "a variable name")
      let ty: Int? = nil
      ty = _type(p) if _eat?(p, ":")
      _op(p, "=")
      form = StmtForm.Let(name, ty, _expr(p))
    when "return"
      p.s[HERE] += 1
      let value: Int? = nil
      value = _expr(p) unless _bare?(_peek(p))
      form = StmtForm.Return(value)
    when "throw" then form = StmtForm.Value(_throw(p, false))
    when "break" then p.s[HERE] += 1
    when "next"
      p.s[HERE] += 1
      form = StmtForm.Next
    else form = _simple(p)
    end
  elsif (name?(first, "parallel") or name?(first, "gpu")) and key?(_after(p), "for")
    return _shared_loop(p, first)
  elsif name?(first, "keep") and _after(p).kind == Kind.Name
    throw _told(p, _wrong(p, first, "this can only be declared at the top of a file"))
  elsif name?(first, "raise") and (_after(p).kind == Kind.Text or _after(p).kind == Kind.Name)
    d = _wrong(p, first, "an error is thrown: there is no `raise`")
    d = helped(d, "write `throw \"…\"`, with the text of the error")
    throw _told(p, fixed(d, first.start, first.stop, "throw", true))
  else
    form = _simple(p)
  end
  stop = _stop(p)
  t = _peek(p)
  if key?(t, "if") or key?(t, "unless")
    p.s[HERE] += 1
    cond = _negated(p, _expr(p), t.text == "unless")
    form = StmtForm.If(cond, [_line(p, form, start, stop)], [])
  end
  _done(p, form, start)
end

# Does a `return` before this token give nothing?
def _bare?(t: Token) -> Bool
  return true if t.kind == Kind.Line or t.kind == Kind.End
  return t.text == "}" or t.text == "," if t.kind == Kind.Op

  key?(t, "if") or key?(t, "unless") or key?(t, "end")
end

# `parallel for` and `gpu for`.
def _shared_loop(p: Parser, first: Token) -> Int
  p.s[HERE] += 1
  id = _open_stmt(p)
  s = p.tree.stmts[id]
  match s.form
    StmtForm.ForRange(_, name, from, to, inclusive, body) => begin
      by = By.Cores
      by = By.Card if first.text == "gpu"
      p.tree.stmts[id].form = StmtForm.ForRange(by, name, from, to, inclusive, body)
    end
    StmtForm.ForEach(_, iter, _) => begin
      on = p.tree.exprs[iter]
      d = mistake("E0101", on.start, on.stop, "a parallel loop counts from one number to another")
      throw _told(p, helped(d, "write `#{first.text} for i in 0...xs.length`, and read `xs[i]`"))
    end
    _ => begin
    end
  end
  p.tree.stmts[id].start = first.start
  id
end

def _for_rest(p: Parser, first: Token) -> StmtForm
  name = _ident(p, "a variable name")
  throw _unexpected(p, "`in`") unless _eat_key?(p, "in")

  from = _expr(p)
  inclusive = _op?(p, "..")
  if _eat?(p, "..") or _eat?(p, "...")
    to = _expr(p)
    return StmtForm.ForRange(By.One, name, from, to, inclusive, _body(p, first))
  end
  StmtForm.ForEach(name, from, _body(p, first))
end

# The call that a `throw` is. With `short`, a `rescue` after it is for the whole
# expression.
def _throw(p: Parser, short: Bool) -> Int
  word = _peek(p)
  p.s[HERE] += 1
  text = -1
  if short
    text = _binary(p, 0)
  else
    text = _expr(p)
  end
  _node(p, ExprForm.Call(Name.new("throw", word.start, word.stop), [text]), word.start, _stop(p))
end

def _if_rest(p: Parser, negate: Bool, first: Token) -> StmtForm
  cond = _negated(p, _condition(p), negate)
  yes = _block(p, "elsif else end", first)
  here = _peek(p)
  if negate and key?(here, "elsif")
    throw _told(p, helped(_wrong(p, here, "an `unless` has no `elsif`"), "write `if`, with the opposite condition"))
  end
  let no: Int[] = []
  if _eat_key?(p, "elsif")
    _in(p)
    form = _if_rest(p, false, here)
    _out(p)
    return StmtForm.If(cond, yes, [_done(p, form, here.start)])
  elsif _eat_key?(p, "else")
    _end_of_stmt(p)
    no = _block(p, "end", first)
  end
  p.s[HERE] += 1
  StmtForm.If(cond, yes, no)
end

# The rest of a `try`.
def _attempt(p: Parser, first: Token) -> StmtForm
  _end_of_stmt(p)
  body = _block(p, "catch finally end rescue", first)
  t = _peek(p)
  if key?(t, "rescue")
    d = _wrong(p, t, "what runs after an error starts with `catch`")
    d = helped(d, "`rescue` is for one line: `x = f() rescue 0`")
    throw _told(p, fixed(d, t.start, t.stop, "catch", true))
  end
  let caught: Catch? = nil
  if _eat_key?(p, "catch")
    brackets = _eat?(p, "(")
    let name: Name? = nil
    name = _ident(p, "a variable name, for the message of the error") if _peek(p).kind != Kind.Line
    _op(p, ")") if brackets
    _end_of_stmt(p)
    caught = Catch.new(name, _block(p, "finally end", first))
  end
  let finally_: Int[]? = nil
  if _eat_key?(p, "finally")
    _end_of_stmt(p)
    finally_ = _block(p, "end", first)
  end
  if caught == nil and finally_ == nil
    d = _wrong(p, first, "this `try` has no `catch`, and no `finally`")
    throw _told(p, helped(d, "say what to do after an error: `catch e`"))
  end
  p.s[HERE] += 1
  StmtForm.Try(body, caught, finally_)
end

def _simple(p: Parser) -> StmtForm
  target = _expr(p)
  t = _peek(p)
  return _each(p, target) if t.kind != Kind.Op

  if t.text == "??="
    p.s[HERE] += 1
    _lines(p)
    value = _expr(p)
    on = p.tree.exprs[target]
    unless path?(p.tree, target)
      d = mistake("E0207", on.start, on.stop, "`??=` is for a variable, or a field of one")
      _report(p, helped(d, "write the test with `if … == nil`"))
      return StmtForm.Value(target)
    end
    none = _node(p, ExprForm.Nil, on.start, on.stop)
    cond = _node(p, ExprForm.Bin(BinOp.Eq, target, none), on.start, on.stop)
    set = _line(p, StmtForm.Assign(target, nil, value), on.start, [p.tree.exprs[value].stop, on.start].max)
    return StmtForm.If(cond, [set], [])
  end
  let op: BinOp? = nil
  if t.text != "="
    # `+=`, but not `==`, `<=` and the others that compare.
    compares = t.text == "==" or t.text == "!=" or t.text == "<=" or t.text == ">="
    return _each(p, target) if t.text.bytesize < 2 or compares or not t.text.ends_with?("=")

    op = op_of(t.text.byteslice(0, t.text.bytesize - 1))
    return _each(p, target) if op == nil
  end
  p.s[HERE] += 1
  _lines(p)
  StmtForm.Assign(target, op, _expr(p))
end

# `each` with its block is a loop, `save(x) rescue nil` a `try`, and any other
# expression a statement.
def _each(p: Parser, id: Int) -> StmtForm
  match p.tree.exprs[id].form
    ExprForm.Method(recv, name, args) => begin
      if (name.text == "each" or name.text == "each_with_index") and args.length == 1
        match p.tree.exprs[args[0].value].form
          ExprForm.Block(vars, body) => return StmtForm.Each(name, recv, name.text == "each_with_index", vars, body),
          _ => begin
          end
        end
      end
    end
    ExprForm.Choice(way) => begin
      form = p.tree.stmts[way].form
      match form
        StmtForm.Try(_, _, _) => return form,
        _ => begin
        end
      end
    end
    _ => begin
    end
  end
  StmtForm.Value(id)
end

# ---- match and case ---------------------------------------------------------

const SEVERAL = "several lines go between `begin` and `end`: `Shape.Circle(r) => begin`"

# The arms of a `match`, up to its `end`.
def _arms(p: Parser, opened: Token) -> Arm[]
  let arms: Arm[] = []
  while true
    _lines(p)
    _close(p, opened)
    return arms if _eat_key?(p, "end")

    if _peek(p).kind == Kind.End
      throw _told(p, mistake("E0103", opened.start, opened.stop, "this `match` has no `end`"))
    end
    _or_skip(p) { _arm(p, arms) }
  end
  arms
end

def _arm(p: Parser, arms: Arm[])
  first = arms.empty?
  let pats: Int[] = []
  try
    pats.push(_pattern(p))
  catch e
    _second_line(p, first)
    throw e
  end
  while _eat?(p, "|")
    _lines(p)
    pats.push(_pattern(p))
  end
  let guard: Int? = nil
  guard = _expr(p) if _eat_key?(p, "if")
  unless _eat?(p, "=>")
    stop = _unexpected(p, "`=>`")
    _second_line(p, first)
    throw stop
  end
  _lines(p)
  start = _peek(p)
  let body: Int[] = []
  if name?(start, "begin") and _after(p).kind == Kind.Line
    p.s[HERE] += 1
    body = _block(p, "end", start)
    p.s[HERE] += 1
  else
    try
      body.push(_open_stmt(p))
    catch e
      _help_last(p, SEVERAL) if op?(start, "{") and e == STOP
      throw e
    end
  end
  arms.push(Arm.new(pats, guard, body))
  unless _eat?(p, ",") or _peek(p).kind == Kind.Line or _key?(p, "end")
    throw _unexpected(p, "`,` or the end of the line")
  end
end

# What is not a pattern may be the second line of the arm above.
def _second_line(p: Parser, first: Bool)
  return if first or p.diags.empty?

  _help_last(p, SEVERAL) if p.diags[-1].help == nil
end

def _pattern(p: Parser) -> Int
  _in(p)
  first = _peek(p)
  form = _any_pattern(p, first)
  p.tree.pats.push(Pat.new(form, first.start, _stop(p)))
  _out(p)
  p.tree.pats.length - 1
end

def _any_pattern(p: Parser, t: Token) -> PatForm
  if t.kind == Kind.Name and op?(_after(p), ".")
    p.s[HERE] += 2
    name = _ident(p, "the name of a variant")
    let fields: Int[]? = nil
    fields = _sub_patterns(p) if _eat?(p, "(")
    return PatForm.Variant(Name.new(t.text, t.start, t.stop), name, fields)
  end
  if t.kind == Kind.Name and capital?(t.text)
    d = _wrong(p, t, "a variant is written with its enum")
    throw _told(p, helped(d, "write `Shape.#{t.text}`, where `Shape` is the enum"))
  end
  if t.kind == Kind.Name and t.text.byte(0) != 64
    p.s[HERE] += 1
    return PatForm.Any if t.text == "_"

    return PatForm.Bind(t.text)
  end
  if key?(t, "nil")
    p.s[HERE] += 1
    return PatForm.Nil
  end
  return PatForm.Value(_unary(p)) if op?(t, "-")

  plain = t.kind == Kind.Whole or t.kind == Kind.Real or t.kind == Kind.Text
  return PatForm.Value(_primary(p)) if plain or key?(t, "true") or key?(t, "false")

  throw _unexpected(p, "a pattern, such as `Shape.Circle(r)`, `3`, `\"text\"`, `nil` or `_`")
end

# The patterns between the parentheses of a variant.
def _sub_patterns(p: Parser) -> Int[]
  let list: Int[] = []
  while not _eat?(p, ")")
    list.push(_pattern(p))
    if _op?(p, "|")
      d = _wrong(p, _peek(p), "`|` goes between two whole patterns")
      throw _told(p, helped(d, "write `Shape.Circle(1) | Shape.Circle(2)`"))
    end
    _comma(p, ")")
  end
  list
end

# One `when` of a `case`.
struct Way
  cond: Int
  body: Int[]
  start: Int
  stop: Int
end

# `case x`, with its `when` and its `else`, is an `if` with its `elsif`.
def _case(p: Parser, first: Token) -> StmtForm
  on = -1
  on = _expr(p) if _peek(p).kind != Kind.Line
  _end_of_stmt(p)
  _lines(p)
  # The value is computed once. No name in a program has a space.
  hidden = "case #{first.start}"
  me = on
  if on >= 0 and not named?(p.tree, on)
    me = _node(p, ExprForm.Name(hidden), p.tree.exprs[on].start, p.tree.exprs[on].stop)
  end
  let ways: Way[] = []
  while _key?(p, "when")
    here = _peek(p).start
    p.s[HERE] += 1
    cond = -1
    chain = 1
    while true
      _room(p, chain)
      test = _test(p, me)
      if cond < 0
        cond = test
      else
        cond = _node(p, ExprForm.Or(cond, test), p.tree.exprs[test].start, p.tree.exprs[test].stop)
      end
      break unless _eat?(p, ",")

      _lines(p)
      chain += 1
    end
    body = _way(p, "when else end", first, name?(_peek(p), "then"))
    # Each one is in the `else` of the one before.
    _room(p, ways.length + 1)
    ways.push(Way.new(cond, body, here, _stop(p)))
  end
  throw _unexpected(p, "`when`") if ways.empty?

  let els: Int[] = []
  if _key?(p, "else")
    short = _after(p).kind != Kind.Line
    # What follows starts after this word, as after `then`.
    p.s[HERE] += 1 unless short
    els = _way(p, "end", first, short)
  end
  throw _unexpected(p, "`end`") unless _eat_key?(p, "end")

  i = ways.length - 1
  while i >= 0
    w = ways[i]
    els = [_line(p, StmtForm.If(w.cond, w.body, els), w.start, w.stop)]
    i -= 1
  end
  if on >= 0 and not named?(p.tree, on)
    e = p.tree.exprs[on]
    set = _line(p, StmtForm.Let(Name.new(hidden, e.start, e.stop), nil, on), e.start, e.stop)
    els = [set] + els
  end
  StmtForm.Group(els)
end

# One of the values of a `when`, compared with the one of the `case`.
def _test(p: Parser, me: Int) -> Int
  value = _expr(p)
  return value if me < 0

  inclusive = _op?(p, "..")
  return _compare(p, me, BinOp.Eq, value) if not _eat?(p, "..") and not _eat?(p, "...")

  to = _expr(p)
  start = p.tree.exprs[value].start
  stop = [p.tree.exprs[to].stop, start].max
  low = _compare(p, me, BinOp.Ge, value)
  under = BinOp.Lt
  under = BinOp.Le if inclusive
  _node(p, ExprForm.And(low, _compare(p, me, under, to)), start, stop)
end

def _compare(p: Parser, me: Int, op: BinOp, value: Int) -> Int
  e = p.tree.exprs[value]
  _node(p, ExprForm.Bin(op, me, value), e.start, e.stop)
end

# What a `when` or an `else` runs: lines, or with `short` one statement on the
# same line.
def _way(p: Parser, stops: String, opened: Token, short: Bool) -> Int[]
  if not short
    _end_of_stmt(p)
    return _block(p, stops, opened)
  end
  p.s[HERE] += 1
  s = _stmt(p)
  _lines(p)
  [s]
end

# ---- blocks -----------------------------------------------------------------

# The block after a call: `{ |x| … }` or `do |x| … end`, or -1. One without
# variables needs the parentheses of the call, or it could be a hash.
def _trailing_block(p: Parser, parens: Bool) -> Int
  first = _peek(p)
  if op?(first, "{") and (parens or op?(_after(p), "|") or op?(_after(p), "||"))
    p.s[HERE] += 1
    return _braces(p, _bars(p), first)
  end
  return -1 unless _eat_key?(p, "do")

  vars = _bars(p)
  body = _body(p, first)
  _node(p, ExprForm.Block(vars, body), first.start, _stop(p))
end

# The variables of a block, between bars.
def _bars(p: Parser) -> Name[]
  let vars: Name[] = []
  return vars if _eat?(p, "||") or not _eat?(p, "|")

  while not _eat?(p, "|")
    vars.push(_ident(p, "a variable name"))
    _comma(p, "|")
  end
  vars
end

# The statements of a block, up to its `}`.
def _braces(p: Parser, vars: Name[], first: Token) -> Int
  p.s[BRACES] += 1
  let body: Int[] = []
  while true
    _lines(p)
    break if _eat?(p, "}")
    throw _told(p, mistake("E0103", first.start, first.stop, "this block has no `}`")) if _peek(p).kind == Kind.End

    body.push(_stmt(p))
  end
  p.s[BRACES] -= 1
  _node(p, ExprForm.Block(vars, body), first.start, _stop(p))
end

# The rest of `fn(x) x * 2` or `fn(x) { … }`.
def _fn_block(p: Parser, first: Token) -> Int
  let vars: Name[] = []
  while not _eat?(p, ")")
    vars.push(_ident(p, "a variable name"))
    _comma(p, ")")
  end
  return _braces(p, vars, first) if _eat?(p, "{")

  value = _expr(p)
  e = p.tree.exprs[value]
  body = [_line(p, StmtForm.Value(value), e.start, e.stop)]
  _node(p, ExprForm.Block(vars, body), first.start, e.stop)
end

# ---- expressions ------------------------------------------------------------

def _node(p: Parser, form: ExprForm, start: Int, stop: Int) -> Int
  p.tree.exprs.push(Expr.new(form, start, stop))
  p.tree.exprs.length - 1
end

# A node for two others, from the start of the first to the end of the second.
def _pair(p: Parser, form: ExprForm, left: Int, right: Int) -> Int
  start = p.tree.exprs[left].start
  _node(p, form, start, [p.tree.exprs[right].stop, start].max)
end

def _negated(p: Parser, cond: Int, negate: Bool) -> Int
  return cond unless negate

  _node(p, ExprForm.Not(cond), p.tree.exprs[cond].start, p.tree.exprs[cond].stop)
end

def _expr(p: Parser) -> Int
  e = _binary(p, 0)
  chain = 0
  # The loosest of all, as in Soli: `a ?? b == c` is `a ?? (b == c)`.
  while _eat?(p, "??")
    chain += 1
    _room(p, chain)
    _lines(p)
    other = -1
    if _key?(p, "throw")
      start = _peek(p).start
      s = _done(p, StmtForm.Value(_throw(p, true)), start)
      other = _node(p, ExprForm.Choice(s), start, p.tree.stmts[s].stop)
    else
      other = _binary(p, 0)
    end
    e = _pair(p, ExprForm.OrElse(e, other), e, other)
  end
  return e unless _eat_key?(p, "rescue")

  _lines(p)
  _in(p)
  other = _expr(p)
  _out(p)
  start = p.tree.exprs[e].start
  stop = [p.tree.exprs[other].stop, start].max
  body = _line(p, StmtForm.Value(e), start, p.tree.exprs[e].stop)
  caught = _line(p, StmtForm.Value(other), p.tree.exprs[other].start, p.tree.exprs[other].stop)
  s = _line(p, StmtForm.Try([body], Catch.new(nil, [caught]), nil), start, stop)
  _node(p, ExprForm.Choice(s), start, stop)
end

# How tightly an operator holds what is around it, or 0.
def _tightness(t: Token) -> Int
  if t.kind == Kind.Key
    return 1 if t.text == "or"
    return 2 if t.text == "and"

    return 0
  end
  return 0 if t.kind != Kind.Op

  case t.text
  when "||" then 1
  when "&&" then 2
  when "==", "!=" then 3
  when "<", "<=", ">", ">=" then 4
  when "|", "^" then 5
  when "&" then 6
  when "<<", ">>" then 7
  when "+", "-" then 8
  when "*", "/", "%" then 9
  else 0
  end
end

def _binary(p: Parser, min: Int) -> Int
  left = _unary(p)
  chain = 0
  while true
    t = _peek(p)
    tight = _tightness(t)
    break if tight <= min

    chain += 1
    _room(p, chain)
    p.s[HERE] += 1
    if t.text == "*" and _op?(p, "*")
      d = mistake("E0101", t.start, _peek(p).stop, "there is no operator `**`")
      help = "write `x.pow(n)`: a whole number to a whole power is an Int, and the others are floats"
      throw _told(p, helped(d, help))
    end
    _lines(p)
    right = _binary(p, tight)
    form = case tight
    when 1 then ExprForm.Or(left, right)
    when 2 then ExprForm.And(left, right)
    else ExprForm.Bin(op_of(t.text) ?? BinOp.Add, left, right)
    end
    left = _pair(p, form, left, right)
  end
  left
end

def _unary(p: Parser) -> Int
  _in(p)
  e = _operand(p)
  _out(p)
  e
end

def _operand(p: Parser) -> Int
  t = _peek(p)
  if _eat?(p, "-")
    e = _unary(p)
    return _node(p, ExprForm.Neg(e), t.start, [p.tree.exprs[e].stop, t.start].max)
  end
  if _eat?(p, "!")
    e = _unary(p)
    return _node(p, ExprForm.Not(e), t.start, [p.tree.exprs[e].stop, t.start].max)
  end
  if _eat_key?(p, "not")
    # Looser than a comparison, as in Ruby: `not a == b` is `not (a == b)`.
    e = _binary(p, 2)
    return _node(p, ExprForm.Not(e), t.start, [p.tree.exprs[e].stop, t.start].max)
  end
  _postfix(p)
end

def _postfix(p: Parser) -> Int
  e = _primary(p)
  chain = 1
  while true
    _room(p, chain)
    if _eat?(p, ".")
      e = _member(p, e, _ident(p, "a field or method name"))
    elsif _eat?(p, "[")
      at = _expr(p)
      _op(p, "]")
      e = _node(p, ExprForm.Index(e, at), p.tree.exprs[e].start, _stop(p))
    else
      break
    end
    chain += 1
  end
  e
end

# The rest of `recv.name`, or of `@name`.
def _member(p: Parser, recv: Int, name: Name) -> Int
  parens = _eat?(p, "(")
  let args: Arg[] = []
  _args(p, args) if parens
  block = _trailing_block(p, parens)
  args.push(Arg.new(nil, block)) if block >= 0
  _node(p, ExprForm.Method(recv, name, args), p.tree.exprs[recv].start, _stop(p))
end

def _args(p: Parser, args: Arg[])
  while not _eat?(p, ")")
    t = _peek(p)
    let name: Name? = nil
    if (t.kind == Kind.Name or t.kind == Kind.Key) and op?(_after(p), ":")
      name = _field_name(p, "a name")
      p.s[HERE] += 1
    end
    args.push(Arg.new(name, _expr(p)))
    _comma(p, ")")
  end
end

def _primary(p: Parser) -> Int
  t = _peek(p)
  start = t.start
  let form: ExprForm? = nil
  case
  when t.kind == Kind.Name then return _named(p, t)
  when t.kind == Kind.Whole then form = ExprForm.Whole(t.value)
  when t.kind == Kind.Real then form = ExprForm.Real(t.text.to_f)
  when t.kind == Kind.Text
    p.s[HERE] += 1
    return _node(p, _string(p, t), start, t.stop)
  when t.kind == Kind.Key
    case t.text
    when "true" then form = ExprForm.Truth(true)
    when "false" then form = ExprForm.Truth(false)
    when "nil" then form = ExprForm.Nil
    when "self" then form = ExprForm.Name("self")
    when "if", "unless", "match", "case", "try"
      s = _open_stmt(p)
      return _node(p, ExprForm.Choice(s), p.tree.stmts[s].start, p.tree.stmts[s].stop)
    end
  when t.kind == Kind.Op
    case t.text
    when "("
      p.s[HERE] += 1
      e = _expr(p)
      _op(p, ")")
      p.tree.exprs[e].start = start
      p.tree.exprs[e].stop = _stop(p)
      return e
    when "["
      p.s[HERE] += 1
      let items: Int[] = []
      while not _eat?(p, "]")
        items.push(_expr(p))
        _comma(p, "]")
      end
      return _node(p, ExprForm.Array(items), start, _stop(p))
    when "{"
      p.s[HERE] += 1
      pairs = _pairs(p)
      return _node(p, ExprForm.Hash(pairs), start, _stop(p))
    end
  end
  throw _unexpected(p, "an expression") if form == nil

  p.s[HERE] += 1
  _node(p, form, start, t.stop)
end

# What is between the `{` and the `}` of a hash.
def _pairs(p: Parser) -> Int[]
  let pairs: Int[] = []
  while not _eat?(p, "}")
    key = _expr(p)
    if _op?(p, ":")
      match p.tree.exprs[key].form
        ExprForm.Name(n) => begin
          e = p.tree.exprs[key]
          d = mistake("E0101", e.start, e.stop, "is this key a text or a variable?")
          _report(p, helped(d, "write `\"#{n}\": …` for the text, or `#{n} => …` for the variable"))
        end
        _ => begin
        end
      end
    end
    throw _unexpected(p, "`:` or `=>`") if not _eat?(p, "=>") and not _eat?(p, ":")

    pairs.push(key)
    pairs.push(_expr(p))
    _comma(p, "}")
  end
  pairs
end

# An expression that starts with a name.
def _named(p: Parser, t: Token) -> Int
  start = t.start
  p.s[HERE] += 1
  if t.text.byte(0) == 64
    me = _node(p, ExprForm.Name("self"), start, start + 1)
    return _member(p, me, Name.new(t.text.byteslice(1, t.text.bytesize - 1), start + 1, t.stop))
  end
  if capital?(t.text) and _op?(p, "<") and angles?(p.t, p.s[HERE]) { |after| op?(after, ".") }
    types = _types(p)
    return _node(p, ExprForm.Type(t.text, types), start, _stop(p))
  end
  return _node(p, ExprForm.Name(t.text), start, t.stop) unless _eat?(p, "(")
  return _fn_block(p, t) if t.text == "fn"

  let given: Arg[] = []
  _args(p, given)
  let args: Int[] = []
  for a in given
    name = a.name
    if name != nil
      d = mistake("E0101", name.start, name.stop, "only `Struct.new` and `with` take named arguments")
      _report(p, d)
    end
    args.push(a.value)
  end
  block = _trailing_block(p, true)
  args.push(block) if block >= 0
  _node(p, ExprForm.Call(Name.new(t.text, start, t.stop), args), start, _stop(p))
end

def _string(p: Parser, t: Token) -> ExprForm
  return ExprForm.Text(t.text) if t.value < 0

  let items: Int[] = []
  for part in p.parts[t.value]
    code = part.code
    if code == nil
      items.push(_node(p, ExprForm.Text(part.text), t.start, t.stop))
    else
      let s: Int[] = [0, 0, 0, p.s[LEVEL], 0x7fffffffffffffff]
      inner = Parser.new(p.src, code, p.parts, p.tree, s, p.diags, false)
      items.push(_expr(inner))
      _lines(inner)
      throw _unexpected(inner, "`}`") if _peek(inner).kind != Kind.End
    end
  end
  ExprForm.Interp(items)
end

def named?(tree: Tree, id: Int) -> Bool
  match tree.exprs[id].form
    ExprForm.Name(_) => true,
    _ => false,
  end
end

# `x`, or `x.a.b`.
def path?(tree: Tree, id: Int) -> Bool
  match tree.exprs[id].form
    ExprForm.Name(_) => true,
    ExprForm.Method(recv, _, args) => args.empty? and path?(tree, recv),
    _ => false,
  end
end
