# An array stays on the graphics card after a `gpu for`, and the next one finds it
# there. This says where the cores touch the elements of which arrays, so that the
# program asks for them just before.
#
# Only a function that comes to such a loop has to know: the card holds nothing yet
# when another one starts, and who calls it speaks for it.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./writes.zs"

struct CardUse
  m: Module
  # Is there a loop for the card?
  there: Bool
  known: Use[][]
  # The functions that come to a loop for the card.
  comes: Bool[]
  # How many times each of these sets each of its variables.
  sets: Hash<Int, Int>[]
  # What is in the arrays of these loops. The card has no other array, so nobody asks
  # about one of another kind.
  kinds: Int[]
  # Some block with a loop for the card is given to a function: one, or none.
  lent: Int[]
end

# Some code: lines, and expressions that are lines too.
struct CodePart
  lines: Int[]
  exprs: Int[]
end

# What some code touches: these arrays; any array, that it only reads, and these; or
# it may write any array.
const THESE = 0
const READS = 1
const ANY_ARRAY = 2

struct Touched
  how: Int
  # The arrays that functions with a loop for the card give: 1 when it writes them, 0
  # when it does not, and -1 without one. The code asks for each when it is there.
  given: Int
  # Variables, each with 1 if it writes its array, or 0.
  vars: Int[]
  # Arrays in the fields of a variable. Each has the variable, whether it writes the
  # array, its type, where the line names it, and the fields: how many, and which.
  fields: Int[]
end

def any_array -> Touched
  Touched.new(ANY_ARRAY, -1, [], [])
end

def touches_nothing?(t: Touched) -> Bool
  t.how == THESE and t.vars.empty? and t.fields.empty? and t.given < 0
end

# A field of a variable, or the variable itself.
struct FieldOf
  var: Int
  path: Int[]
  ty: Int
  at: Int
end

def _walk_part(m: Module, part: CodePart, see: Fn(Node) -> Void)
  walk(m, part.lines, see)
  for e in part.exprs
    walk_expr(m, e, see)
  end
end

# What is in the arrays that the loops for the card use, and the functions that they
# call.
def _kinds(m: Module) -> Int[]
  let all: Int[] = []
  let seen: Hash<Int, Bool> = {}
  let left: Int[][] = []
  for f in m.fns
    next if f.generic

    walk(m, f.body) do |n|
      match n
        Node.Parallel(p) => left.push(m.blocks[m.loops[p].turns].body) if m.loops[p].card,
        _ => begin
        end
      end
    end
  end
  while not left.empty?
    lines = left.pop
    walk(m, lines) do |n|
      match n
        Node.Expr(e) => begin
          ty = m.exprs[e].ty
          if array_ty?(m.types, ty)
            item = item_ty(m.types, ty)
            all.push(item) unless all.includes?(item)
          end
          match m.exprs[e].form
            TForm.Call(g, _) => begin
              left.push(m.fns[g].body) unless seen.has_key(g)
              seen[g] = true
            end
            _ => begin
            end
          end
        end
        _ => begin
        end
      end
    end
  end
  all.filter { |t| _plain?(m, t) }
end

def _plain?(m: Module, t: Int) -> Bool
  match m.types.forms[t]
    TyForm.Basic => true,
    TyForm.Fn(_, _) => true,
    _ => false,
  end
end

# How many times some code sets each variable.
def _sets_in(m: Module, part: CodePart) -> Hash<Int, Int>
  let all: Hash<Int, Int> = {}
  _walk_part(m, part) do |n|
    match n
      Node.Value(v, _) => begin
        all[v] = all.get(v, 0) + 1
      end
      _ => begin
      end
    end
  end
  all
end

# The variable of `x.a.b`, and the fields, or nil. What an optional value has is not a
# field: there may be nothing in it.
def _field_of(m: Module, e: Int) -> FieldOf?
  one = m.exprs[e]
  match one.form
    TForm.Var(v) => FieldOf.new(v, [], one.ty, one.at.start),
    TForm.Field(x, i) => begin
      return nil if struct_of(m.types, m.exprs[x].ty) < 0

      around = _field_of(m, x)
      return nil if around == nil

      FieldOf.new(around.var, around.path + [i], one.ty, one.at.start)
    end
    _ => nil,
  end
