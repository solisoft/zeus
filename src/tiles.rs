//! A loop inside the turn of a `gpu for`, whose own turns do not need each
//! other either: a graphics card can then run a turn for each pair.
//!
//!     gpu for i in 0...n            # a row
//!       for j in 0...n              # one of its elements
//!         sum = 0.0.to_f32
//!         for k in 0...n
//!           sum += a[i * n + k] * b[k * n + j]
//!         end
//!         c[i * n + j] = sum
//!       end
//!     end
//!
//! When several pairs read the same elements, as here, one turn of the card
//! takes a tile of four rows by four columns, and reads each element once.

use std::collections::{HashMap, HashSet};

use crate::ast::BinOp;
use crate::ir::*;

pub struct Tiles<'a> {
    /// What comes before the loop inside: it only names values.
    pub before: &'a [TStmt],
    pub var: usize,
    pub from: &'a TExpr,
    pub to: &'a TExpr,
    pub inclusive: bool,
    pub body: &'a [TStmt],
    /// For tiles, on what each variable depends: the row, the column.
    pub on: Option<HashMap<usize, On>>,
}

/// What a value depends on: the row, the column.
pub type On = (bool, bool);

pub fn find<'a>(turn: usize, own: &std::ops::Range<usize>, lines: &'a [TStmt]) -> Option<Tiles<'a>> {
    let (last, before) = lines.split_last()?;
    let TStmt::ForRange { var, from, to, inclusive, body } = last else { return None };
    // The bounds are the same for all the rows, and the program knows them
    // before the loop.
    let outside = |e: &TExpr| {
        let mut yes = true;
        walk_expr(e, &mut |n| {
            if let Node::Expr(e) = n {
                yes &= match &e.kind {
                    TKind::Var(v) => !own.contains(v),
                    TKind::Int(_) | TKind::Builtin(Builtin::ArrayLen, _) => true,
                    TKind::Bin(op, ..) => !matches!(op, BinOp::Div | BinOp::Rem),
                    _ => false,
                };
            }
        });
        yes
    };
    if !outside(from) || !outside(to) || !before.iter().all(|s| matches!(s, TStmt::Set { .. })) || breaks(body) {
        return None;
    }
    // A variable that the lines before also name goes from one turn to the next.
    let mut named = HashSet::new();
    walk(before, &mut |n| match n {
        Node::Sets(v, _) | Node::Expr(&TExpr { kind: TKind::Var(v), .. }) => {
            named.insert(v);
        }
        _ => {}
    });
    let mut sets: HashMap<usize, Vec<Option<&TExpr>>> = HashMap::new();
    let mut whole: HashMap<usize, &TExpr> = HashMap::new();
    let mut stores: Vec<(usize, &TExpr)> = Vec::new();
    let mut good = true;
    walk(body, &mut |n| match n {
        Node::Sets(v, _) => {
            good &= !named.contains(&v);
            sets.entry(v).or_default().push(None);
        }
        Node::Value(v, e) => {
            whole.insert(v, e);
        }
        Node::Store(TExpr { kind: TKind::Var(a), .. }, idx) => stores.push((*a, idx)),
        Node::Store(..) => good = false,
        _ => {}
    });
    let place = Place { var: *var, sets: &sets, whole: &whole };
    good &= !stores.is_empty() && stores.iter().all(|(_, idx)| matches!(place.steps(idx), Some(1 | -1)));
    // Of an array that it writes, a turn only touches one element.
    let mine = |a: usize, idx: &TExpr| stores.iter().all(|(b, other)| a != *b || same(idx, other));
    good &= stores.iter().all(|(a, idx)| mine(*a, idx));
    walk(body, &mut |n| {
        let whole = |e: &TExpr| matches!(e.kind, TKind::Var(a) if stores.iter().any(|(b, _)| a == *b));
        match n {
            Node::Expr(TExpr { kind: TKind::Index(arr, idx), .. }) => {
                if let TKind::Var(a) = arr.kind {
                    good &= mine(a, idx);
                }
            }
            Node::Each(_, arr) => good &= !whole(arr),
            Node::Expr(TExpr { kind: TKind::Call(_, args), .. }) => good &= !args.iter().any(whole),
            _ => {}
        }
    });
    if !good {
        return None;
    }
    let on = simple(body).then(|| depend(turn, *var, before, body)).filter(|on| shares(body, on));
    let on = on.filter(|_| simple(before));
    Some(Tiles { before, var: *var, from, to, inclusive: *inclusive, body, on })
}

