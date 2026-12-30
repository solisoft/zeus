# Reads and writes JSON texts. `check/json.rs` calls these functions, and writes
# itself what depends on the fields of a type.
#
# Only the files of the compiler can write `JSON.` before one of them, or before
#
#   read, fields, key     the value that a type needs, a struct, a key of a hash
#   write, write_fields,  the same, to write
#   write_key
#   plain(t, p)           how many of the 16 bytes from `p` are not one of `"`, `\`
#                         and those under 32
#   append(w, t)          adds the bytes of a text
#   as_text(w)            what is written, as a text
#   fail(message, at)     an error at a place of the program
#
# `t` is the whole text, and `r` says what is read of it:
#
#   r[0]   where it goes on
#   r[1]   how many arrays and objects are open
#   r[2]   1 when nothing was read yet in the last one
#   r[3]   where the last key of a hash starts
#   r[4]   the place in the program that asks for the value
#
# `w` is what is written so far. Each value of a list has a `,` after it, and
# `close` takes the last one away.

def reader(at: Int) -> Int[]
  [0, 0, 0, 0, at]
end

# ---- the text ---------------------------------------------------------------

# The next byte that is not a space, or -1.
def peek(t: String, r: Int[]) -> Int
  p = r[0]
  # There is often none, or one.
  if p < t.bytesize
    c = t.byte(p)
    return c if c > 32

    if c == 32 and p + 1 < t.bytesize
      c = t.byte(p + 1)
      if c > 32
        r[0] = p + 1
        return c
      end
    end
  end
  JSON.after_spaces(t, r)
end

def after_spaces(t: String, r: Int[]) -> Int
  p = r[0]
  while p < t.bytesize
    c = t.byte(p)
    if c > 32 or c != 32 and c != 10 and c != 13 and c != 9
      r[0] = p
      return c
    end
    p += 1
  end
  r[0] = p
  -1
end

# The first byte from `from` that cannot be as it is between quotes.
def plain_end(t: String, from: Int) -> Int
  p = from
  while p + 16 <= t.bytesize
    n = JSON.plain(t, p)
    p += n
    return p if n < 16
  end
  while p < t.bytesize
    c = t.byte(p)
    break if c == 34 or c == 92 or c < 32

    p += 1
  end
  p
end

# The number that 4 digits make, after `\u`.
def hex_at(t: String, r: Int[], from: Int) -> Int
  v = 0
  for p in from...from + 4
    c = 0
    c = t.byte(p) | 32 if p < t.bytesize
    d = 16
    d = c - 48 if c >= 48 and c <= 57 and t.byte(p) >= 48
    d = c - 87 if c >= 97 and c <= 102
    JSON.fail_form(t, r, from - 2, "`\\u` needs 4 digits, from 0 to f") if d == 16
    v = v * 16 + d
  end
  v
end

# The character that the `\` at `p` writes. One past ffff is made of two halves.
def escaped(t: String, r: Int[], p: Int) -> Int
  c = 0
  c = t.byte(p + 1) if p + 1 < t.bytesize
  if c == 117
    v = JSON.hex_at(t, r, p + 2)
    return v if v < 0xd800 or v > 0xdfff

    if v < 0xdc00 and p + 7 < t.bytesize and t.byte(p + 6) == 92 and t.byte(p + 7) == 117
      low = JSON.hex_at(t, r, p + 8)
      return 0x10000 + (v - 0xd800) * 1024 + low - 0xdc00 if low >= 0xdc00 and low <= 0xdfff
    end
    JSON.fail_form(t, r, p, "this is half of a character, without the other half")
  end
  return c if c == 34 or c == 92 or c == 47
  return 10 if c == 110
  return 9 if c == 116
  return 13 if c == 114
  return 8 if c == 98
  return 12 if c == 102

  JSON.fail_form(t, r, p, "there is no such escape")
  0
end

# What comes after the `\` at `p`, which writes the character `c`.
def after_escape(t: String, p: Int, c: Int) -> Int
  return p + 2 if t.byte(p + 1) != 117
  return p + 12 if c > 0xffff

  p + 6
end

