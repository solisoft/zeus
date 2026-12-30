//! Totals of a parallel loop: `sum += x` in every turn, when nothing else in the
//! loop uses `sum`. The turns are cut in parts, always the same ones for the
//! same loop. Each part has a total of its own, and they are put together in
//! order at the end: the answer does not depend on the number of cores.

use std::collections::HashMap;

use super::Checker;
use super::parallel::{Turns, below};
use crate::ast::*;
use crate::diag::{Diag, Span};
use crate::ir::*;

/// How the turns change a total.
#[derive(Clone, Copy, PartialEq)]
enum How {
    Add,
    Times,
    Min,
    Max,
}

/// A variable from outside that the turns add to.
pub struct Total {
    name: String,
    /// The variable itself, the array of what each part gives, and the variable
    /// that stands for it in the loop.
    whole: usize,
    parts: usize,
    own: usize,
    how: How,
}

/// The name that a statement changes and how, when it is one of the ways above.
fn way(s: &Stmt) -> Option<(&str, How)> {
    let StmtKind::Assign { target: Expr { kind: ExprKind::Name(n), .. }, op, value } = &s.kind else { return None };
    let is_it = |e: &Expr| matches!(&e.kind, ExprKind::Name(m) if m == n);
    let (how, again) = match (op, &value.kind) {
        (Some(BinOp::Add | BinOp::Sub), _) => (How::Add, 0),
        (Some(BinOp::Mul), _) => (How::Times, 0),
        (None, ExprKind::Bin(BinOp::Add | BinOp::Sub, a, _)) if is_it(a) => (How::Add, 1),
        (None, ExprKind::Bin(BinOp::Mul, a, _)) if is_it(a) => (How::Times, 1),
        // `best = [best, x].min`
        (None, ExprKind::Method { recv, name, args, .. }) if args.is_empty() => match (&recv.kind, name.as_str()) {
            (ExprKind::Array(items), "min") if items.first().is_some_and(is_it) => (How::Min, 1),
            (ExprKind::Array(items), "max") if items.first().is_some_and(is_it) => (How::Max, 1),
            _ => return None,
        },
        _ => return None,
    };
    (uses(std::slice::from_ref(s), n).len() == again + 1).then_some((n, how))
}

/// Where these statements name `n`.
fn uses(body: &[Stmt], n: &str) -> Vec<Span> {
    let mut out = Vec::new();
    visit(body, &mut |p| match p {
        Part::Expr(Expr { kind: ExprKind::Name(m), span }) if m == n => out.push(*span),
        _ => {}
    });
    out
}

/// Does something in `body` make a variable of this name?
fn makes(body: &[Stmt], n: &str) -> bool {
    let mut found = false;
    visit(body, &mut |p| {
        found |= match p {
            Part::Stmt(s) => match &s.kind {
                StmtKind::Let { name, .. } => name == n,
                StmtKind::ForRange { var, .. } | StmtKind::ForEach { var, .. } => var.0 == n,
                StmtKind::Each { vars, .. } => vars.iter().any(|(v, _)| v == n),
                _ => false,
            },
            Part::Expr(Expr { kind: ExprKind::Block(names, _), .. }) => names.iter().any(|(v, _)| v == n),
            _ => false,
        }
    });
    found
}

