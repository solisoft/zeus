# Text to tokens. New lines are tokens, except inside brackets and before a line
# that starts with `.method`.
import "./diag.zs"

enum Kind
  Whole
  Real
  Text
  Name
  Key
  Op
  Line
  End
end

struct Token
  kind: Kind
  start: Int
  stop: Int
  # A name, a keyword or an operator as it is written, a number without its `_`,
  # or what a text without `#{…}` holds.
  text: String
  # An integer, or the place of a text in the `parts` of its lexer. It is -1 for
  # a text without `#{…}`.
  value: Int
end

# A piece of a text: letters, or the tokens of a `#{…}`.
struct Part
  text: String
  code: Token[]?
end

# What a block inside brackets goes back to.
struct Outer
  depth: Int
  # It ends with `}`, or with an `end`.
  brace: Bool
  # The statements inside it that have their own `end`.
  open: Int
end

# How many levels a program can have, one inside another.
const DEEPEST = 5000
const OPEN_TEXT = "this string is never closed"

# What changes while a text is read is in `s`, which keeps it after an error.
const AT = 0
# The brackets around, in the current block.
const DEPTH = 1
# The indentation of the line where the first open bracket is.
const OPENED = 2

struct Lexer
  src: String
  stop: Int
  s: Int[]
  out: Token[]
  parts: Part[][]
  # The blocks inside brackets, where a new line counts again.
  outer: Outer[]
  diags: Diag[]
  keys: Hash<String, Bool>
  # It goes on after a mistake, and with `short` a text ends with its line.
  mends: Bool
  short: Bool
end

def keywords -> Hash<String, Bool>
  let keys: Hash<String, Bool> = {}
  words = "def end return if elsif else unless while for in break next let const struct arena import export extern " +
  "true false nil and or not do self enum match case when try catch finally rescue throw"
  for word in words.split(" ")
    keys[word] = true
  end
  keys
end

def lexer(src: String, start: Int, stop: Int, mends: Bool, short: Bool) -> Lexer
  Lexer.new(src, stop, [start, 0, 0], [], [], [], [], keywords(), mends, short)
end

# The same for another part of the text, in the room that the tokens of `l` had.
def lexer_again(l: Lexer, src: String, start: Int, stop: Int) -> Lexer
  l.out.clear
  l.parts.clear
  l.outer.clear
  l.diags.clear
  Lexer.new(src, stop, [start, 0, 0], l.out, l.parts, l.outer, l.diags, l.keys, l.mends, l.short)
end

# The tokens of a part of a text. Without `mends`, the first mistake throws.
def lex(l: Lexer)
  while l.s[AT] < l.stop
    start = l.s[AT]
    c = l.src.byte(start)
    if c == 32 or c == 9 or c == 13
      l.s[AT] = start + 1
    elsif c == 35
      l.s[AT] = line_end(l.src, start, l.stop)
    elsif c == 10
      _new_line(l, start)
    elsif name_start?(c) or c == 64 and name_start?(byte_at(l, start + 1))
      _word(l, start, c)
    elsif digit?(c)
      _number(l, start)
    elsif c == 34
      _text(l, start)
    else
      _operator(l, start, c)
    end
  end
  l.s[AT] = l.stop
  l.out.push(Token.new(Kind.Line, l.stop, l.stop, "", 0))
  l.out.push(Token.new(Kind.End, l.stop, l.stop, "", 0))
end

def too_deep(start: Int, stop: Int) -> Diag
  d = mistake("E0101", start, stop, "there are more than #{DEEPEST} levels here, one inside another")
  helped(d, "give a name to a part, or put it in a function")
end

# Does this word start something that has its own `end`? `before` is what comes
# before it on its line. An `if` after a value, or after `return`, is the
# condition of what it follows.
def opens?(word: String, before: Token) -> Bool
  case word
  when "while", "for", "arena", "do", "match", "case", "try" then true
  when "begin" then op?(before, "=>")
  when "if", "unless" then not _ends_a_value?(before)
  else false
  end
end

def _ends_a_value?(t: Token) -> Bool
  case
  when t.kind == Kind.Op then t.text == ")" or t.text == "]" or t.text == "}"
  when t.kind == Kind.Key
    case t.text
    when "true", "false", "nil", "self", "return", "break", "next", "end" then true
    else false
    end
  when t.kind == Kind.Line, t.kind == Kind.End then false
  else true
  end
