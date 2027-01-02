//! What the checker makes of a program, as text: see `show_typed.zs`.

use std::fmt::Write;

use crate::ir::*;
use crate::json::json_str;

struct Typed(String);

pub fn module(m: &Module) -> String {
    let mut s = Typed("checked\n".into());
    for (i, d) in m.structs.iter().enumerate() {
        let of = d.of.as_ref().map_or(-1, |(of, _)| *of as i64);
        let _ = write!(s.0, "struct {i} {} [{}] {of} [", json_str(&d.name), d.generics.join(", "));
        d.of.iter().flat_map(|(_, types)| types).for_each(|t| s.0 += &format!(" {}", ty(t)));
        let _ = write!(s.0, "] {} {}-{}", d.open, d.span.start, d.span.end);
        s.slots(&d.fields);
        for v in &d.variants {
            let _ = write!(s.0, "\n  variant {}", v.name);
            s.slots(&v.fields);
            let _ = write!(s.0, " {}", numbers(&v.slots));
        }
        s.0 += "\n";
    }
    for (i, f) in m.fns.iter().enumerate() {
        s.function(i, f);
    }
    s.0
}

/// An expression alone.
pub fn expr(e: &TExpr) -> String {
    let mut s = Typed(String::new());
    s.expr(e);
    s.0
}

pub fn numbers(all: &[usize]) -> String {
    all.iter().map(|n| n.to_string()).collect::<Vec<_>>().join(" ")
}

fn some(n: Option<usize>) -> i64 {
    n.map_or(-1, |n| n as i64)
}

fn region(r: Region) -> String {
    if r.lo == usize::MAX { format!("far:{}", r.hi) } else { format!("{}:{}", r.lo, r.hi) }
}

pub fn ty(t: &Ty) -> String {
    match t {
        Ty::Array(of) => format!("{}[]", ty(of)),
        Ty::Hash(k, v) => format!("h<{},{}>", ty(k), ty(v)),
        Ty::Struct(i) => format!("s{i}"),
        Ty::Opt(of) => format!("{}?", ty(of)),
        Ty::Fn(params, ret) => format!("fn({})>{}", params.iter().map(ty).collect::<Vec<_>>().join(","), ty(ret)),
        Ty::Error => "?".into(),
        t => ty_name(&[], t),
    }
}

