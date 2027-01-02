# The code of statements: what a line does, and how the turns of a loop follow each
# other.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./walk.zs"
import "./natives.zs"
import "./llvm.zs"
import "./debug.zs"
import "./gen.zs"
import "./sums.zs"
import "./bounds.zs"
import "./turns.zs"
import "./choice.zs"
import "./emit.zs"
import "./calls.zs"
import "./held.zs"
import "./calls_card.zs"

# Where a statement is, from the first thing it computes.
def start_of(m: Module, s: Int) -> Span?
  match m.stmts[s]
    TStmtForm.Set(_, _, e) => m.exprs[e].at,
    TStmtForm.Store(e, _, _, _, _) => m.exprs[e].at,
    TStmtForm.Value(e) => m.exprs[e].at,
    TStmtForm.If(e, _, _) => m.exprs[e].at,
    TStmtForm.While(e, _, _) => m.exprs[e].at,
    TStmtForm.ForRange(_, e, _, _, _) => m.exprs[e].at,
    TStmtForm.ForEach(_, _, e, _) => m.exprs[e].at,
    TStmtForm.ForHash(_, _, e, _) => m.exprs[e].at,
    TStmtForm.Return(e) => begin
      return nil if e == nil

      m.exprs[e].at
    end
    TStmtForm.Parallel(loop) => m.loops[loop].at,
    TStmtForm.Catch(_, _, _, _, at) => at,
    TStmtForm.Finally(_, _, _, at) => at,
    TStmtForm.Arena(body) => _first_start(m, body),
    TStmtForm.Break => nil,
    TStmtForm.Next => nil,
  end
end

def _first_start(m: Module, body: Int[]) -> Span?
  for s in body
    at = start_of(m, s)
    return at if at != nil
  end
  nil
end

# The statements of a block, whose variables end with it.
def write_block(g: Gen, body: Int[])
  outer = -1
  if g.opts.debug
    at = _first_start(g.m, body)
    outer = debug_enter(g.debug, at, g.src) if at != nil
  end
  write_lines(g, body)
  debug_leave(g.debug, outer) if outer >= 0
end

def write_lines(g: Gen, body: Int[])
  here = g.now[0].here
  for s in body
    # Nothing runs after a jump.
    break if g.now[0].done

    at = start_of(g.m, s)
    # The variable of a loop is not for what follows the loop.
    outer = -1
    if g.opts.debug and _loops?(g.m, s)
      outer = debug_enter(g.debug, at, g.src) if at != nil
    end
    mark(g, at.start) if at != nil
    asks = ask_line(g, s)
    _line(g, s)
    g.now[0].asks = asks
    debug_leave(g.debug, outer) if outer >= 0
  end
  g.now[0].here = here
end

def _loops?(m: Module, s: Int) -> Bool
  match m.stmts[s]
    TStmtForm.ForRange(_, _, _, _, _) => true,
    TStmtForm.ForEach(_, _, _, _) => true,
    TStmtForm.ForHash(_, _, _, _) => true,
    _ => false,
  end
end

# Do these lines make something?
def allocates?(g: Gen, body: Int[]) -> Bool
  found = false
  walk(g.m, body) do |n|
    match n
      Node.Try(s) => begin
        found = true if _keeps_message?(g.m, s)
      end
      Node.Expr(e) => begin
        found = true if _makes?(g, e)
      end
      _ => begin
      end
    end
  end
  found
end

# Any `try` but the one that does not look at the message.
def _keeps_message?(m: Module, s: Int) -> Bool
  match m.stmts[s]
    TStmtForm.Catch(_, _, var, _, _) => var >= 0,
    _ => true,
  end
end

