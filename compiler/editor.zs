# What an editor asks about a program while someone writes it. The program is
# often wrong at that moment: what can be read of it still answers.
import "./diag.zs"
import "./lexer.zs"
import "./layout.zs"
import "./tree.zs"
import "./parser.zs"
import "./sources.zs"
import "./ir.zs"
import "./check.zs"
import "./context.zs"
import "./tests.zs"
import "./docs.zs"
import "./names.zs"

# A file with what it imports, once checked.
struct Look
  src: Sources
  tree: Tree
  prog: Program
  # In the order of the text.
  uses: NameUse[]
  notes: Notes
  diags: Diag[]
  # The program, if it has no mistake.
  m: Module?
end

# Reads and checks the file `root`. It throws when this file cannot be read.
def look(root: String, own: String, edited: Hash<String, String>) -> Look
  l = load(root, own, edited)
  prog = keep_tests(l.prog)
  notes = new_notes()
  done = check_noting(l.src, l.tree, prog, true, notes)
  # What is wrong with a program that is not whole says nothing.
  diags = l.diags
  diags = done.diags if diags.empty?
  let m: Module? = nil
  m = done.m if diags.empty?
  Look.new(l.src, l.tree, prog, tidy_uses(notes.uses), notes, diags, m)
end

# A line, and a place in it, as an editor counts: from 0, and in the units of UTF-16.
struct Position
  line: Int
  column: Int
end

struct Range
  from: Position
  to: Position
end

# A part of a file, in offsets from its start, and the same as an editor counts.
struct InFile
  # Its number in `Files`.
  file: Int
  start: Int
  stop: Int
  range: Range
end

# The paths of files, which outlive what was read of them.
struct Files
  paths: String[]
  numbers: Hash<String, Int>

  def number(path: String) -> Int
    n = @numbers.get(path, -1)
    return n if n >= 0

    @numbers[path] = @paths.length
    @paths.push_copy(path)
    @paths.length - 1
  end
end

def no_files -> Files
  Files.new([], {})
end

# ---- places -----------------------------------------------------------------

def utf16_length(text: String) -> Int
  n = 0
  for i in 0...text.bytesize
    b = text.byte(i)
    # A letter of four bytes takes two units.
    n += 1 if b >> 6 != 2
    n += 1 if b >= 240
  end
  n
end

def position(s: Sources, at: Int) -> Position
  offset = [at, s.text.bytesize].min
  line = line_at(s, offset)
  start = s.lines[line - 1]
  Position.new(line - 1 - s.files[file_at(s, offset)].line, utf16_length(s.text.byteslice(start, offset - start)))
end

# The offset of such a place in the first file, or the nearest one that exists.
def offset_of(s: Sources, at: Position) -> Int
  stop = source_end(s, 0)
  count = s.lines.length
  count = s.files[1].line if s.files.length > 1
  return stop if at.line >= count

  i = s.lines[at.line]
  last = line_end(s.text, i, stop)
  last -= 1 if last > i and last < stop and s.text.byte(last - 1) == 13
  units = 0
  while i < last
    b = s.text.byte(i)
    units += 1
    units += 1 if b >= 240
    break if units > at.column

    i += char_size(b)
  end
  i
end

def range_of(s: Sources, at: Span) -> Range
  Range.new(position(s, at.start), position(s, at.stop))
end

def spot_of(s: Sources, files: Files, at: Span) -> InFile
  file = s.files[file_at(s, at.start)]
  InFile.new(files.number(file.path), at.start - file.start, at.stop - file.start, range_of(s, at))
end

def _slice(l: Look, at: Span) -> String
  l.src.text.byteslice(at.start, at.stop - at.start)
end

def _named_at(n: Name) -> Span
  Span.new(n.start, n.stop)
end

def _param_at(p: Param) -> Span
  Span.new(p.start, p.stop)
end

# ---- one name ---------------------------------------------------------------

# Where the name at `at` is declared, or the file that an `import` names.
def definition(l: Look, at: Int) -> Span?
  for link in l.src.links
    if link.start <= at and at <= link.stop
      start = l.src.files[link.file].start
      return Span.new(start, start)
    end
  end
  i = name_use_at(l.uses, at)
  return nil if i < 0 or l.uses[i].to.stop == 0

  l.uses[i].to
end

# A piece of code, and what is said of it.
struct About
  code: String
  text: String
end