# The quote that ends the text whose first byte is `from`.
def text_end(t: String, r: Int[], from: Int) -> Int
  p = from
  while true
    p = JSON.plain_end(t, p)
    JSON.fail_form(t, r, from - 1, "this text has no end") if p >= t.bytesize
    c = t.byte(p)
    return p if c == 34

    if c != 92
      JSON.fail_form(
        t,
        r,
        p,
        "a text cannot have this character as it is: a new line is written `\\n`, and a tab `\\t`",
      )
    end
    p = JSON.after_escape(t, p, JSON.escaped(t, r, p))
  end
end

# What is between two places, without its escapes.
def decoded(t: String, r: Int[], from: Int, to: Int) -> String
  let out: Byte[] = []
  p = from
  while p < to
    if t.byte(p) == 92
      c = JSON.escaped(t, r, p)
      p = JSON.after_escape(t, p, c)
      if c < 128
        out.push(c.to_byte)
      else
        JSON.append(out, c.chr)
      end
    else
      end_of = JSON.plain_end(t, p)
      JSON.append(out, t.byteslice(p, end_of - p))
      p = end_of
    end
  end
  JSON.as_text(out)
end

# The text whose first byte is the next one. It is a part of `t`, unless
# something in it is written another way.
def text_here(t: String, r: Int[]) -> String
  from = r[0]
  p = JSON.plain_end(t, from)
  if p < t.bytesize and t.byte(p) == 34
    r[0] = p + 1
    return t.byteslice(from, p - from)
  end
  p = JSON.text_end(t, r, from)
  r[0] = p + 1
  JSON.decoded(t, r, from, p)
end

# Where a number ends.
def number_end(t: String, r: Int[], from: Int) -> Int
  p = from
  p += 1 if t.byte(p) == 45
  start = p
  p = JSON.digits_end(t, p)
  good = p > start and (p == start + 1 or t.byte(start) != 48)
  if p < t.bytesize and t.byte(p) == 46
    start = p + 1
    p = JSON.digits_end(t, start)
    good = good and p > start
  end
  if p < t.bytesize and t.byte(p) | 32 == 101
    start = p + 1
    start += 1 if start < t.bytesize and (t.byte(start) == 43 or t.byte(start) == 45)
    p = JSON.digits_end(t, start)
    good = good and p > start
  end
  JSON.fail_form(t, r, from, "this is not how JSON writes a number") unless good
  p
end

def digits_end(t: String, from: Int) -> Int
  p = from
  while p < t.bytesize
    c = t.byte(p)
    break if c < 48 or c > 57

    p += 1
  end
  p
end

def word(t: String, r: Int[], w: String)
  JSON.fail_form(t, r, r[0], "a value is needed here") if t.byteslice(r[0], w.bytesize) != w
  r[0] += w.bytesize
end

# A level takes some of the stack, and there is little of it in a browser.
def enter(t: String, r: Int[])
  r[1] += 1
  JSON.fail_form(t, r, r[0], "there are more than 200 levels, one inside another") if r[1] > 200
  r[0] += 1
  r[2] = 1
end

# Is there one more value in what `close` ends?
def another(t: String, r: Int[], close: Int) -> Bool
  c = JSON.peek(t, r)
  first = r[2] == 1
  r[2] = 0
  if c == close
    r[0] += 1
    r[1] -= 1
    return false
  end
  return true if first

  JSON.no_comma(t, r, close) if c != 44
  r[0] += 1
  true
end

def no_comma(t: String, r: Int[], close: Int)
  JSON.fail_form(t, r, r[0], "`,` or `#{close.chr}` is needed here")
end

# Goes to the first byte of a key.
def to_key(t: String, r: Int[])
  JSON.fail_form(t, r, r[0], "a key between quotes is needed here") if JSON.peek(t, r) != 34
  r[0] += 1
end

def colon(t: String, r: Int[])
  JSON.fail_form(t, r, r[0], "`:` is needed here") if JSON.peek(t, r) != 58
  r[0] += 1
end

# Goes after a value that nobody wants. It has to be right all the same.
def skip(t: String, r: Int[])
  c = JSON.peek(t, r)
  if c == 34
    r[0] = JSON.text_end(t, r, r[0] + 1) + 1
  elsif c == 45 or c >= 48 and c <= 57
    r[0] = JSON.number_end(t, r, r[0])
  elsif c == 123
    JSON.enter(t, r)
    while JSON.another(t, r, 125)
      JSON.to_key(t, r)
      r[0] = JSON.text_end(t, r, r[0]) + 1
      JSON.colon(t, r)
      JSON.skip(t, r)
    end
  elsif c == 91
    JSON.enter(t, r)
    while JSON.another(t, r, 93)
      JSON.skip(t, r)
    end
  elsif c == 116
    JSON.word(t, r, "true")
  elsif c == 102
    JSON.word(t, r, "false")
  else
    JSON.word(t, r, "null")
  end
