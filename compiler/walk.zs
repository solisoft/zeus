# Goes through a program, and everything inside it.
import "./tree.zs"
import "./ir.zs"

# ---- what the parser made ---------------------------------------------------

# The parts that `visit` meets: a statement, what an assignment changes, and an
# expression.
enum Piece
  Stmt(id: Int)
  Target(id: Int)
  Expr(id: Int)
end

def visit(t: Tree, body: Int[], see: Fn(Piece) -> Void)
  for s in body
    see(Piece.Stmt(s))
    form = t.stmts[s].form
    match form
      StmtForm.Assign(target, _, _) => see(Piece.Target(target)),
      _ => begin
      end
    end
    for e in stmt_exprs(t, form)
      visit_expr(t, e, see)
    end
    for b in stmt_bodies(form)
      visit(t, b, see)
    end
  end
end

def visit_expr(t: Tree, id: Int, see: Fn(Piece) -> Void)
  see(Piece.Expr(id))
  match t.exprs[id].form
    ExprForm.Block(_, body) => visit(t, body, see),
    ExprForm.Choice(s) => visit(t, [s], see),
    _ => begin
      for e in expr_parts(t, id)
        visit_expr(t, e, see)
      end
    end
  end
end

# The expressions that belong to a statement, and not to one inside it.
def stmt_exprs(t: Tree, form: StmtForm) -> Int[]
  match form
    StmtForm.Let(_, _, e) => [e],
    StmtForm.Value(e) => [e],
    StmtForm.Give(e) => [e],
    StmtForm.Return(e) => begin
      if e == nil
        []
      else
        [e]
      end
    end
    StmtForm.If(e, _, _) => [e],
    StmtForm.While(e, _) => [e],
    StmtForm.ForEach(_, e, _) => [e],
    StmtForm.Each(_, e, _, _, _) => [e],
    StmtForm.Assign(a, _, b) => [a, b],
    StmtForm.ForRange(_, _, a, b, _, _) => [a, b],
    StmtForm.Match(on, arms) => begin
      let out: Int[] = [on]
      for a in arms
        guard = a.guard
        out.push(guard) if guard != nil
      end
      out
    end
    _ => [],
  end
end

def stmt_bodies(form: StmtForm) -> Int[][]
  match form
    StmtForm.If(_, yes, no) => [yes, no],
    StmtForm.Match(_, arms) => arms.map { |a| a.body },
    StmtForm.While(_, body) => [body],
    StmtForm.ForRange(_, _, _, _, _, body) => [body],
    StmtForm.ForEach(_, _, body) => [body],
    StmtForm.Each(_, _, _, _, body) => [body],
    StmtForm.Arena(body) => [body],
    StmtForm.Group(body) => [body],
    StmtForm.Try(body, caught, last) => begin
      let out: Int[][] = [body]
      out.push(caught.body) if caught != nil
      out.push(last) if last != nil
      out
    end
    _ => [],
  end
end

# The expressions just inside one. The statements of a block are not.
def expr_parts(t: Tree, id: Int) -> Int[]
  match t.exprs[id].form
    ExprForm.Not(a) => [a],
    ExprForm.Neg(a) => [a],
    ExprForm.Bin(_, a, b) => [a, b],
    ExprForm.And(a, b) => [a, b],
    ExprForm.Or(a, b) => [a, b],
    ExprForm.Index(a, b) => [a, b],
    ExprForm.OrElse(a, b) => [a, b],
    ExprForm.Interp(items) => items,
    ExprForm.Array(items) => items,
    ExprForm.Call(_, items) => items,
    ExprForm.Hash(items) => items,
    ExprForm.Method(recv, _, args) => [recv] + args.map { |a| a.value },
    _ => [],
  end
end

# The `if`, the `match` and the `try` that give a value in a statement.
def choices(t: Tree, id: Int) -> Int[]
  let out: Int[] = []
  next_ = stmt_exprs(t, t.stmts[id].form).slice(0)
  while not next_.empty?
    e = next_.pop
    match t.exprs[e].form
      ExprForm.Choice(s) => out.push(s),
      _ => begin
        for part in expr_parts(t, e)
          next_.push(part)
        end
      end
    end
  end
  out
end

# ---- what the checker made --------------------------------------------------

# What `walk` meets.
enum Node
  Expr(id: Int)
  # A variable that a statement writes, and where.
  Sets(var: Int, at: Span)
  # The new value of a whole variable.
  Value(var: Int, value: Int)
  # A loop with this counter goes from a number to the one before another.
  Counts(var: Int, from: Int, to: Int)
  # An element that a statement writes: the array and the index.
  Store(arr: Int, at: Int)
  # A variable that takes the elements of an array, or the values of a hash.
  Each(var: Int, over: Int)
  Parallel(loop: Int)
  Try(stmt: Int)