# What to show over a name, in Markdown.
def hover_text(l: Look, u: NameUse) -> String
  a = _about(l, u)
  return _fenced(a.code) if a.text.empty?

  "#{_fenced(a.code)}\n\n#{a.text}"
end

def _fenced(code: String) -> String
  "```zeus\n#{code}\n```"
end

# The declaration of a name in a few lines of code, and what is said of it.
def _about(l: Look, u: NameUse) -> About
  name = _slice(l, u.at)
  docs = l.notes.docs
  kept = u.kind == NameKind.Variable and _line_of(l, u.to).starts_with?("keep ")
  code = name
  alone = false
  case u.kind
  when NameKind.Known, NameKind.KnownType then return About.new(docs.shows[u.doc], docs.texts[u.doc])
  when NameKind.Type then return About.new(name, "A type that each call decides.")
  when NameKind.Variable, NameKind.Parameter
    code = "#{name}: #{l.notes.types.get(u.to.start, "?")}"
    code = "keep " + code if kept
    alone = not kept
  when NameKind.Function, NameKind.Method
    f = _function_at(l, u.to)
    code = _one_line(_slice(l, Span.new(l.prog.fns[f].start, l.prog.fns[f].head))) if f >= 0
  when NameKind.Struct, NameKind.Enum
    d = _struct_at(l, u.to)
    code = _outline(l, l.prog.structs[d]) if d >= 0
  when NameKind.Constant then code = _line_of(l, u.to).trim
  when NameKind.Field, NameKind.Variant then code = _member(l, u.to) ?? name
  end
  text = ""
  text = _comment(l, u.to) unless alone
  m = l.m
  if m != nil and (u.kind == NameKind.Function or u.kind == NameKind.Method)
    for f in m.fns
      next if f.at.start > u.to.start or u.to.stop > f.at.stop

      words = effect_words(f.effects)
      unless words.empty?
        text += "\n\n" unless text.empty?
        text += "*#{words.join(", ")}*"
      end
      break
    end
  end
  About.new(code, text)
end

def _function_at(l: Look, name: Span) -> Int
  for i in 0...l.prog.fns.length
    return i if _named_at(l.prog.fns[i].name) == name
  end
  -1
end

def _struct_at(l: Look, name: Span) -> Int
  for i in 0...l.prog.structs.length
    return i if _named_at(l.prog.structs[i].name) == name
  end
  -1
end

def _line_of(l: Look, at: Span) -> String
  line_text(l.src, line_at(l.src, at.start))
end

# The lines of comments just above a declaration.
def _comment(l: Look, at: Span) -> String
  first = l.src.files[file_at(l.src, at.start)].line + 1
  n = line_at(l.src, at.start) - 1
  let lines: String[] = []
  while n >= first
    text = line_text(l.src, n).trim
    break unless text.starts_with?("#")

    lines.push(text.delete_prefix("#").trim)
    n -= 1
  end
  lines.reverse.join("\n")
end

# A struct without its methods.
def _outline(l: Look, d: StructDecl) -> String
  variants = d.variants ?? []
  out = "struct "
  out = "enum " if d.variants != nil
  out += "#{d.name.text}#{_generics_of(d)}\n"
  for f in d.fields
    out += "  #{_param(l, f)}\n"
  end
  for v in variants
    out += "  #{_variant(l, v.name.text, v.fields)}\n"
  end
  out + "end"
end

def _generics_of(d: StructDecl) -> String
  return "" if d.generics.empty?

  "<#{d.generics.map { |n| n.text }.join(", ")}>"
end

def _type_of(l: Look, p: Param) -> Span
  Span.new(l.tree.types[p.ty].start, l.tree.types[p.ty].stop)
end

def _param(l: Look, p: Param) -> String
  "#{p.name}: #{_slice(l, _type_of(l, p))}"
end

def _variant(l: Look, name: String, fields: Param[]) -> String
  return name if fields.empty?

  "#{name}(#{fields.map { |f| _param(l, f) }.join(", ")})"
end

# A field or a variant, with the type it belongs to.
def _member(l: Look, at: Span) -> String?
  for d in l.prog.structs
    for f in d.fields
      return "#{_param(l, f)}  # in #{d.name.text}" if _param_at(f) == at
    end
    for v in d.variants ?? []
      return "#{d.name.text}.#{_variant(l, v.name.text, v.fields)}" if _named_at(v.name) == at

      for f in v.fields
        return "#{_param(l, f)}  # in #{d.name.text}.#{v.name.text}" if _param_at(f) == at
      end
    end
  end
  nil
