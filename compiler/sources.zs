# The files of a program: the one that is compiled, and what it imports. Their
# texts are kept one after the other in one text, so an offset or a line number
# stands for a place in one of them.
import "./diag.zs"
import "./lexer.zs"
import "./tree.zs"
import "./parser.zs"

struct SourceFile
  # As messages show it.
  path: String
  # Where its text starts, and how many lines come before.
  start: Int
  line: Int
  imports: Int[]
  # It comes with the compiler, as `prelude.zs`.
  own: Bool
end

# An `import`, and the file that it names.
struct Link
  start: Int
  stop: Int
  file: Int
end

struct Sources
  # Every text, with a line break after each.
  text: String
  # The first one is the file that is compiled.
  files: SourceFile[]
  # Where each line starts.
  lines: Int[]
  # The texts that come after `text`, and are not in it yet.
  waiting: String[]
  # How long all of them are.
  size: Int[]
  links: Link[]
end

# A place as a person counts: the file, the line in it and the column, in
# characters. Both start at 1.
struct Place
  file: Int
  line: Int
  column: Int
end

def no_sources -> Sources
  Sources.new("", [], [], [], [0], [])
end

def add_source(s: Sources, path: String, text: String, own: Bool) -> Sources
  _announce(s, path, text, own)
  _joined(s)
end

# The texts are added one by one, and joined when something reads them: a program
# with many files would be copied again and again.
def _announce(s: Sources, path: String, text: String, own: Bool)
  start = s.size[0]
  s.files.push(SourceFile.new(path, start, s.lines.length, [], own))
  s.lines.push(start)
  for i in 0...text.bytesize
    s.lines.push(start + i + 1) if text.byte(i) == 10
  end
  s.waiting.push(text)
  s.waiting.push("\n")
  s.size[0] = start + text.bytesize + 1
end

def _joined(s: Sources) -> Sources
  return s if s.waiting.empty?

  Sources.new(s.text + s.waiting.join(""), s.files, s.lines, [], s.size, s.links)
end

# Where the text of a file ends, without the line break added after it.
def source_end(s: Sources, file: Int) -> Int
  return s.files[file + 1].start - 1 if file + 1 < s.files.length

  s.text.bytesize - 1
end

def source_text(s: Sources, file: Int) -> String
  s.text.byteslice(s.files[file].start, source_end(s, file) - s.files[file].start)
end

# The file an offset belongs to.
def file_at(s: Sources, offset: Int) -> Int
  low = 1
  high = s.files.length
  while low < high
    half = (low + high) / 2
    if s.files[half].start <= offset
      low = half + 1
    else
      high = half
    end
  end
  low - 1
end

# The line of an offset, counted from 1 in all the files.
def line_at(s: Sources, offset: Int) -> Int
  low = 0
  high = s.lines.length
  while low < high
    half = (low + high) / 2
    if s.lines[half] <= offset
      low = half + 1
    else
      high = half
    end
  end
  low
end

def place(s: Sources, at: Int) -> Place
  offset = [at, s.text.bytesize].min
  line = line_at(s, offset)
  start = s.lines[line - 1]
  file = file_at(s, at)
  Place.new(file, line - s.files[file].line, s.text.byteslice(start, offset - start).length + 1)
end

# The text of a line, from its number in all the files.
def line_text(s: Sources, line: Int) -> String
  start = s.lines[line - 1]
  text = s.text.byteslice(start, line_end(s.text, start, s.text.bytesize) - start)
  text.delete_suffix("\r")
end

# ---- what a person reads ----------------------------------------------------

const RED = "1;31"
const BLUE = "34"
const GREEN = "32"
const STRONG = "1"
# More errors than that, nobody would read.
const SHOWN = 100
# A longer line is shown around its error.
const WIDTH = 160

def render_all(s: Sources, diags: Diag[], colors: Bool) -> String
  out = diags.take([SHOWN, diags.length].min).map { |d| render(s, d, colors) }
  out.push("… and #{diags.length - SHOWN} more\n") if diags.length > SHOWN
  out.join("\n")
end

def _paint(color: String, text: String, colors: Bool) -> String
  return text unless colors

  "\u{1b}[#{color}m#{text}\u{1b}[0m"
end