end

def at_end(t: String, r: Int[])
  JSON.fail_form(t, r, r[0], "the value has ended, and this comes after it") if JSON.peek(t, r) != -1
end

# ---- what is wrong ----------------------------------------------------------

# The text is not JSON, from `p` on.
def fail_form(t: String, r: Int[], p: Int, what: String)
  line = 1
  start = 0
  for i in 0...p
    if t.byte(i) == 10
      line += 1
      start = i + 1
    end
  end
  column = t.byteslice(start, p - start).length + 1
  JSON.fail("JSON, line #{line}, column #{column}: #{what}", r[4])
end

def start_of(s: String) -> String
  return s if s.length <= 40

  s.substring(0, 40) + "…"
end

def is_name(s: String) -> Bool
  for i in 0...s.bytesize
    c = s.byte(i)
    letter = c | 32 >= 97 and c | 32 <= 122 or c == 95 or c > 127
    return false unless letter or i > 0 and c >= 48 and c <= 57
  end
  not s.empty?
end

# The way from the whole value to what starts at `to`, as `users[3].age`, or
# `whole` when it is that one. All that comes before is right. `up` leaves out
# that many of the last steps.
def way(t: String, to: Int, up: Int, whole: String) -> String
  # Where the key of each step starts, or -1 in an array, and its index there.
  let keys: Int[] = []
  let indexes: Int[] = []
  key_next = false
  p = 0
  while p < to
    c = t.byte(p)
    if c == 34
      p += 1
      keys[keys.length - 1] = p if key_next
      key_next = false
      while t.byte(p) != 34
        p += 1 if t.byte(p) == 92
        p += 1
      end
    elsif c == 123 or c == 91
      key_next = c == 123
      keys.push(-1)
      keys[keys.length - 1] = p if key_next
      indexes.push(0)
    elsif c == 125 or c == 93
      key_next = false
      keys.pop
      indexes.pop
    elsif c == 44
      key_next = keys[keys.length - 1] >= 0
      indexes[indexes.length - 1] += 1
    end
    p += 1
  end
  out = ""
  for i in 0...keys.length - up
    return out + "…" if out.bytesize > 200

    if keys[i] < 0
      out = "#{out}[#{indexes[i]}]"
      next
    end
    p = keys[i]
    while t.byte(p) != 34
      p += 1 if t.byte(p) == 92
      p += 1
    end
    key = t.byteslice(keys[i], p - keys[i])
    if not JSON.is_name(key)
      out = "#{out}[\"#{JSON.start_of(key)}\"]"
    elsif i > 0
      out = "#{out}.#{JSON.start_of(key)}"
    else
      out = JSON.start_of(key)
    end
  end
  return whole if out.empty?

  out
end

# The next value is not the one that is wanted.
def wrong(t: String, r: Int[], why: String)
  c = JSON.peek(t, r)
  from = r[0]
  is = "an object"
  is = "an array" if c == 91
  if c != 123 and c != 91
    JSON.skip(t, r)
    is = JSON.start_of(t.byteslice(from, r[0] - from))
  end
  JSON.fail("JSON: #{JSON.way(t, from, 0, "the value")} is #{is}, #{why}", r[4])
end

# So is the key whose first byte is `from`.
def wrong_key(t: String, r: Int[], from: Int, why: String)
  key = JSON.start_of(t.byteslice(from, JSON.text_end(t, r, from) - from))
  JSON.fail("JSON: #{JSON.way(t, from - 1, 1, "the object")} has the key \"#{key}\", #{why}", r[4])
end

# The object that has just ended has not the field whose name is at `at`.
def missing(t: String, r: Int[], names: String, at: Int)
  name = JSON.start_of(names.byteslice(at, JSON.after_name(names, at) - at - 1))
  JSON.fail("JSON: #{JSON.way(t, r[0] - 1, 1, "the object")} has no \"#{name}\"", r[4])
