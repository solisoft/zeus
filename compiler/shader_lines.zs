# The lines of a loop for the graphics card, in WGSL, and its loops inside: see
# `card.zs`.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./rows.zs"
import "./gen.zs"
import "./sums.zs"
import "./bounds.zs"
import "./tiles.zs"
import "./lifted.zs"
import "./strides.zs"
import "./shader.zs"

# What the turns of a loop do not have to check, once it is good at both ends.
struct Nest
  steps: Stride
  # Whole numbers that go by equal steps.
  all: Int[]
  places: Element[]
  inner: InnerLoop[]
end

# A loop inside: from where to where, is the end one of its turns, how many it may
# have, and what each one does.
struct InnerLoop
  from: Int
  to: Int
  inclusive: Bool
  most: Int
  body: Int[]
  nest: Nest
end

# How a loop is written: its variable, what counts, the first number, the last one,
# and how the two are compared.
struct LoopText
  var: Int
  v: String
  i: String
  first: String
  last: String
  test: String
  # The two numbers, when the program has them.
  known: Int[]
  body: Int[]
  # What comes before the loop.
  here: Int[]
end

# ---- what comes before a loop -----------------------------------------------

# The elements that each turn of a loop uses, at an index that goes by equal steps.
def _each_turn(s: Shader, steps: Stride, body: Int[]) -> Element[]
  let out: Element[] = []
  for x in always(s.m, body)
    v = var_of(s.m, x.arr)
    next if v < 0 or steps.set.has_key(v) or (whole_of(s.m, x.at) ?? 0) < 0
    next if moves(steps, x.at) == WILD or s.inside.has_key(x.place)

    out.push(x)
  end
  out
end

# The whole numbers of a loop that go by equal steps, such as `i * n + k`, or that do
# not change. Each is the largest one of its kind.
def _by_steps(s: Shader, steps: Stride, body: Int[]) -> Int[]
  let out: Int[] = []
  let inside: Hash<Int, Bool> = {}
  # What is around comes before what is inside.
  walk(s.m, body) do |n|
    match n
      Node.Expr(e) => begin
        sides = sides_of(s.m, e)
        if sides != nil and moves(steps, e) != WILD
          inside[sides.left] = true
          inside[sides.right] = true
          out.push(e) if not inside.has_key(e) and not s.sure.has_key(e)
        end
      end
      _ => begin
      end
    end
  end
  out
end

def _no_loops(s: Shader) -> InnerLoop[]
  []
end

# What a loop can check before its first turn, with the loops that each of its turns
# has: those between two numbers that it does not change.
def nest_of(s: Shader, steps: Stride, body: Int[], deep: Int) -> Nest
  inner = _no_loops(s)
  nest = Nest.new(steps, _by_steps(s, steps, body), _each_turn(s, steps, body), inner)
  return nest if deep == 0

  for i in always_loops(s.m, body)
    match s.m.stmts[body[i]]
      TStmtForm.ForRange(var, from, to, inclusive, lines) => begin
        next if moves(steps, from) != STILL or moves(steps, to) != STILL

        one = nest_of(s, stride_with(steps, var, lines), lines, deep - 1)
        one = Nest.new(one.steps, one.all.filter { |e| moves(steps, e) == WILD }, one.places, one.inner)
        next if not s.ahead and empty_nest?(one)

        most = most_turns(s.m, body.slice(0, i), lines)
        most = 0x7fffffff if most < 0
        inner.push(InnerLoop.new(from, to, inclusive, most, lines, one))
      end
      _ => begin
      end
    end
  end
  nest
end

def empty_nest?(n: Nest) -> Bool
  n.all.empty? and n.places.empty? and n.inner.empty?
end

# They fit in 32 bits all along if they do at both ends of the loop. Gives those that
# the loop does not have to check.
def _check_ends(s: Shader, b: Pen, nest: Nest, first: String, last: String, inclusive: Bool) -> Int[]
  say(b, "if (#{first} #{of_two(inclusive, "<=", "<")} #{last}) {")
  b.now[0].depth += 1
  _check(s, b, nest, first, last, inclusive)
  b.now[0].depth -= 1
  say(b, "}")
  trust(s, nest)
end