end

# ---- the whole file ---------------------------------------------------------

# A declaration, for the outline of a file.
struct Entry
  name: String
  kind: NameKind
  detail: String
  whole: Span
  at: Span
  # How many entries are inside it: they come just after it.
  inside: Int
end

def entries(l: Look) -> Entry[]
  stop = source_end(l.src, 0)
  let out: Entry[] = []
  # The start of each one that is not inside another, with its place in `out`.
  let tops: Position[] = []
  for f in l.prog.fns
    next if f.start < 0 or f.stop > stop or f.owner != nil

    tops.push(Position.new(f.start, out.length))
    out.push(_function_entry(l, f))
  end
  for d in l.prog.structs
    next if d.stop > stop

    let inside: Entry[] = []
    for f in d.fields
      ty = _type_of(l, f)
      inside.push(Entry.new(f.name, NameKind.Field, _slice(l, ty), Span.new(f.start, ty.stop), _param_at(f), 0))
    end
    for v in d.variants ?? []
      at = _named_at(v.name)
      inside.push(Entry.new(v.name.text, NameKind.Variant, _variant(l, "", v.fields), at, at, 0))
    end
    for f in l.prog.fns
      owner = f.owner
      inside.push(_function_entry(l, f)) if owner != nil and owner.start == d.name.start
    end
    kind = NameKind.Struct
    kind = NameKind.Enum if d.variants != nil
    tops.push(Position.new(d.start, out.length))
    whole = Span.new(d.start, d.stop)
    out.push(Entry.new(d.name.text, kind, _generics_of(d), whole, _named_at(d.name), inside.length))
    inside.each { |e| out.push(e) }
  end
  for c in l.prog.consts
    next if c.name.stop > stop

    value = l.tree.exprs[c.value]
    at = _named_at(c.name)
    tops.push(Position.new(c.name.start, out.length))
    detail = _slice(l, Span.new(value.start, value.stop))
    out.push(Entry.new(c.name.text, NameKind.Constant, detail, Span.new(c.name.start, value.stop), at, 0))
  end
  let sorted: Entry[] = []
  for t in tops.sort_by { |t| t.line }
    for i in t.column..t.column + out[t.column].inside
      sorted.push(out[i])
    end
  end
  sorted
end

def _function_entry(l: Look, f: FnDecl) -> Entry
  kind = NameKind.Function
  kind = NameKind.Method if f.owner != nil
  kind = NameKind.Variable if f.kind == FnKind.Keep
  at = _named_at(f.name)
  Entry.new(_slice(l, at), kind, _one_line(_slice(l, Span.new(at.stop, f.head))), Span.new(f.start, f.stop), at, 0)
end

# The names of the colors, in the order of their numbers.
def color_names -> String
  "comment string number keyword variable parameter function method struct enum property " +
  "enumMember typeParameter type"
end

const _COMMENT = 0
const _TEXT = 1
const _NUMBER = 2
const _KEYWORD = 3
const _FUNCTION = 6

struct Colored
  at: Span
  color: Int
end

def _color_of(kind: NameKind) -> Int
  case kind
  when NameKind.Keyword then _KEYWORD
  when NameKind.Variable, NameKind.Constant then 4
  when NameKind.Parameter then 5
  when NameKind.Function then _FUNCTION
  when NameKind.Method, NameKind.Known then 7
  when NameKind.Struct then 8
  when NameKind.Enum then 9
  when NameKind.Field then 10
  when NameKind.Variant then 11
  when NameKind.Type then 12
  else 13
  end
end

# Every word of the file with what it is, for the colors.
def colors_of(l: Look) -> Colored[]
  let out: Colored[] = []
  stop = source_end(l.src, 0)
  text = l.src.text
  x = lexer(text, 0, stop, true, false)
  lex(x)
  at = 0
  for t in x.out
    # Between two tokens there are only spaces and comments.
    while at < t.start
      last = line_end(text, at, t.start)
      i = at
      while i < last and text.byte(i) != 35
        i += 1
      end
      if i < last
        out.push(Colored.new(Span.new(i, at + text.byteslice(at, last - at).rstrip.bytesize), _COMMENT))
      end
      at = last + 1
    end
    at = [at, t.stop].max
    _color(l, x, t, out)
  end
  out.filter { |c| c.at.stop > c.at.start }