end

# ---- the values -------------------------------------------------------------

def is_null(t: String, r: Int[]) -> Bool
  return false if JSON.peek(t, r) != 110

  JSON.word(t, r, "null")
  true
end

def read_bool(t: String, r: Int[]) -> Bool
  c = JSON.peek(t, r)
  if c == 116
    JSON.word(t, r, "true")
    return true
  end
  JSON.wrong(t, r, "and a Bool is needed") if c != 102
  JSON.word(t, r, "false")
  false
end

def read_text(t: String, r: Int[]) -> String
  JSON.wrong(t, r, "and a String is needed") if JSON.peek(t, r) != 34
  r[0] += 1
  JSON.text_here(t, r)
end

# The number that is written between two places, or nil when it does not fit.
def as_int(t: String, from: Int, to: Int) -> Int?
  start = from
  minus = from < to and t.byte(from) == 45
  start += 1 if minus
  return nil if start == to or JSON.digits_end(t, start) < to

  while start < to - 1 and t.byte(start) == 48
    start += 1
  end
  return nil if to - start > 19

  most = "9223372036854775807"
  most = "9223372036854775808" if minus
  return nil if to - start == 19 and t.byteslice(start, 19) > most

  int(t.byteslice(from, to - from))
end

# The next number, if it is whole and fits. It goes after it then.
def whole_number(t: String, r: Int[]) -> Int?
  from = r[0]
  p = from
  minus = t.byte(p) == 45
  p += 1 if minus
  start = p
  v = 0
  while p < t.bytesize
    d = t.byte(p) - 48
    break if d < 0 or d > 9

    v = v * 10 + d if p < start + 18
    p += 1
  end
  more = p < t.bytesize and (t.byte(p) == 46 or t.byte(p) | 32 == 101)
  if more or p == start or p > start + 18 or p > start + 1 and t.byte(start) == 48
    to = JSON.number_end(t, r, from)
    return nil if more

    n = JSON.as_int(t, from, to)
    r[0] = to if n != nil
    return n
  end
  r[0] = p
  v = -v if minus
  v
end

def read_int(t: String, r: Int[], low: Int, high: Int) -> Int
  c = JSON.peek(t, r)
  JSON.wrong(t, r, "and an Int is needed") unless c == 45 or c >= 48 and c <= 57
  from = r[0]
  v = JSON.whole_number(t, r)
  if v == nil
    if JSON.as_int(t, from, JSON.number_end(t, r, from)) == nil and JSON.is_whole(t, r, from)
      JSON.wrong(t, r, "which does not fit in an Int")
    end
    JSON.wrong(t, r, "and an Int is needed: it has no point and no exponent")
    return 0
  end
  if v < low or v > high
    r[0] = from
    name = "an Int32"
    name = "an Int16" if high == 32767
    name = "an Int8" if high == 127
    name = "a Byte" if high == 255
    JSON.wrong(t, r, "which does not fit in " + name)
  end
  v
end

def is_whole(t: String, r: Int[], from: Int) -> Bool
  for p in from...JSON.number_end(t, r, from)
    return false if t.byte(p) == 46 or t.byte(p) | 32 == 101
  end
  true
end

def read_float(t: String, r: Int[]) -> Float
  c = JSON.peek(t, r)
  JSON.wrong(t, r, "and a Float is needed") unless c == 45 or c >= 48 and c <= 57
  from = r[0]
  p = from
  p += 1 if c == 45
  start = p
  v = 0
  while p < t.bytesize
    d = t.byte(p) - 48
    break if d < 0 or d > 9

    v = v * 10 + d if p < start + 18
    p += 1
  end
  point = p
  ten = 1.0
  if p < t.bytesize and t.byte(p) == 46
    p += 1
    while p < t.bytesize
      d = t.byte(p) - 48
      break if d < 0 or d > 9

      if p < start + 18
        v = v * 10 + d
        ten *= 10.0
      end
      p += 1
    end
  end
  good = point > start and p != point + 1 and (point == start + 1 or t.byte(start) != 48)
  if not good or p < t.bytesize and t.byte(p) | 32 == 101
    p = JSON.number_end(t, r, from)
    good = false
  end
  r[0] = p
  # The division of two numbers that a `Float` holds gives the nearest one.
  return float(t.byteslice(from, p - from)) unless good and p < start + 18 and v < 0x20000000000000

  x = v.to_f / ten
  return -x if c == 45

  x
