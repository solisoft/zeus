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
        walk(body, &mut |n| match n {
            Node::Sets(v, _) => *p.sets.entry(v).or_default() += 1,
            Node::Value(v, e) => drop(p.values.insert(v, e)),
            Node::Counts(v, to) => drop(p.loops.insert(v, to)),
            _ => {}
        });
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