end

def walk(m: Module, body: Int[], see: Fn(Node) -> Void)
  for s in body
    _walk_stmt(m, s, see)
  end
end

def _walk_stmt(m: Module, id: Int, see: Fn(Node) -> Void)
  match m.stmts[id]
    TStmtForm.Set(var, path, value) => begin
      see(Node.Sets(var, m.exprs[value].at))
      see(Node.Value(var, value)) if path.empty?
      walk_expr(m, value, see)
    end
    TStmtForm.Store(arr, at, _, value, _) => begin
      see(Node.Store(arr, at))
      walk_expr(m, arr, see)
      walk_expr(m, at, see)
      walk_expr(m, value, see)
    end
    TStmtForm.Parallel(loop) => begin
      see(Node.Parallel(loop))
      p = m.loops[loop]
      walk_expr(m, p.from, see)
      walk_expr(m, p.to, see)
      walk(m, p.guards, see)
      walk(m, m.blocks[p.turns].body, see)
    end
    TStmtForm.Value(e) => walk_expr(m, e, see),
    TStmtForm.Return(e) => walk_expr(m, e, see) if e != nil,
    TStmtForm.If(cond, yes, no) => begin
      walk_expr(m, cond, see)
      walk(m, yes, see)
      walk(m, no, see)
    end
    TStmtForm.While(cond, body, _) => begin
      walk_expr(m, cond, see)
      walk(m, body, see)
    end
    TStmtForm.ForRange(var, from, to, inclusive, body) => begin
      see(Node.Sets(var, m.exprs[from].at))
      see(Node.Counts(var, from, to)) unless inclusive
      walk_expr(m, from, see)
      walk_expr(m, to, see)
      walk(m, body, see)
    end
    TStmtForm.ForEach(var, index, arr, body) => begin
      see(Node.Sets(var, m.exprs[arr].at))
      see(Node.Sets(index, m.exprs[arr].at)) if index >= 0
      see(Node.Each(var, arr))
      walk_expr(m, arr, see)
      walk(m, body, see)
    end
    TStmtForm.ForHash(key, value, hash, body) => begin
      see(Node.Sets(key, m.exprs[hash].at))
      see(Node.Sets(value, m.exprs[hash].at)) if value >= 0
      last = key
      last = value if value >= 0
      see(Node.Each(last, hash))
      walk_expr(m, hash, see)
      walk(m, body, see)
    end
    TStmtForm.Arena(body) => walk(m, body, see),
    TStmtForm.Catch(body, _, var, after, at) => begin
      see(Node.Try(id))
      walk(m, body, see)
      see(Node.Sets(var, at)) if var >= 0
      walk(m, after, see)
    end
    TStmtForm.Finally(body, _, after, _) => begin
      see(Node.Try(id))
      walk(m, body, see)
      walk(m, after, see)
    end
    TStmtForm.Break => begin
    end
    TStmtForm.Next => begin
    end
  end
end

def walk_expr(m: Module, id: Int, see: Fn(Node) -> Void)
  see(Node.Expr(id))
  match m.exprs[id].form
    TForm.Bin(_, a, b) => _walk_all(m, [a, b], see),
    TForm.And(a, b) => _walk_all(m, [a, b], see),
    TForm.Or(a, b) => _walk_all(m, [a, b], see),
    TForm.Index(a, b) => _walk_all(m, [a, b], see),
    TForm.ArrayFill(a, b) => _walk_all(m, [a, b], see),
    TForm.Not(a) => walk_expr(m, a, see),
    TForm.Neg(a) => walk_expr(m, a, see),
    TForm.Field(a, _) => walk_expr(m, a, see),
    TForm.ArrayRoom(a) => walk_expr(m, a, see),
    TForm.Concat(items) => _walk_all(m, items, see),
    TForm.Array(items) => _walk_all(m, items, see),
    TForm.Call(_, items) => _walk_all(m, items, see),
    TForm.Builtin(_, items) => _walk_all(m, items, see),
    TForm.CallBlock(f, items) => begin
      walk_expr(m, f, see)
      _walk_all(m, items, see)
    end
    TForm.Hash(items) => _walk_all(m, items, see),
    TForm.Struct(fields) => _walk_all(m, fields.map { |f| f.value }, see),
    TForm.With(base, fields) => begin
      walk_expr(m, base, see)
      _walk_all(m, fields.map { |f| f.value }, see)
    end
    TForm.Do(first, value) => begin
      walk(m, first, see)
      walk_expr(m, value, see)
    end
    TForm.Block(b) => walk(m, m.blocks[b].body, see),
    _ => begin
    end
  end
end

def _walk_all(m: Module, items: Int[], see: Fn(Node) -> Void)
  for e in items
    walk_expr(m, e, see)
  end
end
