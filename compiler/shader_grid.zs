# The tiles of a loop for a card that multiplies matrices: see `grids.zs`.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./gen.zs"
import "./tiles.zs"
import "./grids.zs"
import "./lifted.zs"
import "./shader.zs"
import "./shader_lines.zs"

# How many turns of a card multiply matrices together, and how many of these a group
# has: two by two, which are as many rows and columns as a group of tiles.
const LANES = 32
const GRIDS = 2

# The variables of a product of matrices, and the names of what it goes through: the
# first row and the first column of a group, the turn of the loop that adds, the first
# one and how many there are.
struct GridSpots
  row_var: Int
  column_var: Int
  row: String
  column: String
  counter: String
  first: String
  count: String
end

# When a card can write a tile of a product of matrices at once: what has to be true,
# the value of each number, and the lines that write them.
struct WholeTile
  test: String
  value: Int
  stores: String[]
end

# The loop on tiles: the lines of `main`, for the turns of a group that compute two of
# them by two. `deep` is the variable of the tables, or -1. "" when a card cannot do it
# so.
def card_grid(s: Shader, b: Pen, g: Grid, deep: Int, row_var: Int, column_var: Int, after: Int[]) -> String
  table = ""
  table = card_var(b, deep) if deep >= 0
  row = card_var(b, row_var)
  column = card_var(b, column_var)
  say(b, "#{table} = deep;") if deep >= 0
  start = card_expr(s, b, g.start)
  for r in 0...GRIDS
    for c in 0...GRIDS
      say(b, "var g#{r}#{c} = sums_f32(#{start});")
    end
  end
  # A card may refuse what is after the end of an array: the last matrix begins before
  # its place, and has what another one has too.
  for k in 0...GRIDS
    say(b, "let r#{k} = min(row + #{k * GRID_SIDE}, i32(u.turns) - #{GRID_SIDE});")
  end
  for k in 0...GRIDS
    say(b, "let c#{k} = min(column + #{k * GRID_SIDE}, i32(u.turns2) - #{GRID_SIDE});")
  end
  say(b, "#{row} = u.start + row;")
  say(b, "#{column} = u.start2 + column;")
  v = card_list(s, b, [g.turns.from, g.turns.to])
  first = keep_as(b, v[0])
  count = keep_as(b, "#{v[1]} - #{first}#{of_two(g.turns.inclusive, " + 1", "")}")
  at = GridSpots.new(row_var, column_var, row, column, card_var(b, g.turns.var), first, count)
  shares = ""
  if g.bytes == nil
    shares = _halves(s, b, g, at)
  else
    shares = _bytes(s, b, g, at)
  end
  return "" if shares == ""

  # Which of the sums does a turn have?
  parts = 256 / LANES
  for i in 0...parts
    say(b, "spots[lane + #{i * LANES}] = lane + #{i * LANES};")
  end
  say(b, "barrier();")
  say(b, "var at = load_sums_i32(&spots[0], 16, 1);")
  sum = card_var(b, g.sum)
  whole = _whole(s, b, g, at, after)
  if whole != nil
    # A tile that has its own places: the card writes it at once.
    say(b, "if (#{whole.test}) {")
    b.now[0].depth += 1
    before = after.slice(0, after.length - 1)
    for k in 0...GRIDS * GRIDS * parts
      c = k / parts % GRIDS
      r = k / parts / GRIDS
      i = k % parts
      say(b, "{")
      b.now[0].depth += 1
      say(b, "let n = at[#{i}];")
      say(b, "#{row} = u.start + r#{r} + (n >> 4u);")
      say(b, "#{column} = u.start2 + c#{c} + (n & 15);")
      say(b, "#{sum} = g#{r}#{c}[#{i}];")
      _names(s, b, g, [after[-1]])
      _names(s, b, g, before)
      card_block(s, b, before)
      x = card_expr(s, b, whole.value)
      say(b, "g#{r}#{c}[#{i}] = #{x};")
      b.now[0].depth -= 1
      say(b, "}")
    end
    for line in whole.stores
      say(b, line)
    end
    b.now[0].depth -= 1
    say(b, "} else {")
    b.now[0].depth += 1
  end
  for k in 0...GRIDS * GRIDS * parts
    c = k / parts % GRIDS
    r = k / parts / GRIDS
    i = k % parts
    say(b, "{")
    b.now[0].depth += 1
    say(b, "let n = at[#{i}];")
    say(b, "let r = r#{r} + (n >> 4u);")
    say(b, "let c = c#{c} + (n & 15);")
    say(b, "if (r >= row + #{r * GRID_SIDE} && c >= column + #{c * GRID_SIDE}) {")
    b.now[0].depth += 1
    say(b, "#{row} = u.start + r;")
    say(b, "#{column} = u.start2 + c;")
    say(b, "#{sum} = g#{r}#{c}[#{i}];")
    _names(s, b, g, after)
    # A `next` leaves it.
    say(b, "loop {")
    card_block(s, b, after)
    say(b, "  break;")
    say(b, "}")
    b.now[0].depth -= 1
    say(b, "}")
    b.now[0].depth -= 1
    say(b, "}")
  end
  if whole != nil
    b.now[0].depth -= 1
    say(b, "}")
  end
  side = GRIDS * GRID_SIDE
  which = "let row = i32(id.y) * #{side};"
  if deep >= 0
    which = "let high = (u.turns + #{side - 1}u) / #{side}u;\n  let deep = i32(id.y / high);\n"
    which += "  let row = i32(id.y % high) * #{side};"
  end
  text = "var<workgroup> spots: array<i32, 256>;\n#{shares}\n@compute @workgroup_size(#{LANES})\n"
  text += "fn main(@builtin(global_invocation_id) id: vec3u) {\n  let lane = i32(id.x % #{LANES}u);\n  #{which}\n"
  text += "  let column = i32(id.x / #{LANES}u) * #{side};\n"
  text += "  if (row >= i32(u.turns) || column >= i32(u.turns2)) { return; }\n"
  text + pen_vars(s, b) + b.text.to_s + "}\n"