def render(s: Sources, d: Diag, colors: Bool) -> String
  at = place(s, d.start)
  file = s.files[at.file]
  text = line_text(s, file.line + at.line)
  column = at.column
  size = text.length
  if size > WIDTH
    from = [column - WIDTH / 2, 0].max
    rest = text.substring(from)
    shown = rest
    shown = rest.substring(0, WIDTH) + "…" if size > from + WIDTH
    column -= from
    if from > 0
      shown = "…" + shown
      column += 1
    end
    text = shown
    size = text.length
  end
  gutter = "#{at.line}"
  pad = " " * gutter.length
  room = [size - column + 1, 1].max
  stop = [[d.stop, s.text.bytesize].min, d.start].max
  first = [d.start, stop].min
  width = s.text.byteslice(first, stop - first).length.clamp(1, room)
  bar = _paint(BLUE, "|", colors)
  out = _paint(RED, "error[#{d.code}]", colors) + _paint(STRONG, ": #{d.message}", colors) + "\n"
  out += "#{pad}#{_paint(BLUE, "-->", colors)} #{file.path}:#{at.line}:#{at.column}\n"
  out += "#{pad} #{bar}\n#{_paint(BLUE, gutter, colors)} #{bar} #{text}\n"
  out += "#{pad} #{bar} #{" " * (column - 1)}#{_paint(RED, "^" * width, colors)}\n"
  help = d.help
  out += "#{pad} #{_paint(BLUE, "=", colors)} #{_paint(STRONG, "help", colors)}: #{help}\n" if help != nil
  fix = d.fix
  if fix != nil
    how = "suggestion"
    how = "`zeus fix` can apply this" if fix.safe
    out += "#{pad} #{_paint(BLUE, "=", colors)} #{how}: #{_paint(GREEN, "`#{fix.text}`", colors)}\n"
  end
  out
end

# ---- what a tool reads ------------------------------------------------------

def to_json(s: Sources, diags: Diag[]) -> String
  items = diags.map do |d|
    file = s.files[file_at(s, d.start)].path
    o = "{\"code\":#{JSON.stringify(d.code)},\"message\":#{JSON.stringify(d.message)}"
    o += ",\"file\":#{JSON.stringify(file)},\"span\":#{_span_json(s, d.start, d.stop)}"
    help = d.help
    o += ",\"help\":#{JSON.stringify(help)}" if help != nil
    fix = d.fix
    if fix != nil
      o += ",\"fix\":{\"span\":#{_span_json(s, fix.start, fix.stop)},\"replacement\":#{JSON.stringify(fix.text)}"
      o += ",\"safe\":#{fix.safe}}"
    end
    o + "}"
  end
  file = JSON.stringify(s.files[0].path)
  "{\"file\":#{file},\"ok\":#{diags.empty?},\"diagnostics\":[#{items.join(",")}]}"
end

def _span_json(s: Sources, start: Int, stop: Int) -> String
  at = place(s, start)
  from = s.files[at.file].start
  "{\"start\":#{start - from},\"end\":#{stop - from},\"line\":#{at.line},\"column\":#{at.column}}"
end

# ---- reading ----------------------------------------------------------------

# A program with all that it imports.
struct Loaded
  src: Sources
  tree: Tree
  prog: Program
  diags: Diag[]
end

# The type that a function of the compiler leaves open when it needs none. So it
# is compiled only for the programs that call it.
const USED = "(used)"

# The program that starts at `root`, and what stops it from being read. A part of
# the program is missing then. `own` is the folder of `prelude.zs`, and `edited` has
# the texts that replace those on the disk. It throws when `root` itself cannot be
# opened.
def load(root: String, own: String, edited: Hash<String, String>) -> Loaded
  src = add_source(no_sources(), root, edited.get(root) ?? read_source(root), false)
  tree = new_tree()
  let diags: Diag[] = []
  let parsed: Program[] = []
  let known: Hash<String, Int> = {}
  known[root] = 0
  known[tidy(root)] = 0
  room = lexer("", 0, 0, false, false)
  while parsed.length < src.files.length
    here = parsed.length
    src = _joined(src) if src.files[here].start >= src.text.bytesize
    prog = _parsed(src, here, room, tree, diags)
    take_tests(tree, prog, diags)
    for path in prog.imports
      shown = tidy(folder(src.files[here].path) + path.text)
      shown = tidy(path.text) if path.text.starts_with?("/")
      file = known.get(shown, -1)
      if file < 0
        try
          text = edited.get(shown) ?? read_source(shown)
          file = src.files.length
          _announce(src, shown, text, false)
          known[shown] = file
        catch e
          d = mistake("E0104", path.start, path.stop, "cannot read `#{path.text}`: #{e}")
          diags.push(helped(d, "the path starts from the folder of the file that imports it"))
          next
        end
      end
      src.files[here].imports.push(file)
      src.links.push(Link.new(path.start, path.stop, file))
    end
    if here > 0
      unless prog.main.empty?
        s = tree.stmts[prog.main[0]]
        d = mistake("E0105", s.start, s.stop, "an imported file only declares, and this would have to run")
        diags.push(helped(d, "move it to a function, or to the file that you run"))
      end
      # They are run with their own file.
      prog.tests.clear
    end
    parsed.push(prog)
  end
  # What a file imports comes before it: a constant is made of earlier ones.
  all = new_program()
  _gather(src, 0, parsed, Array.new(parsed.length, false), all)
  # Reading these files takes time, so most programs do without. One that has its
  # own `Json` has no other.
  let names: String[] = ["prelude.zs"]
  if src.text.includes?("JSON") or src.text.includes?("Json")
    names.push("json.zs")
    names.push("any_json.zs") unless all.structs.any? { |d| d.name.text == "Json" }
  end
  first = src.files.length
  names.each { |name| _announce(src, "zeus", File.read(own + "/" + name), true) }
  src = _joined(src)
  for file in first...src.files.length
    _add_own(src, file, room, tree, all, diags)
  end
  Loaded.new(src, tree, all, diags)