end

def _color(l: Look, x: Lexer, t: Token, out: Colored[])
  at = Span.new(t.start, t.stop)
  case t.kind
  when Kind.Whole, Kind.Real then out.push(Colored.new(at, _NUMBER))
  when Kind.Key then out.push(Colored.new(at, _KEYWORD))
  when Kind.Name
    color = _color_named(l, t)
    out.push(Colored.new(at, color)) if color >= 0
  when Kind.Text
    from = t.start
    if t.value >= 0
      for p in x.parts[t.value]
        code = p.code
        next if code == nil or code.empty?

        out.push(Colored.new(Span.new(from, code[0].start), _TEXT))
        code.each { |one| _color(l, x, one, out) }
        from = code[-1].start
      end
    end
    out.push(Colored.new(Span.new(from, t.stop), _TEXT))
  end
end

def _color_named(l: Look, t: Token) -> Int
  # The first one that does not start before.
  low = 0
  high = l.uses.length
  while low < high
    half = (low + high) / 2
    if l.uses[half].at.start < t.start
      low = half + 1
    else
      high = half
    end
  end
  if low < l.uses.length
    start = l.uses[low].at.start
    # `@x` has two parts: the field starts after the `@`.
    if start == t.start or start == t.start + 1 and t.text.starts_with?("@")
      return _color_of(l.uses[low].kind)
    end
  end
  case t.text
  when "keep", "parallel", "gpu", "pure", "begin", "then", "fn" then _KEYWORD
  when "test", "it", "describe", "context" then _FUNCTION
  else -1
  end
end

def _one_line(s: String) -> String
  words = s.replace("\n", " ").replace("\r", " ").replace("\t", " ").split(" ").filter { |w| w != "" }
  words.join(" ").replace("( ", "(").replace(" )", ")")
end

# ---- what could be written here ---------------------------------------------

# What is open at the end of a part of a line, as what closes each. `nil` in a
# text or in a comment.
def _open_in(line: String) -> Int[]?
  let stack: Int[] = []
  i = 0
  while i < line.bytesize
    c = line.byte(i)
    i += 1
    if not stack.empty? and stack[-1] == 34
      if c == 92
        i += 1
      elsif c == 34
        stack.pop
      elsif c == 35 and i < line.bytesize and line.byte(i) == 123
        i += 1
        stack.push(125)
      end
      next
    end
    case c
    when 34 then stack.push(34)
    when 40 then stack.push(41)
    when 91 then stack.push(93)
    when 123 then stack.push(125)
    when 41, 93, 125
      stack.pop if not stack.empty? and stack[-1] == c
    when 35 then return nil
    end
  end
  return nil if not stack.empty? and stack[-1] == 34

  stack
end

# The place of the last `part` in a text, in bytes, or -1.
def _last_place(text: String, part: String) -> Int
  i = text.bytesize - part.bytesize
  while i >= 0
    return i if text.byteslice(i, part.bytesize) == part

    i -= 1
  end
  -1
end

def _line_start(text: String, at: Int) -> Int
  i = at
  while i > 0 and text.byte(i - 1) != 10
    i -= 1
  end
  i
end

# The text with `word` in place of what is between `from` and `to`, and of the
# end of the line. What was open is closed, so that the line can be read.
def _patched(text: String, from: Int, to: Int, word: String) -> String?
  start = _line_start(text, from)
  stop = line_end(text, to, text.bytesize)
  found = _open_in(text.byteslice(start, from - start))
  return nil if found == nil

  stack = found
  # What the rest of the line closes for the lines above, and the block that it
  # opens for those below.
  let closes: Byte[] = []
  let own: Int[] = []
  rest = text.byteslice(to, stop - to)
  brace = -1
  for i in 0...rest.bytesize
    c = rest.byte(i)
    case c
    when 40, 91, 123 then own.push(i)
    when 41, 93, 125
      if not own.empty?
        own.pop
      elsif stack.empty? or stack[-1] == c
        stack.pop unless stack.empty?
        closes.push(c.to_byte)
      end
    when 34, 35 then break
    end
  end
  for i in own
    brace = i if brace < 0 and rest.byte(i) == 123
  end
  block = ""
  if brace >= 0
    block = rest.byteslice(brace, rest.bytesize - brace)
  else
    i = _last_place(rest, " do")
    if i >= 0
      after = rest.byteslice(i + 3, rest.bytesize - i - 3).lstrip
      block = rest.byteslice(i, rest.bytesize - i) if after.empty? or after.starts_with?("|")
    end
  end
  for c in stack.reverse
    closes.push(c.to_byte)
  end
  "#{text.byteslice(0, from)}#{word}#{closes.to_s} #{block}#{text.byteslice(stop, text.bytesize - stop)}"