end

def _only_names?(m: Module, lines: Int[]) -> Bool
  for s in lines
    good = match m.stmts[s]
      TStmtForm.Set(_, _, _) => true,
      TStmtForm.If(_, yes, no) => _only_names?(m, yes) and _only_names?(m, no),
      _ => false,
    end
    return false unless good
  end
  true
end

# When the last line writes one number for each row and column, and those of a row or
# of a column follow each other.
def _whole(s: Shader, b: Pen, g: Grid, at: GridSpots, after: Int[]) -> WholeTile?
  return nil if after.empty?

  m = s.m
  match m.stmts[after[-1]]
    TStmtForm.Store(arr, idx, path, value, _) => begin
      before = after.slice(0, after.length - 1)
      return nil unless array_ty?(m.types, m.exprs[arr].ty)

      item = item_ty(m.types, m.exprs[arr].ty)
      return nil if item != FLOAT16 and item != FLOAT32

      small = item == FLOAT16
      down = grid_step(g, idx, at.row_var) == 1
      return nil if not down and grid_step(g, idx, at.column_var) != 1
      return nil if not _only_names?(m, before) or not path.empty? or not s.inside.has_key(arr)
      # The place only depends on the row and the column.
      return nil unless _free?(m, before, idx)

      a = array_on(s, b, arr)
      return nil if a < 0

      first = _place_at(s, b, g, idx, at, "", "")
      below = _place_at(s, b, g, idx, at, " + 1", "")
      right = _place_at(s, b, g, idx, at, "", " + 1")
      next_ = ["(#{below} - #{first})", "(#{right} - #{first})"]
      far = next_[0]
      far = next_[1] if down
      rest = 3
      rest = 7 if small
      test = "r#{GRIDS - 1} == row + #{(GRIDS - 1) * GRID_SIDE} && c#{GRIDS - 1} == column + #{(GRIDS - 1) * GRID_SIDE}"
      test += " && (#{far} & #{rest}) == 0 && (#{first} & #{rest}) == 0"
      kind = of_two(small, "sums_f16", "sums_f32")
      let stores: String[] = []
      for r in 0...GRIDS
        for c in 0...GRIDS
          from = "#{first} + #{r * GRID_SIDE} * #{next_[0]} + #{c * GRID_SIDE} * #{next_[1]}"
          stores.push("store_sums(&a#{a}[#{from}], #{far}, #{of_two(down, "0", "1")}, #{kind}(g#{r}#{c}));")
        end
      end
      WholeTile.new(test, value, stores)
    end
    _ => nil,
  end
end

