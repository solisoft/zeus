# Loops of a graphics card whose time only depends on the numbers they start with,
# and not on what is in the arrays. The program may then send the next one without
# waiting: it knows how long the card has work.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./gen.zs"

struct Evenness
  m: Module
  # The variables that may come from an array, in the lines being read.
  loose: Hash<Int, Bool>
  # What was found for each function. One that calls itself is not even.
  fns: Hash<Int, Bool>
end

# Do these lines take the same time for any content of the arrays?
def even_lines?(m: Module, lines: Int[]) -> Bool
  _all_even?(Evenness.new(m, _loose(m, lines, 0), {}), lines)
end

# The variables that may come from an array. The `args` first ones, the arguments of
# a function, may.
def _loose(m: Module, lines: Int[], args: Int) -> Hash<Int, Bool>
  let loose: Hash<Int, Bool> = {}
  for i in 0...args
    loose[i] = true
  end
  let sets: Hash<Int, Int> = {}
  let values: Int[][] = []
  walk(m, lines) do |n|
    match n
      Node.Sets(v, _) => begin
        sets[v] = sets.get(v, 0) + 1
      end
      Node.Value(v, e) => values.push([v, e]),
      Node.Each(v, _) => begin
        loose[v] = true
      end
      _ => begin
      end
    end
  end
  # The value of a variable that changes depends on the way that led there.
  for v in sets
    loose[v] = true if sets[v] > 1
  end
  more = true
  while more
    more = false
    for one in values
      next if loose.has_key(one[0]) or not _varies?(m, loose, one[1])

      loose[one[0]] = true
      more = true
    end
  end
  loose
end

def _varies?(m: Module, loose: Hash<Int, Bool>, e: Int) -> Bool
  any = false
  walk_expr(m, e) do |n|
    match n
      Node.Expr(one) => begin
        found = match m.exprs[one].form
          TForm.Var(v) => loose.has_key(v),
          TForm.Index(_, _) => true,
          TForm.Call(_, _) => true,
          TForm.CallBlock(_, _) => true,
          _ => false,
        end
        any = true if found
      end
      _ => begin
      end
    end
  end
  any
end

def _all_even?(e: Evenness, lines: Int[]) -> Bool
  # What comes after a line that may end the turn is not always there.
  ended = false
  for s in lines
    return false if not _line_even?(e, s) or ended and _has_loop?(e.m, s)

    match e.m.stmts[s]
      TStmtForm.If(cond, _, _) => begin
        ended = true if _has_jump?(e.m, s) and _varies?(e.m, e.loose, cond)
      end
      _ => begin
      end
    end
  end
  true
end

def _line_even?(e: Evenness, s: Int) -> Bool
  m = e.m
  match m.stmts[s]
    TStmtForm.Set(_, _, value) => _value_even?(e, value),
    TStmtForm.Value(value) => _value_even?(e, value),
    TStmtForm.Return(value) => value == nil or _value_even?(e, value),
    TStmtForm.Store(_, at, _, value, _) => _value_even?(e, at) and _value_even?(e, value),
    TStmtForm.If(cond, yes, no) => begin
      return false if _varies?(m, e.loose, cond) and (yes + no).any? { |x| _has_loop?(m, x) }

      _value_even?(e, cond) and _all_even?(e, yes) and _all_even?(e, no)
    end
    # A turn that ends the loop does it for some contents.
    TStmtForm.ForRange(_, from, to, _, body) => begin
      return false if _varies?(m, e.loose, from) or _varies?(m, e.loose, to)

      not body.any? { |x| _has_jump?(m, x) } and _all_even?(e, body)
    end
    TStmtForm.ForEach(_, _, _, body) => not body.any? { |x| _has_jump?(m, x) } and _all_even?(e, body),
    TStmtForm.Arena(body) => _all_even?(e, body),
    TStmtForm.Next => true,
    TStmtForm.Break => true,
    _ => false,
  end
end

# The loops inside a value, and in the functions that it calls.
def _value_even?(e: Evenness, value: Int) -> Bool
  let inside: Int[][] = []
  let calls: Int[] = []
  walk_expr(e.m, value) do |n|
    match n
      Node.Expr(one) => begin
        match e.m.exprs[one].form
          TForm.Do(lines, _) => inside.push(lines),
          TForm.Call(f, _) => calls.push(f),
          _ => begin
          end
        end
      end
      _ => begin
      end
    end
  end
  inside.all? { |lines| _all_even?(e, lines) } and calls.all? { |f| _function_even?(e, f) }
end

def _function_even?(e: Evenness, f: Int) -> Bool
  known = e.fns.get(f)
  return known if known != nil

  e.fns[f] = false
  one = e.m.fns[f]
  good = _all_even?(Evenness.new(e.m, _loose(e.m, one.body, one.params.length), e.fns), one.body)
  e.fns[f] = good
  good
end

def _has_loop?(m: Module, s: Int) -> Bool
  any = match m.stmts[s]
    TStmtForm.ForRange(_, _, _, _, _) => true,
    TStmtForm.ForEach(_, _, _, _) => true,
    TStmtForm.ForHash(_, _, _, _) => true,
    TStmtForm.While(_, _, _) => true,
    TStmtForm.If(_, yes, no) => (yes + no).any? { |x| _has_loop?(m, x) },
    TStmtForm.Arena(body) => body.any? { |x| _has_loop?(m, x) },
    _ => false,
  end
  # A function may have one, and so may a block.
  walk(m, [s]) do |n|
    match n
      Node.Expr(e) => begin
        match m.exprs[e].form
          TForm.Call(_, _) => begin
            any = true
          end
          TForm.Do(_, _) => begin
            any = true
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

# Can this line leave the loop around it, or the function?
def _has_jump?(m: Module, s: Int) -> Bool
  match m.stmts[s]
    TStmtForm.Break => true,
    TStmtForm.Next => true,
    TStmtForm.Return(_) => true,
    TStmtForm.If(_, yes, no) => (yes + no).any? { |x| _has_jump?(m, x) },
    TStmtForm.Arena(body) => body.any? { |x| _has_jump?(m, x) },
    TStmtForm.ForRange(_, _, _, _, body) => body.any? { |x| _has_jump?(m, x) },
    TStmtForm.ForEach(_, _, _, body) => body.any? { |x| _has_jump?(m, x) },
    _ => false,
  end
end