# What the code has no need to check from here on.
def trust(s: Shader, nest: Nest) -> Int[]
  let new_: Int[] = []
  for e in nest.all
    walk_expr(s.m, e) do |n|
      match n
        Node.Expr(one) => begin
          unless s.sure.has_key(one)
            s.sure[one] = true
            new_.push(one)
          end
        end
        _ => begin
        end
      end
    end
  end
  for x in nest.places
    s.inside[x.place] = true
    new_.push(x.place)
  end
  for i in nest.inner
    s.seen[_key(i.body)] = i.most if s.ahead
    for e in trust(s, i.nest)
      new_.push(e)
    end
  end
  new_
end

# What a loop is known by: the first line of its turns.
def _key(body: Int[]) -> Int
  return -1 if body.empty?

  body[0]
end

def _same_names(names: Hash<String, String>) -> Hash<String, String>
  let out: Hash<String, String> = {}
  for name in names
    out[name] = names[name]
  end
  out
end

# What a turn computes once, for what comes before the first one.
def _stand_once(s: Shader, b: Pen, once: VarValue[])
  for x in once
    for lane in lanes_of_var(b, x.var)
      stand(b, lane)
      name = card_var(b, x.var)
      value = keep_as(b, card_expr(s, b, x.value))
      b.now[0].once[name] = value
    end
  end
end

# The checks at both ends of a loop that has a turn, and at both ends of those inside
# each time.
def _check(s: Shader, b: Pen, nest: Nest, first: String, end_: String, inclusive: Bool)
  last = end_
  last = "#{last} - 1" unless inclusive
  once = b.now[0].once
  checks = b.now[0].checks
  b.now[0].checks = true
  for at in [first, last]
    b.now[0].once = _same_names(once)
    v = card_var(b, nest.steps.var)
    say(b, "#{v} = #{at};")
    _stand_once(s, b, nest.steps.once)
    let seen: Hash<String, Bool> = {}
    for e in nest.all
      for lane in lanes_of_expr(s.m, b, e)
        stand(b, lane)
        x = card_expr(s, b, e)
        say(b, "_ = #{x};") unless seen.has_key(x)
        seen[x] = true
      end
    end
    for one in nest.places
      a = array_on(s, b, one.arr)
      next if a < 0

      for lane in lanes_of_expr(s.m, b, one.at)
        stand(b, lane)
        x = "u32(#{card_expr(s, b, one.at)}) >= u.len#{a}"
        say(b, "if (#{x}) { fail(); }") unless seen.has_key(x)
        seen[x] = true
      end
    end
    for i in nest.inner
      from = keep_as(b, card_expr(s, b, i.from))
      to = keep_as(b, card_expr(s, b, i.to))
      say(b, "if (#{from} #{of_two(i.inclusive, "<=", "<")} #{to}) {")
      b.now[0].depth += 1
      _check(s, b, i.nest, from, to, i.inclusive)
      b.now[0].depth -= 1
      say(b, "}")
    end
  end
  b.now[0].once = once
  b.now[0].checks = checks
end

# Starts to write a loop, after which `_stop_loop` puts what its turns would compute
# again each time before it.
def _start_loop(s: Shader, b: Pen, line: Int) -> Int
  let sets: Hash<Int, Bool> = {}
  walk(s.m, [line]) do |n|
    match n
      Node.Sets(v, _) => begin
        sets[v] = true
      end
      _ => begin
      end
    end
  end
  enter_turns(b.lifted, sets)
  b.text.length
end

def _stop_loop(b: Pen, from: Int)
  inside = cut(b.text, from)
  for x in leave_turns(b.lifted)
    say(b, "let #{x.name} = #{x.value};")
  end
  add(b.text, inside)
end

# ---- the turns of a loop ----------------------------------------------------

# The turns of a loop, one after the other.
def _count_turns(s: Shader, b: Pen, t: LoopText)
  return if _by_words?(s, b, t)

  let steps: Int[] = []
  if t.test == "<" and t.known.empty? and reads_arrays?(s.m, t.body)
    cost = cost_of(s.m, t.body)
    if cost >= 0 and cost <= 28 and not b.now[0].tiled
      # The memory of a card gives 64 or 128 bytes at a time. When thousands of turns
      # each take four numbers of theirs, it can have to give the same ones again: the
      # others needed the room in between.
      steps = [16, 4]
    elsif cost >= 0 and cost <= 80
      # A card reads four elements that follow as fast as one, and the drivers put
      # such reads together.
      steps = [4]
    end
  end
  unless steps.empty?
    _many_turns(s, b, t, steps)
    return
  end
  say(b, "for (var #{t.i} = #{t.first}; #{t.i} #{t.test} #{t.last}; #{t.i}++) {")
  b.now[0].depth += 1
  say(b, "#{t.v} = #{t.i};")
  # The one after the last may not exist.
  if t.test == "<=" and not s.seen.has_key(_key(t.body))
    say(b, "if (#{t.i} == 2147483647) { fail(); break; }")
  end
  _one_turn(s, b, t.body)
  b.now[0].depth -= 1
  say(b, "}")