end

def op?(t: Token, op: String) -> Bool
  t.kind == Kind.Op and t.text == op
end

def key?(t: Token, word: String) -> Bool
  t.kind == Kind.Key and t.text == word
end

def name?(t: Token, word: String) -> Bool
  t.kind == Kind.Name and t.text == word
end

def nothing_before -> Token
  Token.new(Kind.Line, 0, 0, "", 0)
end

# ---- letters ----------------------------------------------------------------

def digit?(c: Int) -> Bool
  c >= 48 and c <= 57
end

def upper?(c: Int) -> Bool
  c >= 65 and c <= 90
end

def name_start?(c: Int) -> Bool
  c >= 97 and c <= 122 or c == 95 or c >= 65 and c <= 90
end

def in_name?(c: Int) -> Bool
  name_start?(c) or digit?(c)
end

def capital?(name: String) -> Bool
  name.bytesize > 0 and upper?(name.byte(0))
end

# The value of a hexadecimal digit, or a large number.
def hex_digit(c: Int) -> Int
  return c - 48 if digit?(c)
  return c - 87 if c >= 97 and c <= 102
  return c - 55 if c >= 65 and c <= 70

  99
end

# How many bytes the character that starts with this one has.
def char_size(c: Int) -> Int
  return 1 if c < 0xc0
  return 2 if c < 0xe0
  return 3 if c < 0xf0

  4
end

# The byte at `i`, or 0 after the end.
def byte_at(l: Lexer, i: Int) -> Int
  return l.src.byte(i) if i < l.stop

  0
end

def line_end(src: String, from: Int, stop: Int) -> Int
  i = from
  while i < stop and src.byte(i) != 10
    i += 1
  end
  i
end

def line_start(src: String, at: Int) -> Int
  i = at
  while i > 0 and src.byte(i - 1) != 10
    i -= 1
  end
  i
end

struct Indent
  spaces: Int
  # The offset comes right after them.
  first: Bool
end

# How many spaces start the line of an offset.
def indent(src: String, at: Int) -> Indent
  start = line_start(src, at)
  i = start
  while i < src.bytesize and (src.byte(i) == 32 or src.byte(i) == 9)
    i += 1
  end
  Indent.new(i - start, i >= at)
end

# ---- mistakes ---------------------------------------------------------------

# Reports a mistake. What reads the rest does as if it was not there.
def _fail(l: Lexer, d: Diag)
  l.diags.push(d)
  throw STOP unless l.mends
end

# Before a new line: do the open brackets end here, though nothing closes them?
def _gives_up?(l: Lexer) -> Bool
  return false if not l.mends or l.s[DEPTH] == 0 and l.outer.empty?

  i = l.s[AT]
  while i < l.stop
    stop = line_end(l.src, i, l.stop)
    line = l.src.byteslice(i, stop - i)
    text = line.lstrip
    i = stop + 1
    next if text.trim.empty? or text.starts_with?("#")

    # `end` is for a `do` between the brackets.
    ends = text.starts_with?("end") and l.outer.any? { |o| not o.brace }
    c = text.byte(0)
    closes = ends or c == 41 or c == 93 or c == 125 or c == 46
    return line.bytesize - text.bytesize <= l.s[OPENED] and not closes
  end
  false
end

# ---- the kinds of tokens ----------------------------------------------------

def _push(l: Lexer, kind: Kind, start: Int, text: String, value: Int)
  l.out.push(Token.new(kind, start, l.s[AT], text, value))
end

def _after_op?(l: Lexer, op: String) -> Bool
  not l.out.empty? and op?(l.out[-1], op)
end

def _new_line(l: Lexer, start: Int)
  l.s[AT] = start + 1
  if _gives_up?(l)
    l.s[DEPTH] = 0
    l.outer.clear
  end
  return if l.s[DEPTH] > 0 or l.out.empty? or l.out[-1].kind == Kind.Line

  # Does the next line start with `.method`?
  i = start + 1
  c = byte_at(l, i)
  while c == 32 or c == 9 or c == 13 or c == 10
    i += 1
    c = byte_at(l, i)
  end
  return if c == 46 and name_start?(byte_at(l, i + 1)) and byte_at(l, i + 1) != 95

  _push(l, Kind.Line, start, "", 0)