def _makes?(g: Gen, e: Int) -> Bool
  match form(g, e)
    TForm.Concat(_) => true,
    TForm.Array(_) => true,
    TForm.ArrayFill(_, _) => true,
    TForm.ArrayRoom(_) => true,
    TForm.Hash(_) => true,
    TForm.CallBlock(_, _) => true,
    TForm.Call(f, _) => g.m.fns[f].effects.allocates,
    TForm.Builtin(op, _) => begin
      match op
        Builtin.Push | Builtin.PushCopy | Builtin.Append | Builtin.ToStr => true,
        Builtin.StrBytes | Builtin.BytesToStr | Builtin.HashKeys | Builtin.HashValues => true,
        Builtin.Sort | Builtin.SortBy | Builtin.Recast => true,
        Builtin.Native(name) => native_of(g, name).makes,
        _ => false,
      end
    end
    _ => false,
  end
end

def close_arenas(g: Gen, keep: Int)
  i = g.arenas.length - 1
  while i >= keep
    put(g, "call void @zs_arena_close(ptr #{g.names[g.arenas[i]]})")
    i -= 1
  end
end

def _line(g: Gen, s: Int)
  m = g.m
  match m.stmts[s]
    TStmtForm.Set(var, path, e) => begin
      if g.apart.has_key(var)
        _add_apart(g, var, e)
        return
      end
      v = value(g, e)
      show_var(g, var, m.exprs[e].at)
      p = field_ptr(g, var_ty(g, var), where_is(g, var), path)
      write_mem(g, p.ty, v, p.at, "")
    end
    TStmtForm.Store(arr, at, path, e, known) => begin
      return if path.empty? and _add_there?(g, arr, at, e)

      _store(g, arr, at, path, e, known)
    end
    TStmtForm.Value(e) => begin
      value(g, e)
    end
    TStmtForm.If(cond, yes, no) => begin
      return if write_choice(g, cond, yes, no)

      a = label(g, "then")
      b = label(g, "else")
      stop = label(g, "end")
      asks = ask_value(g, cond)
      write_test(g, cond, a, b)
      g.now[0].asks = asks
      goes = false
      for first in [true, false]
        open_label(g, of_two(first, a, b))
        if first
          write_block(g, yes)
        else
          write_block(g, no)
        end
        goes = true unless g.now[0].done
        jump(g, stop)
      end
      open_label(g, stop) if goes
    end
    TStmtForm.While(cond, body, _) => write_while(g, cond, body),
    TStmtForm.ForRange(var, from, to, inclusive, body) => _range(g, var, from, to, inclusive, body),
    TStmtForm.Parallel(loop) => _parallel(g, loop),
    TStmtForm.ForEach(var, index, arr, body) => _each_item(g, var, index, arr, body),
    TStmtForm.ForHash(key, val, hash, body) => _each_pair(g, key, val, hash, body),
    TStmtForm.Arena(body) => _in_arena(g, body),
    TStmtForm.Return(e) => begin
      v = ""
      v = value(g, e) if e != nil
      give_back(g, v)
    end
    TStmtForm.Break => leave_loop(g, true),
    TStmtForm.Next => leave_loop(g, false),
    TStmtForm.Catch(_, _, _, _, _) => write_try(g, s),
    TStmtForm.Finally(_, _, _, _) => write_try(g, s),
  end
end

def _in_arena(g: Gen, body: Int[])
  a = slot(g, "%arena")
  put(g, "call void @zs_arena_open(ptr #{a})")
  g.arenas.push(named(g, a))
  write_block(g, body)
  close_arenas(g, g.arenas.length - 1) unless g.now[0].done
  g.arenas.pop
end

# ---- arrays and hashes ------------------------------------------------------