# Does this index only use what these lines do not set?
def _free?(m: Module, lines: Int[], e: Int) -> Bool
  let own: Hash<Int, Bool> = {}
  walk(m, lines) do |n|
    match n
      Node.Sets(v, _) => begin
        own[v] = true
      end
      _ => begin
      end
    end
  end
  not _vars_in(m, e).keys.any? { |v| own.has_key(v) }
end

def _vars_in(m: Module, e: Int) -> Hash<Int, Bool>
  let out: Hash<Int, Bool> = {}
  walk_expr(m, e) do |n|
    match n
      Node.Expr(one) => begin
        v = var_of(m, one)
        out[v] = true if v >= 0
      end
      _ => begin
      end
    end
  end
  out
end

def _place_at(s: Shader, b: Pen, g: Grid, at: Int, spots: GridSpots, down: String, right: String) -> String
  row = NamedValue.new(spots.row, "u.start + r0" + down)
  _there(s, b, g, at, [row, NamedValue.new(spots.column, "u.start2 + c0" + right)])
end

# The names that these lines need, before them.
def _names(s: Shader, b: Pen, g: Grid, lines: Int[])
  let wanted: Hash<Int, Bool> = {}
  walk(s.m, lines) do |n|
    match n
      Node.Expr(e) => begin
        v = var_of(s.m, e)
        wanted[v] = true if v >= 0
      end
      _ => begin
      end
    end
  end
  _wanted(s, b, g, wanted)
end

def _wanted(s: Shader, b: Pen, g: Grid, wanted: Hash<Int, Bool>)
  all = grid_names(g)
  let lines: Int[] = []
  for i in 1..all.length
    line = all[all.length - i]
    match s.m.stmts[line]
      TStmtForm.Set(var, _, value) => begin
        next unless wanted.has_key(var)

        for v in _vars_in(s.m, value)
          wanted[v] = true
        end
        lines.push(line)
      end
      _ => begin
      end
    end
  end
  for i in 1..lines.length
    card_line(s, b, lines[lines.length - i])
  end
end

# The value of `e` when its variables are those.
def _there(s: Shader, b: Pen, g: Grid, e: Int, vars: NamedValue[]) -> String
  for x in vars
    say(b, "#{x.name} = #{x.value};")
  end
  _wanted(s, b, g, _vars_in(s.m, e))
  keep_as(b, card_expr(s, b, e))
end

# The same with one more for one of them, which starts from `from`.
def _one_more(vars: NamedValue[], name: String, from: String) -> NamedValue[]
  vars.map do |x|
    value = x.value
    value = from + " + 1" if x.name == name
    NamedValue.new(x.name, value)
  end
end

# An element that needs no check: the array and the index, or nothing.
def _sure_element(s: Shader, e: Int) -> Int[]
  return [] unless s.inside.has_key(e)

  match s.m.exprs[e].form
    TForm.Index(arr, at) => [arr, at],
    _ => [],
  end
end

