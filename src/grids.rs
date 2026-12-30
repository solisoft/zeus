//! A product of matrices, in the tiles of a loop. Some cards have instructions
//! that multiply 16 rows by 16 columns at once, of numbers of 16 or 8 bits. Two
//! sums become that. One of numbers of 16 bits:
//!
//!     for k in 0...n
//!       sum += a[k * rows + row] * b[k * columns + column]
//!     end
//!
//! and one of numbers of 8 bits by blocks, each with a scale of its own:
//!
//!     for b in 0...blocks
//!       part = 0
//!       for i in 0...32
//!         part += a[(row * blocks + b) * 32 + i] * b[(column * blocks + b) * 32 + i]
//!       end
//!       sum += part.to_f32 * scales[row * blocks + b] * steps[column * blocks + b]
//!     end

use std::collections::HashMap;

use crate::ast::BinOp;
use crate::ir::*;
use crate::tiles::{On, Shared, depends};

/// The side of the matrices that a card multiplies.
pub const SIDE: usize = 16;

pub struct Grid<'a> {
    /// The lines that only name values, before the loop and in it.
    pub names: Vec<&'a TStmt>,
    /// The total of a row and a column, and what it starts from.
    pub sum: usize,
    pub start: &'a TExpr,
    pub turns: Turns<'a>,
    pub what: What<'a>,
}

/// The loop that adds.
pub struct Turns<'a> {
    pub var: usize,
    pub from: &'a TExpr,
    pub to: &'a TExpr,
    pub inclusive: bool,
}

pub enum What<'a> {
    /// The two numbers of 16 bits that a turn multiplies: the first one is the
    /// same for the whole row, the second one for the column.
    Halves(&'a TExpr, &'a TExpr),
    Bytes(Bytes<'a>),
}

/// A turn of the loop has another one inside, which goes from 0 to `count`.
pub struct Bytes<'a> {
    pub names: Vec<&'a TStmt>,
    pub var: usize,
    pub count: usize,
    pub row: &'a TExpr,
    pub column: &'a TExpr,
    /// What its total is multiplied by, for the row and for the column.
    pub by_row: Vec<&'a TExpr>,
    pub by_column: Vec<&'a TExpr>,
}

impl Grid<'_> {
    /// How much more is this whole number when `var` counts one more? Not known
    /// when that depends on the program.
    pub fn step(&self, e: &TExpr, var: usize) -> Option<i64> {
        match &e.kind {
            TKind::Var(v) if *v == var => Some(1),
            TKind::Var(v) => self.value(*v).map_or(Some(0), |e| self.step(e, var)),
            TKind::Int(_) => Some(0),
            TKind::Bin(BinOp::Add, l, r) => self.step(l, var)?.checked_add(self.step(r, var)?),
            TKind::Bin(BinOp::Sub, l, r) => self.step(l, var)?.checked_sub(self.step(r, var)?),
            TKind::Bin(BinOp::Mul, l, r) => match (self.step(l, var)?, &l.kind, self.step(r, var)?, &r.kind) {
                (0, _, 0, _) => Some(0),
                (n, _, 0, TKind::Int(by)) | (0, TKind::Int(by), n, _) => n.checked_mul(*by),
                _ => None,
            },
            _ => (!reads(&[e], var)).then_some(0),
        }
    }

    /// Is this whole number always one of the turns of `var`, after a number of
    /// whole rows of a matrix?
    pub fn even(&self, e: &TExpr, var: usize) -> bool {
        let side = SIDE as i64;
        match &e.kind {
            TKind::Int(n) => n % side == 0,
            TKind::Var(v) => *v == var || self.value(*v).is_some_and(|e| self.even(e, var)),
            TKind::Bin(BinOp::Mul, l, r) => [l, r].iter().any(|e| self.step(e, var) == Some(0) && self.even(e, var)),
            TKind::Bin(BinOp::Add | BinOp::Sub, l, r) => self.even(l, var) && self.even(r, var),
            _ => false,
        }
    }

    fn value(&self, var: usize) -> Option<&TExpr> {
        let more = if let What::Bytes(b) = &self.what { &b.names[..] } else { &[] };
        self.names.iter().chain(more).find_map(|s| match s {
            TStmt::Set { var: v, value, .. } if *v == var => Some(value),
            _ => None,
        })
    }
}

