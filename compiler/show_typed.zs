# A program once checked, as text, with each type and each place. It is how the
# tests compare this checker with the one in Rust: see `src/itself.rs`.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"

struct Typed
  m: Module
  out: String[]
end

def show_module(m: Module) -> String
  s = Typed.new(m, ["checked\n"])
  for i in 0...m.structs.length
    _struct(s, i)
  end
  for i in 0...m.fns.length
    _func(s, i)
  end
  s.out.join("")
end

# An expression, and a type.
def show_expr(m: Module, e: Int) -> String
  s = Typed.new(m, [])
  _typed(s, e)
  s.out.join("")
end

def show_ty(m: Module, ty: Int) -> String
  _ty_text(Typed.new(m, []), ty)
end

def _put(s: Typed, text: String)
  s.out.push(text)
end

def _struct(s: Typed, i: Int)
  d = s.m.structs[i]
  _put(s, "struct #{i} #{JSON.stringify(d.name)} [#{d.generics.join(", ")}] #{d.of} [")
  for t in d.types
    _put(s, " #{_ty_text(s, t)}") if d.of >= 0
  end
  _put(s, "] #{d.open} #{d.at.start}-#{d.at.stop}")
  _slots(s, d.fields)
  for v in d.variants
    _put(s, "\n  variant #{v.name}")
    _slots(s, v.fields)
    _put(s, " #{v.slots.join(" ")}")
  end
  _put(s, "\n")
end

def _slots(s: Typed, all: Slot[])
  _put(s, " <")
  for f in all
    _put(s, " #{f.name}:#{_ty_text(s, f.ty)}")
  end
  _put(s, ">")
end

def _func(s: Typed, i: Int)
  f = s.m.fns[i]
  _put(s, "fn #{i} #{JSON.stringify(f.name)} #{JSON.stringify(f.symbol)} #{f.kind.variant} #{f.pure} #{f.generic}")
  _put(s, " #{f.made_from} #{f.at.start}-#{f.at.stop} #{f.head} recursive #{f.recursive} keeps")
  for k in f.keeps
    _put(s, " #{k.field}:#{k.value}")
  end
  _put(s, " method [#{f.changes.join(" ")}] #{_ty_text(s, f.own_ret)}") if f.method
  _slots(s, f.params)
  _put(s, " -> #{_ty_text(s, f.ret)} calls #{f.calls.join(" ")}")
  e = f.effects
  _put(s, "\n  #{e.prints} #{e.allocates} #{e.calls_c} #{e.reads_system} #{e.changes_system}")
  _put(s, " #{e.shortens} #{e.keeps} #{e.runs_block}")
  for v in 0...f.vars.length
    x = f.vars[v]
    _put(s, "\n  var #{v} #{JSON.stringify(x.name)} #{_ty_text(s, x.ty)} #{_reg(x.reg)}")
    _put(s, " #{x.set_by.variant} #{x.at.start}-#{x.at.stop}")
  end
  _lines(s, f.body)
  _put(s, "\n")
end

def _reg(r: Region) -> String
  return "far:#{r.hi}" if r.lo == FAR

  "#{r.lo}:#{r.hi}"
end

def _ty_text(s: Typed, ty: Int) -> String
  match s.m.types.forms[ty]
    TyForm.Basic => begin
      return "?" if ty == WRONG

      basic_name(ty)
    end
    TyForm.Array(of) => "#{_ty_text(s, of)}[]",
    TyForm.Hash(k, v) => "h<#{_ty_text(s, k)},#{_ty_text(s, v)}>",
    TyForm.Struct(i) => "s#{i}",
    TyForm.Opt(of) => "#{_ty_text(s, of)}?",
    TyForm.Fn(params, ret) => "fn(#{params.map { |p| _ty_text(s, p) }.join(",")})>#{_ty_text(s, ret)}",
  end
end

def _lines(s: Typed, body: Int[])
  _put(s, " (")
  for id in body
    _line(s, id)
  end
  _put(s, ")")
end

def _exprs(s: Typed, what: String, items: Int[])
  _put(s, what)
  for e in items
    _typed(s, e)
  end
end

def _filled(s: Typed, fields: Filled[])
  for f in fields
    _put(s, " #{f.field}:")
    _typed(s, f.value)
  end
end

def _block(s: Typed, id: Int)
  b = s.m.blocks[id]
  _put(s, " block [#{b.params.join(" ")}] #{b.own}-#{b.own_end} #{_ty_text(s, b.ret)}")
  _lines(s, b.body)
end

