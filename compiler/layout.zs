# `zeus fmt`: one layout for every program. It works on the tokens and keeps the
# comments and the line breaks, so only spaces and empty lines change.
import "./diag.zs"
import "./lexer.zs"

struct Row
  indent: Int
  # Its words and the spaces between them are pieces of the layout.
  from: Int
  to: Int
  comment: String
  # Where the comment after the code was.
  column: Int
  # An empty line comes before.
  blank: Bool
  # Its first word goes with what is above: `end`, `else`, `when`…
  closes: Bool
  opens: Bool
  # It starts, or it ends, a function, a method or a struct.
  first: Bool
  last: Bool
end

enum Around
  # A function or a struct, up to its `end`.
  Def
  # Anything else up to an `end`.
  Body
  Bracket
  # The variables of `fn(x)`.
  Vars
  # The `{` of a block.
  Brace
end

# What is open around the current token, and the line that opened it.
struct Opened
  by: Around
  row: Int
end

struct Layout
  src: String
  tokens: Token[]
  rows: Row[]
  pieces: String[]
  open: Opened[]
  # The open `<` of `Hash<K, V>`, or of `def f<T>`.
  angles: Int
  # Between the bars of `do |x|`.
  bars: Bool
  # Just after the variables of `fn(x)`.
  vars: Bool
  # Just after the name of a function.
  named: Bool
  # The token before, or the end of a line.
  before: Token
  # Nothing goes between it and the next one.
  glued: Bool

  def _around?(by: Around) -> Bool
    not @open.empty? and @open[-1].by == by
  end

  # Is this the top of a file, or of a struct?
  def _outside? -> Bool
    @open.empty? or @open[-1].by == Around.Def
  end

  # The indentation of what is in the current block or bracket.
  def _inside -> Int
    return 0 if @open.empty?

    @rows[@open[-1].row].indent + 1
  end

  def _row(indent: Int, comment: String, blank: Bool)
    at = @pieces.length
    @rows.push(Row.new(indent, at, at, comment, 0, blank, false, false, false, false))
  end

  # What is between two tokens: the end of a line, comments, empty lines.
  def gap(from: Int, to: Int, last: Bool)
    text = @src.byteslice(from, to - from)
    return if from > 0 and not text.includes?("\n") and not text.includes?("#")

    lines = text.split("\n")
    breaks = lines.length - 1
    blank = false
    for i in 0..breaks
      said = comment_in(lines[i])
      if i == 0 and from > 0
        if said != "" and not @rows.empty?
          start = line_start(@src, from)
          @rows[@rows.length - 1].column = @src.byteslice(start, from + hash_in(lines[i]) - start).length
          @rows[@rows.length - 1].comment = said
        end
      elsif said != ""
        @_row(@_inside(), said, blank)
        blank = false
      elsif i < breaks
        blank = true
      end
    end
    if (breaks > 0 or from == 0) and not last
      @_row(0, "", blank)
      @glued = true
    end
  end

  # How far the line of the token `i` goes from the margin, when it is the first
  # one there.
  def _start_row(i: Int, word: String)
    ends = _goes_back?(word)
    closed = 0
    if ends
      closed = 1
    else
      while closing?(@tokens[i + closed])
        closed += 1
      end
    end
    brace = op?(@tokens[i], "}") and @_around?(Around.Brace)
    indent = 0
    at = @open.length - closed
    if closed > 0 and at >= 0
      # What closes goes under the line that opened it.
      indent = @rows[@open[at].row].indent
    else
      indent = @_inside()
      indent += 1 if op?(@tokens[i], ".")
    end
    @rows[@rows.length - 1].indent = indent
    @rows[@rows.length - 1].closes = ends or brace
  end

  # Adds the token `i` to the line. `starts` says that it begins a statement, and
  # the answer says so for the next one.
  def token(i: Int, starts: Bool) -> Bool
    t = @tokens[i]
    after = @tokens[i + 1]
    # A field can have the name of a keyword, `end: 5`, and a method too.
    word = ""
    if t.kind == Kind.Key and not op?(after, ":") and not key?(@before, "def")
      word = t.text
    elsif name?(t, "begin") and after.kind == Kind.Line
      word = "begin"
    end
    op = ""
    op = t.text if t.kind == Kind.Op
    here = @rows.length - 1
    fresh = @rows[here].from == @rows[here].to
    @_start_row(i, word) if fresh

    bar_next = op?(after, "|") or op?(after, "||")
    # The same rule as in the lexer.
    block = op == "{" and (bar_next or op?(@before, ")"))
    in_block = @_around?(Around.Brace)

    value = value?(@before) and not (@vars and @before.kind == Kind.Op)
    called = @before.kind == Kind.Name
    type = called and capital?(@before.text)
    angle = op == "<" and
    (@named or @angles > 0 or type and angles?(@tokens, i) { |next_one| after_types?(next_one) })
    shut = @angles > 0 and (op == ">" or op == ">>")
    tight = case op
    when "" then false
    when "}" then not in_block
    when ",", ")", "]", ".", "..", "...", ":", "?" then true
    when "(" then called
    when "[" then value
    when "|" then @bars
    else angle or shut
    end
    @pieces.push(" ") if not fresh and not tight and not @glued
    @pieces.push(@src.byteslice(t.start, t.stop - t.start))
    @rows[here].to = @pieces.length

    bars = @bars
    if op == "|" and key?(@before, "do")
      @bars = true
    elsif op == "|" and op?(@before, "{")
      @bars = in_block
    else
      @bars = bars and op != "|"
    end
    @glued = case op
    when "{" then not block
    when "(", "[", ".", "..", "...", "!" then true
    when "-" then not value
    when "|" then @bars
    else angle
    end
    @vars = op == ")" and @_around?(Around.Vars)
    case op
    when "(", "[", "{"
      by = Around.Bracket
      by = Around.Vars if op == "(" and name?(@before, "fn")
      by = Around.Brace if block
      @open.push(Opened.new(by, here))
    when ")", "]", "}"
      @open.pop unless @open.empty?
    end
    # The lines of a block between braces start here.
    body = op == "|" and bars and not @bars or op == "||" and in_block or block and not bar_next
    @angles += 1 if angle
    if shut
      @angles = [@angles - op.bytesize, 0].max
      # `Hash<Int, Int>[]` is one type, and `def f<T>(` starts a list.
      @glued = op?(after, "[") or op?(after, "(")
    end

    @rows[here].opens = true if body and after.kind == Kind.Line
    if starts and (word == "def" or word == "struct" or word == "enum")
      @rows[here].first = @_outside?()
      @rows[here].opens = true
      @open.push(Opened.new(Around.Def, here))
    elsif word != "" and opens?(word, @before)
      @rows[here].opens = true
      @open.push(Opened.new(Around.Body, here))
    elsif word == "end"
      def_ends = not @open.empty? and @open.pop.by == Around.Def
      @rows[here].last = def_ends and @_outside?()
    elsif _goes_back?(word)
      @rows[here].opens = true
    end
    @named = key?(@before, "def")
    @before = t
    @before.kind = Kind.Name if word == "" and t.kind == Kind.Key
    return true if body
    return false unless starts
    return true if word == "export"
    return key?(after, "def") or key?(after, "export") if t.text == "pure"

    (t.text == "parallel" or t.text == "gpu") and key?(after, "for")
  end

  def _code(row: Row) -> String
    @pieces.slice(row.from, row.to).join("")
  end

  def _width(row: Row) -> Int
    lines = @_code(row).lines
    return 2 * row.indent if lines.empty?

    2 * row.indent + lines[-1].length
  end

  def finish -> String
    for i in 0...@rows.length
      # A function stands apart, with the comments above it.
      if @rows[i].first
        top = i
        while top > 0 and not @rows[top].blank and not code?(@rows[top - 1])
          top -= 1
        end
        @rows[top].blank = true
      end
      after = i > 0 and @rows[i - 1].last
      inside = i == 0 or @rows[i - 1].opens or @rows[i].closes
      @rows[i].blank = (@rows[i].blank or after) and not inside
    end
    @rows[0].blank = false unless @rows.empty?
    let out: String[] = []
    i = 0
    while i < @rows.length
      # Comments that were in a column stay in one.
      n = 0
      widest = 0
      let widths: Int[] = []
      while i + n < @rows.length and _beside?(@rows[i + n])
        row = @rows[i + n]
        break if row.column != @rows[i].column or n > 0 and row.blank

        widths.push(@_width(row))
        widest = [widest, widths[n]].max
        n += 1
      end
      for k in i...i + [n, 1].max
        row = @rows[k]
        out.push("\n") if row.blank
        out.push("  " * row.indent) if row.indent > 0
        for p in row.from...row.to
          out.push(@pieces[p])
        end
        out.push(" " * (widest - widths[k - i] + 2)) if k - i < n
        out.push(row.comment)
        out.push("\n")
      end
      i += [n, 1].max
    end
    out.join("")
  end