/// Can these lines leave the loop around them?
fn breaks(lines: &[TStmt]) -> bool {
    lines.iter().any(|s| match s {
        TStmt::Break | TStmt::Return(_) => true,
        TStmt::If { then, els, .. } => breaks(then) || breaks(els),
        TStmt::Arena(body) => breaks(body),
        _ => false,
    })
}

struct Place<'a> {
    var: usize,
    sets: &'a HashMap<usize, Vec<Option<&'a TExpr>>>,
    whole: &'a HashMap<usize, &'a TExpr>,
}

impl Place<'_> {
    /// By how much a number changes from one turn to the next.
    fn steps(&self, e: &TExpr) -> Option<i64> {
        match &e.kind {
            TKind::Int(_) | TKind::Builtin(Builtin::ArrayLen, _) => Some(0),
            TKind::Var(v) if *v == self.var => Some(1),
            TKind::Var(v) => match self.sets.get(v) {
                None => Some(0),
                Some(all) if all.len() == 1 => self.steps(self.whole.get(v)?),
                Some(_) => None,
            },
            TKind::Bin(op, l, r) => {
                let (l, r) = (self.steps(l)?, self.steps(r)?);
                match op {
                    BinOp::Add => l.checked_add(r),
                    BinOp::Sub => l.checked_sub(r),
                    BinOp::Mul if l == 0 && r == 0 => Some(0),
                    _ => None,
                }
            }
            _ => None,
        }
    }
}

/// The same number, written in the same way.
fn same(a: &TExpr, b: &TExpr) -> bool {
    match (&a.kind, &b.kind) {
        (TKind::Int(a), TKind::Int(b)) => a == b,
        (TKind::Var(a), TKind::Var(b)) => a == b,
        (TKind::Bin(o, a, b), TKind::Bin(p, c, d)) => o == p && same(a, c) && same(b, d),
        (TKind::Builtin(Builtin::ArrayLen, a), TKind::Builtin(Builtin::ArrayLen, b)) => same(&a[0], &b[0]),
        _ => false,
    }
}

/// Lines that a tile can do side by side: they all run, whatever the values.
fn simple(lines: &[TStmt]) -> bool {
    let whole = |s: &TStmt| match s {
        TStmt::Set { path, .. } | TStmt::Store { path, .. } => path.is_empty(),
        TStmt::ForRange { body, .. } => simple(body),
        _ => false,
    };
    let mut plain = lines.iter().all(whole);
    walk(lines, &mut |n| {
        if let Node::Expr(e) = n {
            plain &= !matches!(e.kind, TKind::And(..) | TKind::Or(..) | TKind::Do(..) | TKind::With(..));
        }
    });
    plain
}

/// On what each variable depends.
fn depend(row: usize, column: usize, before: &[TStmt], body: &[TStmt]) -> HashMap<usize, On> {
    let mut on = HashMap::from([(row, (true, false)), (column, (false, true))]);
    loop {
        let old = on.clone();
        for lines in [before, body] {
            walk(lines, &mut |n| {
                let Node::Value(v, e) = n else { return };
                let e = depends(e, &on);
                let now = on.entry(v).or_default();
                *now = (now.0 || e.0, now.1 || e.1);
            });
        }
        if on == old {
            return on;
        }
    }
}

pub fn depends(e: &TExpr, on: &HashMap<usize, On>) -> On {
    let mut all = (false, false);
    walk_expr(e, &mut |n| {
        if let Node::Expr(TExpr { kind: TKind::Var(v), .. }) = n
            && let Some(one) = on.get(v)
        {
            all = (all.0 || one.0, all.1 || one.1);
        }
    });
    all
}

/// Does a loop inside read elements that several pairs need? Its own bounds
/// have to be the same for all of them.
fn shares(lines: &[TStmt], on: &HashMap<usize, On>) -> bool {
    let (mut shares, mut even) = (false, true);
    fn loops(lines: &[TStmt], on: &HashMap<usize, On>, inside: bool, shares: &mut bool, even: &mut bool) {
        for s in lines {
            if let TStmt::ForRange { from, to, body, .. } = s {
                *even &= depends(from, on) == (false, false) && depends(to, on) == (false, false);
                loops(body, on, true, shares, even);
            } else if inside {
                walk(std::slice::from_ref(s), &mut |n| {
                    if let Node::Expr(TExpr { kind: TKind::Index(_, idx), .. }) = n {
                        *shares |= depends(idx, on) != (true, true);
                    }
                });
            }
        }
    }
    loops(lines, on, false, &mut shares, &mut even);
    shares && even
}