end

def _part_of_name?(c: Int) -> Bool
  c == 95 or digit?(c) or c >= 65 and c <= 90 or c >= 97 and c <= 122
end

# What could be written at a place, and where the word that is being written
# starts. Each offer comes with what is said of it.
struct Completion
  start: Int
  offers: Offer[]
  said: String[]
end

# What could be written at `at` in the file `path`, which the editor has.
def complete(path: String, own: String, edited: Hash<String, String>, at: Int) -> Completion?
  text = edited.get(path)
  return nil if text == nil

  start = at
  while start > 0 and _part_of_name?(text.byte(start - 1))
    start -= 1
  end
  stop = at
  while stop < text.bytesize and _part_of_name?(text.byte(stop))
    stop += 1
  end
  return nil if start < text.bytesize and digit?(text.byte(start))

  let offers: Offer[] = []
  let said: String[] = []
  for more in ["", " => 0", " = 0"]
    new = _patched(text, start, stop, CURSOR + more)
    next if new == nil

    let texts: Hash<String, String> = {}
    edited.each { |k, v| texts[k] = v }
    texts[path] = new
    try
      l = look(path, own, texts)
      next unless l.notes.offered[0]

      for o in l.notes.offers
        offers.push(o)
        said.push(_said(l, o))
      end
      break
    catch e
      next
    end
  end
  before = text.byteslice(0, start)
  bare = before.rstrip
  alone = not before.ends_with?(".") and not before.ends_with?("@")
  alone = alone and not bare.ends_with?(":") and not bare.ends_with?(">")
  line = _line_start(before, start)
  if alone and _open_in(before.byteslice(line, start - line)) != nil
    for k in keywords().keys
      next if offers.any? { |o| o.name == k }

      offers.push(Offer.new(k, NameKind.Keyword, -1, k, Span.new(0, 0)))
      said.push("")
    end
  end
  Completion.new(start, offers, said)
end

def _said(l: Look, o: Offer) -> String
  case o.kind
  when NameKind.Known, NameKind.KnownType then l.notes.docs.texts[o.doc]
  when NameKind.Variable, NameKind.Parameter, NameKind.Type, NameKind.Keyword then ""
  else _comment(l, o.to)
  end
end

# A function around the cursor, with the argument that is being written.
struct Signature
  label: String
  text: String
  params: String[]
  current: Int
end

struct OpenedAt
  # The number of the token, or -1 when it is around a block.
  token: Int
  commas: Int
end

# The function whose arguments are being written at `at`.
def signature_at(path: String, own: String, edited: Hash<String, String>, at: Int) -> Signature?
  text = edited.get(path)
  return nil if text == nil

  x = lexer(text, 0, at, true, true)
  lex(x)
  tokens = x.out
  let stack: OpenedAt[] = []
  for i in 0...tokens.length
    t = tokens[i]
    if t.kind == Kind.Op
      case t.text
      when "(", "[", "{" then stack.push(OpenedAt.new(i, 0))
      when ")", "]", "}"
        stack.pop unless stack.empty?
      when ","
        stack[-1].commas += 1 unless stack.empty?
      end
    elsif t.kind == Kind.Line and t.start < at
      # Brackets hide the ends of lines: this one is outside, or in a block.
      for k in 0...stack.length
        stack[k].token = -1
      end
    end
  end
  return nil if stack.empty? or stack[-1].token < 1

  open = stack[-1].token
  name = tokens[open - 1]
  return nil if tokens[open].text != "(" or name.kind != Kind.Name or name.stop != tokens[open].start

  new = _patched(text, tokens[open].stop, at, "")
  return nil if new == nil

  let texts: Hash<String, String> = {}
  edited.each { |k, v| texts[k] = v }
  texts[path] = new
  l = look(path, own, texts)
  found = name_use_at(l.uses, name.start)
  maker = false
  if name.text == "new"
    # The fields of the struct are what `new` takes.
    made = -1
    made = name_use_at(l.uses, tokens[open - 3].start) if open >= 3
    if made >= 0 and l.uses[made].kind == NameKind.Struct
      found = made
      maker = true
    end
  elsif name.text.starts_with?("@")
    # A field starts after its `@`.
    found = name_use_at(l.uses, name.start + 1)
  end
  return nil if found < 0

  u = l.uses[found]
  a = _about(l, u)
  label = a.code
  let params: String[] = []
  case u.kind
  when NameKind.Struct
    d = _struct_at(l, u.to)
    return nil if not maker or d < 0

    params = l.prog.structs[d].fields.map { |f| _param(l, f) }
    label = "#{l.prog.structs[d].name.text}.new(#{params.join(", ")})"
  when NameKind.Function, NameKind.Method
    f = _function_at(l, u.to)
    return nil if f < 0

    params = l.prog.fns[f].params.map { |p| _param(l, p) }
  when NameKind.Variant, NameKind.Known then params = _takes(a.code)
  when NameKind.Parameter then params = []
  else return nil
  end
  Signature.new(label, a.text, params, stack[-1].commas.clamp(0, [params.length - 1, 0].max))