end

# Several turns at once, then those that are left.
def _many_turns(s: Shader, b: Pen, t: LoopText, steps: Int[])
  n = "n#{new_count(b)}"
  say(b, "let #{n} = select(0u, u32(#{t.last}) - u32(#{t.first}), #{t.first} < #{t.last});")
  twos = _twos(s, b, t)
  even = ""
  even = _even_places(s, b, t, twos) unless twos.keys.empty?
  run = b.now[0].run
  old = b.now[0].twos
  b.now[0].run = -1
  start = "0u"
  for many in steps + [1]
    end_ = n
    end_ = "(#{n} & #{0x100000000 - many}u)" if many > 1
    apart = even != "" and many > 1
    ways = 1
    ways = 2 if apart
    for way in 0...ways
      if apart
        say(b, of_two(way == 0, "if (#{even}) {", "} else {"))
      end
      say(b, "for (var #{t.i} = #{start}; #{t.i} < #{end_}; #{t.i} = #{t.i} + #{many}u) {")
      b.now[0].depth += 1
      for turn in 0...many
        say(b, "#{t.v} = #{t.first} + i32(#{t.i} + #{turn}u);")
        b.now[0].run = -1
        if apart and way == 0
          b.now[0].run = turn
          b.now[0].twos = twos
        end
        _one_turn(s, b, t.body)
      end
      b.now[0].run = -1
      b.now[0].depth -= 1
      say(b, "}")
    end
    say(b, "}") if apart
    start = end_
  end
  b.now[0].run = run
  b.now[0].twos = old
end

# The elements of 16 bits that a loop reads from one to the next. A word of the card
# has two of them.
def _twos(s: Shader, b: Pen, t: LoopText) -> Hash<Int, Bool>
  m = s.m
  steps = stride_of(m, t.var, t.body)
  let all: Int[][] = []
  walk(m, t.body) do |n|
    match n
      Node.Expr(e) => begin
        match m.exprs[e].form
          TForm.Index(arr, at) => begin
            if array_ty?(m.types, m.exprs[arr].ty)
              item = item_ty(m.types, m.exprs[arr].ty)
              half = item == FLOAT16 or item == INT16
              all.push([arr, e]) if half and s.inside.has_key(e) and by_one?(steps, at)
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
  let found: Hash<Int, Bool> = {}
  for x in all
    a = array_on(s, b, x[0])
    next if a < 0

    s.arrays[a].twos = true
    found[x[1]] = true
  end
  found
end

# Do all these start at an even place? What says it in the code.
def _even_places(s: Shader, b: Pen, t: LoopText, twos: Hash<Int, Bool>) -> String
  let all: Int[] = []
  walk(s.m, t.body) do |n|
    match n
      Node.Expr(e) => begin
        match s.m.exprs[e].form
          TForm.Index(_, at) => all.push(at) if twos.has_key(e),
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
  end
  say(b, "#{t.v} = #{t.first};")
  # As in the checks before a loop: no turn has set its variables yet.
  once = b.now[0].once
  checks = b.now[0].checks
  b.now[0].once = _same_names(once)
  b.now[0].checks = true
  _stand_once(s, b, stride_of(s.m, t.var, t.body).once)
  at = _at_places(s, b, all)
  b.now[0].once = once
  b.now[0].checks = checks
  keep_as(b, "((#{at.join(" | ")}) & 1) == 0")
end

# These indexes for all the lanes, each once and in order.
def _at_places(s: Shader, b: Pen, all: Int[]) -> String[]
  let seen: Hash<String, Bool> = {}
  for e in all
    for lane in lanes_of_expr(s.m, b, e)
      stand(b, lane)
      seen[card_expr(s, b, e)] = true
    end
  end
  seen.keys.sort
end