end

# What the compiler brings, with names that no program can have.
def _add_own(src: Sources, file: Int, room: Lexer, tree: Tree, all: Program, diags: Diag[])
  prog = _parsed(src, file, room, tree, diags)
  for one in prog.fns
    f = one
    f.generics = [Name.new(USED, f.name.start, f.name.stop)] if f.generics.empty?
    f.name.text = "(#{f.name.text})"
    all.fns.push(f)
  end
  return if prog.structs.empty?

  prog.structs.each { |d| all.structs.push(d) }
  for i in 0...file
    src.files[i].imports.push(file) unless src.files[i].own
  end
end

# One file of the program, or what can be read of it, and the first mistake of
# each line. The tokens of every file are in the same `room`, one after the other.
def _parsed(src: Sources, file: Int, room: Lexer, tree: Tree, diags: Diag[]) -> Program
  start = src.files[file].start
  stop = source_end(src, file)
  l = lexer_again(room, src.text, start, stop)
  try
    lex(l)
    return parse(parser(src.text, l.out, l.parts, tree, l.diags, false))
  catch e
    throw e if e != STOP
  end
  first = l.diags[0]
  # A quote that is missing turns the texts that follow inside out.
  m = lexer(src.text, start, stop, true, first.message == OPEN_TEXT)
  lex(m)
  p = parser(src.text, m.out, m.parts, tree, [], true)
  prog = parse(p)
  all = m.diags + p.diags.take([p.diags.length, p.s[LAST]].min)
  all = all.sort_by { |d| d.start }
  line = -1
  for d in all
    here = line_at(src, d.start)
    diags.push(d) if here != line
    line = here
  end
  diags.push(first) if all.empty?
  prog
end

def _gather(src: Sources, i: Int, parsed: Program[], seen: Bool[], all: Program)
  return if seen[i]

  seen[i] = true
  for j in src.files[i].imports
    _gather(src, j, parsed, seen, all) if j < parsed.length
  end
  parsed[i].fns.each { |f| all.fns.push(f) }
  parsed[i].structs.each { |d| all.structs.push(d) }
  parsed[i].consts.each { |c| all.consts.push(c) }
  parsed[i].main.each { |s| all.main.push(s) }
  parsed[i].tests.each { |t| all.tests.push(t) }
end

# The text of a file, with the errors of Rust.
def read_source(path: String) -> String
  text = ""
  try
    text = File.read(path)
  catch e
    throw io_error(e)
  end
  throw "stream did not contain valid UTF-8" unless utf8?(text)

  text
end

# `cannot read 'x': No such file or directory at …` without what is around the
# reason, and with its number.
def io_error(e: String) -> String
  known = {"No such file or directory": 2, "Permission denied": 13, "Not a directory": 20, "Is a directory": 21}
  known.each do |why, number|
    e = "#{why} (os error #{number})" if e.includes?(": #{why} at ")
  end
  e
end

def utf8?(text: String) -> Bool
  i = 0
  size = text.bytesize
  while i < size
    c = text.byte(i)
    if c < 128
      i += 1
    else
      n = char_size(c)
      return false if c < 0xc2 or c > 0xf4 or i + n > size

      second = text.byte(i + 1)
      low = case c
      when 0xe0 then 0xa0
      when 0xf0 then 0x90
      else 0x80
      end
      high = case c
      when 0xed then 0x9f
      when 0xf4 then 0x8f
      else 0xbf
      end
      return false if second < low or second > high

      for k in 2...n
        return false if text.byte(i + k) >> 6 != 2
      end
      i += n
    end
  end
  true