end

# What is between the brackets of `f(a, b)`. A part can have brackets of its own.
def _takes(code: String) -> String[]
  let out: String[] = []
  i = 0
  while i < code.bytesize and code.byte(i) != 40
    i += 1
  end
  first = i + 1
  depth = 0
  while i < code.bytesize
    c = code.byte(i)
    case c
    when 40, 91, 123, 60 then depth += 1
    when 41, 93, 125 then depth -= 1
    when 62
      # Not the one of `->`.
      depth -= 1 if code.byte(i - 1) != 45
    end
    if depth == 0 or c == 44 and depth == 1
      out.push(code.byteslice(first, i - first).trim)
      break if depth == 0

      first = i + 1
    end
    i += 1
  end
  out.filter { |p| p != "" }
end

# ---- several files ----------------------------------------------------------

# Where the name at `at` is declared, if a program declares it.
def declared(l: Look, files: Files, at: Int) -> InFile?
  i = name_use_at(l.uses, at)
  return nil if i < 0 or l.uses[i].to.stop == 0

  spot_of(l.src, files, l.uses[i].to)
end

def name_text(l: Look, at: Int) -> String
  _slice(l, l.uses[name_use_at(l.uses, at)].at)
end

# The uses in a file, and in all it imports, of what is declared there. `false` when
# the file does not see it at all.
def _uses_of(l: Look, files: Files, decl: InFile, out: InFile[]) -> Bool
  path = files.paths[decl.file]
  for f in l.src.files
    next if f.own or f.path != path

    for u in uses_to(l.uses, Span.new(f.start + decl.start, f.start + decl.stop))
      out.push(spot_of(l.src, files, u.at))
    end
    return true
  end
  false
end

# Once each, file by file, in the order of the paths.
def _in_order(files: Files, all: InFile[]) -> InFile[]
  let sorted: InFile[] = []
  order = files.paths.sort_by { |p| slashed(p).replace("/", "\u{1}") }
  for path in order
    n = files.numbers.get(path, -1)
    for s in all.filter { |s| s.file == n }.sort_by { |s| s.start }
      next if not sorted.empty? and sorted[-1].file == n and sorted[-1].start == s.start

      sorted.push(s)
    end
  end
  sorted
end

# What was found in many files. Each one is read and left before the next.
struct Everywhere
  spots: InFile[]
  # The numbers of the files that see the declaration.
  roots: Int[]
  # The first mistake, if there is one.
  wrong: String[]
end

# Every use of what is declared at `decl`, in the files of `roots` and in what
# they import. Only the files that import something and have the name in them
# are looked at: a folder can have thousands of others.
def everywhere(
  files: Files,
  decl: InFile,
  name: String,
  roots: String[],
  own: String,
  edited: Hash<String, String>
) -> Everywhere
  all = Everywhere.new([], [], [])
  for root in roots
    arena
      try
        # What is read stays with this round, and so must the table of the texts.
        let texts: Hash<String, String> = {}
        edited.each { |k, v| texts[k] = v }
        text = texts.get(root) ?? read_source(root)
        may = text.includes?(name) and text.includes?("import")
        if may or root == files.paths[decl.file]
          l = look(root, own, texts)
          if _uses_of(l, files, decl, all.spots)
            all.roots.push(files.number(root))
            all.wrong.push_copy(_first_wrong(l)) if all.wrong.empty? and not l.diags.empty?
          end
        end
      catch e
        # It went away, or it is no text.
        next
      end
    end
  end
  Everywhere.new(_in_order(files, all.spots), all.roots, all.wrong)
