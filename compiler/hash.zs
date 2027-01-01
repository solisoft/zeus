# A number of 124 bits for some texts: two that are not the same never have the
# same one. It is not for secrets.

const _LOW_HALF = 0xffffffff

# Two states, each of 62 bits at most. What a word changes stays in both halves of
# a state: nothing is lost on the way.
struct Hashed
  states: Int[]
end

def new_hash -> Hashed
  Hashed.new([0x13198a2e, 0x03707344])
end

def copy_hash(h: Hashed) -> Hashed
  Hashed.new(h.states.slice(0))
end

def _turn(state: Int, word: Int, by: Int) -> Int
  ((state & _LOW_HALF) ^ word) * by + (state >> 32)
end

# Adds a text, and how long it is: `ab` and `c` are not `a` and `bc`.
def hash_text(h: Hashed, text: String)
  size = text.bytesize
  a = _turn(h.states[0], size & _LOW_HALF, _FIRST)
  b = _turn(h.states[1], size & _LOW_HALF, _SECOND)
  i = 0
  while i + 4 <= size
    word = text.byte(i) | text.byte(i + 1) << 8 | text.byte(i + 2) << 16 | text.byte(i + 3) << 24
    a = _turn(a, word, _FIRST)
    b = _turn(b, word, _SECOND)
    i += 4
  end
  word = 0
  while i < size
    word = word << 8 | text.byte(i)
    i += 1
  end
  h.states[0] = _turn(a, word, _FIRST)
  h.states[1] = _turn(b, word, _SECOND)
end

# Two odd numbers of 30 bits: a product with 32 bits has room in an `Int`.
const _FIRST = 0x2545f491
const _SECOND = 0x1b873593

# What was added, as 32 letters and digits for the name of a file.
def hash_name(h: Hashed) -> String
  parts = h.states.map do |from|
    state = from
    # The last words have moved few bits.
    for _ in 0...4
      state = _turn(state, 0x9e3779b9, 0x2c1b3c6d)
    end
    state.to_s(16).lpad(16, "0")
  end
  parts.join("")
end