end

# A path with `/` everywhere, to cut it. Windows also writes `\`, and a message
# shows the path of the program as it was given.
def slashed(path: String) -> String
  return path if getenv("OS") != "Windows_NT"

  path.split("\\").join("/")
end

# The folder of a path, with its last `/`.
def folder(path: String) -> String
  cut = slashed(path)
  i = path.bytesize
  while i > 0 and cut.byte(i - 1) != 47
    i -= 1
  end
  path.byteslice(0, i)
end

# A path without its `.` and the `..` that can be undone.
def tidy(path: String) -> String
  let out: String[] = []
  for part in slashed(path).split("/")
    next if part == "." or part == ""

    if part == ".." and not out.empty? and out[-1] != ".."
      out.pop
    else
      out.push(part)
    end
  end
  start = ""
  start = "/" if path.starts_with?("/")
  start + out.join("/")
end

# ---- tests ------------------------------------------------------------------

# Takes the tests out of what a file runs, and gives each one as a function.
def take_tests(tree: Tree, prog: Program, diags: Diag[])
  let known: String[] = []
  # A program that has its own `test` keeps it.
  for name in ["test", "it", "describe", "context"]
    known.push(name) unless prog.fns.any? { |f| f.name.text == name }
  end
  let left: Int[] = []
  _tests_of(tree, prog.main, "", known, prog.tests, diags, left)
  prog.main.clear
  left.each { |s| prog.main.push(s) }
end

# What is not a test goes to `left`.
def _tests_of(
  tree: Tree,
  body: Int[],
  group: String,
  known: String[],
  to: TestDecl[],
  diags: Diag[],
  left: Int[]
)
  for id in body
    s = tree.stmts[id]
    match s.form
      StmtForm.Value(e) => begin
        match tree.exprs[e].form
          ExprForm.Call(name, args) => begin
            if known.includes?(name.text)
              _test_of(tree, s, name, args, group, known, to, diags)
              next
            end
          end
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
    left.push(id)
  end
end

def _test_of(
  tree: Tree,
  s: Stmt,
  name: Name,
  args: Int[],
  group: String,
  known: String[],
  to: TestDecl[],
  diags: Diag[]
)
  let title: String? = nil
  let lines: Int[]? = nil
  let vars: Name[]? = nil
  if args.length == 2
    match tree.exprs[args[0]].form
      ExprForm.Text(t) => title = t,
      _ => begin
      end
    end
    match tree.exprs[args[1]].form
      ExprForm.Block(names, body) => begin
        vars = names
        lines = body
      end
      _ => begin
      end
    end
  end
  if title == nil or lines == nil
    d = mistake("E0101", s.start, s.stop, "`#{name.text}` takes a name, and what it holds")
    diags.push(helped(d, "write `#{name.text}(\"…\") do`, the lines, and `end`"))
    return
  end
  if vars != nil and not vars.empty?
    diags.push(mistake("E0101", vars[0].start, vars[0].stop, "the block of `#{name.text}` takes no argument"))
  end
  whole = title
  whole = "#{group} #{title}" unless group.empty?
  if name.text == "describe" or name.text == "context"
    let left: Int[] = []
    _tests_of(tree, lines, whole, known, to, diags, left)
    unless left.empty?
      first = tree.stmts[left[0]]
      d = mistake(
        "E0105",
        first.start,
        first.stop,
        "`#{name.text}` only holds tests, and this would have to run"
      )
      diags.push(helped(d, "move it into the tests, or into a function that they call"))
    end
    return
  end
  at = tree.exprs[args[0]]
  # What messages and `zeus context` say of it.
  called = Name.new("test #{whole.inspect}", at.start, at.stop)
  f = FnDecl.new(FnKind.Normal, false, called, nil, [], 0, [], nil, at.stop, lines, s.start, s.stop)
  to.push(TestDecl.new(whole, f))
end

# How the file `from` writes the path of the file `to`.
def route(s: Sources, from: Int, to: Int) -> String
  here = slashed(folder(s.files[from].path)).split("/").filter { |p| p != "" and p != "." }
  there = slashed(s.files[to].path).split("/").filter { |p| p != "" and p != "." }
  shared = 0
  while shared < here.length and shared < there.length - 1 and here[shared] == there[shared]
    shared += 1
  end
  rest = there.slice(shared).join("/")
  return "./" + rest if shared == here.length

  "../" * (here.length - shared) + rest
end