def _store(g: Gen, arr: Int, at: Int, path: Int[], e: Int, known: Bool)
  m = g.m
  ty = type_of(g, arr)
  a = value(g, arr)
  i = value(g, at)
  hash = hash_ty?(m.types, ty)
  # `h[k] = h.get(k, 0) + 1` looks for the key once.
  outer = g.looked[0]
  g.looked[0] = not_looked()
  if hash and path.empty? and _looks_again?(m, arr, at, e)
    g.looked[0] = Looked.new(arr, at, named(g, find_pair(g, a, ty, i)))
  end
  v = value(g, e)
  looked = g.looked[0]
  g.looked[0] = outer
  t = item_ty(m.types, ty)
  p = ""
  if t >= 0
    p = item_ptr(g, a, i, t) if known
    p = checked_item(g, a, at, i, t) unless known
  elsif hash
    t = value_ty(m.types, ty)
    if path.empty?
      v = copy_text(g, v, header(g, a, 3)) if t == STR and not outlives?(g, e, arr)
      p = add_or_find(g, looked, a, arr, i, at)
    else
      p = value_at_key(g, a, arr, i, at)
    end
  else
    return
  end
  f = field_ptr(g, t, p, path)
  write_mem(g, f.ty, v, f.at, tag(f.ty))
end

# Does the new value of `h[k]` depend on the one that is there, and on nothing that
# could change the hash or the key meanwhile?
def _looks_again?(m: Module, hash: Int, key: Int, e: Int) -> Bool
  found = false
  quiet = alike?(m, hash, hash) and alike?(m, key, key)
  walk_expr(m, e) do |n|
    match n
      Node.Expr(one) => begin
        match m.exprs[one].form
          TForm.Index(h, k) => begin
            found = true if alike?(m, h, hash) and alike?(m, k, key)
          end
          TForm.Builtin(op, args) => begin
            case op
            when Builtin.HashGet
              found = true if alike?(m, args[0], hash) and alike?(m, args[1], key)
            when Builtin.HashDelete, Builtin.Append, Builtin.Push, Builtin.PushCopy, Builtin.Pop, Builtin.SetLen, Builtin.Swap
              quiet = false
            end
          end
          TForm.Call(_, _) => begin
            quiet = false
          end
          TForm.CallBlock(_, _) => begin
            quiet = false
          end
          TForm.Do(_, _) => begin
            quiet = false
          end
          TForm.Block(_) => begin
            quiet = false
          end
          _ => begin
          end
        end
      end
      _ => begin
        quiet = false
      end
    end
  end
  found and quiet
end

# `a[i] += x`: a processor adds to the memory and says if the number fits, in one
# instruction. So the element is written before the test, and gets back what it
# had if it does not fit. False for anything else.
def _add_there?(g: Gen, arr: Int, at: Int, e: Int) -> Bool
  m = g.m
  s = sides_of(m, e)
  return false if s == nil or not g.opts.fast or not g.opts.overflow
  return false if s.op != BinOp.Add and s.op != BinOp.Sub or type_of(g, e) != INT
  return false if not array_ty?(m.types, type_of(g, arr)) or not _same_element?(m, s.left, arr, at)
  return false if not _only_reads?(m, s.right) or fits?(g, e)

  # The place on the left comes first, and an error in it says so.
  value(g, arr)
  value(g, at)
  p = address(g, s.left)
  return false if p == nil

  x = value(g, s.right)
  kind = tag(INT)
  old = read_mem(g, INT, p.at, kind)
  both = tmp(g, "call {i64, i1} @llvm.s#{plain_op(s.op)}.with.overflow.i64(i64 #{old}, i64 #{x})")
  new = tmp(g, "extractvalue {i64, i1} #{both}, 0")
  bad = tmp(g, "extractvalue {i64, i1} #{both}, 1")
  write_mem(g, INT, new, p.at, kind)
  stop = label(g, "bad")
  fine = label(g, "fits")
  branch(g, bad, stop, fine)
  open_label(g, stop)
  added = x
  added = tmp(g, "sub i64 0, #{x}") if s.op == BinOp.Sub
  # LLVM makes one instruction of the rest only if nothing else needs `new`.
  put(g, "call void @zs_fail_added(ptr #{p.at}, i64 #{added}, #{error_at(g, e)})")
  put(g, "unreachable")
  open_label(g, fine)
  true
end

def _same_element?(m: Module, e: Int, arr: Int, at: Int) -> Bool
  match m.exprs[e].form
    TForm.Index(a, i) => alike?(m, a, arr) and alike?(m, i, at),
    _ => false,
  end