end

def _card_use(m: Module, there: Bool, known: Use[][], kinds: Int[]) -> CardUse
  CardUse.new(m, there, known, Array.new(m.fns.length, false), [], kinds, [])
end

# A program without a loop for the card.
def no_card_use(m: Module) -> CardUse
  _card_use(m, false, [], [])
end

def card_use(m: Module) -> CardUse
  h = _card_use(m, true, known_uses(m), _kinds(m))
  more = true
  while more
    more = false
    for i in 0...m.fns.length
      # What the library keeps may be there from the call before.
      f = m.fns[i]
      comes = not f.keeps.empty? or not f.generic and card_inside?(h, CodePart.new(f.body, []))
      if comes != h.comes[i]
        h.comes[i] = comes
        more = true
      end
    end
  end
  for i in 0...m.fns.length
    f = m.fns[i]
    let all: Hash<Int, Int> = {}
    if h.comes[i]
      # These functions say themselves what they write.
      for p in 0...h.known[i].length
        h.known[i][p] = Use.new(false, false, h.known[i][p].gives)
      end
      all = _sets_in(m, CodePart.new(f.body, []))
    end
    # Who calls sets the parameters, and so did an earlier call what is kept.
    for p in 0...f.params.length
      all[p] = all.get(p, 0) + 1
    end
    for k in f.keeps
      all[k.field] = all.get(k.field, 0) + 1
    end
    h.sets.push(all)
    next if f.generic

    walk(m, f.body) do |n|
      match n
        Node.Expr(e) => begin
          match m.exprs[e].form
            TForm.Block(b) => h.lent.push(b) if card_inside?(h, CodePart.new(m.blocks[b].body, [])),
            _ => begin
            end
          end
        end
        _ => begin
        end
      end
    end
  end
  h
end

# The loops for the card in some code, and the calls that come to one.
def _card_loops(h: CardUse, part: CodePart, all: Hash<Int, Bool>)
  _walk_part(h.m, part) do |n|
    match n
      Node.Parallel(p) => begin
        all[-1 - p] = true if h.m.loops[p].card
      end
      Node.Expr(e) => begin
        match h.m.exprs[e].form
          TForm.Call(g, _) => begin
            all[e] = true if h.comes[g]
          end
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
  end
end

# Are all the loops for the card in the blocks that this code gives?
def in_blocks?(h: CardUse, part: CodePart) -> Bool
  let inside: Hash<Int, Bool> = {}
  _walk_part(h.m, part) do |n|
    match n
      Node.Expr(e) => begin
        match h.m.exprs[e].form
          TForm.Block(b) => _card_loops(h, CodePart.new(h.m.blocks[b].body, []), inside),
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
  end
  let all: Hash<Int, Bool> = {}
  _card_loops(h, part, all)
  all.keys.all? { |e| inside.has_key(e) }
end

# The only expression that a line is or sets, or -1.
def _only_value(m: Module, part: CodePart) -> Int
  return part.exprs[0] if part.exprs.length == 1 and part.lines.empty?
  return -1 if part.lines.length != 1 or not part.exprs.empty?

  match m.stmts[part.lines[0]]
    TStmtForm.Value(e) => e,
    TStmtForm.Set(_, _, e) => e,
    TStmtForm.Return(e) => e ?? -1,
    _ => -1,
  end
end

# The function that this code calls with its blocks, and its other arguments, when
# nothing else can touch an array after a block has run.
struct OnlyCall
  fn_: Int
  others: CodePart
end

def only_call(h: CardUse, part: CodePart) -> OnlyCall?
  e = _only_value(h.m, part)
  return nil if e < 0

  match h.m.exprs[e].form
    TForm.Call(g, args) => begin
      others = CodePart.new([], args.filter { |a| not block_form?(h.m, a) })
      return nil if card_inside?(h, others)

      OnlyCall.new(g, others)
    end
    _ => nil,
  end