# Sums of products of two numbers of 16 bits, 16 turns of the loop at a time. The card
# reads them where they are when they follow each other. If not, and for the last turns,
# the group first puts them in order in its own memory.
def _halves(s: Shader, b: Pen, g: Grid, at: GridSpots) -> String
  let tests: String[] = ["n + 16 <= #{at.count}"]
  let loads: String[] = []
  base = [
    NamedValue.new(at.row, "u.start + row"),
    NamedValue.new(at.column, "u.start2 + column"),
    NamedValue.new(at.counter, at.first)
  ]
  for right in [false, true]
    name = of_two(right, "right", "left")
    e = g.row
    var = at.row_var
    across = at.row
    from = "u.start + row"
    if right
      e = g.column
      var = at.column_var
      across = at.column
      from = "u.start2 + column"
    end
    place = _sure_element(s, e)
    along = false
    known = false
    unless place.empty?
      along = grid_step(g, place[1], g.turns.var) == 1
      known = along or grid_step(g, place[1], var) == 1
    end
    unless known
      tests = ["false"]
      next
    end
    a = array_on(s, b, place[0])
    return "" if a < 0

    start = _there(s, b, g, place[1], base)
    further = _there(s, b, g, place[1], _one_more(base, at.counter, at.first))
    turn = keep_as(b, "#{further} - #{start}")
    further = _there(s, b, g, place[1], _one_more(base, across, from))
    next_ = keep_as(b, "#{further} - #{start}")
    # The numbers that follow are on a row of the left side when they are for the turns
    # of the loop, and in a column of the right side.
    rows = of_two(right != along, "1", "0")
    far = of_two(along, next_, turn)
    tests.push("(#{far} & 7) == 0")
    spot = of_two(right, "c", "r")
    for k in 0...GRIDS
      first = keep_as(b, "#{start} + (#{spot}#{k} - #{of_two(right, "column", "row")}) * #{next_}")
      tests.push("(#{first} & 7) == 0")
      loads.push("#{name}#{k} = load_#{name}_f16(&a#{a}[#{first} + n * #{turn}], #{far}, #{rows});")
    end
  end
  say(b, "for (var n = 0; n < #{at.count}; n = n + 16) {")
  b.now[0].depth += 1
  for name in ["left", "right"]
    for k in 0...GRIDS
      say(b, "var #{name}#{k}: #{name}_f16;")
    end
  end
  say(b, "if (#{tests.join(" && ")}) {")
  b.now[0].depth += 1
  for line in loads
    say(b, line)
  end
  b.now[0].depth -= 1
  say(b, "} else {")
  b.now[0].depth += 1
  say(b, "barrier();")
  say(b, "for (var m = lane; m < #{GRIDS * 256}; m = m + #{LANES}) {")
  b.now[0].depth += 1
  for i in 0...2
    across = at.row
    start = "u.start + select(r0, r1"
    e = g.row
    if i == 1
      across = at.column
      start = "u.start2 + select(c0, c1"
      e = g.column
    end
    say(b, "var x#{i} = 0.0;")
    say(b, "if (m % 16 < #{at.count} - n) {")
    b.now[0].depth += 1
    vars = [
      NamedValue.new(across, "#{start}, m >= 256) + m / 16 % 16"),
      NamedValue.new(at.counter, "#{at.first} + n + m % 16")
    ]
    x = _there(s, b, g, e, vars)
    say(b, "x#{i} = #{x};")
    b.now[0].depth -= 1
    say(b, "}")
    say(b, "sides[m + #{i * GRIDS * 256}] = f16(x#{i});")
  end
  b.now[0].depth -= 1
  say(b, "}")
  say(b, "barrier();")
  for i in 0...2
    name = of_two(i == 0, "left", "right")
    for k in 0...GRIDS
      say(b, "#{name}#{k} = load_#{name}_f16(&sides[#{(i * GRIDS + k) * 256}], 16, #{1 - i});")
    end
  end
  b.now[0].depth -= 1
  say(b, "}")
  for r in 0...GRIDS
    for c in 0...GRIDS
      say(b, "g#{r}#{c} = add_products(left#{r}, right#{c}, g#{r}#{c});")
    end
  end
  b.now[0].depth -= 1
  say(b, "}")
  "var<workgroup> sides: array<f16, #{2 * GRIDS * 256}>;"
end

# How many blocks a group reads the scales of at a time, and how many it has in its
# registers.
const _BLOCKS = 8
const _AHEAD = 4

# A side of a product of bytes: the array, where its two matrices start, by four, and
# how much further those of the next row or column and of the next block are.
struct ByteSide
  name: String
  array: Int
  starts: String[]
  far: String
  block: String
end