end

def code?(row: Row) -> Bool
  row.from < row.to
end

def _beside?(row: Row) -> Bool
  code?(row) and row.comment != ""
end

# The words that stand under the line that opened their block.
def _goes_back?(word: String) -> Bool
  case word
  when "end", "else", "elsif", "when", "catch", "finally" then true
  else false
  end
end

def closing?(t: Token) -> Bool
  t.kind == Kind.Op and (t.text == ")" or t.text == "]" or t.text == "}")
end

# Could this token be the end of a value?
def value?(t: Token) -> Bool
  case
  when t.kind == Kind.Op then closing?(t) or t.text == "?"
  when t.kind == Kind.Key then t.text == "true" or t.text == "false" or t.text == "nil"
  when t.kind == Kind.Line, t.kind == Kind.End then false
  else true
  end
end

# What can follow `Hash<Int, Int>` where a type is written.
def after_types?(t: Token) -> Bool
  return true if t.kind == Kind.Line or t.kind == Kind.End
  return false if t.kind != Kind.Op

  case t.text
  when ",", ")", "=", "[", "?", ".", ">", ">>", "->" then true
  else false
  end
end

# Where the comment of a line starts, or its end without one.
def hash_in(line: String) -> Int
  i = 0
  while i < line.bytesize and line.byte(i) != 35
    i += 1
  end
  i