end

def open_list(t: String, r: Int[])
  JSON.wrong(t, r, "and an array is needed") if JSON.peek(t, r) != 91
  JSON.enter(t, r)
end

def open_map(t: String, r: Int[])
  JSON.wrong(t, r, "and an object is needed") if JSON.peek(t, r) != 123
  JSON.enter(t, r)
end

def read_items<T>(t: String, r: Int[]) -> T[]
  let all: T[] = []
  JSON.open_list(t, r)
  while JSON.another(t, r, 93)
    all.push(JSON.read(t, r))
  end
  all
end

def read_pairs<K, V>(t: String, r: Int[]) -> Hash<K, V>
  let all: Hash<K, V> = {}
  JSON.open_map(t, r)
  while JSON.another(t, r, 125)
    JSON.to_key(t, r)
    r[3] = r[0]
    name = JSON.text_here(t, r)
    JSON.colon(t, r)
    let key: K = JSON.key(t, r, name)
    all[key] = JSON.read(t, r)
  end
  all
end

# The number that a key is.
def key_number(t: String, r: Int[], name: String) -> Int
  n = JSON.as_int(name, 0, name.bytesize)
  return n if n != nil

  JSON.wrong_key(t, r, r[3], "and an Int is needed")
  0
end

def read_whole<T>(t: String, r: Int[]) -> T
  JSON.fields(t, r)
end

# ---- the names of fields and of variants --------------------------------------
#
# A struct first looks for its fields in their order. What is left goes through
# `other_key`, which takes all the names: one after the other, each with a quote
# after it, so that one comparison also sees where a key ends. Where a name starts
# there stands for it.

# Goes to the first byte of the next key. Is there one?
def next_key(t: String, r: Int[]) -> Bool
  return false unless JSON.another(t, r, 125)

  JSON.to_key(t, r)
  true
end

# Goes after a key of `count` bytes with its quote, and after its `:`.
def after_key(t: String, r: Int[], count: Int)
  r[0] += count
  JSON.colon(t, r)
end

def after_name(names: String, at: Int) -> Int
  p = at
  while names.byte(p) != 34
    p += 1
  end
  p + 1
end

# Which key it is, or `names.bytesize` when it is not one of them. `last` is the
# one before.
def other_key(t: String, r: Int[], names: String, last: Int) -> Int
  p = r[0]
  at = 0
  at = JSON.after_name(names, last) if last >= 0 and last < names.bytesize
  left = names.bytesize
  while left > 0
    at = 0 if at >= names.bytesize
    from = at
    q = p
    while q < t.bytesize and at < names.bytesize and t.byte(q) == names.byte(at)
      if names.byte(at) == 34
        r[0] = q + 1
        JSON.colon(t, r)
        return from
      end
      q += 1
      at += 1
    end
    at = JSON.after_name(names, at)
    left -= at - from
  end
  to = JSON.text_end(t, r, p)
  r[0] = to + 1
  JSON.colon(t, r)
  JSON.name_place(names, JSON.decoded(t, r, p, to), false)
end

# Where a name is, or `names.bytesize`. One that is not `alone` has a `{` before.
def name_place(names: String, name: String, alone: Bool) -> Int
  at = 0
  while at < names.bytesize
    to = JSON.after_name(names, at)
    from = at
    from += 1 if alone and names.byte(at) == 123
    return at if names.byteslice(from, to - 1 - from) == name

    at = to
  end
  at
end

# The variant of an enum: `at` for `{"Circle": …`, whose value comes next, and
# -1 - `at` for `"Empty"`. The names of those with values start with a `{`.
def read_variant(t: String, r: Int[], names: String) -> Int
  c = JSON.peek(t, r)
  from = r[0]
  if c == 123
    JSON.enter(t, r)
    if not JSON.another(t, r, 125)
      r[0] = from
      JSON.wrong(t, r, "and the name of a variant is needed in it")
    end
    JSON.to_key(t, r)
  else
    JSON.wrong(t, r, "and the name of a variant is needed") if c != 34
    r[0] += 1
  end
  start = r[0]
  at = JSON.name_place(names, JSON.text_here(t, r), true)
  if c == 123
    JSON.wrong_key(t, r, start, "and no variant has this name") if at == names.bytesize
    JSON.colon(t, r)
    return at
  end
  if at == names.bytesize
    r[0] = from
    JSON.wrong(t, r, "and no variant has this name")
  end
  if names.byte(at) == 123
    r[0] = from
    JSON.wrong(t, r, "and this variant has values: they go in an object, as in `{\"Name\": {…}}`")
  end
  -1 - at