impl Typed {
    fn slots(&mut self, all: &[(String, Ty)]) {
        self.0 += " <";
        for (name, t) in all {
            let _ = write!(self.0, " {name}:{}", ty(t));
        }
        self.0 += ">";
    }
    fn function(&mut self, i: usize, f: &Func) {
        let (name, symbol) = (json_str(&f.name), json_str(&f.symbol));
        let _ = write!(self.0, "fn {i} {name} {symbol} {:?} {} {}", f.kind, f.pure, f.generic);
        let (from, at, head) = (some(f.made_from), f.span, f.head.end);
        let _ = write!(self.0, " {from} {}-{} {head} recursive {} keeps", at.start, at.end, f.recursive);
        f.keeps.iter().for_each(|(var, maker)| self.0 += &format!(" {var}:{maker}"));
        if let Some(m) = &f.method {
            let _ = write!(self.0, " method [{}] {}", m.changes.join(" "), ty(&m.ret));
        }
        self.slots(&f.params);
        let _ = write!(self.0, " -> {} calls {}", ty(&f.ret), numbers(&f.calls));
        let e = f.effects;
        let _ = write!(self.0, "\n  {} {} {} {}", e.prints, e.allocates, e.calls_c, e.reads_system);
        let _ = write!(self.0, " {} {} {} {}", e.changes_system, e.shortens, e.keeps, e.runs_block);
        for (v, x) in f.vars.iter().enumerate() {
            let _ = write!(self.0, "\n  var {v} {} {} {}", json_str(&x.name), ty(&x.ty), region(x.reg));
            let _ = write!(self.0, " {:?} {}-{}", x.set_by, x.at.start, x.at.end);
        }
        self.lines(&f.body);
        self.0 += "\n";
    }
    fn lines(&mut self, body: &[TStmt]) {
        self.0 += " (";
        body.iter().for_each(|s| self.line(s));
        self.0 += ")";
    }
    fn exprs<'a>(&mut self, what: &str, items: impl IntoIterator<Item = &'a TExpr>) {
        self.0 += what;
        items.into_iter().for_each(|e| self.expr(e));
    }
    fn filled(&mut self, fields: &[(usize, TExpr)]) {
        for (i, e) in fields {
            self.0 += &format!(" {i}:");
            self.expr(e);
        }
    }
    fn block(&mut self, b: &Block) {
        let _ = write!(self.0, " block [{}] {}-{} {}", numbers(&b.params), b.own.start, b.own.end, ty(&b.ret));
        self.lines(&b.body);
    }
    fn expr(&mut self, e: &TExpr) {
        let _ = write!(self.0, " ({}-{} {} {} ", e.span.start, e.span.end, ty(&e.ty), region(e.reg));
        match &e.kind {
            TKind::Int(v) => self.0 += &format!("int {v}"),
            TKind::Float(v) => self.0 += &format!("float {}", v.to_le_bytes().map(|b| b.to_string()).join(".")),
            TKind::Bool(v) => self.0 += &format!("bool {v}"),
            TKind::Str(t) => self.0 += &format!("text {}", json_str(t)),
            TKind::Concat(items) => self.exprs("concat", items),
            TKind::Var(v) => self.0 += &format!("var {v}"),
            TKind::Bin(op, a, b) => self.exprs(op.text(), [&**a, b]),
            TKind::And(a, b) => self.exprs("and", [&**a, b]),
            TKind::Or(a, b) => self.exprs("or", [&**a, b]),
            TKind::Not(a) => self.exprs("not", [&**a]),
            TKind::Neg(a) => self.exprs("neg", [&**a]),
            TKind::Call(f, args) => self.exprs(&format!("call {f}"), args),
            TKind::Builtin(op, args) => {
                let name = match op {
                    Builtin::Math(n) => format!("Math {n}"),
                    Builtin::Native(n) => format!("Native {}", n.name),
                    op => format!("{op:?}"),
                };
                self.exprs(&name, args);
            }
            TKind::Index(a, i) => self.exprs("index", [&**a, i]),
            TKind::Field(a, i) => self.exprs(&format!("field {i}"), [&**a]),
            TKind::Array(items) => self.exprs("array", items),
            TKind::ArrayFill(n, v) => self.exprs("fill", [&**n, v]),
            TKind::ArrayRoom(n) => self.exprs("room", [&**n]),
            TKind::Hash(pairs) => self.exprs("hash", pairs.iter().flat_map(|(k, v)| [k, v])),
            TKind::Struct(fields) => {
                self.0 += "struct";
                self.filled(fields);
            }
            TKind::With(base, fields) => {
                self.exprs("with", [&**base]);
                self.filled(fields);
            }
            TKind::Do(first, value) => {
                self.0 += "do";
                self.lines(first);
                self.expr(value);
            }
            TKind::Block(b) => self.block(b),
            TKind::Nothing => self.0 += "nothing",
            TKind::CallBlock(b, args) => self.exprs("callblock", std::iter::once(&**b).chain(args)),
            TKind::Error => self.0 += "error",
        }
        self.0 += ")";
    }
    fn line(&mut self, s: &TStmt) {
        self.0 += "\n  (";
        match s {
            TStmt::Set { var, path, value } => self.exprs(&format!("set {var} [{}]", numbers(path)), [value]),
            TStmt::Store { arr, idx, path, value, known } => {
                self.exprs(&format!("store {known} [{}]", numbers(path)), [arr, idx, value]);
            }
            TStmt::Expr(e) => self.exprs("value", [e]),
            TStmt::If { cond, then, els } => {
                self.exprs("if", [cond]);
                self.lines(then);
                self.lines(els);
            }
            TStmt::While { cond, body, breaks } => {
                self.exprs(&format!("while {breaks}"), [cond]);
                self.lines(body);
            }
            TStmt::ForRange { var, from, to, inclusive, body } => {
                self.exprs(&format!("for {var} {inclusive}"), [from, to]);
                self.lines(body);
            }
            TStmt::Parallel(p) => {
                let (part, at) = (some(p.part), p.span);
                let _ = write!(self.0, "parallel {} {} {part} {} {}-{}", p.card, p.var, p.inclusive, at.start, at.end);
                self.exprs("", [&p.from, &p.to]);
                if let Some(wide) = &p.wide {
                    self.exprs(" wide", [wide]);
                }
                self.lines(&p.guards);
                self.block(&p.turns);
            }
            TStmt::ForEach { var, index, arr, body } => {
                self.exprs(&format!("each {var} {}", some(*index)), [arr]);
                self.lines(body);
            }
            TStmt::ForHash { key, value, hash, body } => {
                self.exprs(&format!("pairs {key} {}", some(*value)), [hash]);
                self.lines(body);
            }
            TStmt::Arena(body) => {
                self.0 += "arena";
                self.lines(body);
            }
            TStmt::Try(t) => {
                let own = numbers(&t.own);
                let _ = match &t.then {
                    After::Catch(v, _) => write!(self.0, "catch {} [{own}]", some(*v)),
                    After::Finally(_) => write!(self.0, "finally [{own}]"),
                };
                let _ = write!(self.0, " {}-{}", t.span.start, t.span.end);
                self.lines(&t.body);
                self.lines(t.after());
            }
            TStmt::Return(e) => {
                self.0 += "return";
                e.iter().for_each(|e| self.expr(e));
            }
            TStmt::Break => self.0 += "break",
            TStmt::Next => self.0 += "next",
        }
        self.0 += ")";
    }
}