end

def _word(l: Lexer, start: Int, c: Int)
  i = start + 1
  i += 1 if c == 64
  while in_name?(byte_at(l, i))
    i += 1
  end
  # `xs.any?`: a type starts with a capital, so `Int?` is not one name.
  i += 1 if byte_at(l, i) == 63 and byte_at(l, i + 1) != 63 and not upper?(c)
  l.s[AT] = i
  word = l.src.byteslice(start, i - start)
  if _after_op?(l, ".")
    _push(l, Kind.Name, start, word, 0)
    return
  end
  key = l.keys.has_key(word)
  # Only these words matter to what is between brackets.
  if (key or word == "begin") and (l.s[DEPTH] > 0 or not l.outer.empty?)
    _ends(l, word) unless _names_a_value?(l)
  end
  kind = Kind.Name
  kind = Kind.Key if key
  _push(l, kind, start, word, 0)
end

# `end: 5` gives a value to the field `end`.
def _names_a_value?(l: Lexer) -> Bool
  i = l.s[AT]
  while byte_at(l, i) == 32
    i += 1
  end
  byte_at(l, i) == 58
end

# Follows what ends with `end` inside brackets.
def _ends(l: Lexer, word: String)
  inside = l.s[DEPTH] == 0 and not l.outer.empty? and not l.outer[-1].brace
  before = nothing_before()
  before = l.out[-1] unless l.out.empty?
  if (l.s[DEPTH] > 0 or inside) and opens?(word, before)
    if l.s[DEPTH] > 0
      l.outer.push(Outer.new(l.s[DEPTH], false, 0))
      l.s[DEPTH] = 0
    else
      l.outer[l.outer.length - 1].open += 1
    end
  elsif word == "end" and inside
    if l.outer[-1].open > 0
      l.outer[l.outer.length - 1].open -= 1
    else
      l.s[DEPTH] = l.outer.pop.depth
    end
  end
end

# How many bytes the operator that starts with these three has, or 0.
def _operator_size(c: Int, d: Int, e: Int) -> Int
  case c
  when 60, 62  # < >
    return 1 if d != c and d != 61
    return 3 if d == c and e == 61

    2
  when 46  # .
    return 1 if d != 46
    return 3 if e == 46

    2
  when 63  # ?
    return 1 if d != 63
    return 3 if e == 61

    2
  when 61, 45  # = -
    return 2 if d == 61 or d == 62

    1
  when 38, 124  # & |
    return 2 if d == c or d == 61

    1
  when 33, 42, 43, 47, 37, 94  # ! * + / % ^
    return 2 if d == 61

    1
  when 40, 41, 91, 93, 123, 125, 44, 58 then 1
  else 0
  end
end

def _operator(l: Lexer, start: Int, c: Int)
  size = _operator_size(c, byte_at(l, start + 1), byte_at(l, start + 2))
  if size == 0
    stop = start + char_size(c)
    l.s[AT] = stop
    _fail(l, mistake("E0101", start, stop, "unexpected character `#{l.src.byteslice(start, stop - start)}`"))
    return
  end
  l.s[OPENED] = indent(l.src, start).spaces if l.mends and l.s[DEPTH] == 0 and l.outer.empty?
  case c
  when 123
    if _starts_block?(l, start)
      l.outer.push(Outer.new(l.s[DEPTH], true, 0))
      l.s[DEPTH] = 0
    else
      l.s[DEPTH] += 1
    end
  when 40, 91 then l.s[DEPTH] += 1
  when 41, 93, 125
    if l.s[DEPTH] > 0
      l.s[DEPTH] -= 1
    elsif c == 125 and not l.outer.empty? and l.outer[-1].brace
      l.s[DEPTH] = l.outer.pop.depth
    end
  end
  l.s[AT] = start + size
  _push(l, Kind.Op, start, l.src.byteslice(start, size), 0)
end

# Is this `{` the start of a block? No key starts with `|`, and no hash follows a
# call.
def _starts_block?(l: Lexer, at: Int) -> Bool
  return true if _after_op?(l, ")")

  i = at + 1
  c = byte_at(l, i)
  while c == 32 or c == 10 or c == 9 or c == 13 or c == 12
    i += 1
    c = byte_at(l, i)
  end
  c == 124