end

def _first_wrong(l: Look) -> String
  d = l.diags[0]
  at = place(l.src, d.start)
  path = l.src.files[at.file].path
  "#{path.delete_prefix(folder(path))}:#{at.line}: #{d.message}"
end

# What to change to give another name to what is declared at `decl`. It throws when it
# cannot have it. Nothing is changed unless all still mean the same.
def renamed(
  files: Files,
  decl: InFile,
  name: String,
  new: String,
  roots: String[],
  own: String,
  edited: Hash<String, String>
) -> InFile[]
  throw "`#{new}` is not a name" if new == CURSOR or not _name?(new)

  all = everywhere(files, decl, name, roots, own, edited)
  unless all.wrong.empty?
    throw "correct the errors first, or a use could be missed. #{all.wrong[0]}"
  end
  # The same programs with the new name.
  let after: Hash<String, String> = {}
  edited.each { |k, v| after[k] = v }
  let wanted: InFile[] = []
  let now: InFile[] = [decl]
  more = new.bytesize - name.bytesize
  i = 0
  while i < all.spots.length
    file = all.spots[i].file
    path = files.paths[file]
    text = edited.get(path) ?? read_source(path)
    let pieces: String[] = []
    at = 0
    before = 0
    while i < all.spots.length and all.spots[i].file == file
      s = all.spots[i]
      pieces.push(text.byteslice(at, s.start - at))
      pieces.push(new)
      at = s.stop
      moved = s.start + before * more
      now[0] = s.with(start: moved, stop: moved + new.bytesize) if file == decl.file and s.start == decl.start
      wanted.push(s.with(start: moved))
      before += 1
      i += 1
    end
    pieces.push(text.byteslice(at, text.bytesize - at))
    after[path] = pieces.join("")
  end
  let found: InFile[] = []
  let wrong: String[] = []
  for r in all.roots
    arena
      let texts: Hash<String, String> = {}
      after.each { |k, v| texts[k] = v }
      l = look(files.paths[r], own, texts)
      wrong.push_copy(_first_wrong(l)) unless l.diags.empty?
      _uses_of(l, files, now[0], found)
    end
    throw "`#{new}` cannot replace `#{name}`. #{wrong[0]}" unless wrong.empty?
  end
  again = _in_order(files, found)
  same = again.length == wanted.length
  for k in 0...[again.length, wanted.length].min
    same = false if again[k].file != wanted[k].file or again[k].start != wanted[k].start
  end
  unless same
    throw "`#{new}` cannot replace `#{name}`: it already means something where `#{name}` is used"
  end
  all.spots
end

# Is this text one name, and nothing else?
def _name?(text: String) -> Bool
  x = lexer(text, 0, text.bytesize, false, false)
  try
    lex(x)
  catch e
    return false
  end
  x.out.length == 3 and x.out[0].kind == Kind.Name and x.out[0].text == text and not text.starts_with?("@")
end

# Some lines of a file, from `first` until before `last`, and what replaces them.
struct LineChange
  first: Int
  last: Int
  text: String
end

# The layout of `zeus fmt`, as the lines that change. `nil` when the file cannot be
# read.
def layout_change(text: String) -> LineChange[]?
  x = lexer(text, 0, text.bytesize, false, false)
  try
    lex(x)
    parse(parser(text, x.out.slice(0), x.parts, new_tree(), x.diags, false))
  catch e
    return nil
  end
  new = layout(text, x.out)
  return nil if new == nil

  let none: LineChange[] = []
  return none if new == text

  a = _whole_lines(text)
  b = _whole_lines(new)
  room = [a.length, b.length].min
  first = 0
  while first < room and a[first] == b[first]
    first += 1
  end
  same = 0
  while same < room - first and a[a.length - 1 - same] == b[b.length - 1 - same]
    same += 1
  end
  [LineChange.new(first, a.length - same, b.slice(first, b.length - same).join(""))]
end

# The lines of a text, each with what ends it.
def _whole_lines(text: String) -> String[]
  let out: String[] = []
  at = 0
  while at < text.bytesize
    stop = [line_end(text, at, text.bytesize) + 1, text.bytesize].min
    out.push(text.byteslice(at, stop - at))
    at = stop
  end
  out
end