end

def variant_end(t: String, r: Int[])
  JSON.fail_form(t, r, r[0], "`}` is needed here: a value has one variant") if JSON.peek(t, r) != 125
  r[0] += 1
  r[1] -= 1
end

# ---- writing ----------------------------------------------------------------

def writer -> Byte[]
  []
end

def close(w: Byte[], with: String)
  w.pop if w[w.length - 1] == 44
  JSON.append(w, with)
end

def put_int(w: Byte[], x: Int)
  if x < 0
    # The lowest number has no opposite.
    if x == -9223372036854775807 - 1
      JSON.append(w, "-9223372036854775808")
      return
    end
    w.push(45)
  end
  v = x.abs
  if v < 10
    w.push((48 + v).to_byte)
    return
  end
  count = 1
  most = v
  while most >= 10
    most /= 10
    count += 1
  end
  JSON.append(w, "0000000000000000000".byteslice(0, count))
  for i in 1..count
    w[w.length - i] = (48 + v % 10).to_byte
    v /= 10
  end
end

# With a point or an exponent, so that it is read as a `Float` again. JSON has no
# word for what is not a number.
def put_float<T>(w: Byte[], x: T)
  if not x.finite?
    JSON.append(w, "null")
    return
  end
  arena
    s = x.to_s
    if s.byte(0) == 45
      w.push(45)
      s = s.byteslice(1, s.bytesize)
    end
    point = 0
    while point < s.bytesize and s.byte(point) != 46
      point += 1
    end
    # The first digit that is not 0, when the number is small.
    first = 0
    while first < s.bytesize - 1 and (s.byte(first) == 48 or s.byte(first) == 46)
      first += 1
    end
    if point > 16
      last = point
      while last > 1 and s.byte(last - 1) == 48
        last -= 1
      end
      JSON.put_digits(w, s.byteslice(0, last), point - 1)
    elsif first > 6
      JSON.put_digits(w, s.byteslice(first, s.bytesize), 1 - first)
    else
      JSON.append(w, s)
      JSON.append(w, ".0") if point == s.bytesize
    end
  end
end

# `1.25e30`.
def put_digits(w: Byte[], digits: String, exponent: Int)
  JSON.append(w, digits.byteslice(0, 1))
  if digits.bytesize > 1
    w.push(46)
    JSON.append(w, digits.byteslice(1, digits.bytesize))
  end
  w.push(101)
  JSON.put_int(w, exponent)
end

def put_text(w: Byte[], s: String)
  w.push(34)
  p = 0
  while true
    to = JSON.plain_end(s, p)
    JSON.append(w, s.byteslice(p, to - p))
    break if to == s.bytesize

    c = s.byte(to)
    w.push(92)
    if c == 34 or c == 92
      w.push(c.to_byte)
    elsif c == 10
      w.push(110)
    elsif c == 9
      w.push(116)
    elsif c == 13
      w.push(114)
    elsif c == 8
      w.push(98)
    elsif c == 12
      w.push(102)
    else
      JSON.append(w, "u00")
      JSON.append(w, "0123456789abcdef".byteslice(c / 16, 1))
      JSON.append(w, "0123456789abcdef".byteslice(c % 16, 1))
    end
    p = to + 1
  end
  w.push(34)
end

def put_items<T>(w: Byte[], xs: T[])
  w.push(91)
  for x in xs
    JSON.write(w, x)
    w.push(44)
  end
  JSON.close(w, "]")
end

def put_pairs<K, V>(w: Byte[], h: Hash<K, V>)
  w.push(123)
  h.each do |k, x|
    JSON.write_key(w, k)
    JSON.write(w, x)
    w.push(44)
  end
  JSON.close(w, "}")
end

def put_whole<T>(w: Byte[], x: T)
  JSON.write_fields(w, x)
end
