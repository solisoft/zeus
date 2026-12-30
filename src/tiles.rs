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

use std::collections::{BTreeMap, HashMap, HashSet};

use crate::ast::BinOp;
use crate::ir::*;
use crate::places::{Need, Places, same};
use crate::sums;

pub struct Tiles<'a> {
    /// What comes before the loop inside: it only names values.
    pub before: &'a [TStmt],
    pub var: usize,
    pub from: &'a TExpr,
    pub to: &'a TExpr,
    pub inclusive: bool,
    pub body: &'a [TStmt],
    pub shared: Option<Shared<'a>>,
}

impl<'a> Tiles<'a> {
    /// The loop inside and the one in it, when they are worth tiles by themselves:
    /// the turns of the first loop are then tables, such as the heads of a language
    /// model, each with a product of matrices. A small table would leave most of
    /// the card without work.
    ///
    /// Without tiles, the turns of the three loops run at the same time when each one
    /// has a loop of its own: a card waits long for each element, so it needs many
    /// turns that wait together.
    pub fn inside(&self, own: &std::ops::Range<usize>, some: &[&TExpr]) -> Option<Tiles<'a>> {
        let some = [some, &[self.to]].concat();
        let small = |t: &Tiles| matches!(t.to.kind, TKind::Int(..32));
        let t = find(self.var, own, &some, self.body)?;
        let good = match t.shared {
            Some(_) => !small(self) && !small(&t),
            None => self.shared.is_none() && t.body.iter().any(|s| matches!(s, TStmt::ForRange { .. })),
        };
        (simple(self.before) && good).then_some(t)
    }
}

/// How a tile reads once what its pairs share.
pub struct Shared<'a> {
    /// On what each variable depends: the row, the column.
    pub on: HashMap<usize, On>,
    /// The lines that run for all its pairs side by side: the loops inside, and
    /// what comes before.
    pub first: &'a [TStmt],
    /// The lines after, for one pair at a time.
    pub then: &'a [TStmt],
}

/// What a value depends on: the row, the column.
pub type On = (bool, bool);

/// None of the numbers `some` is 0.
pub fn find<'a>(turn: usize, own: &std::ops::Range<usize>, some: &[&TExpr], lines: &'a [TStmt]) -> Option<Tiles<'a>> {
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
    let values = Values::new(body);
    let mut good = !values.sets.keys().any(|v| named.contains(v));
    // Of an array that it writes, a turn only touches what no other one has:
    // `pixels[at]` to `pixels[at + 3]`, when `at` goes by 4.
    let mut spots: HashMap<usize, Vec<&TExpr>> = HashMap::new();
    walk(body, &mut |n| match n {
        Node::Store(TExpr { kind: TKind::Var(a), .. }, idx) => spots.entry(*a).or_default().push(idx),
        Node::Store(..) => good = false,
        _ => {}
    });
    let written: HashSet<usize> = spots.keys().copied().collect();
    let turns = match (&from.kind, &to.kind) {
        (TKind::Int(from), TKind::Int(to)) => to.checked_sub(*from).and_then(|n| n.checked_add(*inclusive as i64)),
        _ => None,
    };
    walk(body, &mut |n| {
        let whole = |e: &TExpr| matches!(e.kind, TKind::Var(a) if written.contains(&a));
        match n {
            Node::Expr(TExpr { kind: TKind::Index(arr, idx), .. }) => {
                if let TKind::Var(a) = arr.kind
                    && let Some(all) = spots.get_mut(&a)
                {
                    all.push(idx);
                }
            }
            Node::Each(_, arr) => good &= !whole(arr),
            Node::Expr(TExpr { kind: TKind::Call(_, args), .. }) => good &= !args.iter().any(whole),
            _ => {}
        }
    });
    good &= !spots.is_empty()
        && spots
            .values()
            .all(|all| values.apart(*var, turns, all) || columns(*var, (from, to, *inclusive), some, body, all));
    if !good {
        return None;
    }
    let side = body.iter().take_while(|s| simple(std::slice::from_ref(s))).count();
    let loops = body[..side].iter().rposition(|s| matches!(s, TStmt::ForRange { .. }));
    let shared = loops.filter(|_| simple(before)).map(|last| {
        let (first, then) = body.split_at(last + 1);
        Shared { on: depend(turn, *var, before, body), first, then }
    });
    let shared = shared.filter(|s| shares(s.first, &s.on));
    Some(Tiles { before, var: *var, from, to, inclusive: *inclusive, body, shared })
}