end

# Is it a block that the program writes there?
def block_form?(m: Module, e: Int) -> Bool
  match m.exprs[e].form
    TForm.Block(_) => true,
    _ => false,
  end
end

# Does this function touch no array of the card? They can stay there.
def blind?(h: CardUse, id: Int) -> Bool
  _blind?(h, id, {})
end

def _blind?(h: CardUse, id: Int, seen: Hash<Int, Bool>) -> Bool
  return true if seen.has_key(id)  # the one that asks looks at the rest of it

  seen[id] = true
  blind = not h.comes[id]
  walk(h.m, h.m.fns[id].body) do |n|
    match n
      Node.Parallel(_) => begin
        blind = false
      end
      Node.Expr(e) => begin
        blind = false if _holds?(h, h.m.exprs[e].ty, [])
        match h.m.exprs[e].form
          TForm.Call(g, _) => begin
            blind = false if blind and not _blind?(h, g, seen)
          end
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
  end
  blind
end

# Does the function `id` have to ask for its arrays after it has run a block of its
# caller?
def asks_after?(h: CardUse, id: Int) -> Bool
  not h.lent.empty? and not blind?(h, id)
end

# Is there a loop for the card in this code, or in what it calls?
def card_inside?(h: CardUse, part: CodePart) -> Bool
  any = false
  _walk_part(h.m, part) do |n|
    match n
      Node.Parallel(p) => begin
        any = true if h.m.loops[p].card
      end
      Node.Expr(e) => begin
        match h.m.exprs[e].form
          TForm.Call(g, _) => begin
            any = true if h.comes[g]
          end
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
  end
  any
end

def _comes?(h: CardUse, e: Int) -> Bool
  match h.m.exprs[e].form
    TForm.Call(g, _) => h.comes[g],
    _ => false,
  end
end

# What is being found about some code.
struct FoundTouch
  # The new values of the variables that it sets, and those that come from inside
  # something else.
  values: Hash<Int, Int[]>
  taken: Hash<Int, Bool>
  used: Int[]
  given: Int[]
end