end

def _digits(l: Lexer, from: Int) -> Int
  i = from
  while digit?(byte_at(l, i)) or byte_at(l, i) == 95
    i += 1
  end
  i
end

def _plain(l: Lexer, start: Int, stop: Int) -> String
  text = l.src.byteslice(start, stop - start)
  return text unless text.includes?("_")

  text.replace("_", "")
end

def _number(l: Lexer, start: Int)
  d = byte_at(l, start + 1)
  if l.src.byte(start) == 48 and (d == 120 or d == 98)
    bits = 1
    bits = 4 if d == 120
    _bits(l, start, bits)
    return
  end
  i = _digits(l, start)
  real = false
  if byte_at(l, i) == 46 and digit?(byte_at(l, i + 1))
    real = true
    i = _digits(l, i + 1)
  end
  if byte_at(l, i) == 101 or byte_at(l, i) == 69
    sign = 0
    sign = 1 if byte_at(l, i + 1) == 43 or byte_at(l, i + 1) == 45
    if digit?(byte_at(l, i + 1 + sign))
      real = true
      i = _digits(l, i + 1 + sign)
    end
  end
  l.s[AT] = i
  text = _plain(l, start, i)
  if real
    _push(l, Kind.Real, start, text, 0)
    return
  end
  value = 0
  try
    value = int(text)
  catch
    _fail(l, mistake("E0101", start, i, "this number does not fit in an Int (64 bits)"))
  end
  _push(l, Kind.Whole, start, text, value)
end

# `0xff` and `0b101` are bit patterns: 0xffffffffffffffff is -1, as the 64 bits
# say. Each digit has so many bits.
def _bits(l: Lexer, start: Int, bits: Int)
  i = start + 2
  while in_name?(byte_at(l, i))
    i += 1
  end
  l.s[AT] = i
  text = _plain(l, start + 2, i)
  value = 0
  used = 0
  good = text.bytesize > 0
  for k in 0...text.bytesize
    digit = hex_digit(text.byte(k))
    good = false if digit >= 1 << bits
    used += 1 if used > 0 or digit > 0
    value = value << bits | digit & 15
  end
  if not good or used * bits > 64
    value = 0
    _fail(l, mistake("E0101", start, i, "this is not a 64-bit integer literal"))
  end
  _push(l, Kind.Whole, start, text, value)
end

# ---- texts ------------------------------------------------------------------

def _text(l: Lexer, start: Int)
  # Most texts are in the source as they are.
  i = start + 1
  while i < l.stop
    c = l.src.byte(i)
    break if c == 34 or c == 92 or c == 35 and byte_at(l, i + 1) == 123 or c == 10 and l.short

    i += 1
  end
  if i < l.stop and l.src.byte(i) == 34
    l.s[AT] = i + 1
    _push(l, Kind.Text, start, l.src.byteslice(start + 1, i - start - 1), -1)
    return
  end
  l.s[AT] = i
  _long_text(l, start)
end

# A text with something special in it. The lexer is at the first such place.
def _long_text(l: Lexer, start: Int)
  let parts: Part[] = []
  # The letters of this part: pieces of the source, and what an escape stands for.
  let lit: String[] = [l.src.byteslice(start + 1, l.s[AT] - start - 1)]
  open = mistake("E0101", start, start + 1, OPEN_TEXT)
  while true
    i = l.s[AT]
    c = byte_at(l, i)
    if i >= l.stop or l.short and c == 10
      # There is no quote to go past.
      l.s[AT] = i - 1
      _fail(l, open)
      break
    end
    break if c == 34

    if c == 92
      _escape(l, lit)
    elsif c == 35 and byte_at(l, i + 1) == 123
      from = i + 2
      to = _code_end(l, from, DEEPEST)
      if to < 0
        open = too_deep(start, start + 1) if to == TOO_DEEP
        _fail(l, open)
        l.s[AT] = line_end(l.src, from, l.stop) - 1
        break
      end
      letters = lit.join("")
      parts.push(Part.new(letters, nil)) unless letters.empty?
      lit = []
      let code: Token[] = []
      lex(Lexer.new(l.src, to, [from, 1, 0], code, l.parts, [], l.diags, l.keys, l.mends, l.short))
      parts.push(Part.new("", code))
      l.s[AT] = to + 1
    else
      stop = i + 1
      while stop < l.stop
        c = l.src.byte(stop)
        break if c == 34 or c == 92 or c == 35 or c == 10

        stop += 1
      end
      lit.push(l.src.byteslice(i, stop - i))
      l.s[AT] = stop
    end
  end
  l.s[AT] += 1
  letters = lit.join("")
  if parts.empty?
    _push(l, Kind.Text, start, letters, -1)
    return
  end
  parts.push(Part.new(letters, nil)) unless letters.empty?
  l.parts.push(parts)
  _push(l, Kind.Text, start, "", l.parts.length - 1)
