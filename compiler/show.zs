# The whole tree of a program as text, with each place. It is how the tests
# compare this parser with the one in Rust: see `src/itself.rs`.
import "./diag.zs"
import "./tree.zs"

struct Shower
  tree: Tree
  out: String[]
end

def show_program(s: Shower, prog: Program)
  for i in prog.imports
    s.out.push("import")
    _name(s, i)
    s.out.push("\n")
  end
  for f in prog.fns
    _fn(s, f)
  end
  for d in prog.structs
    s.out.push("struct #{d.start} #{d.stop}")
    _name(s, d.name)
    _names(s, d.generics)
    _params(s, d.fields)
    variants = d.variants
    if variants != nil
      for v in variants
        s.out.push("\n  variant")
        _name(s, v.name)
        _params(s, v.fields)
      end
      s.out.push("\n  enum")
    end
    s.out.push("\n")
  end
  for c in prog.consts
    s.out.push("const")
    _name(s, c.name)
    _expr(s, c.value)
    s.out.push("\n")
  end
  s.out.push("main")
  _body(s, prog.main)
  s.out.push("\n")
end

def show_diag(d: Diag) -> String
  text = "#{d.code} #{d.start} #{d.stop} #{JSON.stringify(d.message)}"
  help = d.help
  text += " help #{JSON.stringify(help)}" if help != nil
  fix = d.fix
  text += " fix #{fix.start} #{fix.stop} #{JSON.stringify(fix.text)} #{fix.safe}" if fix != nil
  text + "\n"
end

def _fn(s: Shower, f: FnDecl)
  kind = case
  when f.kind == FnKind.Normal then "def"
  when f.kind == FnKind.Export then "export"
  when f.kind == FnKind.Extern then "extern"
  else "keep"
  end
  s.out.push("#{kind} #{f.start} #{f.head} #{f.stop} #{f.pure} #{f.outer}")
  _name(s, f.name)
  owner = f.owner
  if owner != nil
    s.out.push(" of")
    _name(s, owner)
  end
  _names(s, f.generics)
  _params(s, f.params)
  ret = f.ret
  if ret != nil
    s.out.push(" ->")
    _type(s, ret)
  end
  _body(s, f.body)
  s.out.push("\n")
end

def _name(s: Shower, n: Name)
  s.out.push(" #{JSON.stringify(n.text)}@#{n.start}-#{n.stop}")
end

def _names(s: Shower, names: Name[])
  s.out.push(" [")
  for n in names
    _name(s, n)
  end
  s.out.push("]")
end

def _params(s: Shower, params: Param[])
  s.out.push(" <")
  for p in params
    _name(s, Name.new(p.name, p.start, p.stop))
    _type(s, p.ty)
  end
  s.out.push(">")
end

def _type(s: Shower, id: Int)
  t = s.tree.types[id]
  s.out.push(" {#{t.start}-#{t.stop}")
  match t.form
    TypeForm.Name(n) => s.out.push(" #{n}"),
    TypeForm.Array(of) => begin
      s.out.push(" array")
      _type(s, of)
    end
    TypeForm.Opt(of) => begin
      s.out.push(" opt")
      _type(s, of)
    end
    TypeForm.Hash(k, v) => begin
      s.out.push(" hash")
      _type(s, k)
      _type(s, v)
    end
    TypeForm.Of(name, types) => begin
      s.out.push(" of")
      _name(s, name)
      for t in types
        _type(s, t)
      end
    end
    TypeForm.Fn(params, ret) => begin
      s.out.push(" fn")
      for t in params
        _type(s, t)
      end
      s.out.push(" ->")
      _type(s, ret)
    end
  end
  s.out.push("}")
end

def _body(s: Shower, body: Int[])
  s.out.push(" (")
  for id in body
    _stmt(s, id)
  end
  s.out.push(")")
end

def _exprs(s: Shower, what: String, items: Int[])
  s.out.push(what)
  for e in items
    _expr(s, e)
  end
end