# What some code of the function `id` touches.
def touched_by(h: CardUse, id: Int, part: CodePart) -> Touched
  m = h.m
  f = m.fns[id]
  here = _sets_in(m, part)
  found = FoundTouch.new({}, {}, [], [])
  # A block that this is given can do anything.
  writes = false
  # The arrays that come from a loop for the card, and those of them that are only
  # read.
  come = 0
  quiet = 0
  _walk_part(m, part) do |n|
    match n
      Node.Value(v, e) => begin
        found.values[v] = [] unless found.values.has_key(v)
        found.values[v].push(e)
      end
      Node.Store(arr, _) => found.used.push(arr),
      Node.Each(var, arr) => begin
        found.taken[var] = true
        found.used.push(arr)
      end
      Node.Expr(e) => begin
        match m.exprs[e].form
          TForm.Index(arr, _) => begin
            quiet += 1 if _comes?(h, arr)
            found.used.push(arr)
          end
          TForm.Block(b) => begin
            for p in m.blocks[b].params
              found.taken[p] = true
            end
          end
          TForm.CallBlock(_, _) => begin
            writes = true
          end
          TForm.Builtin(op, args) => _give(found, args) unless _only_looks?(op),
          TForm.Call(g, args) => begin
            unless h.comes[g]
              for i in 0...args.length
                quiet += 1 if _comes?(h, args[i]) and param_read_only?(h.known, g, i)
              end
              # A function can look in the arrays that are in what it gets.
              _give(found, args)
            end
          end
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
  end
  return any_array() if writes

  let all: Hash<Int, Bool> = {}
  # As in `Touched`, but for what is written.
  let fields: Int[] = []
  any = false
  # A field of a variable that the code sets may be another one then.
  for e in found.given
    place = _still(h, e, here, found.taken)
    any = true unless _inside_of?(h, m.exprs[e].ty, place, fields)
  end
  used = found.used
  while not used.empty?
    e = used.pop
    next unless card_has?(h, m.exprs[e].ty)

    match m.exprs[e].form
      TForm.Var(v) => begin
        if found.taken.has_key(v)
          any = true
        elsif not all.has_key(v)
          all[v] = true
          for x in found.values.get(v) ?? []
            used.push(x)
          end
        end
      end
      TForm.Field(_, _) => begin
        place = _still(h, e, here, found.taken)
        if place == nil
          any = true
        else
          _add_field(fields, place)
        end
      end
      TForm.Array(_) => begin
      end
      TForm.ArrayFill(_, _) => begin
      end
      TForm.ArrayRoom(_) => begin
      end
      # It is new, or one of those that they are given.
      TForm.Call(g, _) => begin
        come += 1 if h.comes[g]
      end
      TForm.Builtin(_, _) => begin
      end
      TForm.Do(_, value) => used.push(value),
      _ => begin
        any = true
      end
    end
  end
  given = -1
  if come > 0
    given = 0
    given = 1 if come > quiet
  end
  let written: Hash<Int, Bool> = {}
  if all.length > 0 or not fields.empty? or any
    written = changed_by(m, h.known, f, part.lines, part.exprs)
  end
  let seen: Hash<String, Bool> = {}
  let apart: FieldOf[] = []
  i = 0
  while i < fields.length
    from = i + 5
    i = from + fields[from - 1]
    x = FieldOf.new(fields[from - 5], fields.slice(from, i), fields[from - 3], fields[from - 2])
    key = _key_of(x)
    apart.push(x) unless seen.has_key(key)
    seen[key] = true
  end
  any = true if apart.length > 16
  # One that is in something else could be any of them, unless each array that the code
  # looks at there is known.
  return any_array() if written.keys.any? { |v| found.taken.has_key(v) or any and card_deep?(h, f.vars[v].ty) }

  # What a variable had when a loop ran may not be what it has after it.
  if card_inside?(h, part)
    within = here
    within = _sets_in(m, CodePart.new([], [_only_value(m, part)])) if _one_set?(m, part)
    return any_array() if all.keys.any? { |v| within.has_key(v) }
  end
  let vars: Int[] = []
  for v in all.keys.sort
    # One that only this code sets has no array yet, or one that is gone.
    next if here.has_key(v) and here[v] >= h.sets[id].get(v, 0)

    vars.push(v)
    vars.push(_one_if(written.has_key(v)))
  end
  return Touched.new(READS, given, vars, []) if any

  loud = _loud(h, part)
  let places: Int[] = []
  for x in apart
    some = written.has_key(x.var) and loud.any? { |l| l.var == x.var and _near?(l.path, x.path) }
    start = places.length
    _add_field(places, x)
    places[start + 1] = _one_if(some)
  end
  Touched.new(THESE, given, vars, places)
end

def _one_if(yes: Bool) -> Int
  return 1 if yes

  0
end

# Adds a field as `Touched` has them.
def _add_field(to: Int[], x: FieldOf)
  for n in [x.var, 0, x.ty, x.at, x.path.length]
    to.push(n)
  end
  for n in x.path
    to.push(n)
  end
end

def _give(found: FoundTouch, args: Int[])
  for a in args
    found.used.push(a)
    found.given.push(a)
  end
end

def _only_looks?(op: Builtin) -> Bool
  op == Builtin.ArrayLen or op == Builtin.SameArray
end

def _one_set?(m: Module, part: CodePart) -> Bool
  return false if part.lines.length != 1 or not part.exprs.empty?

  match m.stmts[part.lines[0]]
    TStmtForm.Set(_, _, _) => true,
    _ => false,
  end
end

def _key_of(x: FieldOf) -> String
  "#{x.var} #{x.path.join(" ")}"
end

# Is one the start of the other?
def _near?(a: Int[], b: Int[]) -> Bool
  for i in 0...[a.length, b.length].min
    return false if a[i] != b[i]
  end
  true