end

def _only_reads?(m: Module, e: Int) -> Bool
  quiet = true
  walk_expr(m, e) do |n|
    match n
      Node.Expr(one) => begin
        quiet = false unless _reads_only?(m.exprs[one].form)
      end
      _ => begin
        quiet = false
      end
    end
  end
  quiet
end

def _reads_only?(f: TForm) -> Bool
  match f
    TForm.Int(_) => true,
    TForm.Float(_) => true,
    TForm.Var(_) => true,
    TForm.Bin(_, _, _) => true,
    TForm.Neg(_) => true,
    TForm.Field(_, _) => true,
    TForm.Index(_, _) => true,
    TForm.Builtin(op, _) => op == Builtin.ArrayLen or op == Builtin.View or op == Builtin.Widen,
    _ => false,
  end
end

# ---- loops ------------------------------------------------------------------

def write_turn(g: Gen, body: Int[], next_: String, stop: String)
  g.loops.push(LoopEnds.new(named(g, next_), named(g, stop), g.arenas.length))
  write_block(g, body)
  g.loops.pop
end

# What is true of the counter of a loop at each turn: a comparison, and a number.
struct Fact
  is: String
  end_: String
end

def _range(g: Gen, var: Int, from: Int, to: Int, inclusive: Bool, body: Int[])
  a = asked(g, from)
  b = asked(g, to)
  show_var(g, var, g.m.exprs[from].at)
  where = where_is(g, var)
  run_ = label(g, "for")
  stop = label(g, "end")
  first = tmp(g, "icmp #{of_two(inclusive, "sle", "slt")} i64 #{a}, #{b}")
  # The counter lives apart from the variable and stops on the last value, so
  # `0..n` works up to the largest Int.
  last = b
  last = tmp(g, "sub i64 #{b}, 1") unless inclusive
  # One comparison without signs says both ends, when it can.
  less = of_two(inclusive, "le", "lt")
  known = [Fact.new("sge", a), Fact.new("s#{less}", b)]
  known = [Fact.new("u#{less}", b)] if (number_in(a) ?? -1) >= 0
  put(g, "store i64 #{a}, ptr #{where}")
  branch(g, first, run_, stop)
  open_label(g, run_)
  put(g, "call void @llvm.assume(i1 #{first})") if g.opts.fast
  o = once_for(g, var, -1, body, -1)
  if o != nil
    turns = tmp(g, "sub i64 #{last}, #{a}")
    ok = [named(g, "true")]
    sure = nothing_sure()
    all_right(g, o, Ends.new(a, last, turns), "", "", ok, sure)
    totals = find_sums(g.m, body, sure)
    for t in totals
      ok[0] = named(g, has_room(g, t, turns, g.names[ok[0]]))
    end
    quick = label(g, "quick")
    checked = label(g, "checked")
    branch(g, g.names[ok[0]], quick, checked)
    open_label(g, quick)
    make_room(g, o, turns)
    before = now_sure(g, sure)
    if totals.empty?
      try_dot(g, var, b, body, stop) if a == "0" and not inclusive
      _count(g, where, last, known, body, stop)
    else
      _sums(g, totals, where, a, last, known, body, stop)
    end
    now_sure(g, before)
    open_label(g, checked)
  end
  _count(g, where, last, known, body, stop)
  open_label(g, stop)
end

