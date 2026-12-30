# From a text to the pieces that the model knows, and back. A piece is a word, a
# part of one, or a few signs. The file of the model has 150,000 of them, and in
# which order two of them become one.
import "gguf.zs"

struct Words
  # The bytes of each piece.
  pieces: String[]
  # Those that are not text, such as the end of an answer.
  special: Hash<String, Int>
  # The piece of each byte.
  bytes: Int[]
  # For two pieces side by side, when they join, and the piece that they become.
  joins: Hash<Int, Int>

  # The pieces of a text. What looks special in it is text like the rest.
  def of(text: String) -> Int[]
    let out: Int[] = []
    letters = _letters(text)
    at = 0
    while at < letters.length - 1
      last = _end_of_word(letters, at)
      @_join(text, letters[at].place, letters[last].place, out)
      at = last
    end
    out
  end

  # The pieces of one word: its bytes, joined two by two, the pair that comes
  # first in the list before the others.
  def _join(text: String, from: Int, to: Int, out: Int[])
    parts = Array.new(to - from, 0)
    for i in from...to
      parts[i - from] = @bytes[text.byte(i)]
    end
    count = parts.length
    while count > 1
      best = -1
      at = 0
      for i in 0...count - 1
        join = @joins.get(_pair(parts[i], parts[i + 1])) ?? -1
        if join >= 0 and (best < 0 or join < best)
          best = join
          at = i
        end
      end
      break if best < 0

      parts[at] = best & 0xffffff
      count -= 1
      for i in at + 1...count
        parts[i] = parts[i + 1]
      end
    end
    for i in 0...count
      out.push(parts[i])
    end
  end

  def piece(name: String) -> Int
    found = @special.get(name)
    throw "the model has no piece `#{name}`" if found.nil?

    found
  end
end

def _pair(a: Int, b: Int) -> Int
  a << 24 | b
end

# The file writes each byte as a letter that shows: this gives the byte back.
def _byte_of(letter: Int) -> Int
  return letter if letter.between?(33, 126) or letter.between?(161, 172) or letter.between?(174, 255)

  # The others, in their order, are the letters from 256 on.
  n = letter - 256
  return n if n < 33
  return n + 94 if n < 67

  173
end

def _plain(piece: String) -> String
  let out: Byte[] = []
  for c in piece
    out.push(_byte_of(c.ord).to_byte)
  end
  out.to_s
end

def words_of(model: Gguf) -> Words
  names = model.lists["tokenizer.ggml.tokens"]
  kinds = model.rows["tokenizer.ggml.token_type"]
  let pieces: String[] = []
  let number: Hash<String, Int> = {}
  let special: Hash<String, Int> = {}
  for i in 0...names.length
    if kinds[i] == 1
      pieces.push(_plain(names[i]))
      number[names[i]] = i
    else
      pieces.push(names[i])
      special[names[i]] = i
    end
  end
  bytes = Array.new(256, 0)
  for i in 0...names.length
    bytes[pieces[i].byte(0)] = i if pieces[i].bytesize == 1
  end
  let joins: Hash<Int, Int> = {}
  order = 0
  for line in model.lists["tokenizer.ggml.merges"]
    two = line.split(" ")
    joins[_pair(number[two[0]], number[two[1]])] = order << 24 | number[two[0] + two[1]]
    order += 1
  end
  Words.new(pieces: pieces, special: special, bytes: bytes, joins: joins)
end

# What a letter is, for the rules that cut a text into words.
enum Kind
  Letter
  Digit
  Space
  Line
  Sign
end

struct Letter
  code: Int
  kind: Kind
  # Where it is in the text, in bytes.
  place: Int
end

def _letters(text: String) -> Letter[]
  let out: Letter[] = []
  place = 0
  for c in text
    code = c.ord
    out.push(Letter.new(code: code, kind: _kind(code), place: place))
    place += c.bytesize
  end
  out.push(Letter.new(code: 0, kind: Kind.Line, place: place))
  out
end

def _kind(c: Int) -> Kind
  return Kind.Line if c == 10 or c == 13
  return Kind.Space if c == 32 or c.between?(9, 12) or c == 0x85 or c == 0xa0 or c == 0x3000
  return Kind.Space if c.between?(0x2000, 0x200a) or c == 0x2028 or c == 0x2029 or c == 0x202f
  return Kind.Digit if c.between?(48, 57)
  return Kind.Letter if c.between?(65, 90) or c.between?(97, 122)
  return Kind.Sign if c < 0xaa
  return Kind.Digit if c.between?(0xb2, 0xb3) or c == 0xb9 or c.between?(0xbc, 0xbe)
  return Kind.Letter if c == 0xaa or c == 0xb5 or c == 0xba
  return Kind.Sign if c < 0xc0 or c == 0xd7 or c == 0xf7
  # The signs and the pictures; what is left is nearly always a letter.
  return Kind.Sign if c.between?(0x2010, 0x2bff) or c.between?(0x3001, 0x3004) or c.between?(0x3008, 0x3020)
  return Kind.Sign if c.between?(0xfe00, 0xfe6f) or c.between?(0xff01, 0xff0f) or c.between?(0xff1a, 0xff20)
  return Kind.Sign if c.between?(0x1f000, 0x1faff)

  Kind.Letter
end

# Where the word that starts at `at` ends. The last of `letters` is after the text.
def _end_of_word(letters: Letter[], at: Int) -> Int
  last = letters.length - 1
  first = letters[at]
  # 's, 't, 'm, 'd, 're, 've, 'll
  if first.code == 39 and at + 1 < last
    a = letters[at + 1].code | 32
    return at + 2 if a == 115 or a == 116 or a == 109 or a == 100

    b = letters[at + 2].code | 32
    return at + 3 if a == 114 and b == 101 or a == 118 and b == 101 or a == 108 and b == 108
  end

  # Letters, with what comes just before them.
  start = at
  start += 1 if first.kind == Kind.Space or first.kind == Kind.Sign
  if start < last and letters[start].kind == Kind.Letter
    return _after(letters, start, Kind.Letter)
  end
  return at + 1 if first.kind == Kind.Digit

  # Signs, with a space before them and the ends of lines after.
  start = at
  start += 1 if first.code == 32
  if start < last and letters[start].kind == Kind.Sign
    return _after(letters, _after(letters, start, Kind.Sign), Kind.Line)
  end

  # Spaces: up to the last end of a line, or all but the one before a word.
  to = at
  line = at
  while to < last and (letters[to].kind == Kind.Space or letters[to].kind == Kind.Line)
    to += 1
    line = to if letters[to - 1].kind == Kind.Line
  end
  return line if line > at
  return to - 1 if to < last and to - at > 1

  to
end

def _after(letters: Letter[], from: Int, kind: Kind) -> Int
  at = from
  while at < letters.length - 1 and letters[at].kind == kind
    at += 1
  end
  at
end