/// The product that the lines of a tile compute, if that is all they do. `before`
/// are those that name something for the row and the column.
pub fn find<'a>(shared: &Shared<'a>, before: impl Iterator<Item = &'a TStmt>) -> Option<Grid<'a>> {
    let on = &shared.on;
    let (last, first) = shared.first.split_last()?;
    let (turns, body) = turns(last)?;
    let (last, lines) = body.split_last()?;
    let (sum, more) = added(last)?;
    let (mut names, mut starts) = (before.map(name).collect::<Option<Vec<_>>>()?, Vec::new());
    for line in first {
        match line {
            TStmt::Set { var, value, .. } if *var == sum => starts.push(value),
            _ => names.push(name(line)?),
        }
    }
    let [start] = starts[..] else { return None };
    if start.ty != Ty::Float32 || depends(start, on) != (false, false) {
        return None;
    }
    let what = match lines.iter().position(|s| matches!(s, TStmt::ForRange { .. })) {
        None => {
            let half = |e: &'a TExpr| match &e.kind {
                TKind::Builtin(Builtin::ToFloat, of) if of[0].ty == Ty::Float16 => Some(&of[0]),
                _ if e.ty == Ty::Float16 => Some(e),
                _ => None,
            };
            let TKind::Bin(BinOp::Mul, x, y) = &more.kind else { return None };
            let (row, column) = sides(half(x)?, half(y)?, on)?;
            names.extend(lines.iter().map(name).collect::<Option<Vec<_>>>()?);
            What::Halves(row, column)
        }
        Some(at) => {
            let (before, after) = (&lines[..at], &lines[at + 1..]);
            let (inner, body) = self::turns(&lines[at])?;
            let (last, lines) = body.split_last()?;
            let (part, product) = added(last)?;
            let zero = |s: &&TStmt| matches!(s, TStmt::Set { var, value, .. } if *var == part && matches!(value.kind, TKind::Int(0)));
            if before.iter().filter(zero).count() != 1 {
                return None;
            }
            let others = before.iter().filter(|s| !zero(s)).chain(after);
            names.extend(others.map(name).collect::<Option<Vec<_>>>()?);
            let (TKind::Int(0), TKind::Int(count), false) = (&inner.from.kind, &inner.to.kind, inner.inclusive) else {
                return None;
            };
            let count = usize::try_from(*count).ok().filter(|n| *n > 0 && *n <= 4 * SIDE && n % SIDE == 0)?;
            let byte = |e: &'a TExpr| match &e.kind {
                TKind::Builtin(Builtin::Widen, of) if of[0].ty == Ty::Int8 => Some(&of[0]),
                _ => None,
            };
            let TKind::Bin(BinOp::Mul, x, y) = &product.kind else { return None };
            let (row, column) = sides(byte(x)?, byte(y)?, on)?;
            // The total of the part, once, and what it is multiplied by.
            let mut all = Vec::new();
            factors(more, &mut all);
            let total = |e: &&TExpr| matches!(&e.kind, TKind::Builtin(Builtin::IntToFloat, of) if matches!(of[0].kind, TKind::Var(v) if v == part));
            let (parts, all): (Vec<&TExpr>, Vec<&TExpr>) = all.into_iter().partition(total);
            let (by_column, by_row): (Vec<&TExpr>, Vec<&TExpr>) = all.into_iter().partition(|e| depends(e, on).1);
            if parts.len() != 1
                || by_column.iter().any(|e| depends(e, on).0)
                || reads(&by_row, part)
                || reads(&by_column, part)
            {
                return None;
            }
            let names = lines.iter().map(name).collect::<Option<_>>()?;
            What::Bytes(Bytes { names, var: inner.var, count, row, column, by_row, by_column })
        }
    };
    let inside = |v: usize| {
        let mut sets = false;
        walk(std::slice::from_ref(shared.first.last()?), &mut |n| sets |= matches!(n, Node::Sets(w, _) if w == v));
        Some(sets && v != sum)
    };
    // What comes after only needs the total, and no name has two values.
    let mut good = true;
    walk(shared.then, &mut |n| {
        if let Node::Expr(TExpr { kind: TKind::Var(v), .. }) = n {
            good &= inside(*v) == Some(false);
        }
    });
    let mut seen = Vec::new();
    let more = if let What::Bytes(b) = &what { &b.names[..] } else { &[] };
    for s in names.iter().chain(more) {
        let TStmt::Set { var, value, .. } = s else { continue };
        good &= !seen.contains(var) && !reads(&[value], sum);
        seen.push(*var);
    }
    good.then_some(Grid { names, sum, start, turns, what })
}

fn turns(line: &TStmt) -> Option<(Turns<'_>, &[TStmt])> {
    let TStmt::ForRange { var, from, to, inclusive, body } = line else { return None };
    Some((Turns { var: *var, from, to, inclusive: *inclusive }, body))
}

/// `total += more`: the variable, and what is added.
fn added(line: &TStmt) -> Option<(usize, &TExpr)> {
    let TStmt::Set { var, path, value } = line else { return None };
    let TKind::Bin(BinOp::Add, l, r) = &value.kind else { return None };
    let itself = |e: &TExpr| matches!(e.kind, TKind::Var(v) if v == *var);
    if !path.is_empty() || itself(l) == itself(r) {
        return None;
    }
    Some((*var, if itself(l) { r } else { l }))
}

/// A line that gives a name to a value which does not need the one before.
fn name(line: &TStmt) -> Option<&TStmt> {
    let TStmt::Set { var, path, value } = line else { return None };
    (path.is_empty() && !reads(&[value], *var)).then_some(line)
}

fn reads(all: &[&TExpr], var: usize) -> bool {
    let mut found = false;
    for e in all {
        walk_expr(e, &mut |n| found |= matches!(n, Node::Expr(TExpr { kind: TKind::Var(v), .. }) if *v == var));
    }
    found
}

/// The one of the row, then the one of the column.
fn sides<'a>(x: &'a TExpr, y: &'a TExpr, on: &HashMap<usize, On>) -> Option<(&'a TExpr, &'a TExpr)> {
    match (depends(x, on), depends(y, on)) {
        ((true, false), (false, true)) => Some((x, y)),
        ((false, true), (true, false)) => Some((y, x)),
        _ => None,
    }
}

fn factors<'a>(e: &'a TExpr, out: &mut Vec<&'a TExpr>) {
    match &e.kind {
        TKind::Bin(BinOp::Mul, l, r) if e.ty == Ty::Float32 => [l, r].into_iter().for_each(|e| factors(e, out)),
        _ => out.push(e),
    }
}