# The turns of a loop, from the number in `where` to `last`. `known` is what is true
# of the counter at each of them.
def _count(g: Gen, where: String, last: String, known: Fact[], body: Int[], stop: String)
  turn = label(g, "turn")
  step = label(g, "next")
  jump(g, turn)
  open_label(g, turn)
  if g.opts.fast
    # LLVM does not find it by itself, and then knows that much of the arithmetic
    # on the counter cannot overflow.
    i = tmp(g, "load i64, ptr #{where}")
    for k in known
      so = tmp(g, "icmp #{k.is} i64 #{i}, #{k.end_}")
      put(g, "call void @llvm.assume(i1 #{so})")
    end
  end
  write_turn(g, body, step, stop)
  jump(g, step)
  open_label(g, step)
  i = tmp(g, "load i64, ptr #{where}")
  n = tmp(g, "add nsw i64 #{i}, 1")
  ends = tmp(g, "icmp eq i64 #{i}, #{last}")
  put(g, "store i64 #{n}, ptr #{where}")
  branch(g, ends, stop, turn)
end

# The turns of a loop that only computes `totals`. They are added on 32 bits when
# what a turn adds is small, in parts of as many turns as fit there.
def _sums(
  g: Gen,
  totals: SmallSum[],
  where: String,
  first: String,
  last: String,
  known: Fact[],
  body: Int[],
  stop: String
)
  most = 1
  for t in totals
    most = [most, t.most].max
  end
  turns = 0x7fffffff / most
  # A part of a few turns would cost more than it brings.
  ty = of_two(turns >= 1024, "i32", "i64")
  at_once_ = ty == "i64"
  a = number_in(first)
  b = number_in(last)
  at_once_ = true if a != nil and b != nil and _less_apart?(a, b, turns)
  part = label(g, "part")
  end_ = label(g, "added")
  jump(g, part)
  open_label(g, part)
  for t in totals
    sum = slot(g, ty)
    put(g, "store #{ty} 0, ptr #{sum}")
    g.apart[t.var] = Apart.new(named(g, sum), ty == "i32")
  end
  to = last
  unless at_once_
    from = tmp(g, "load i64, ptr #{where}")
    left = tmp(g, "sub i64 #{last}, #{from}")
    few = tmp(g, "icmp ult i64 #{left}, #{turns}")
    next_ = tmp(g, "add i64 #{from}, #{turns - 1}")
    to = tmp(g, "select i1 #{few}, i64 #{last}, i64 #{next_}")
  end
  _count(g, where, to, known, body, end_)
  open_label(g, end_)
  for t in totals
    sum = g.names[g.apart[t.var].slot]
    g.apart.delete(t.var)
    more = tmp(g, "load #{ty}, ptr #{sum}")
    more = tmp(g, "sext i32 #{more} to i64") if ty == "i32"
    total = where_is(g, t.var)
    before = tmp(g, "load i64, ptr #{total}")
    after_ = tmp(g, "add nsw i64 #{before}, #{more}")
    put(g, "store i64 #{after_}, ptr #{total}")
  end
  if at_once_
    jump(g, stop)
  else
    done = tmp(g, "icmp eq i64 #{to}, #{last}")
    branch(g, done, stop, part)
  end
end

# Are there less than `n` between the two?
def _less_apart?(a: Int, b: Int, n: Int) -> Bool
  return _less_apart?(b, a, n) if a > b

  # Neither of these is too large.
  return a > b - n if b >= 0

  b < a + n
end

# `total += x`, where it is added up apart.
def _add_apart(g: Gen, var: Int, e: Int)
  s = sides_of(g.m, e)
  return if s == nil

  added = s.left
  added = s.right if var_of(g.m, s.left) == var
  x = value(g, added)
  ty = of_two(g.apart[var].short, "i32", "i64")
  sum = g.names[g.apart[var].slot]
  x = tmp(g, "trunc i64 #{x} to i32") if ty == "i32"
  before = tmp(g, "load #{ty}, ptr #{sum}")
  after_ = tmp(g, "#{plain_op(s.op)} nsw #{ty} #{before}, #{x}")
  put(g, "store #{ty} #{after_}, ptr #{sum}")
end