# A loop that fills whole words with numbers of 8 bits: it writes four of them at
# once. One by one, each has to spare the others of its word.
def _by_words?(s: Shader, b: Pen, t: LoopText) -> Bool
  return false if t.known.empty? or t.body.empty?

  first = t.known[0]
  last = t.known[1]
  return false if first % 4 != 0 or last <= first or last % 4 != 0

  match s.m.stmts[t.body[-1]]
    TStmtForm.Store(arr, at, path, value, _) => begin
      before = t.body.slice(0, t.body.length - 1)
      return false if t.test != "<" or not _bytes?(s.m, arr) or not path.empty? or b.now[0].tiled
      return false unless before.all? { |x| _sets?(s.m, x) }

      steps = stride_of(s.m, t.var, t.body)
      return false unless by_four?(s.m, at, t.var, true, b.ones) and by_one?(steps, at) and s.inside.has_key(arr)

      # What it reads of the same array would come from before the four.
      let used: Int[] = []
      walk(s.m, before) { |n| _note_array(s.m, n, used) }
      walk_expr(s.m, at) { |n| _note_array(s.m, n, used) }
      walk_expr(s.m, value) { |n| _note_array(s.m, n, used) }
      a = array_on(s, b, arr)
      return false if a < 0 or used.any? { |e| array_on(s, b, e) == a }

      s.arrays[a].writes = true
      s.arrays[a].words = true
      say(b, "for (var #{t.i} = #{first}; #{t.i} < #{last}; #{t.i} = #{t.i} + 4) {")
      b.now[0].depth += 1
      place = ""
      let parts: String[] = []
      for turn in 0...4
        say(b, "#{t.v} = #{t.i} + #{turn};")
        card_turns(s, b, before)
        place = keep_as(b, card_expr(s, b, at)) if turn == 0
        parts.push(keep_as(b, card_expr(s, b, value)))
      end
      say(b, "word#{a}(#{place}, #{parts.join(", ")});")
      b.now[0].depth -= 1
      say(b, "}")
      true
    end
    _ => false,
  end
end

def _bytes?(m: Module, arr: Int) -> Bool
  ty = m.exprs[arr].ty
  return false unless array_ty?(m.types, ty)

  item = item_ty(m.types, ty)
  item == INT8 or item == BYTE
end

def _sets?(m: Module, s: Int) -> Bool
  match m.stmts[s]
    TStmtForm.Set(_, _, _) => true,
    _ => false,
  end
end

def _note_array(m: Module, n: Node, out: Int[])
  match n
    Node.Expr(e) => out.push(e) if array_ty?(m.types, m.exprs[e].ty),
    _ => begin
    end
  end
end

# One turn of a loop inside, for each lane of a tile.
def _one_turn(s: Shader, b: Pen, body: Int[])
  if b.now[0].tiled
    card_tile(s, b, body)
  else
    card_turns(s, b, body)
  end
end

# ---- totals of small numbers ------------------------------------------------

# The totals of small numbers that a loop computes, and nothing else.
def _totals(s: Shader, body: Int[]) -> SmallSum[]
  let sure: Hash<Int, Bool> = {}
  for e in s.sure
    sure[e] = true
  end
  walk(s.m, body) do |n|
    match n
      Node.Expr(e) => begin
        match s.m.exprs[e].form
          TForm.Index(_, at) => begin
            sure[at] = true if s.inside.has_key(e)
          end
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
  end
  found = find_sums(s.m, body, Sure.new(sure, sure, {}))
  return [] unless found.all? { |t| t.most <= SMALL }

  found
end

# How many numbers there are from one to another, both included.
def _between(first: Int, last: Int) -> Int
  try
    return last - first + 1
  catch
    return 0x7fffffffffffffff if last > first

    return -0x7fffffffffffffff
  end
end