end

# The comment of a line, or an empty text.
def comment_in(line: String) -> String
  at = hash_in(line)
  line.byteslice(at, line.bytesize - at).rstrip
end

# The program with its spaces in order. `nil` would be a bug: the result does not
# say the same thing.
def layout(src: String, tokens: Token[]) -> String?
  l = Layout.new(src, tokens, [], [], [], 0, false, false, false, nothing_before(), true)
  stop = 0
  starts = true
  for i in 0...tokens.length
    t = tokens[i]
    if t.kind == Kind.Line
      starts = true
      l.before = nothing_before()
    elsif t.kind == Kind.End
      l.gap(stop, src.bytesize, true)
    else
      l.gap(stop, t.start, false)
      starts = l.token(i, starts)
      stop = t.stop
    end
  end
  out = l.finish
  again = lexer(out, 0, out.bytesize, false, false)
  try
    lex(again)
  catch
    return nil
  end
  return out if _words(src, tokens) == _words(out, again.out) and _comments(src, tokens) == _comments(out, again.out)

  nil
end

def _words(src: String, tokens: Token[]) -> String[]
  let all: String[] = []
  for t in tokens
    if t.kind == Kind.Line
      all.push("\n")
    elsif op?(t, ">>")
      # `Hash<Int, Int[] >` in another type: the two `>` are one word once close.
      all.push(">")
      all.push(">")
    else
      all.push(src.byteslice(t.start, t.stop - t.start))
    end
  end
  all
end

def _comments(src: String, tokens: Token[]) -> String[]
  let all: String[] = []
  stop = 0
  for t in tokens
    next if t.kind == Kind.Line

    i = stop
    while i < t.start
      if src.byte(i) == 35
        last = line_end(src, i, t.start)
        all.push(src.byteslice(i, last - i).rstrip)
        i = last
      end
      i += 1
    end
    stop = t.stop
  end
  all
end