def _each_item(g: Gen, var: Int, index: Int, arr: Int, body: Int[])
  if type_of(g, arr) == STR
    _each_char(g, var, arr, body)
    return
  end
  t = item_ty(g.m.types, type_of(g, arr))
  return if t < 0

  a = asked(g, arr)
  at = g.m.exprs[arr].at
  show_var(g, var, at)
  i = ""
  if index >= 0
    show_var(g, index, at)
    i = where_is(g, index)
  else
    i = slot(g, "i64")
  end
  stop = label(g, "end")
  put(g, "store i64 0, ptr #{i}")
  o = once_for(g, index, var, body, -1)
  if o != nil
    _quick_each(g, o, a, t, i, var, arr, body, stop) if keeps?(o, arr)
  end
  _each(g, a, t, i, var, body, stop)
  open_label(g, stop)
end

def _quick_each(g: Gen, o: Once, a: String, t: Int, i: String, var: Int, arr: Int, body: Int[], stop: String)
  len = header(g, a, 1)
  last = tmp(g, "sub i64 #{len}, 1")
  some = tmp(g, "icmp ne i64 #{len}, 0")
  ok = [named(g, apart_from(g, arr, a, o.grown, some))]
  sure = nothing_sure()
  all_right(g, o, Ends.new("0", last, last), "", "", ok, sure)
  quick = label(g, "quick")
  checked = label(g, "checked")
  branch(g, g.names[ok[0]], quick, checked)
  open_label(g, quick)
  make_room(g, o, last)
  before = now_sure(g, sure)
  _each(g, a, t, i, var, body, stop)
  now_sure(g, before)
  open_label(g, checked)
end

# The turns of `for x in xs`, with the number of each in `i`.
def _each(g: Gen, a: String, t: Int, i: String, var: Int, body: Int[], stop: String)
  test = label(g, "each")
  run_ = label(g, "do")
  step = label(g, "next")
  jump(g, test)
  open_label(g, test)
  n = tmp(g, "load i64, ptr #{i}")
  len = header(g, a, 1)
  c = tmp(g, "icmp ult i64 #{n}, #{len}")
  branch(g, c, run_, stop)
  open_label(g, run_)
  if g.now[0].asks == ASKS_EACH
    put(g, "call void @zs_card_touch(ptr #{a}, i64 #{size_text(g, t)}, i32 0)")
  end
  p = item_ptr(g, a, n, t)
  v = read_mem(g, t, p, tag(t))
  write_mem(g, t, v, where_is(g, var), "")
  write_turn(g, body, step, stop)
  jump(g, step)
  open_label(g, step)
  n = tmp(g, "load i64, ptr #{i}")
  n = tmp(g, "add nuw nsw i64 #{n}, 1")
  put(g, "store i64 #{n}, ptr #{i}")
  jump(g, test)
end

def _each_char(g: Gen, var: Int, text: Int, body: Int[])
  s = value(g, text)
  show_var(g, var, g.m.exprs[text].at)
  whole = spill(g, s)
  at = slot(g, "i64")
  data = tmp(g, "extractvalue %str #{s}, 0")
  len = tmp(g, "extractvalue %str #{s}, 1")
  test = label(g, "each")
  first = label(g, "char")
  look = label(g, "look")
  more = label(g, "more")
  run_ = label(g, "do")
  stop = label(g, "end")
  put(g, "store i64 0, ptr #{at}")
  end_ = slot(g, "i64")
  jump(g, test)
  open_label(g, test)
  from = tmp(g, "load i64, ptr #{at}")
  c = tmp(g, "icmp slt i64 #{from}, #{len}")
  branch(g, c, first, stop)
  open_label(g, first)
  next_ = tmp(g, "add nuw nsw i64 #{from}, 1")
  put(g, "store i64 #{next_}, ptr #{end_}")
  last = tmp(g, "icmp eq i64 #{next_}, #{len}")
  branch(g, last, run_, look)
  open_label(g, look)
  p = tmp(g, "getelementptr inbounds i8, ptr #{data}, i64 #{next_}")
  b = tmp(g, "load i8, ptr #{p}#{tag(BYTE)}")
  # 10xxxxxx
  c = tmp(g, "icmp slt i8 #{b}, -64")
  branch(g, c, more, run_)
  open_label(g, more)
  e = tmp(g, "call i64 @zs_char_end(ptr #{whole}, i64 #{next_})")
  put(g, "store i64 #{e}, ptr #{end_}")
  jump(g, run_)
  open_label(g, run_)
  to = tmp(g, "load i64, ptr #{end_}")
  put(g, "store i64 #{to}, ptr #{at}")
  size = tmp(g, "sub nuw nsw i64 #{to}, #{from}")
  p = tmp(g, "getelementptr inbounds i8, ptr #{data}, i64 #{from}")
  c = tmp(g, "insertvalue %str undef, ptr #{p}, 0")
  c = tmp(g, "insertvalue %str #{c}, i64 #{size}, 1")
  write_mem(g, STR, c, where_is(g, var), "")
  write_turn(g, body, test, stop)
  jump(g, test)
  open_label(g, stop)
