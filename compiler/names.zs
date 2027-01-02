# What the names of a program stand for. The checker writes it down when an editor wants
# to know: see `notes.zs`.
import "./ir.zs"
import "./docs.zs"

enum NameKind
  Variable
  Parameter
  Constant
  Function
  Method
  Struct
  Enum
  Field
  Variant
  # The name that a type has in a generic function.
  Type
  # It comes with the language.
  Known
  # A type that comes with the language.
  KnownType
  Keyword
end

struct NameUse
  at: Span
  kind: NameKind
  # Its number in `docs`, when it comes with the language, or -1.
  doc: Int
  # Where the name is declared, which tells two of them apart.
  to: Span
end

# A name that can be written at some place.
struct Offer
  name: String
  kind: NameKind
  doc: Int
  # What it is, in a few words of code.
  shows: String
  to: Span
end

struct Notes
  # Does an editor want them?
  on: Bool
  docs: Docs
  uses: NameUse[]
  # The type of each variable, by the start of its declaration.
  types: Hash<Int, String>
  # What could be written in place of `CURSOR`, once it is known.
  offers: Offer[]
  offered: Bool[]
end

# The name that stands where the cursor is while an editor asks what could be there. No
# program has it.
const CURSOR = "__cursor__"

def no_notes -> Notes
  Notes.new(false, no_docs(), [], {}, [], [false])
end

def new_notes -> Notes
  Notes.new(true, all_docs(), [], {}, [], [false])
end

# In the order of the text, and once for each place: what was checked last knows more.
def tidy_uses(all: NameUse[]) -> NameUse[]
  sorted = all.reverse.sort_by { |u| u.at.start }
  let out: NameUse[] = []
  for u in sorted
    out.push(u) if out.empty? or out[-1].at.start != u.at.start
  end
  out
end

# The name at an offset, or -1. The end of a name counts, as a cursor stands there once
# the name is typed.
def name_use_at(all: NameUse[], offset: Int) -> Int
  low = 0
  high = all.length
  while low < high
    half = (low + high) / 2
    if all[half].at.start <= offset
      low = half + 1
    else
      high = half
    end
  end
  return low - 1 if low > 0 and offset <= all[low - 1].at.stop

  -1
end

def uses_to(all: NameUse[], to: Span) -> NameUse[]
  all.filter { |u| u.to == to }
end