# A loop with such totals, in parts: before each one, it checks that there is room for
# all that the part can add, and then no addition checks it.
def _add_up(s: Shader, b: Pen, t: LoopText, totals: SmallSum[])
  most = totals.map { |x| x.most }.max ?? 1
  part = (1 << 26) / most / 4 * 4
  k = new_count(b)
  seen = s.seen.get(_key(t.body))
  if t.test == "<=" and seen == nil
    # The one after the last may not exist.
    say(b, "if (#{t.last} == 2147483647) { fail(); }")
  end
  more = of_two(t.test == "<=", " + 1", "")
  say(b, "let all#{k} = select(0, #{t.last} - #{t.first}#{more}, #{t.first} #{t.test} #{t.last});")
  say(b, "if (all#{k} < 0) { fail(); }") if seen == nil and t.known.empty?
  # With numbers in the program, there is often one part.
  turns = seen
  turns = _between(t.known[0], t.known[1]) unless t.known.empty?
  # All that the loop adds has room, from what the totals start with.
  room = most_turns(s.m, t.here, t.body)
  all_fit = turns != nil and room >= 0 and (turns ?? 0) <= room
  alone_ = all_fit or not t.known.empty? and (turns ?? 0) <= part
  from = t.first
  n = "all#{k}"
  if alone_
    say(b, "if (true) {")
  else
    say(b, "for (var p#{k} = 0; p#{k} < all#{k} && !bad; p#{k} = p#{k} + min(all#{k} - p#{k}, #{part})) {")
    from = "(#{t.first} + p#{k})"
  end
  b.now[0].depth += 1
  n = keep_as(b, "min(all#{k} - p#{k}, #{part})") unless alone_
  unless all_fit
    for total in totals
      for lane in lanes_of_var(b, total.var)
        stand(b, lane)
        sum = card_var(b, total.var)
        say(b, "if (u32(abs(#{sum})) + u32(#{n}) * #{total.most}u > 2147483647u) { fail(); }")
      end
    end
  end
  let plain_: Int[] = []
  for line in t.body
    match s.m.stmts[line]
      TStmtForm.Set(var, _, value) => plain_.push(value) if totals.any? { |x| x.var == var },
      _ => begin
      end
    end
  end
  for e in plain_
    s.sure[e] = true
  end
  done = _four_by_four(s, b, t, from, n, k)
  say(b, "for (var i#{k} = #{done}; i#{k} < #{n}; i#{k}++) {")
  b.now[0].depth += 1
  say(b, "#{t.v} = #{from} + i#{k};")
  _one_turn(s, b, t.body)
  b.now[0].depth -= 1
  say(b, "}")
  for e in plain_
    s.sure.delete(e)
  end
  b.now[0].depth -= 1
  say(b, "}")
end

# A sum of products that goes by four.
struct Fours
  total: Int
  # Is it added?
  more: Bool
  how: String
  # The two arrays on the card, and the index of each.
  a: Int
  a_at: Int
  b: Int
  b_at: Int
end

# Writes the turns that go by four, when there are some: gives how many turns are
# done.
def _four_by_four(s: Shader, b: Pen, t: LoopText, from: String, n: String, k: Int) -> String
  f = _fours(s, b, t.var, t.body)
  return "0" if f == nil

  # The words of the two arrays go together, when both start with one.
  done = "d#{k}"
  say(b, "var #{done} = 0;")
  say(b, "#{t.v} = #{from};")
  whole = not t.known.empty? and t.known[0] % 4 == 0
  at = _at_places(s, b, [f.a_at, f.b_at].filter { |e| not by_four?(s.m, e, t.var, whole, b.ones) })
  test = "true"
  test = "((#{at.join(" | ")}) & 3) == 0" unless at.empty?
  say(b, "if (#{test}) {")
  b.now[0].depth += 1
  say(b, "#{done} = #{n} - (#{n} & 3);")
  say(b, "for (var k#{k} = 0; k#{k} < #{n} - 3; k#{k} = k#{k} + 4) {")
  b.now[0].depth += 1
  say(b, "#{t.v} = #{from} + k#{k};")
  forget_loads(b)
  for lane in lanes_of_var(b, f.total)
    stand(b, lane)
    s.arrays[f.a].fours = true
    x = load_once(b, "four#{f.a}(#{card_expr(s, b, f.a_at)})")
    s.arrays[f.b].fours = true
    y = load_once(b, "four#{f.b}(#{card_expr(s, b, f.b_at)})")
    sum = card_var(b, f.total)
    say(b, "#{sum} = #{sum} #{of_two(f.more, "+", "-")} #{f.how}(#{x}, #{y});")
  end
  forget_loads(b)
  b.now[0].depth -= 1
  say(b, "}")
  b.now[0].depth -= 1
  say(b, "}")
  done
end