/// In the turn of one row, does each column have places of its own, as each turn
/// of a parallel loop does? The rows have theirs already.
fn columns<'a>(
    var: usize,
    (from, to, inclusive): (&'a TExpr, &'a TExpr, bool),
    some: &[&TExpr],
    body: &'a [TStmt],
    all: &[&'a TExpr],
) -> bool {
    let mut own = HashSet::from([var]);
    walk(body, &mut |n| {
        if let Node::Sets(v, _) = n {
            own.insert(v);
        }
    });
    let wide = (!inclusive && matches!(from.kind, TKind::Int(0..))).then_some(to);
    let places = Places::new(var, own, wide, body);
    let sure = |n: &Need| matches!(n, Need::Some(e) if some.iter().any(|n| same(e, n)));
    let mut each = all.iter().map(|idx| places.of(idx, 1).filter(|p| p.needs.iter().all(sure)));
    let first = each.next().flatten();
    first.is_some_and(|first| each.all(|p| p.as_ref() == Some(&first)))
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

/// What the variables of a turn hold, as far as the program says it.
pub struct Values<'a> {
    /// How many statements set each one.
    sets: HashMap<usize, usize>,
    whole: HashMap<usize, &'a TExpr>,
    /// The loops that count between two numbers of the program.
    loops: HashMap<usize, (i64, i64)>,
}

/// A sum of products of variables, each with how many times it is there. The
/// plain number is the product of nothing.
type Sum = BTreeMap<Vec<Atom>, i64>;

#[derive(Clone, PartialEq, Eq, PartialOrd, Ord)]
enum Atom {
    Var(usize),
    Length(usize),
}

