//! Values that may be absent. An `Int?` is an `Int` or `nil`, and only a test
//! gives the `Int`: the checker follows which variables a test, or an
//! assignment, has shown to hold a value.
//!
//! In the typed tree a `T?` is a struct of two fields: whether it is there, and
//! the value.

use std::collections::{BTreeSet, HashSet};

use super::{Checker, always};
use crate::ast::*;
use crate::diag::{Diag, Span};
use crate::ir::*;

/// Variables that hold a value: when a condition is true, and when it is not.
type Facts = (BTreeSet<usize>, BTreeSet<usize>);

impl Checker<'_> {
    // ---- making and opening -------------------------------------------------

    pub fn nil(&self, of: &Ty, span: Span) -> TExpr {
        let there = self.plain(TKind::Bool(false), Ty::Bool, span);
        self.plain(TKind::Struct(vec![(0, there)]), Ty::opt(of.clone()), span)
    }
    pub fn some(&self, e: TExpr) -> TExpr {
        if matches!(e.ty, Ty::Opt(_)) {
            return e;
        }
        let (ty, reg, span) = (Ty::opt(e.ty.clone()), e.reg, e.span);
        let there = self.plain(TKind::Bool(true), Ty::Bool, span);
        self.mk(TKind::Struct(vec![(0, there), (1, e)]), ty, reg, span)
    }
    fn is_there(&self, e: &TExpr, span: Span) -> TExpr {
        self.plain(TKind::Field(Box::new(e.clone()), 0), Ty::Bool, span)
    }
    pub fn inner(&self, e: TExpr) -> TExpr {
        let Ty::Opt(t) = e.ty.clone() else { return e };
        let (reg, span) = (e.reg, e.span);
        self.mk(TKind::Field(Box::new(e), 1), *t, reg, span)
    }

    /// `nil` where `want` is expected.
    pub fn nil_for(&mut self, want: Option<&Ty>, span: Span) -> TExpr {
        match want {
            Some(Ty::Opt(t)) => return self.nil(t, span),
            Some(Ty::Error) => {}
            Some(t) => {
                let name = self.name(t);
                let msg = format!("{name} is needed here, and nil is not one");
                self.err(Diag::new("E0215", span, msg).help(format!("a type that accepts nil is written `{name}?`")));
            }
            None => {
                let help = "write it as `let x: Int? = nil`, with the type it can hold";
                self.err(Diag::new("E0212", span, "nil needs a type").help(help));
            }
        }
        self.bad(span)
    }

    /// Refuses a value that may be nil where one is used.
    pub fn present(&mut self, e: TExpr) -> TExpr {
        if !matches!(e.ty, Ty::Opt(_)) {
            return e;
        }
        let text = self.text(e.span);
        let short = text.len() < 40 && !text.contains('\n');
        let named = matches!(&e.kind, TKind::Var(v) if self.vars[*v].name == text);
        let msg = if short { format!("`{text}` may be nil here") } else { "this value may be nil".into() };
        let help = if named {
            format!("test it first, as in `if {text} != nil`, or say what replaces nil: `({text} ?? …)`")
        } else {
            "give it a name and test it: `x = …`, then `if x != nil`. Or say what replaces nil: `(… ?? 0)`".into()
        };
        self.err(Diag::new("E0215", e.span, msg).help(help));
        self.bad(e.span)
    }

    /// The value with the possible nil that a test already excluded.
    fn whole(&mut self, e: &Expr) -> TExpr {
        match &e.kind {
            ExprKind::Name(n) if self.lookup(n).is_some() => {
                let v = self.lookup(n).unwrap_or(0);
                self.read(v, e.span)
            }
            _ => self.value(e, None),
        }
    }

    // ---- tests --------------------------------------------------------------

    /// `x == nil`, or `x != nil`.
    pub fn nil_test(&mut self, e: &Expr, equal: bool, span: Span) -> TExpr {
        let x = self.whole(e);
        let there = match &x.ty {
            Ty::Opt(_) => self.is_there(&x, span),
            Ty::Error => return self.bad(span),
            t => {
                let msg = format!("this is always {}: {} is never nil", !equal, self.name(t));
                self.err(Diag::new("E0215", span, msg).help("remove the test, or declare a type that accepts nil"));
                return self.bad(span);
            }
        };
        if equal { self.plain(TKind::Not(Box::new(there)), Ty::Bool, span) } else { there }
    }

    /// `==` or `!=` when a side may be nil: nil is equal to nil only.
    pub fn same_or_nil(&mut self, op: BinOp, l: TExpr, r: TExpr, span: Span) -> TExpr {
        let mut out = Vec::new();
        let (l, r) = (self.hold(l, &mut out), self.hold(r, &mut out));
        let flag = |c: &Self, e: &TExpr| match e.ty {
            Ty::Opt(_) => c.is_there(e, span),
            _ => c.plain(TKind::Bool(true), Ty::Bool, span),
        };
        let (a, b) = (flag(self, &l), flag(self, &r));
        let values = self.bin(BinOp::Eq, self.inner(l), self.inner(r), span);
        if values.ty == Ty::Error {
            return values;
        }
        let logic = |c: &Self, kind| c.plain(kind, Ty::Bool, span);
        let not = |c: &Self, e: &TExpr| logic(c, TKind::Not(Box::new(e.clone())));
        let none = logic(self, TKind::And(Box::new(not(self, &a)), Box::new(not(self, &b))));
        let both = logic(self, TKind::And(Box::new(a), Box::new(b)));
        let equal = logic(self, TKind::And(Box::new(both), Box::new(values)));
        let any = logic(self, TKind::Or(Box::new(none), Box::new(equal)));
        let answer = if op == BinOp::Ne { not(self, &any) } else { any };
        self.plain(TKind::Do(out, Box::new(answer)), Ty::Bool, span)
    }

    /// `a ?? b`
    pub fn or_else(&mut self, a: &Expr, b: &Expr, want: Option<&Ty>, span: Span) -> TExpr {
        let first = self.whole(a);
        let Ty::Opt(t) = first.ty.clone() else {
            if first.ty != Ty::Error {
                let msg = format!("`??` replaces nil, and {} is never nil", self.name(&first.ty));
                let help = match a.kind {
                    ExprKind::Bin(..) | ExprKind::And(..) | ExprKind::Or(..) | ExprKind::Not(_) => {
                        "`??` goes last: `n + x ?? 0` is `(n + x) ?? 0`. Write `n + (x ?? 0)`"
                    }
                    _ => "remove it, and what follows",
                };
                self.err(Diag::new("E0215", a.span, msg).help(help));
            }
            self.value(b, want);
            return self.bad(span);
        };
        let before = self.known.clone();
        let second = self.value(b, Some(want.filter(|w| matches!(w, Ty::Opt(_))).unwrap_or(&t)));
        self.known.retain(|v| before.contains(v));
        let ty = if matches!(second.ty, Ty::Opt(_)) { first.ty.clone() } else { *t };
        let second = self.coerce(second, &ty);
        if second.ty == Ty::Error {
            return self.bad(span);
        }
        let mut out = Vec::new();
        let first = self.hold(first, &mut out);
        let cond = self.is_there(&first, span);
        let value = if matches!(ty, Ty::Opt(_)) { first } else { self.inner(first) };
        let reg = value.reg.join(second.reg);
        let var = self.new_var("", ty, reg, false);
        let set = |value| vec![TStmt::Set { var, path: Vec::new(), value }];
        out.push(TStmt::If { cond, then: set(value), els: set(second) });
        let result = self.read(var, span);
        let (ty, reg) = (result.ty.clone(), result.reg);
        self.mk(TKind::Do(out, Box::new(result)), ty, reg, span)
    }

    // ---- what the tests have shown ------------------------------------------

    pub fn facts(&self, cond: &TExpr) -> Facts {
        let (mut yes, mut no) = facts(cond);
        // A block in the condition may have run after the test.
        walk_expr(cond, &mut |n| {
            if let Node::Sets(v, _) = n {
                yes.remove(&v);
                no.remove(&v);
            }
        });
        (yes, no)
    }

    /// Checks what only runs when the variables of `more` hold a value.
    pub fn knowing<T>(&mut self, more: BTreeSet<usize>, check: impl FnOnce(&mut Self) -> T) -> T {
        let before = self.known.clone();
        self.known.extend(more);
        let out = check(self);
        self.known.retain(|v| before.contains(v));
        out
    }

    /// Both ways of an `if`, and what is still known after it.
    pub fn branches(&mut self, cond: &TExpr, then: &[Stmt], els: &[Stmt]) -> (Vec<TStmt>, Vec<TStmt>) {
        let (yes, no) = self.facts(cond);
        let mut other = self.known.clone();
        self.known.extend(yes);
        other.extend(no);
        let then = self.block(then);
        let first = std::mem::replace(&mut self.known, other);
        let els = self.block(els);
        let ends = |b: &[TStmt]| always(b, &|s| matches!(s, TStmt::Return(_) | TStmt::Break | TStmt::Next));
        match (ends(&then), ends(&els)) {
            (true, _) => {}
            (false, true) => self.known = first,
            (false, false) => self.known.retain(|v| first.contains(v)),
        }
        (then, els)
    }

    /// These statements may run again, or later: what they assign may be nil
    /// from the start.
    pub fn forget(&mut self, body: &[Stmt]) {
        if self.known.is_empty() {
            return;
        }
        let mut names = HashSet::new();
        assigned(body, &mut names);
        for v in names.iter().filter_map(|n| self.lookup(n)).collect::<Vec<_>>() {
            self.known.remove(&v);
        }
    }

    /// After `x = value`.
    pub fn now_holds(&mut self, var: usize, there: bool) {
        if there && matches!(self.vars[var].ty, Ty::Opt(_)) {
            self.known.insert(var);
        } else {
            self.known.remove(&var);
        }
    }
}

