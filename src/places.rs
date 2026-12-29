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

    /// The place of the `count` elements that start at `idx`, if they are all of
    /// this turn. A row starts at `i * n`. What is added to that stays in the row:
    /// a number, `j` which is one of `0...n`, or `b * 8` where `b` is one of
    /// `0...n / 8`, and a number too.
    pub fn of(&self, idx: &'a TExpr, count: usize) -> Option<Place<'a>> {
        if count == 1 && self.is_turn(self.value(idx)) {
            return Some(Place::Item);
        }
        let mut terms = Vec::new();
        self.terms(idx, &mut terms);
        // What is multiplied by the number of the turn.
        let width = |e: &&'a TExpr| {
            let TKind::Bin(BinOp::Mul, a, b) = &e.kind else { return None };
            let other = |i: &'a TExpr, n: &'a TExpr| self.is_turn(self.value(i)).then(|| self.value(n));
            other(a, b).or_else(|| other(b, a)).filter(|n| self.stays(n))
        };
        let at = terms.iter().position(|t| width(t).is_some())?;
        let row = width(&terms.swap_remove(at))?;
        // The numbers written in the source, and what counts.
        let (mut end, mut counter) = (count as i64, None);
        for t in terms {
            match &t.kind {
                TKind::Int(n) if *n >= 0 => end = end.checked_add(*n)?,
                _ if counter.is_none() => counter = Some(t),
                _ => return None,
            }
        }
        let is = |e: &TExpr| if let TKind::Int(n) = e.kind { Some(n) } else { None };
        let within = |last: Option<i64>| last.zip(is(row)).is_some_and(|(last, n)| last <= n);
        let Some(counter) = counter else { return within(Some(end)).then_some(Place::Row(row)) };
        let turns =
            |e: &TExpr| if let TKind::Var(j) = e.kind { self.loops.get(&j).map(|to| self.value(to)) } else { None };
        let inside = if let Some(to) = turns(counter) {
            end == 1 && same(to, row) || within(is(to).and_then(|to| (to - 1).checked_add(end)))
        } else {
            let TKind::Bin(BinOp::Mul, a, b) = &counter.kind else { return None };
            let (a, b) = (self.value(a), self.value(b));
            let (to, by) = turns(a).map(|to| (to, b)).or_else(|| turns(b).map(|to| (to, a)))?;
            let blocks =
                matches!(&to.kind, TKind::Bin(BinOp::Div, n, d) if same(self.value(n), row) && same(self.value(d), by));
            is(by).is_some_and(|by| end <= by && (blocks || within(is(to).and_then(|to| to.checked_mul(by)))))
        };
        inside.then_some(Place::Row(row))
    }

    /// What is added up in `e`.
    fn terms(&self, e: &'a TExpr, out: &mut Vec<&'a TExpr>) {
        let e = self.value(e);
        match &e.kind {
            TKind::Bin(BinOp::Add, a, b) => {
                self.terms(a, out);
                self.terms(b, out);
            }
            _ => out.push(e),
        }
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