impl<'a> Values<'a> {
    pub fn new(body: &'a [TStmt]) -> Values<'a> {
        let mut v = Values { sets: HashMap::new(), whole: HashMap::new(), loops: HashMap::new() };
        walk(body, &mut |n| match n {
            Node::Sets(var, _) => *v.sets.entry(var).or_default() += 1,
            Node::Value(var, e) => drop(v.whole.insert(var, e)),
            Node::Counts(var, TExpr { kind: TKind::Int(from), .. }, TExpr { kind: TKind::Int(to), .. }) => {
                v.loops.insert(var, (*from, *to));
            }
            _ => {}
        });
        v
    }

    fn sum(&self, e: &TExpr) -> Option<Sum> {
        let one = |atom| Some(Sum::from([(vec![atom], 1)]));
        match &e.kind {
            TKind::Int(n) => Some(Sum::from([(Vec::new(), *n)])),
            TKind::Var(v) => match (self.sets.get(v), self.whole.get(v)) {
                (None, _) => one(Atom::Var(*v)),
                (Some(1), Some(e)) => self.sum(e),
                (Some(1), None) if self.loops.contains_key(v) => one(Atom::Var(*v)),
                _ => None,
            },
            TKind::Builtin(Builtin::ArrayLen, args) => match args[0].kind {
                TKind::Var(v) if !self.sets.contains_key(&v) => one(Atom::Length(v)),
                _ => None,
            },
            TKind::Bin(op @ (BinOp::Add | BinOp::Sub | BinOp::Mul), l, r) => {
                let (l, r) = (self.sum(l)?, self.sum(r)?);
                let mut out = Sum::new();
                let mut add = |by: Vec<Atom>, n: i64| {
                    let all = out.entry(by).or_default();
                    *all = all.checked_add(n)?;
                    Some(())
                };
                if *op == BinOp::Mul {
                    for (a, n) in &l {
                        for (b, m) in &r {
                            let mut by = [&a[..], &b[..]].concat();
                            by.sort();
                            add(by, n.checked_mul(*m)?)?;
                        }
                    }
                } else {
                    let sign = if *op == BinOp::Add { 1 } else { -1 };
                    l.into_iter().try_for_each(|(by, n)| add(by, n))?;
                    r.into_iter().try_for_each(|(by, n)| add(by, n.checked_mul(sign)?))?;
                }
                (out.len() <= 16).then_some(out)
            }
            _ => None,
        }
    }

    /// Do two turns of a loop on `var` always have other places than each other?
    /// They do if all go by the same step, and stay in a window of that size. With a
    /// few `turns`, there can be several such windows, as for the two halves of a row.
    fn apart(&self, var: usize, turns: Option<i64>, places: &[&TExpr]) -> bool {
        let mut common = None;
        let mut windows = Vec::new();
        for e in places {
            let Some((rest, step, from, to)) = self.window(var, e) else { return false };
            if *common.get_or_insert_with(|| (rest.clone(), step)) != (rest, step) {
                return false;
            }
            if !windows.contains(&(from, to)) {
                windows.push((from, to));
            }
        }
        let Some((_, step)) = common else { return false };
        let ends = |&(from, to): &(i64, i64)| from.abs().max(to.abs()) < 1 << 40;
        if step.saturating_abs() > 1 << 40 || !windows.iter().all(ends) {
            return false;
        }
        let low = windows.iter().map(|w| w.0).min().unwrap_or(0);
        let high = windows.iter().map(|w| w.1).max().unwrap_or(0);
        if high - low < step.abs() {
            return true;
        }
        let Some(turns) = turns.filter(|n| *n <= 64 && windows.len() <= 16) else { return false };
        (1..turns).all(|n| {
            let far = n * step;
            windows.iter().all(|a| windows.iter().all(|b| a.1 + far < b.0 || b.1 < a.0 + far))
        })
    }

    /// A place as what does not change, a step, and the smallest and the largest
    /// number to add.
    fn window(&self, var: usize, e: &TExpr) -> Option<(Sum, i64, i64, i64)> {
        let mut sum = self.sum(e)?;
        let step = sum.remove(&vec![Atom::Var(var)])?;
        let n = sum.remove(&Vec::new()).unwrap_or(0);
        let (mut low, mut high) = (n, n);
        for (v, (from, to)) in &self.loops {
            let Some(times) = sum.remove(&vec![Atom::Var(*v)]) else { continue };
            let ends = [from.checked_mul(times)?, to.checked_sub(1)?.checked_mul(times)?];
            low = low.checked_add(ends[0].min(ends[1]))?;
            high = high.checked_add(ends[0].max(ends[1]))?;
        }
        sum.retain(|_, n| *n != 0);
        let counts = |a: &Atom| matches!(a, Atom::Var(v) if *v == var || self.loops.contains_key(v));
        (!sum.keys().flatten().any(counts)).then_some((sum, step, low, high))
    }

    /// How many elements one after the other each turn writes for sure, given
    /// where it stores.
    pub fn filled(&self, places: &[&TExpr]) -> usize {
        let mut common = None;
        let mut seen = HashSet::new();
        for e in places {
            let Some(mut sum) = self.sum(e) else { continue };
            let n = sum.remove(&Vec::new()).unwrap_or(0);
            if *common.get_or_insert_with(|| sum.clone()) == sum {
                seen.insert(n);
            }
        }
        seen.len()
    }
}

/// Lines that a tile can do side by side: they all run, whatever the values, and
/// only set variables.
fn simple(lines: &[TStmt]) -> bool {
    let whole = |s: &TStmt| match s {
        TStmt::Set { path, .. } => path.is_empty(),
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

/// What a loop inside may do for each pair, in parts of expressions: a tile has
/// it 16 times, and a card takes long to prepare a large program.
const MOST: usize = 16;

/// Does a loop inside read elements that several pairs need, and do little else?
/// Its own bounds have to be the same for all of them.
fn shares(lines: &[TStmt], on: &HashMap<usize, On>) -> bool {
    let (mut shares, mut good, mut parts) = (false, true, 0);
    // The totals of small numbers are checked once for many turns.
    let mut small: HashSet<*const TExpr> = HashSet::new();
    totals(lines, &mut small);
    let mut look = |s: &TStmt| {
        walk(std::slice::from_ref(s), &mut |n| {
            let Node::Expr(e) = n else { return };
            let both = depends(e, on) == (true, true);
            parts += both as usize;
            match &e.kind {
                TKind::Index(_, idx) => shares |= depends(idx, on) != (true, true),
                TKind::Call(..) => good = false,
                // Whole numbers have to be checked, one by one.
                TKind::Bin(..) | TKind::Neg(_) => {
                    let fits = small.contains(&(e as *const TExpr))
                        || sums::most(e).is_some_and(|most| most <= i32::MAX as u64);
                    good &= !(both && e.ty.is_whole()) || fits;
                }
                _ => {}
            }
        });
    };
    let even = loops(lines, on, false, &mut look);
    shares && good && even && parts <= MOST
}

/// The additions to the totals of small numbers, if their indexes are good ones.
fn totals(lines: &[TStmt], out: &mut HashSet<*const TExpr>) {
    for s in lines {
        let TStmt::ForRange { body, .. } = s else { continue };
        totals(body, out);
        let mut sure = HashSet::new();
        walk(body, &mut |n| {
            if let Node::Expr(TExpr { kind: TKind::Index(_, idx), .. }) = n {
                walk_expr(idx, &mut |n| {
                    if let Node::Expr(e) = n {
                        sure.insert(e as *const TExpr);
                    }
                });
            }
        });
        let found = sums::find(body, &sure);
        for s in body {
            if let TStmt::Set { var, value, .. } = s
                && found.iter().any(|t| t.var == *var && t.most <= sums::SMALL)
            {
                out.insert(value);
            }
        }
    }
}

/// Shows the lines that are in loops. Are the bounds the same for all the pairs?
fn loops(lines: &[TStmt], on: &HashMap<usize, On>, inside: bool, look: &mut dyn FnMut(&TStmt)) -> bool {
    let mut even = true;
    for s in lines {
        if let TStmt::ForRange { from, to, body, .. } = s {
            even &= [from, to].iter().all(|e| depends(e, on) == (false, false)) && loops(body, on, true, look);
        } else if inside {
            look(s);
        }
    }
    even
}