def _typed(s: Typed, id: Int)
  e = s.m.exprs[id]
  _put(s, " (#{e.at.start}-#{e.at.stop} #{_ty_text(s, e.ty)} #{_reg(e.reg)} ")
  match e.form
    TForm.Int(v) => _put(s, "int #{v}"),
    TForm.Float(v) => _put(s, "float #{[v].to_bytes.join(".")}"),
    TForm.Bool(v) => _put(s, "bool #{v}"),
    TForm.Str(t) => _put(s, "text #{JSON.stringify(t)}"),
    TForm.Concat(items) => _exprs(s, "concat", items),
    TForm.Var(v) => _put(s, "var #{v}"),
    TForm.Bin(op, a, b) => _exprs(s, op_text(op), [a, b]),
    TForm.And(a, b) => _exprs(s, "and", [a, b]),
    TForm.Or(a, b) => _exprs(s, "or", [a, b]),
    TForm.Not(a) => _exprs(s, "not", [a]),
    TForm.Neg(a) => _exprs(s, "neg", [a]),
    TForm.Call(f, args) => _exprs(s, "call #{f}", args),
    TForm.Builtin(op, args) => begin
      name = match op
        Builtin.Math(n) => "Math #{n}",
        Builtin.Native(n) => "Native #{n}",
        _ => op.variant,
      end
      _exprs(s, name, args)
    end
    TForm.Index(a, i) => _exprs(s, "index", [a, i]),
    TForm.Field(a, i) => _exprs(s, "field #{i}", [a]),
    TForm.Array(items) => _exprs(s, "array", items),
    TForm.ArrayFill(n, v) => _exprs(s, "fill", [n, v]),
    TForm.ArrayRoom(n) => _exprs(s, "room", [n]),
    TForm.Hash(pairs) => _exprs(s, "hash", pairs),
    TForm.Struct(fields) => begin
      _put(s, "struct")
      _filled(s, fields)
    end
    TForm.With(base, fields) => begin
      _exprs(s, "with", [base])
      _filled(s, fields)
    end
    TForm.Do(first, value) => begin
      _put(s, "do")
      _lines(s, first)
      _typed(s, value)
    end
    TForm.Block(b) => _block(s, b),
    TForm.Nothing => _put(s, "nothing"),
    TForm.CallBlock(b, args) => _exprs(s, "callblock", [b] + args),
    TForm.Error => _put(s, "error"),
  end
  _put(s, ")")
end

def _line(s: Typed, id: Int)
  _put(s, "\n  (")
  match s.m.stmts[id]
    TStmtForm.Set(v, path, e) => _exprs(s, "set #{v} [#{path.join(" ")}]", [e]),
    TStmtForm.Store(arr, at, path, e, known) => _exprs(s, "store #{known} [#{path.join(" ")}]", [arr, at, e]),
    TStmtForm.Value(e) => _exprs(s, "value", [e]),
    TStmtForm.If(cond, yes, no) => begin
      _exprs(s, "if", [cond])
      _lines(s, yes)
      _lines(s, no)
    end
    TStmtForm.While(cond, body, breaks) => begin
      _exprs(s, "while #{breaks}", [cond])
      _lines(s, body)
    end
    TStmtForm.ForRange(v, from, to, inclusive, body) => begin
      _exprs(s, "for #{v} #{inclusive}", [from, to])
      _lines(s, body)
    end
    TStmtForm.Parallel(i) => begin
      p = s.m.loops[i]
      _put(s, "parallel #{p.card} #{p.var} #{p.part} #{p.inclusive} #{p.at.start}-#{p.at.stop}")
      _exprs(s, "", [p.from, p.to])
      _exprs(s, " wide", [p.wide]) if p.wide >= 0
      _lines(s, p.guards)
      _block(s, p.turns)
    end
    TStmtForm.ForEach(v, index, arr, body) => begin
      _exprs(s, "each #{v} #{index}", [arr])
      _lines(s, body)
    end
    TStmtForm.ForHash(k, v, hash, body) => begin
      _exprs(s, "pairs #{k} #{v}", [hash])
      _lines(s, body)
    end
    TStmtForm.Arena(body) => begin
      _put(s, "arena")
      _lines(s, body)
    end
    TStmtForm.Catch(body, own, v, after, at) => begin
      _put(s, "catch #{v} [#{own.join(" ")}] #{at.start}-#{at.stop}")
      _lines(s, body)
      _lines(s, after)
    end
    TStmtForm.Finally(body, own, after, at) => begin
      _put(s, "finally [#{own.join(" ")}] #{at.start}-#{at.stop}")
      _lines(s, body)
      _lines(s, after)
    end
    TStmtForm.Return(e) => begin
      _put(s, "return")
      _typed(s, e) if e != nil
    end
    TStmtForm.Break => _put(s, "break"),
    TStmtForm.Next => _put(s, "next"),
  end
  _put(s, ")")
end