impl Checker<'_> {
    /// The totals of a loop. What is wrong with the others is for `apart`.
    pub fn totals(&mut self, body: &[Stmt]) -> Vec<Total> {
        let mut found: Vec<(String, How, Vec<Span>)> = Vec::new();
        let mut mixed = Vec::new();
        visit(body, &mut |p| {
            let Part::Stmt(s) = p else { return };
            let Some((name, how)) = way(s) else { return };
            match found.iter_mut().find(|(n, ..)| n == name) {
                Some((_, first, _)) if *first != how => mixed.push(name.to_string()),
                Some((.., lines)) => lines.push(s.span),
                None => found.push((name.to_string(), how, vec![s.span])),
            }
        });
        let mut out = Vec::new();
        for (name, how, lines) in found {
            let Some(whole) = self.lookup(&name) else { continue };
            let Var { ty, set_by, .. } = &self.vars[whole];
            let number = matches!(ty, Ty::Int | Ty::Float | Ty::Float32) && *set_by == SetBy::Program;
            let set = |s: &Stmt| matches!(&s.kind, StmtKind::Assign { target: Expr { kind: ExprKind::Name(n), .. }, .. } if *n == name);
            let mut other = false;
            visit(body, &mut |p| other |= matches!(p, Part::Stmt(s) if set(s) && !lines.contains(&s.span)));
            if !number || other || mixed.contains(&name) || makes(body, &name) {
                continue;
            }
            let inside = |s: Span| lines.iter().any(|l| l.start <= s.start && s.end <= l.end);
            if let Some(at) = uses(body, &name).into_iter().find(|s| !inside(*s)) {
                let msg = format!("a turn cannot read `{name}`: the others are changing it at the same time");
                self.err(Diag::new("E0214", at, msg).help("read it after the loop"));
            }
            out.push(Total { name, whole, parts: 0, own: 0, how });
        }
        out
    }

    /// `parallel for` with totals. `turns` checks the body.
    pub fn adding_up(
        &mut self,
        by: By,
        mut totals: Vec<Total>,
        (from, to, inclusive): (TExpr, TExpr, bool),
        span: Span,
        turns: impl FnOnce(&mut Self, usize) -> Turns,
        out: &mut Vec<TStmt>,
    ) {
        let int = |c: &Self, n: i64| c.plain(TKind::Int(n), Ty::Int, span);
        let mut lines = Vec::new();
        let wide = below(&from, &to, inclusive);
        let (from, to) = (self.hold(from, &mut lines), self.hold(to, &mut lines));
        let closed = self.plain(TKind::Bool(inclusive), Ty::Bool, span);
        let ends = vec![from, to, closed];
        let count = self.own("(parts)", &[&Ty::Int], ends.clone(), Ty::Int, span);
        let count = self.hold(count, &mut lines);
        for t in &mut totals {
            let ty = self.vars[t.whole].ty.clone();
            let nothing = self.nothing_yet(t.how, &ty, span);
            let fill = TKind::ArrayFill(Box::new(count.clone()), Box::new(nothing));
            let parts = self.mk(fill, Ty::Array(Box::new(ty)), self.fresh(), span);
            t.parts = self.new_var("", parts.ty.clone(), parts.reg, SetBy::Loop);
            lines.push(self.set(t.parts, parts));
        }
        let first = self.vars.len();
        let params = [0, 1].map(|_| self.new_var("", Ty::Int, Region::NONE, SetBy::Loop));
        let part = self.new_var("", Ty::Int, Region::NONE, SetBy::Loop);
        self.scopes.push(HashMap::new());
        for t in &mut totals {
            let ty = self.vars[t.whole].ty.clone();
            t.own = self.bind(&t.name, self.vars[t.whole].at, ty, Region::NONE, SetBy::Program);
        }
        let Turns { var, body, guards, own } = turns(self, first);
        self.scopes.pop();

        // What one part does: its turns, on its own totals.
        let mut one = Vec::new();
        for t in &totals {
            let ty = self.vars[t.whole].ty.clone();
            let nothing = self.nothing_yet(t.how, &ty, span);
            one.push(self.set(t.own, nothing));
        }
        let bound = |c: &mut Self, name: &str| {
            let args = [ends.clone(), vec![c.read(part, span)]].concat();
            c.own(name, &[&Ty::Int], args, Ty::Int, span)
        };
        let (low, high) = (bound(self, "(part_start)"), bound(self, "(part_end)"));
        one.push(TStmt::ForRange { var, from: low, to: high, inclusive: true, body });
        for t in &totals {
            let (arr, idx) = (self.read(t.parts, span), self.read(part, span));
            one.push(TStmt::Store { arr, idx, path: Vec::new(), value: self.read(t.own, span), known: true });
        }
        let [low, high] = params.map(|v| self.read(v, span));
        let body = vec![TStmt::ForRange { var: part, from: low, to: high, inclusive: true, body: one }];
        let turns = Block { params: params.to_vec(), own, body, ret: Ty::Void };
        let from = int(self, 0);
        let part = Some(part);
        lines.push(TStmt::Parallel(Box::new(Parallel {
            card: by == By::Card,
            var,
            part,
            from,
            to: count,
            inclusive: false,
            wide,
            guards,
            turns,
            span,
        })));

        for t in &totals {
            let ty = self.vars[t.whole].ty.clone();
            let x = self.new_var("", ty, Region::NONE, SetBy::Loop);
            let (x_value, whole) = (self.read(x, span), self.read(t.whole, span));
            let line = match t.how {
                How::Add | How::Times => {
                    let op = if t.how == How::Add { BinOp::Add } else { BinOp::Mul };
                    let value = self.bin(op, whole, x_value, span);
                    self.set(t.whole, value)
                }
                How::Min => self.better(t.whole, x_value, "min", span),
                How::Max => self.better(t.whole, x_value, "max", span),
            };
            lines.push(TStmt::ForEach { var: x, index: None, arr: self.read(t.parts, span), body: vec![line] });
        }
        out.push(TStmt::Arena(lines));
    }

    /// What a total is before its first turn, for each part: it changes nothing
    /// to the others, down to the sign of a zero.
    fn nothing_yet(&mut self, how: How, ty: &Ty, span: Span) -> TExpr {
        let (whole, float) = match how {
            How::Add => (0, -0.0),
            How::Times => (1, 1.0),
            How::Min => (i64::MAX, f64::INFINITY),
            How::Max => (i64::MIN, f64::NEG_INFINITY),
        };
        self.plain(if *ty == Ty::Int { TKind::Int(whole) } else { TKind::Float(float) }, ty.clone(), span)
    }
}