# Sums of products of numbers of 8 bits, by blocks that have scales. A group reads the
# scales of some blocks at a time.
def _bytes(s: Shader, b: Pen, g: Grid, at: GridSpots) -> String
  x = g.bytes
  return "" if x == nil

  wide = GRIDS * GRID_SIDE
  inner = card_var(b, x.var)
  base = [
    NamedValue.new(at.row, "u.start + row"),
    NamedValue.new(at.column, "u.start2 + column"),
    NamedValue.new(at.counter, at.first),
    NamedValue.new(inner, "0")
  ]
  let loads: ByteSide[] = []
  for right in [false, true]
    e = g.row
    var = at.row_var
    across = at.row
    from = "u.start + row"
    if right
      e = g.column
      var = at.column_var
      across = at.column
      from = "u.start2 + column"
    end
    let place: Int[] = []
    match s.m.exprs[e].form
      TForm.Index(arr, i) => begin
        place = [arr, i]
      end
      _ => return "",
    end
    a = array_on(s, b, place[0])
    return "" if a < 0 or not s.inside.has_key(e) or s.arrays[a].writes
    return "" if grid_step(g, place[1], x.var) != 1 or not grid_even?(g, place[1], x.var)
    return "" if grid_step(g, place[1], var) == 0

    first = _there(s, b, g, place[1], base)
    further = _there(s, b, g, place[1], _one_more(base, across, from))
    far = keep_as(b, "(#{further} - #{first}) / 4")
    further = _there(s, b, g, place[1], _one_more(base, at.counter, at.first))
    block = keep_as(b, "(#{further} - #{first}) / 4")
    let starts: String[] = []
    for k in 0...GRIDS
      spot = of_two(right, "c#{k} - column", "r#{k} - row")
      starts.push(keep_as(b, "#{first} / 4 + (#{spot}) * #{far}"))
    end
    loads.push(ByteSide.new(of_two(right, "right", "left"), a, starts, far, block))
  end
  # The memory is slow to answer: a turn asks for the numbers of several blocks, then
  # works on them.
  for ahead in [_AHEAD, 1]
    first = "0"
    first = "#{at.count} / #{_AHEAD} * #{_AHEAD}" if ahead == 1
    say(b, "for (var n = #{first}; n + #{ahead} <= #{at.count}; n = n + #{ahead}) {")
    b.now[0].depth += 1
    say(b, "if (n % #{_BLOCKS} == 0) {")
    b.now[0].depth += 1
    say(b, "barrier();")
    # Some of these may come after the last block: nothing uses them.
    _scales(s, b, g, at, "by_row", x.by_row, at.row, "u.start + select(r0, r1")
    _scales(s, b, g, at, "by_column", x.by_column, at.column, "u.start2 + select(c0, c1")
    say(b, "barrier();")
    b.now[0].depth -= 1
    say(b, "}")
    parts = x.count / GRID_SIDE
    for k in 0...ahead
      for part in 0...parts
        for side in loads
          rows = of_two(side.name == "left", "1", "0")
          for i in 0...GRIDS
            from = "#{side.starts[i]} + (n + #{k}) * #{side.block} + #{part * GRID_SIDE / 4}"
            load = "load_#{side.name}_i8(&a#{side.array}[#{from}], #{side.far}, #{rows})"
            say(b, "let #{side.name}#{i}_#{k}_#{part} = #{load};")
          end
        end
      end
    end
    for k in 0...ahead
      # The scale of a row is the same for all its columns.
      for side in 0...2
        name = of_two(side == 0, "by_row", "by_column")
        next if side == 0 and x.by_row.empty? or side == 1 and x.by_column.empty?

        for i in 0...GRIDS
          from = "(n + #{k}) % #{_BLOCKS} * #{wide} + #{i * GRID_SIDE}"
          say(b, "let #{name}#{i}_#{k} = load_sums_f32(&#{name}[#{from}], 0, #{side});")
        end
      end
      for r in 0...GRIDS
        for c in 0...GRIDS
          say(b, "var p#{r}#{c}_#{k} = sums_i32(0);")
          for part in 0...parts
            product = "add_products(left#{r}_#{k}_#{part}, right#{c}_#{k}_#{part}, p#{r}#{c}_#{k})"
            say(b, "p#{r}#{c}_#{k} = #{product};")
          end
          by = ""
          by += " * by_row#{r}_#{k}" unless x.by_row.empty?
          by += " * by_column#{c}_#{k}" unless x.by_column.empty?
          say(b, "g#{r}#{c} = g#{r}#{c} + sums_f32(p#{r}#{c}_#{k})#{by};")
        end
      end
    end
    b.now[0].depth -= 1
    say(b, "}")
  end
  size = _BLOCKS * wide
  "var<workgroup> by_row: array<f32, #{size}>;\nvar<workgroup> by_column: array<f32, #{size}>;"
end

# Reads the scales of some blocks, for the rows or for the columns.
def _scales(s: Shader, b: Pen, g: Grid, at: GridSpots, name: String, all: Int[], across: String, start: String)
  return if all.empty?

  for k in 0..._BLOCKS
    vars = [
      NamedValue.new(across, "#{start}, lane >= 16) + lane % 16"),
      NamedValue.new(at.counter, "#{at.first} + n + #{k}")
    ]
    let value: String[] = []
    for e in all
      value.push(_there(s, b, g, e, vars))
    end
    say(b, "#{name}[lane + #{k * GRIDS * GRID_SIDE}] = #{value.join(" * ")};")
  end
end
