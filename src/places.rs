//! Which elements of an array belong to one turn of a parallel loop: `xs[i]`, or
//! a row, `xs[i * n + j]` where `j` is one of `0...n`. No other turn has them.

use std::collections::HashMap;
use std::ops::Range;

use crate::ast::BinOp;
use crate::ir::*;

/// What a turn has of an array from outside.
#[derive(Clone, Copy)]
pub enum Place<'a> {
    Item,
    /// A row of this many elements.
    Row(&'a TExpr),
}

impl Place<'_> {
    pub fn is(self, other: Self) -> bool {
        match (self, other) {
            (Place::Item, Place::Item) => true,
            (Place::Row(a), Place::Row(b)) => same(a, b),
            _ => false,
        }
    }
}

pub struct Places<'a> {
    turn: usize,
    own: Range<usize>,
    /// How many statements set each variable.
    sets: HashMap<usize, usize>,
    /// The value of the variables that one statement sets.
    values: HashMap<usize, &'a TExpr>,
    /// The loops that never count below 0, and the number they stop before.
    loops: HashMap<usize, &'a TExpr>,
}

impl<'a> Places<'a> {
    /// `body` is what a turn does, and `own` are its variables.
    pub fn new(turn: usize, own: &Range<usize>, body: &'a [TStmt]) -> Places<'a> {
        let mut p =
            Places { turn, own: own.clone(), sets: HashMap::new(), values: HashMap::new(), loops: HashMap::new() };
        let mut loops = Vec::new();
        walk(body, &mut |n| match n {
            Node::Sets(v, _) => *p.sets.entry(v).or_default() += 1,
            Node::Value(v, e) => drop(p.values.insert(v, e)),
            Node::Counts(v, from, to) => loops.push((v, from, to)),
            _ => {}
        });
        p.loops = loops.into_iter().filter(|(_, from, to)| p.is_positive(from, to)).map(|(v, _, to)| (v, to)).collect();
        p
    }

    /// The place of the element `idx`, if it is one of this turn.
    pub fn of(&self, idx: &'a TExpr) -> Option<Place<'a>> {
        let idx = self.value(idx);
        if self.is_turn(idx) {
            return Some(Place::Item);
        }
        let TKind::Bin(BinOp::Add, a, b) = &idx.kind else { return None };
        [(a, b), (b, a)].into_iter().find_map(|(row, col)| {
            let TKind::Var(j) = self.value(col).kind else { return None };
            let width = self.value(self.loops.get(&j)?);
            let TKind::Bin(BinOp::Mul, a, b) = &self.value(row).kind else { return None };
            let mine = |(i, n): (&'a TExpr, &'a TExpr)| self.is_turn(self.value(i)) && same(self.value(n), width);
            (self.stays(width) && [(&**a, &**b), (&**b, &**a)].into_iter().any(mine)).then_some(Place::Row(width))
        })
    }

    /// The place of the `count` elements that start at `at`: `i * n`, `i * n + 8`
    /// if the row has them, or `i * n + b * 8` where `b` is one of `0...n / 8`.
    pub fn of_lanes(&self, at: &'a TExpr, count: usize) -> Option<Place<'a>> {
        let (at, count) = (self.value(at), count as i64);
        // The numbers that a turn multiplies by its own one.
        let width = |e: &'a TExpr| {
            let TKind::Bin(BinOp::Mul, a, b) = &self.value(e).kind else { return None };
            let other = |(i, n): (&'a TExpr, &'a TExpr)| self.is_turn(self.value(i)).then(|| self.value(n));
            other((a, b)).or_else(|| other((b, a))).filter(|n| self.stays(n))
        };
        let (row, col) = match &at.kind {
            TKind::Bin(BinOp::Add, a, b) if width(a).is_some() => (width(a)?, Some(self.value(b))),
            TKind::Bin(BinOp::Add, a, b) => (width(b)?, Some(self.value(a))),
            _ => (width(at)?, None),
        };
        let fits = |from: i64| matches!(row.kind, TKind::Int(n) if from >= 0 && from.saturating_add(count) <= n);
        let inside = match col.map(|c| &c.kind) {
            None => fits(0),
            Some(TKind::Int(from)) => fits(*from),
            Some(TKind::Bin(BinOp::Mul, a, b)) => [(a, b), (b, a)].into_iter().any(|(block, by)| {
                let by = self.value(by);
                let TKind::Var(block) = self.value(block).kind else { return false };
                let Some(blocks) = self.loops.get(&block).map(|e| self.value(e)) else { return false };
                let whole = matches!(&blocks.kind, TKind::Bin(BinOp::Div, n, d) if same(self.value(n), row) && same(self.value(d), by));
                let known = matches!((&blocks.kind, &row.kind, &by.kind), (TKind::Int(k), TKind::Int(n), TKind::Int(b)) if k.checked_mul(*b).is_some_and(|all| all <= *n));
                matches!(by.kind, TKind::Int(b) if b >= count) && (whole || known)
            }),
            _ => false,
        };
        inside.then_some(Place::Row(row))
    }

    /// Is `from` 0 or more, when it is before `to`? It is for `n / 8 * 8...n` and
    /// `n - n % 8...n`: they come after `n` when it is negative.
    fn is_positive(&self, from: &'a TExpr, to: &'a TExpr) -> bool {
        let to = self.value(to);
        let part = |e: &'a TExpr, op: BinOp| match &self.value(e).kind {
            TKind::Bin(o, a, b) if *o == op && same(self.value(a), to) => Some(self.value(b)),
            _ => None,
        };
        let is_size = |e: &TExpr| matches!(e.kind, TKind::Int(n) if n > 0);
        match &self.value(from).kind {
            TKind::Int(n) => *n >= 0,
            TKind::Bin(BinOp::Mul, a, b) => {
                let b = self.value(b);
                is_size(b) && self.stays(to) && part(a, BinOp::Div).is_some_and(|d| same(d, b))
            }
            TKind::Bin(BinOp::Sub, a, b) => {
                self.stays(to) && same(self.value(a), to) && part(b, BinOp::Rem).is_some_and(is_size)
            }
            _ => false,
        }
    }

    /// What is in a variable of the turn that gets its value once.
    fn value(&self, mut e: &'a TExpr) -> &'a TExpr {
        while let TKind::Var(v) = &e.kind
            && self.own.contains(v)
            && self.sets.get(v) == Some(&1)
            && let Some(value) = self.values.get(v)
        {
            e = value;
        }
        e
    }

    fn is_turn(&self, e: &TExpr) -> bool {
        matches!(e.kind, TKind::Var(v) if v == self.turn)
    }

    /// Is it the same number for all the turns?
    fn stays(&self, e: &TExpr) -> bool {
        match &e.kind {
            TKind::Int(_) => true,
            TKind::Var(v) => !self.own.contains(v) && !self.sets.contains_key(v),
            TKind::Field(e, _) => self.stays(e),
            _ => false,
        }
    }
}

/// Are they the same number, or the same variable?
fn same(a: &TExpr, b: &TExpr) -> bool {
    match (&a.kind, &b.kind) {
        (TKind::Int(a), TKind::Int(b)) => a == b,
        (TKind::Var(a), TKind::Var(b)) => a == b,
        (TKind::Field(a, i), TKind::Field(b, j)) => i == j && same(a, b),
        _ => false,
    }
}
