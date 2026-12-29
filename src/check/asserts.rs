//! `assert` and its family, with the messages that they have in Soli. Each one
//! is checked as the `if` and the `throw` that it stands for.

use std::collections::HashMap;

use super::parallel::leaves;
use super::{Checker, blocks::Give, end_with, fold, literal_float};
use crate::ast::*;
use crate::diag::{Diag, Span};
use crate::ir::*;

/// Names that no program can write: the values an assertion was given.
const GOT: &str = "(got)";
const WANTED: &str = "(wanted)";

pub fn is_assert(name: &str) -> bool {
    name.starts_with("assert") && super::BUILTINS.contains(&name)
}

impl Checker<'_> {
    pub fn assertion(&mut self, name: &str, args: &[Expr], span: Span) -> TExpr {
        let least = match name {
            "assert" | "assert_not" | "assert_null" | "assert_not_null" | "assert_raises" => 1,
            _ => 2,
        };
        // Then why it matters, if one wants to.
        if args.len() != least + 1 && !self.count(&format!("`{name}`"), least, args.len(), span) {
            args.iter().for_each(|a| drop(self.expr(a, None)));
            return self.bad(span);
        }
        if let ("assert", [cond]) = (name, args) {
            let cond = self.cond(cond);
            let (yes, _) = self.facts(&cond);
            self.known.extend(yes);
            return self.plain(TKind::Builtin(Builtin::Assert, vec![cond]), Ty::Void, span);
        }
        self.scopes.push(HashMap::new());
        let mut out = Vec::new();
        let done = match name {
            "assert_raises" => self.raises(args, span, &mut out),
            _ => {
                self.holds(name, &args[..least], args.get(least), span, &mut out);
                self.plain(
                    TKind::Builtin(Builtin::Assert, vec![self.plain(TKind::Bool(true), Ty::Bool, span)]),
                    Ty::Void,
                    span,
                )
            }
        };
        self.scopes.pop();
        self.after(out, done)
    }

    /// Gives a value a name for what follows.
    fn named(&mut self, name: &str, e: TExpr, out: &mut Vec<TStmt>) -> bool {
        let known = e.ty != Ty::Error;
        let held = self.hold(e, out);
        if let (TKind::Var(v), Some(s)) = (&held.kind, self.scopes.last_mut()) {
            s.insert(name.to_string(), *v);
        }
        known
    }

    fn holds(&mut self, name: &str, args: &[Expr], why: Option<&Expr>, span: Span, out: &mut Vec<TStmt>) {
        let write = |kind| Expr { kind, span };
        let place = |name: &str| if name == GOT { args[0].span } else { args[args.len() - 1].span };
        let word = |name: &str| Expr { kind: ExprKind::Name(name.into()), span: place(name) };
        let text = |s: &str| write(ExprKind::Str(s.into()));
        let call = |on: Expr, name: &str, args: Vec<Expr>| {
            let args = args.into_iter().map(|value| Arg { name: None, value }).collect();
            write(ExprKind::Method { recv: Box::new(on), name: name.into(), name_span: span, args })
        };
        let shown = |name: &str| call(word(name), "inspect", Vec::new());
        let two = |op| write(ExprKind::Bin(op, Box::new(word(GOT)), Box::new(word(WANTED))));

        let mut first = args[0].clone();
        // After `assert_not_null(x)`, `x` is a value.
        let direct =
            matches!(name, "assert" | "assert_not") || args.len() == 1 && matches!(first.kind, ExprKind::Name(_));
        if !direct {
            let got = self.value(&args[0], None);
            let like = got.ty.clone();
            let mut fine = self.named(GOT, got, out);
            first = Expr { span: first.span, ..word(GOT) };
            if let Some(b) = args.get(1) {
                let hint = match (&like, name) {
                    (Ty::Array(t), "assert_contains") => Some(&**t),
                    (Ty::Struct(_) | Ty::Array(_) | Ty::Hash(..) | Ty::Opt(_), "assert_eq" | "assert_ne") => {
                        Some(&like)
                    }
                    _ => None,
                };
                let mut wanted = self.value(b, hint);
                if matches!(hint, Some(Ty::Float32)) || literal_float(&wanted) && self.is_single(GOT) {
                    wanted.kind = fold(&wanted).unwrap_or(wanted.kind);
                    wanted = self.coerce(wanted, &Ty::Float32);
                }
                fine &= self.named(WANTED, wanted, out);
            }
            let holder = match name {
                "assert_contains" if !matches!(like, Ty::Str | Ty::Array(_)) => "a text or an array",
                "assert_hash_has_key" if !matches!(like, Ty::Hash(..)) => "a hash",
                _ => "",
            };
            if fine && !holder.is_empty() {
                let msg = format!("`{name}` looks into {holder}, and this is {}", self.name(&like));
                self.err(Diag::new("E0202", args[0].span, msg));
            }
            if !fine || !holder.is_empty() {
                return;
            }
        }
        let nil = |op| write(ExprKind::Bin(op, Box::new(first.clone()), Box::new(write(ExprKind::Nil))));
        let not = |e: Expr| Expr { span: e.span, kind: ExprKind::Not(Box::new(e)) };
        let (cond, mut message) = match name {
            "assert" => (first, vec![text("assertion failed")]),
            "assert_not" => (not(first), vec![text("expected false, got true")]),
            "assert_null" => {
                let got = call(first.clone(), "inspect", Vec::new());
                (nil(BinOp::Eq), vec![text("expected nil, got "), got])
            }
            "assert_not_null" => (nil(BinOp::Ne), vec![text("expected a value, got nil")]),
            "assert_eq" => (two(BinOp::Eq), vec![text("expected "), shown(WANTED), text(", got "), shown(GOT)]),
            "assert_ne" => (two(BinOp::Ne), vec![text("expected a value other than "), shown(WANTED)]),
            "assert_gt" | "assert_lt" => {
                let (op, how) = if name == "assert_gt" { (BinOp::Gt, "greater") } else { (BinOp::Lt, "less") };
                let how = format!(" to be {how} than ");
                (two(op), vec![text("expected "), shown(GOT), text(&how), shown(WANTED)])
            }
            "assert_contains" => {
                let has = call(word(GOT), "includes?", vec![word(WANTED)]);
                (has, vec![text("expected "), shown(GOT), text(" to contain "), shown(WANTED)])
            }
            _ => {
                let has = call(word(GOT), "has_key", vec![word(WANTED)]);
                (has, vec![text("expected "), shown(GOT), text(" to have key "), shown(WANTED)])
            }
        };
        if let Some(why) = why {
            message.splice(0..0, [why.clone(), text(": ")]);
        }
        let other = vec![throw(message, span)];
        self.stmt(&Stmt { kind: StmtKind::If { cond, then: Vec::new(), els: other }, span }, out);
    }

    fn is_single(&self, name: &str) -> bool {
        self.lookup(name).is_some_and(|v| self.vars[v].ty == Ty::Float32)
    }

    /// `assert_raises("fragment") do … end` gives the message of the error.
    fn raises(&mut self, args: &[Expr], span: Span, out: &mut Vec<TStmt>) -> TExpr {
        let [part @ .., Expr { kind: ExprKind::Block(names, body), .. }] = args else {
            args.iter().for_each(|a| drop(self.expr(a, None)));
            let d = Diag::new("E0203", span, "`assert_raises` takes a block");
            self.err(d.help("write `assert_raises(\"part of the message\") do … end`"));
            return self.bad(span);
        };
        if let Some((_, at)) = names.first() {
            self.err(Diag::new("E0203", *at, "the block of `assert_raises` takes no argument"));
        }
        if let Some((word, at)) = body.iter().find_map(|s| leaves(s, &["break", "next"])) {
            self.err(Diag::new("E0206", at, format!("`{word}` cannot leave the block of `assert_raises`")));
            return self.bad(span);
        }
        let write = |kind| Expr { kind, span };
        let word = |name: &str| write(ExprKind::Name(name.into()));
        let text = |s: &str| write(ExprKind::Str(s.into()));
        if let [part] = part {
            let part = self.typed(part, &Ty::Str);
            self.named(WANTED, part, out);
        }
        let nil = self.nil_for(Some(&Ty::opt(Ty::Str)), span);
        let got = self.new_var("", nil.ty.clone(), self.fresh(), SetBy::Program);
        out.push(self.set(got, nil));
        if let Some(s) = self.scopes.last_mut() {
            s.insert(GOT.to_string(), got);
        }
        // What the last line gives does not matter: it is there to fail.
        let mut body = body.clone();
        end_with(&mut body, &StmtKind::Give);
        let outer = self.give.replace(Give::Nobody);
        let keep = StmtKind::Assign { target: word(GOT), op: None, value: word("(error)") };
        let catch = Some((Some(("(error)".to_string(), Span::default())), vec![Stmt { kind: keep, span }]));
        self.stmt(&Stmt { kind: StmtKind::Try { body, catch, finally: None }, span }, out);
        self.give = outer;

        let unless = |cond, message: Vec<Expr>| Stmt {
            kind: StmtKind::If { cond, then: Vec::new(), els: vec![throw(message, span)] },
            span,
        };
        let raised = write(ExprKind::Bin(BinOp::Ne, Box::new(word(GOT)), Box::new(write(ExprKind::Nil))));
        self.stmt(&unless(raised, vec![text("expected the block to raise, but it raised nothing")]), out);
        if !part.is_empty() {
            let method = |on: &str, name: &str, args: Vec<Expr>| {
                let args = args.into_iter().map(|value| Arg { name: None, value }).collect();
                write(ExprKind::Method { recv: Box::new(word(on)), name: name.into(), name_span: span, args })
            };
            let (wanted, got) = (method(WANTED, "inspect", Vec::new()), method(GOT, "inspect", Vec::new()));
            let message = vec![text("expected an error containing "), wanted, text(", got "), got];
            self.stmt(&unless(method(GOT, "includes?", vec![word(WANTED)]), message), out);
        }
        let got = self.read(got, span);
        self.inner(got)
    }
}

fn throw(mut parts: Vec<Expr>, span: Span) -> Stmt {
    // A text that is ready takes no memory.
    let message = if parts.len() == 1 { parts.remove(0) } else { Expr { kind: ExprKind::Interp(parts), span } };
    let call = ExprKind::Call { name: "panic".into(), name_span: span, args: vec![message] };
    Stmt { kind: StmtKind::Expr(Expr { kind: call, span }), span }
}
