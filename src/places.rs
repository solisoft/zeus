//! Which elements of an array belong to one turn of a parallel loop: `xs[i]`, or
//! a row, `xs[i * n + j]` where `j` is one of `0...n`. No other turn has them.
//! A row can have rows itself, as in `xs[(i * n + j) * m + k]`. A turn can have a
//! column too, `xs[j * n + i]`, when the loop is on `0...n`.

use std::collections::HashMap;
use std::ops::Range;

use crate::ast::BinOp;
use crate::ir::*;

/// What a turn has of an array from outside.
#[derive(Clone, PartialEq)]
pub enum Place<'a> {
    Item,
    /// A row of this many elements.
    Row(Term<'a>),
    /// A column of a table with rows of this many elements.
    Column(Term<'a>),
}

/// A product: a number, times what the program does not write as a number.
#[derive(Clone)]
pub struct Term<'a> {
    times: i64,
    by: Vec<&'a TExpr>,
}

impl PartialEq for Term<'_> {
    fn eq(&self, o: &Self) -> bool {
        let mut left = o.by.clone();
        let all = self.by.iter().all(|a| left.iter().position(|b| same(a, b)).map(|i| left.swap_remove(i)).is_some());
        self.times == o.times && all && left.is_empty()
    }
}

impl<'a> Term<'a> {
    fn number(times: i64) -> Term<'a> {
        Term { times, by: Vec::new() }
    }
    fn times(&self, o: &Term<'a>) -> Option<Term<'a>> {
        Some(Term { times: self.times.checked_mul(o.times)?, by: [&self.by[..], &o.by[..]].concat() })
    }
    /// How to write it, with `text` for each part.
    pub fn text(&self, text: impl Fn(&TExpr) -> String) -> String {
        let number = (self.times != 1 || self.by.is_empty()).then(|| self.times.to_string());
        number.into_iter().chain(self.by.iter().map(|e| text(e))).collect::<Vec<_>>().join(" * ")
    }
    /// Its value, when it is one number.
    fn known(&self) -> Option<i64> {
        self.by.is_empty().then_some(self.times)
    }
}

pub struct Places<'a> {
    turn: usize,
    own: Range<usize>,
    /// The turns are those of `0...wide`, or some of them.
    wide: Option<&'a TExpr>,
    /// How many statements set each variable.
    sets: HashMap<usize, usize>,
    /// The value of the variables that one statement sets.
    values: HashMap<usize, &'a TExpr>,
    /// The loops that never count below 0, and the number they stop before.
    loops: HashMap<usize, &'a TExpr>,
}

/// A counter in an index: what it is multiplied by, and what it stays below.
type Counter<'a> = (Term<'a>, &'a TExpr);