# `total += xs[i] * ys[i]`, where both have numbers of 8 bits and go from one to the
# next: a card has an instruction for four of them.
def _fours(s: Shader, b: Pen, var: Int, body: Int[]) -> Fours?
  return nil if body.length != 1

  m = s.m
  match m.stmts[body[0]]
    TStmtForm.Set(total, _, value) => begin
      sides = sides_of(m, value)
      return nil if sides == nil or sides.op != BinOp.Add and sides.op != BinOp.Sub

      added = sides.left
      added = sides.right if var_of(m, sides.left) == total
      product = sides_of(m, added)
      return nil if product == nil or product.op != BinOp.Mul

      steps = stride_of(m, var, body)
      x = _byte_element(s, steps, product.left)
      y = _byte_element(s, steps, product.right)
      return nil if x == nil or y == nil

      how = "dot4"
      how = "udot4" if m.exprs[x.place].ty == BYTE
      return nil if m.exprs[x.place].ty != m.exprs[y.place].ty

      first = array_on(s, b, x.arr)
      return nil if first < 0

      second = array_on(s, b, y.arr)
      return nil if second < 0

      Fours.new(total, sides.op == BinOp.Add, how, first, x.at, second, y.at)
    end
    _ => nil,
  end
end

# An element of 8 bits that needs no check, and goes from one to the next.
def _byte_element(s: Shader, steps: Stride, e: Int) -> Element?
  match s.m.exprs[e].form
    TForm.Builtin(op, args) => begin
      e = args[0] if op == Builtin.Widen
    end
    _ => begin
    end
  end
  ty = s.m.exprs[e].ty
  match s.m.exprs[e].form
    TForm.Index(arr, at) => begin
      return nil if ty != INT8 and ty != BYTE or not s.inside.has_key(e) or not by_one?(steps, at)

      Element.new(arr, at, e)
    end
    _ => nil,
  end
end

# ---- tiles ------------------------------------------------------------------

# The lines for all the lanes of a tile: each line for one lane after the other, or
# once when it gives the same to all of them.
def card_tile(s: Shader, b: Pen, lines: Int[])
  for i in 0...lines.length
    b.now[0].here = lines
    b.now[0].here_end = i
    forget_loads(b)
    match s.m.stmts[lines[i]]
      TStmtForm.Set(var, _, _) => begin
        for lane in lanes_of_var(b, var)
          stand(b, lane)
          card_line(s, b, lines[i])
        end
      end
      _ => card_line(s, b, lines[i]),
    end
  end
  forget_loads(b)
end