def _expr(s: Shower, id: Int)
  e = s.tree.exprs[id]
  s.out.push(" (#{e.start}-#{e.stop} ")
  match e.form
    ExprForm.Whole(v) => s.out.push("int #{v}"),
    ExprForm.Real(v) => s.out.push("float #{[v].to_bytes.join(".")}"),
    ExprForm.Truth(v) => s.out.push("bool #{v}"),
    ExprForm.Nil => s.out.push("nil"),
    ExprForm.Text(t) => s.out.push("text #{JSON.stringify(t)}"),
    ExprForm.Interp(items) => _exprs(s, "interp", items),
    ExprForm.Name(n) => s.out.push("name #{n}"),
    ExprForm.Type(n, types) => begin
      s.out.push("type #{n}")
      for t in types
        _type(s, t)
      end
    end
    ExprForm.Bin(op, l, r) => _exprs(s, op_text(op), [l, r]),
    ExprForm.And(l, r) => _exprs(s, "and", [l, r]),
    ExprForm.Or(l, r) => _exprs(s, "or", [l, r]),
    ExprForm.OrElse(l, r) => _exprs(s, "else", [l, r]),
    ExprForm.Not(of) => _exprs(s, "not", [of]),
    ExprForm.Neg(of) => _exprs(s, "neg", [of]),
    ExprForm.Call(name, args) => begin
      s.out.push("call")
      _name(s, name)
      _exprs(s, "", args)
    end
    ExprForm.Method(recv, name, args) => begin
      s.out.push("method")
      _expr(s, recv)
      _name(s, name)
      for a in args
        given = a.name
        if given != nil
          s.out.push(" :")
          _name(s, given)
        end
        _expr(s, a.value)
      end
    end
    ExprForm.Index(of, at) => _exprs(s, "index", [of, at]),
    ExprForm.Array(items) => _exprs(s, "array", items),
    ExprForm.Hash(pairs) => _exprs(s, "hash", pairs),
    ExprForm.Block(vars, body) => begin
      s.out.push("block")
      _names(s, vars)
      _body(s, body)
    end
    ExprForm.Choice(way) => begin
      s.out.push("choice")
      _stmt(s, way)
    end
  end
  s.out.push(")")
end

def _pat(s: Shower, id: Int)
  p = s.tree.pats[id]
  s.out.push(" (#{p.start}-#{p.stop} ")
  match p.form
    PatForm.Any => s.out.push("any"),
    PatForm.Bind(n) => s.out.push("bind #{n}"),
    PatForm.Nil => s.out.push("nil"),
    PatForm.Value(v) => _exprs(s, "value", [v]),
    PatForm.Variant(owner, name, fields) => begin
      s.out.push("variant")
      _name(s, owner)
      _name(s, name)
      if fields != nil
        s.out.push(" fields")
        for f in fields
          _pat(s, f)
        end
      end
    end
  end
  s.out.push(")")
end

def _stmt(s: Shower, id: Int)
  t = s.tree.stmts[id]
  s.out.push("\n  (#{t.start}-#{t.stop} ")
  match t.form
    StmtForm.Let(name, ty, value) => begin
      s.out.push("let")
      _name(s, name)
      _type(s, ty) if ty != nil
      _expr(s, value)
    end
    StmtForm.Assign(target, op, value) => begin
      s.out.push("set")
      s.out.push(" #{op_text(op)}") if op != nil
      _expr(s, target)
      _expr(s, value)
    end
    StmtForm.Value(value) => _exprs(s, "value", [value]),
    StmtForm.If(cond, yes, no) => begin
      _exprs(s, "if", [cond])
      _body(s, yes)
      _body(s, no)
    end
    StmtForm.Match(on, arms) => begin
      _exprs(s, "match", [on])
      for a in arms
        s.out.push(" arm")
        for p in a.pats
          _pat(s, p)
        end
        guard = a.guard
        _exprs(s, " guard", [guard]) if guard != nil
        _body(s, a.body)
      end
    end
    StmtForm.Group(body) => begin
      s.out.push("group")
      _body(s, body)
    end
    StmtForm.While(cond, body) => begin
      _exprs(s, "while", [cond])
      _body(s, body)
    end
    StmtForm.ForRange(by, name, from, to, inclusive, body) => begin
      who = case
      when by == By.One then "one"
      when by == By.Cores then "cores"
      else "card"
      end
      s.out.push("for #{who} #{inclusive}")
      _name(s, name)
      _exprs(s, "", [from, to])
      _body(s, body)
    end
    StmtForm.ForEach(name, iter, body) => begin
      s.out.push("foreach")
      _name(s, name)
      _expr(s, iter)
      _body(s, body)
    end
    StmtForm.Each(at, iter, indexed, vars, body) => begin
      s.out.push("each #{indexed} #{at.start}-#{at.stop}")
      _expr(s, iter)
      _names(s, vars)
      _body(s, body)
    end
    StmtForm.Arena(body) => begin
      s.out.push("arena")
      _body(s, body)
    end
    StmtForm.Try(body, caught, finally_) => begin
      s.out.push("try")
      _body(s, body)
      if caught != nil
        s.out.push(" catch")
        name = caught.name
        _name(s, name) if name != nil
        _body(s, caught.body)
      end
      if finally_ != nil
        s.out.push(" finally")
        _body(s, finally_)
      end
    end
    StmtForm.Return(value) => begin
      s.out.push("return")
      _expr(s, value) if value != nil
    end
    StmtForm.Give(value) => _exprs(s, "give", [value]),
    StmtForm.Break => s.out.push("break"),
    StmtForm.Next => s.out.push("next"),
  end
  s.out.push(")")
end