end

def _escape(l: Lexer, lit: String[])
  i = l.s[AT] + 1
  l.s[AT] = i + 1
  case byte_at(l, i)
  when 110 then lit.push("\n")
  when 116 then lit.push("\t")
  when 114 then lit.push("\r")
  when 48 then lit.push("\0")
  when 34 then lit.push("\"")
  when 92 then lit.push("\\")
  when 35 then lit.push("#")
  when 117 then _character(l, i, lit)
  else
    l.s[AT] = i
    d = mistake("E0101", i - 1, i, "unknown escape in a string")
    _fail(l, helped(d, "the escapes are \\n \\t \\r \\0 \\\" \\\\ \\\# \\u{e9}"))
  end
end

# The character of `\u{e9}`, from its `u`.
def _character(l: Lexer, at: Int, lit: String[])
  i = at + 2
  n = 0
  if byte_at(l, at + 1) == 123
    while hex_digit(byte_at(l, i)) < 16
      # A larger one is no character, and stays so.
      n = [n * 16 + hex_digit(byte_at(l, i)), 0x110000].min
      i += 1
    end
  end
  hex = i > at + 2 and byte_at(l, i) == 125
  stop = at + 1
  stop = i + 1 if hex
  l.s[AT] = stop
  if not hex or n > 0x10ffff or n >= 0xd800 and n <= 0xdfff
    d = mistake("E0101", at - 1, stop, "this is not a character")
    _fail(l, helped(d, "write its number in hexadecimal: \\u{e9} is é"))
    lit.push(" ")
    return
  end
  lit.push(n.chr)
end

# Why a text has no end.
const ENDLESS = -1
const TOO_DEEP = -2

# The offset of the `}` that closes an interpolation, past the texts inside it,
# which can have so many `levels`.
def _code_end(l: Lexer, from: Int, levels: Int) -> Int
  i = from
  depth = 0
  while i < l.stop
    c = l.src.byte(i)
    if c == 125
      return i if depth == 0

      depth -= 1
    elsif c == 123
      depth += 1
    elsif c == 10 and l.short
      return ENDLESS
    elsif c == 34
      i = _text_end(l, i + 1, levels)
      return i if i < 0
    end
    i += 1
  end
  ENDLESS
end

# The offset of the quote that closes a text, which can have others in its
# `#{…}`.
def _text_end(l: Lexer, from: Int, levels: Int) -> Int
  i = from
  while i < l.stop
    c = l.src.byte(i)
    return i if c == 34

    if c == 92
      i += 1
    elsif c == 35 and byte_at(l, i + 1) == 123
      return TOO_DEEP if levels == 0

      i = _code_end(l, i + 2, levels - 1)
      return i if i < 0
    end
    i += 1
  end
  ENDLESS
end

# ---- types between `<` and `>` ----------------------------------------------

# Do the tokens from `from` start with types between `<` and `>`, and not with a
# comparison? What comes after them tells: see `after`.
def angles?(t: Token[], from: Int, after: Fn(Token) -> Bool) -> Bool
  open = 0
  for i in from...t.length
    one = t[i]
    if op?(one, "<")
      open += 1
    elsif op?(one, ">")
      open -= 1
    elsif op?(one, ">>")
      open -= 2
    elsif open <= 0 or one.kind != Kind.Name and not _in_type?(one)
      return false
    end
    return open == 0 and i + 1 < t.length and after(t[i + 1]) if open <= 0
  end
  false
end

def _in_type?(t: Token) -> Bool
  t.kind == Kind.Op and (t.text == "," or t.text == "[" or t.text == "]" or t.text == "?")
end