# The last lines of a tile, in a loop on its lanes. Each one starts with what the
# lines `before` left it.
def one_by_one(s: Shader, b: Pen, row: Int, column: Int, before: Int[], lines: Int[])
  m = s.m
  let set: Hash<Int, Bool> = {}
  walk(m, before) do |n|
    match n
      Node.Sets(v, _) => begin
        set[v] = true
      end
      _ => begin
      end
    end
  end
  let used: Hash<Int, Bool> = {}
  walk(m, lines) do |n|
    match n
      Node.Sets(v, _) => begin
        used[v] = true if set.has_key(v)
      end
      Node.Expr(e) => begin
        v = var_of(m, e)
        used[v] = true if set.has_key(v)
      end
      _ => begin
      end
    end
  end
  let start: String[] = []
  for v in used.keys.sort
    let names: String[] = []
    for lane in lanes_of_var(b, v)
      stand(b, lane)
      names.push(card_var(b, v))
    end
    ty = card_ty(s, m.fns[b.fn_].vars[v].ty)
    say(b, "var l#{v} = array<#{ty}, #{names.length}>(#{names.join(", ")});")
    lane = case b.on.get(v, 0)
    when ON_BOTH then "lane"
    when ON_ROW then "lane / #{TILE}"
    when ON_COLUMN then "lane % #{TILE}"
    else "0"
    end
    start.push("v#{v} = l#{v}[#{lane}];")
  end
  b.now[0].tiled = false
  r = card_var(b, row)
  c = card_var(b, column)
  # A card writes four elements that follow as fast as one. So a whole tile has code
  # of its own, without a test before each lane, and goes along the elements that
  # follow.
  down = lines.any? { |x| _stores_down?(m, row, lines, x) }
  whole = "row + #{TILE} <= i32(u.turns) && column + #{TILE} <= i32(u.turns2)"
  for test in [false, true]
    say(b, of_two(test, "} else {", "if (#{whole}) {"))
    b.now[0].depth += 1
    say(b, "for (var n = 0; n < #{TILE * TILE}; n++) {")
    b.now[0].depth += 1
    say(b, "let lane = #{of_two(down, "n / #{TILE} + n % #{TILE} * #{TILE}", "n")};")
    say(b, "let r = row + lane / #{TILE};")
    say(b, "let c = column + lane % #{TILE};")
    say(b, "if (r >= i32(u.turns) || c >= i32(u.turns2)) { continue; }") if test
    say(b, "#{r} = u.start + r;")
    say(b, "#{c} = u.start2 + c;")
    for line in start
      say(b, line)
    end
    # A `next` leaves it.
    say(b, "loop {")
    card_block(s, b, lines)
    say(b, "  break;")
    say(b, "}")
    b.now[0].depth -= 1
    say(b, "}")
    b.now[0].depth -= 1
  end
  say(b, "}")
  b.now[0].tiled = true
end

def _stores_down?(m: Module, row: Int, lines: Int[], s: Int) -> Bool
  match m.stmts[s]
    TStmtForm.Store(_, at, _, _, _) => by_one?(stride_of(m, row, lines), at),
    _ => false,
  end
end

# How many elements of each array does a turn write, whatever happens?
def note_filled(s: Shader, lines: Int[])
  m = s.m
  values = values_of(m, lines)
  let places: Hash<Int, Int[]> = {}
  for line in lines
    break if leaves_turn?(m, line)

    match m.stmts[line]
      TStmtForm.Store(arr, at, path, _, _) => begin
        v = var_of(m, arr)
        next if v < 0 or not path.empty?

        if places.has_key(v)
          places[v].push(at)
        else
          places[v] = [at]
        end
      end
      _ => begin
      end
    end
  end
  for i in 0...s.arrays.length
    next if s.arrays[i].reads

    s.arrays[i].whole = filled_by(values, places.get(s.arrays[i].var) ?? [])
  end
end

# ---- lines ------------------------------------------------------------------

def card_turns(s: Shader, b: Pen, body: Int[])
  b.now[0].loops += 1
  card_lines(s, b, body)
  b.now[0].loops -= 1
end

def card_block(s: Shader, b: Pen, body: Int[])
  b.now[0].depth += 1
  card_lines(s, b, body)
  b.now[0].depth -= 1
end

def card_lines(s: Shader, b: Pen, body: Int[])
  for i in 0...body.length
    b.now[0].here = body
    b.now[0].here_end = i
    card_line(s, b, body[i])
  end
end

def _path_text(path: Int[]) -> String
  path.map { |n| ".f#{n}" }.join("")
end

def card_line(s: Shader, b: Pen, line: Int)
  m = s.m
  match m.stmts[line]
    TStmtForm.Set(var, path, value) => _set_on(s, b, var, path, value),
    TStmtForm.Store(arr, at, path, value, _) => begin
      unless path.empty?
        refuse_card(s, m.exprs[arr].at, NUMBERS_ONLY, "use one array for each field")
        return
      end
      a = array_on(s, b, arr)
      return if a < 0

      s.arrays[a].writes = true
      v = card_list(s, b, [at, value])
      v[0] = index_on(s, b, arr, at) if (whole_of(m, at) ?? 0) < 0
      from = var_of(m, value)
      say(b, "if (v#{from} == #{LEAST} || v#{from} == 2147483647) { fail(); }") if b.firsts.includes?(from)
      how = of_two(s.inside.has_key(arr), "put", "set")
      say(b, "#{how}#{a}(#{v[0]}, #{v[1]});")
    end
    TStmtForm.Value(e) => begin
      return if m.exprs[e].form == TForm.Nothing

      x = card_expr(s, b, e)
      if m.exprs[e].ty != VOID
        say(b, "_ = #{x};")
      elsif x != ""
        say(b, "#{x};")
      end
    end
    TStmtForm.If(cond, yes, no) => begin
      x = card_expr(s, b, cond)
      say(b, "if (#{x}) {")
      card_block(s, b, yes)
      unless no.empty?
        say(b, "} else {")
        card_block(s, b, no)
      end
      say(b, "}")
    end
    TStmtForm.While(cond, body, _) => begin
      from = _start_loop(s, b, line)
      say(b, "loop {")
      b.now[0].depth += 1
      say(b, "if (bad || endless()) { break; }")
      x = card_expr(s, b, cond)
      say(b, "if (!#{x}) { break; }")
      card_turns(s, b, body)
      b.now[0].depth -= 1
      say(b, "}")
      _stop_loop(b, from)
    end
    TStmtForm.ForRange(var, from, to, inclusive, body) => _range_on(s, b, line, var, from, to, inclusive, body),
    TStmtForm.ForEach(var, index, arr, body) => _each_on(s, b, line, var, index, arr, body),
    TStmtForm.Arena(body) => card_lines(s, b, body),
    TStmtForm.Return(e) => begin
      if e == nil
        say(b, "return;")
      else
        x = card_expr(s, b, e)
        say(b, "return #{x};")
      end
    end
    TStmtForm.Break => say(b, "break;"),
    # A turn is a loop that runs once.
    TStmtForm.Next => say(b, of_two(b.now[0].loops == 0, "break;", "continue;")),
    TStmtForm.ForHash(_, _, hash, _) => begin
      has_ty?(s, m.exprs[hash].ty, m.exprs[hash].at)
    end
    TStmtForm.Parallel(p) => begin
      help = "use `for` for the loop inside"
      refuse_card(s, m.loops[p].at, "a turn on the graphics card runs in order", help)
    end
    TStmtForm.Catch(_, _, _, _, at) => _no_try(s, at),
    TStmtForm.Finally(_, _, _, at) => _no_try(s, at),
  end
end

def _no_try(s: Shader, at: Span)
  refuse_card(s, at, "a turn on the graphics card cannot catch an error", "put the `try` around the loop")
end

def _set_on(s: Shader, b: Pen, var: Int, path: Int[], value: Int)
  m = s.m
  n = whole_of(m, value)
  # The largest total starts from the smallest number. One that is still there at the
  # end has seen no turn: the cores know what to do.
  if b.now[0].total and n != nil and (n == 0x7fffffffffffffff or n == 0x8000000000000000)
    v = card_var(b, var)
    b.firsts.push(var)
    say(b, "#{v} = #{of_two(n < 0, LEAST, "2147483647")};")
    return
  end
  at = m.exprs[value].at
  one = m.fns[b.fn_].vars[var]
  # Another name for an array, that the compiler gives to go through it.
  if array_ty?(m.types, m.exprs[value].ty) and one.set_by == SetBy.Loop
    a = array_on(s, b, value)
    b.arrays[var] = a if a >= 0
    return
  end
  x = card_expr(s, b, value)
  return unless has_ty?(s, one.ty, at)

  v = card_var(b, var)
  say(b, "#{v}#{_path_text(path)} = #{x};")
end

def _range_on(s: Shader, b: Pen, line: Int, var: Int, from: Int, to: Int, inclusive: Bool, body: Int[])
  here = b.now[0].here.slice(0, b.now[0].here_end)
  ends = card_list(s, b, [from, to])
  last = keep_as(b, ends[1])
  v = card_var(b, var)
  i = "i#{new_count(b)}"
  nest = nest_of(s, stride_of(s.m, var, body), body, 1)
  first = ends[0]
  let checked: Int[] = []
  unless empty_nest?(nest)
    first = keep_as(b, first)
    checked = _check_ends(s, b, nest, first, last, inclusive)
  end
  let known: Int[] = []
  low = whole_of(s.m, from)
  high = whole_of(s.m, to)
  known = [low, high] if low != nil and high != nil
  turns = LoopText.new(var, v, i, first, last, of_two(inclusive, "<=", "<"), known, body, here)
  totals = _totals(s, body)
  start = _start_loop(s, b, line)
  if totals.empty?
    _count_turns(s, b, turns)
  else
    _add_up(s, b, turns, totals)
  end
  _stop_loop(b, start)
  # A function can be written again, for other arrays.
  for e in checked
    s.sure.delete(e)
    s.inside.delete(e)
  end
end

def _each_on(s: Shader, b: Pen, line: Int, var: Int, index: Int, arr: Int, body: Int[])
  m = s.m
  at = m.exprs[arr].at
  unless array_ty?(m.types, m.exprs[arr].ty)
    has_ty?(s, m.exprs[arr].ty, at)
    return
  end
  a = array_on(s, b, arr)
  return if a < 0 or not has_ty?(s, m.fns[b.fn_].vars[var].ty, at)

  card_var(b, var)
  i = "i#{new_count(b)}"
  card_var(b, index) if index >= 0
  from = _start_loop(s, b, line)
  say(b, "for (var #{i} = 0; #{i} < i32(u.len#{a}); #{i}++) {")
  b.now[0].depth += 1
  x = element_on(s, b, arr, i, true)
  say(b, "v#{var} = #{x};")
  say(b, "v#{index} = #{i};") if index >= 0
  card_turns(s, b, body)
  b.now[0].depth -= 1
  say(b, "}")
  _stop_loop(b, from)
end