fn facts(e: &TExpr) -> Facts {
    match &e.kind {
        TKind::Field(x, 0) => match (&x.kind, &x.ty) {
            (TKind::Var(v), Ty::Opt(_)) => ([*v].into(), BTreeSet::new()),
            _ => Facts::default(),
        },
        TKind::Not(x) => {
            let (yes, no) = facts(x);
            (no, yes)
        }
        TKind::And(a, b) => {
            let ((yes, no), (yes2, no2)) = (facts(a), facts(b));
            (&yes | &yes2, &no & &no2)
        }
        TKind::Or(a, b) => {
            let ((yes, no), (yes2, no2)) = (facts(a), facts(b));
            (&yes & &yes2, &no | &no2)
        }
        _ => Facts::default(),
    }
}

/// The names that statements assign, in the blocks inside them too.
fn assigned(body: &[Stmt], names: &mut HashSet<String>) {
    for s in body {
        match &s.kind {
            StmtKind::Let { value, .. } => in_expr(value, names),
            StmtKind::Assign { target, value, .. } => {
                match &target.kind {
                    ExprKind::Name(n) => drop(names.insert(n.clone())),
                    _ => in_expr(target, names),
                }
                in_expr(value, names);
            }
            StmtKind::Expr(e) | StmtKind::Give(e) | StmtKind::Return(Some(e)) => in_expr(e, names),
            StmtKind::If { cond, then, els } => {
                in_expr(cond, names);
                assigned(then, names);
                assigned(els, names);
            }
            StmtKind::While { cond: e, body }
            | StmtKind::ForEach { iter: e, body, .. }
            | StmtKind::Each { iter: e, body, .. } => {
                in_expr(e, names);
                assigned(body, names);
            }
            StmtKind::ForRange { from, to, body, .. } => {
                in_expr(from, names);
                in_expr(to, names);
                assigned(body, names);
            }
            StmtKind::Arena(body) => assigned(body, names),
            StmtKind::Return(None) | StmtKind::Break | StmtKind::Next => {}
        }
    }
}

fn in_expr(e: &Expr, names: &mut HashSet<String>) {
    match &e.kind {
        ExprKind::Int(_) | ExprKind::Float(_) | ExprKind::Bool(_) | ExprKind::Str(_) => {}
        ExprKind::Nil | ExprKind::Name(_) => {}
        ExprKind::Not(a) | ExprKind::Neg(a) => in_expr(a, names),
        ExprKind::Bin(_, a, b)
        | ExprKind::And(a, b)
        | ExprKind::Or(a, b)
        | ExprKind::Index(a, b)
        | ExprKind::OrElse(a, b) => {
            in_expr(a, names);
            in_expr(b, names);
        }
        ExprKind::Interp(items) | ExprKind::Array(items) | ExprKind::Call { args: items, .. } => {
            items.iter().for_each(|e| in_expr(e, names));
        }
        ExprKind::Hash(items) => items.iter().for_each(|(k, v)| {
            in_expr(k, names);
            in_expr(v, names);
        }),
        ExprKind::Method { recv, args, .. } => {
            in_expr(recv, names);
            args.iter().for_each(|a| in_expr(&a.value, names));
        }
        ExprKind::Block(_, body) => assigned(body, names),
    }
}