end

# The place of an expression that the code does not change, or nil.
def _still(h: CardUse, e: Int, here: Hash<Int, Int>, taken: Hash<Int, Bool>) -> FieldOf?
  place = _field_of(h.m, e)
  return nil if place == nil
  return nil if here.has_key(place.var) or taken.has_key(place.var)

  place
end

# The variables and the fields that some code does more with than read: when one field
# of a variable is written, the others may not be.
def _loud(h: CardUse, part: CodePart) -> FieldOf[]
  let all: FieldOf[] = []
  let uses: Hash<String, Int> = {}
  let reads: Hash<String, Int> = {}
  _walk_part(h.m, part) do |n|
    match n
      Node.Each(_, arr) => _note_read(h, arr, reads) if card_has?(h, h.m.exprs[arr].ty),
      Node.Expr(e) => begin
        place = _held_field(h, e)
        if place != nil
          key = _key_of(place)
          all.push(place) unless uses.has_key(key)
          uses[key] = uses.get(key, 0) + 1
        end
        match h.m.exprs[e].form
          TForm.Field(x, _) => _note_read(h, x, reads) if _field_of(h.m, e) != nil,
          TForm.Index(arr, _) => _note_read(h, arr, reads) if card_has?(h, h.m.exprs[arr].ty),
          TForm.Builtin(op, args) => begin
            if _only_looks?(op)
              for a in args
                _note_read(h, a, reads)
              end
            end
          end
          TForm.Call(g, args) => begin
            for i in 0...args.length
              _note_read(h, args[i], reads) if param_read_only?(h.known, g, i)
            end
          end
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
  end
  all.filter { |x| reads.get(_key_of(x), 0) < uses[_key_of(x)] }
end

def _held_field(h: CardUse, e: Int) -> FieldOf?
  return nil unless _holds?(h, h.m.exprs[e].ty, [])

  _field_of(h.m, e)
end

def _note_read(h: CardUse, e: Int, reads: Hash<String, Int>)
  place = _held_field(h, e)
  return if place == nil

  key = _key_of(place)
  reads[key] = reads.get(key, 0) + 1
end

# Finds the arrays that are in the fields of a value, when its place is known. No when
# there may be others.
def _inside_of?(h: CardUse, ty: Int, place: FieldOf?, out: Int[]) -> Bool
  if card_has?(h, ty)
    if place != nil
      _add_field(out, place) unless place.path.empty?
    end
    return true  # `used` has the others
  end
  return true unless card_deep?(h, ty)
  return false if place == nil

  i = struct_of(h.m.types, ty)
  return false if i < 0

  fields = h.m.structs[i].fields
  for n in 0...fields.length
    t = fields[n].ty
    return false unless _inside_of?(h, t, FieldOf.new(place.var, place.path + [n], t, place.at), out)
  end
  true
end

# Can the card have this array?
def card_has?(h: CardUse, t: Int) -> Bool
  array_ty?(h.m.types, t) and h.kinds.includes?(item_ty(h.m.types, t))
end

# Can the card have an array that is inside a value of this type?
def card_deep?(h: CardUse, t: Int) -> Bool
  return _holds?(h, item_ty(h.m.types, t), []) if array_ty?(h.m.types, t)

  _holds?(h, t, [])
end

def _holds?(h: CardUse, t: Int, seen: Int[]) -> Bool
  match h.m.types.forms[t]
    TyForm.Array(of) => h.kinds.includes?(of) or _holds?(h, of, seen),
    TyForm.Hash(k, v) => _holds?(h, k, seen) or _holds?(h, v, seen),
    TyForm.Opt(of) => _holds?(h, of, seen),
    # A struct can have an array of its own kind.
    TyForm.Struct(i) => begin
      return false if seen.includes?(i)

      seen.push(i)
      h.m.structs[i].fields.any? { |f| _holds?(h, f.ty, seen) }
    end
    _ => false,
  end
end