impl<'a> Places<'a> {
    /// `body` is what a turn does, and `own` are its variables.
    pub fn new(turn: usize, own: &Range<usize>, wide: Option<&'a TExpr>, body: &'a [TStmt]) -> Places<'a> {
        let (sets, values, loops) = (HashMap::new(), HashMap::new(), HashMap::new());
        let mut p = Places { turn, own: own.clone(), wide, sets, values, loops };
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
    /// this turn. A row starts at `i * n`, and what is added to that has to stay
    /// below `n`.
    pub fn of(&self, idx: &'a TExpr, count: usize) -> Option<Place<'a>> {
        if count == 1 && self.is_turn(self.value(idx)) {
            return Some(Place::Item);
        }
        if count == 1
            && let Some(wide) = self.column(idx)
        {
            return Some(Place::Column(wide));
        }
        let (mut row, mut counters, mut end) = (None, Vec::new(), count as i64);
        for mut term in self.sum(idx)? {
            let counts = |e: &&TExpr| self.is_turn(e) || matches!(e.kind, TKind::Var(v) if self.loops.contains_key(&v));
            let counter = term.by.iter().position(counts).map(|i| term.by.swap_remove(i));
            if !term.by.iter().all(|e| self.stays(e)) {
                return None;
            }
            match counter.map(|c| &c.kind) {
                Some(TKind::Var(v)) if *v == self.turn => {
                    if row.replace(term).is_some() {
                        return None;
                    }
                }
                Some(TKind::Var(v)) => counters.push((term, self.loops[v])),
                _ => end = end.checked_add(term.known().filter(|n| *n >= 0)?)?,
            }
        }
        let row = row?;
        self.fits(&row, &counters, end).then_some(Place::Row(row))
    }

    /// In `j * n + i`, the turn is the only part that is not a number of rows: it
    /// is what is left when the index is divided by `n`.
    fn column(&self, idx: &'a TExpr) -> Option<Term<'a>> {
        let wide = self.product(self.wide?)?;
        let mut parts = self.sum(idx)?;
        let turn = parts.iter().position(|t| t.times == 1 && matches!(t.by[..], [e] if self.is_turn(e)))?;
        parts.swap_remove(turn);
        let whole = |part: &Term<'a>| {
            let mut left = part.by.clone();
            let has =
                wide.by.iter().all(|e| left.iter().position(|b| same(e, b)).map(|i| left.swap_remove(i)).is_some());
            has && wide.times != 0 && part.times % wide.times == 0
        };
        (!parts.is_empty() && parts.iter().all(whole)).then_some(wide)
    }

    /// Are the counters and the numbers up to `end` below `size`? One counter goes
    /// through its parts, and the others stay inside one of them.
    fn fits(&self, size: &Term<'a>, counters: &[Counter<'a>], end: i64) -> bool {
        if counters.is_empty() {
            return size.known().is_some_and(|size| end <= size);
        }
        counters.iter().enumerate().any(|(i, (part, count))| {
            let mut others = counters.to_vec();
            others.remove(i);
            self.has(size, part, count) && self.fits(part, &others, end)
        })
    }

    /// Are there `count` parts, or more, in `size`?
    fn has(&self, size: &Term<'a>, part: &Term<'a>, count: &'a TExpr) -> bool {
        let count = self.value(count);
        let whole = || self.product(count)?.times(part);
        let known = |all: &Term| all.known().zip(size.known()).is_some_and(|(all, size)| all <= size);
        // `n / 8` parts of 8 elements.
        let division = || {
            let TKind::Bin(BinOp::Div, n, d) = &count.kind else { return None };
            let fits = part.known()? <= self.product(d)?.known()?;
            Some(fits && self.product(n)? == *size)
        };
        whole().is_some_and(|all| all == *size || known(&all)) || division().unwrap_or(false)
    }

    /// The products that are added up in `e`.
    fn sum(&self, e: &'a TExpr) -> Option<Vec<Term<'a>>> {
        let e = self.value(e);
        let out = match &e.kind {
            TKind::Int(n) => vec![Term::number(*n)],
            TKind::Bin(BinOp::Add, a, b) => [self.sum(a)?, self.sum(b)?].concat(),
            TKind::Bin(BinOp::Mul, a, b) => {
                let (a, b) = (self.sum(a)?, self.sum(b)?);
                a.iter().flat_map(|x| b.iter().map(|y| x.times(y))).collect::<Option<_>>()?
            }
            _ => vec![Term { times: 1, by: vec![e] }],
        };
        (out.len() <= 16).then_some(out)
    }

    /// `e` as one product.
    fn product(&self, e: &'a TExpr) -> Option<Term<'a>> {
        let mut all = self.sum(e)?;
        if all.iter().all(|t| t.by.is_empty()) {
            return all.iter().try_fold(0i64, |sum, t| sum.checked_add(t.times)).map(Term::number);
        }
        all.pop().filter(|t| all.is_empty() && t.by.iter().all(|e| self.stays(e)))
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
            TKind::Bin(_, a, b) if e.ty == Ty::Int => self.stays(a) && self.stays(b),
            _ => false,
        }
    }
}

/// Are they the same number, the same variable, or the same computation?
fn same(a: &TExpr, b: &TExpr) -> bool {
    match (&a.kind, &b.kind) {
        (TKind::Int(a), TKind::Int(b)) => a == b,
        (TKind::Var(a), TKind::Var(b)) => a == b,
        (TKind::Field(a, i), TKind::Field(b, j)) => i == j && same(a, b),
        (TKind::Bin(o, a, b), TKind::Bin(p, c, d)) => o == p && same(a, c) && same(b, d),
        _ => false,
    }
}