end

def _each_pair(g: Gen, key: Int, val: Int, hash: Int, body: Int[])
  ty = type_of(g, hash)
  at = g.m.exprs[hash].at
  h = asked(g, hash)
  i = slot(g, "i64")
  before = counter(g, h, ADDED)
  test = label(g, "walk")
  look = label(g, "look")
  run_ = label(g, "do")
  step = label(g, "next")
  stop = label(g, "end")
  put(g, "store i64 0, ptr #{i}")
  jump(g, test)
  open_label(g, test)
  n = tmp(g, "load i64, ptr #{i}")
  len = header(g, h, 1)
  c = tmp(g, "icmp ult i64 #{n}, #{len}")
  branch(g, c, look, stop)
  open_label(g, look)
  pairs = header(g, h, 0)
  pair = tmp(g, "getelementptr #{pair_text(g, ty)}, ptr #{pairs}, i64 #{n}")
  used = tmp(g, "load i64, ptr #{pair}")
  there = tmp(g, "icmp ne i64 #{used}, 0")
  branch(g, there, run_, step)
  open_label(g, run_)
  for field in [1, 2]
    var = val
    t = value_ty(g.m.types, ty)
    if field == 1
      var = key
      t = key_ty(g.m.types, ty)
    end
    next if var < 0

    p = pair_field(g, ty, pair, field)
    x = read_mem(g, t, p, tag(t))
    show_var(g, var, at)
    write_mem(g, t, x, where_is(g, var), "")
  end
  write_turn(g, body, step, stop)
  jump(g, step)
  open_label(g, step)
  now = counter(g, h, ADDED)
  ok = tmp(g, "icmp eq i64 #{now}, #{before}")
  guard(g, ok, "@zs_fail_walk(#{place_of_error(g, at)})")
  n = tmp(g, "load i64, ptr #{i}")
  n = tmp(g, "add nuw nsw i64 #{n}, 1")
  put(g, "store i64 #{n}, ptr #{i}")
  jump(g, test)
  open_label(g, stop)
end

def _parallel(g: Gen, loop: Int)
  p = g.m.loops[loop]
  a = asked(g, p.from)
  b = asked(g, p.to)
  write_block(g, p.guards)
  asks = g.now[0].asks
  if p.card
    g.now[0].asks = ASKS_NOTHING
  elsif asks == ASKS_EACH
    # A loop inside runs on the cores too, when several run the turns.
    touch(g, any_array())
  end
  turns = g.m.blocks[p.turns]
  made = write_inner(g, turns.body, turns.params, turns.ret, own_flags(g, turns), p.at, TURNS)
  after_ = label(g, "ran")
  last = of_two(p.inclusive, "1", "0")
  number = card_number(g, loop)
  give_to_card(g, number, loop, a, b, after_) if number >= 0
  put(g, "call void @zs_parallel(ptr #{made.name}, ptr #{made.env}, i64 #{a}, i64 #{b}, i32 #{last})")
  jump(g, after_)
  open_label(g, after_)
  g.now[0].asks = asks
  settle(g) if p.card
end
