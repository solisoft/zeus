//! Which elements of an array belong to one turn of a parallel loop: `xs[i]`, or
//! a row, `xs[i * n + j]` where `j` is one of `0...n`. No other turn has them.
//! A row can have rows itself, as in `xs[(i * n + j) * m + k]`. A turn can have a
//! column too, `xs[j * n + i]`, when the loop is on `0...n`, or several of them
//! side by side, `xs[(j * n + i) * m + k]` where `k` is one of `0...m`. All of
//! them can go after a start that is the same for all the turns, as in
//! `xs[start + i]`. A row can also be used from some place on, as in
//! `xs[i * n + from + j]`: the program then checks that it stays in the row.

use std::collections::{HashMap, HashSet};

use crate::ast::BinOp;
use crate::diag::Span;
use crate::ir::*;

/// What a turn has of an array from outside. Two turns never have the same
/// element, as long as all of them have equal ones.
#[derive(Clone)]
pub struct Place<'a> {
    shape: Shape<'a>,
    /// What comes before the first turn, for all of them.
    start: Sum<'a>,
    /// What the program has to check for that to be right.
    pub needs: Vec<Need<'a>>,
}

#[derive(Clone)]
pub enum Need<'a> {
    /// It is not 0: the rows are that many times what a turn has.
    Some(&'a TExpr),
    /// What a turn uses stays in its row.
    Inside(Box<Inside<'a>>),
}

/// The elements of a row from the sum of `from` on: `last` more than the largest
/// place of the counters has to stay in the `size` of the row.
#[derive(Clone)]
pub struct Inside<'a> {
    pub at: Span,
    pub from: Vec<Term<'a>>,
    pub counters: Vec<Counter<'a>>,
    pub last: i64,
    pub size: Term<'a>,
}

impl PartialEq for Place<'_> {
    fn eq(&self, o: &Self) -> bool {
        self.shape == o.shape && self.start == o.start
    }
}

#[derive(Clone, PartialEq)]
enum Shape<'a> {
    Item,
    /// A row of this many elements.
    Row(Term<'a>),
    /// A column of a table with rows of this many elements.
    Column(Term<'a>),
    /// The same, when each element is itself this many.
    Band(Term<'a>, Term<'a>),
}

/// Products that are added up, and a number.
#[derive(Clone, Default)]
struct Sum<'a> {
    parts: Vec<Term<'a>>,
    number: i64,
}

impl PartialEq for Sum<'_> {
    fn eq(&self, o: &Self) -> bool {
        let mut left = o.parts.clone();
        let mut has = |a: &Term| left.iter().position(|b| a == b).map(|i| left.swap_remove(i)).is_some();
        let all = self.parts.iter().all(&mut has);
        self.number == o.number && all && left.is_empty()
    }
}

impl Place<'_> {
    /// How to write it, for the turn `i`, with `text` for each part.
    pub fn text(&self, i: &str, text: impl Fn(&TExpr) -> String) -> String {
        let shape = match &self.shape {
            Shape::Item => i.to_string(),
            Shape::Row(n) => format!("{i} * {} + j", n.text(&text)),
            Shape::Column(n) => format!("j * {} + {i}", n.text(&text)),
            Shape::Band(n, m) => format!("(j * {} + {i}) * {} + k", n.text(&text), m.text(&text)),
        };
        let (less, more): (Vec<_>, Vec<_>) = self.start.parts.iter().partition(|t| t.times < 0);
        let mut out: String = more.iter().map(|t| t.text(&text) + " + ").collect();
        out += &shape;
        for t in less {
            let t = Term { times: t.times.saturating_neg(), by: t.by.clone() };
            out += &format!(" - {}", t.text(&text));
        }
        match self.start.number {
            0 => out,
            n if n < 0 => format!("{out} - {}", n.unsigned_abs()),
            n => format!("{out} + {n}"),
        }
    }
}

/// A product: a number, times what the program does not write as a number.
#[derive(Clone)]
pub struct Term<'a> {
    pub times: i64,
    pub by: Vec<&'a TExpr>,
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
    /// Is it `o` times something?
    fn holds(&self, o: &Term<'a>) -> bool {
        let mut left = self.by.clone();
        let has = o.by.iter().all(|e| left.iter().position(|b| same(e, b)).map(|i| left.swap_remove(i)).is_some());
        has && o.times != 0 && self.times % o.times == 0
    }
    /// Its value, when it is one number.
    fn known(&self) -> Option<i64> {
        self.by.is_empty().then_some(self.times)
    }
}

pub struct Places<'a> {
    turn: usize,
    own: HashSet<usize>,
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
pub type Counter<'a> = (Term<'a>, &'a TExpr);

impl<'a> Places<'a> {
    /// `body` is what a turn does, and `own` are its variables.
    pub fn new(turn: usize, own: HashSet<usize>, wide: Option<&'a TExpr>, body: &'a [TStmt]) -> Places<'a> {
        let (sets, values, loops) = (HashMap::new(), HashMap::new(), HashMap::new());
        let mut p = Places { turn, own, wide, sets, values, loops };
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
    /// this turn.
    pub fn of(&self, idx: &'a TExpr, count: usize) -> Option<Place<'a>> {
        let all = self.terms(idx)?;
        let mut needs = Vec::new();
        if let Some(shape) = self.shape(&all, count, &mut needs) {
            return Some(Place { shape, start: Sum::default(), needs });
        }
        // What is the same for all the turns goes in the start, and a number only
        // if it has to: in `xs[i * 4 + 1]` it is a place in the row.
        let (numbers, all): (Vec<_>, Vec<_>) = all.into_iter().partition(|t| t.by.is_empty());
        let (parts, rest): (Vec<_>, Vec<_>) = all.into_iter().partition(|t| t.by.iter().all(|e| self.stays(e)));
        let mut start = Sum { parts, number: 0 };
        if !start.parts.is_empty()
            && let Some(shape) = self.shape(&[&rest[..], &numbers[..]].concat(), count, &mut needs)
        {
            return Some(Place { shape, start, needs });
        }
        start.number = numbers.iter().try_fold(0i64, |sum, n| sum.checked_add(n.times))?;
        if let Some(shape) = self.shape(&rest, count, &mut needs) {
            return Some(Place { shape, start, needs });
        }
        let inside = self.inside(&[&rest[..], &numbers[..]].concat(), start.parts, count, idx.span)?;
        let shape = Shape::Row(inside.size.clone());
        Some(Place { shape, start: Sum::default(), needs: vec![Need::Inside(Box::new(inside))] })
    }

    /// The row of a turn, used after `from` elements of it. Only the program knows if
    /// that stays in the row.
    fn inside(&self, sum: &[Term<'a>], from: Vec<Term<'a>>, count: usize, at: Span) -> Option<Inside<'a>> {
        let (size, mut counters, end) = self.counters(sum, count)?;
        for (_, count) in &mut counters {
            *count = self.value(count);
        }
        let known = !from.is_empty() && counters.iter().all(|(_, count)| self.stays(count));
        known.then_some(Inside { at, from, counters, last: end - 1, size })
    }

    /// The products of an index, where the last ones may be taken away.
    fn terms(&self, e: &'a TExpr) -> Option<Vec<Term<'a>>> {
        let e = self.value(e);
        match &e.kind {
            TKind::Bin(BinOp::Add, a, b) => Some([self.terms(a)?, self.terms(b)?].concat()),
            TKind::Bin(BinOp::Sub, a, b) if self.stays(self.value(b)) => {
                let less = self.sum(b)?.into_iter().map(|t| Some(Term { times: t.times.checked_neg()?, by: t.by }));
                Some([self.terms(a)?, less.collect::<Option<_>>()?].concat())
            }
            _ => self.sum(e),
        }
    }

    /// What the elements from this sum on are to the turn. A row starts at `i * n`,
    /// and what is added to that has to stay below `n`.
    fn shape(&self, sum: &[Term<'a>], count: usize, needs: &mut Vec<Need<'a>>) -> Option<Shape<'a>> {
        needs.clear();
        if count == 1 && matches!(sum, [t] if t.times == 1 && matches!(t.by[..], [e] if self.is_turn(e))) {
            return Some(Shape::Item);
        }
        if count == 1
            && let Some(wide) = self.column(sum)
        {
            return Some(Shape::Column(wide));
        }
        if let Some(row) = self.row(sum, count, needs) {
            return Some(Shape::Row(row));
        }
        needs.clear();
        self.band(sum, count, needs)
    }

    fn row(&self, sum: &[Term<'a>], count: usize, needs: &mut Vec<Need<'a>>) -> Option<Term<'a>> {
        let (row, counters, end) = self.counters(sum, count)?;
        self.fits(&row, &counters, end, needs).then_some(row)
    }

    /// What the turn is multiplied by, the counters, and the end of what a number
    /// adds.
    fn counters(&self, sum: &[Term<'a>], count: usize) -> Option<(Term<'a>, Vec<Counter<'a>>, i64)> {
        let (mut row, mut counters, mut end) = (None, Vec::new(), count as i64);
        for mut term in sum.iter().cloned() {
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
        Some((row?, counters, end))
    }

    /// In `(j * n + i) * m + k`, what is left when the index is divided by `n * m`
    /// is a row of the table `i * m + k`.
    fn band(&self, sum: &[Term<'a>], count: usize, needs: &mut Vec<Need<'a>>) -> Option<Shape<'a>> {
        let wide = self.product(self.wide?)?;
        let turn = |t: &&Term<'a>| t.by.iter().any(|e| self.is_turn(e));
        let mut size = sum.iter().find(turn)?.clone();
        size.by.swap_remove(size.by.iter().position(|e| self.is_turn(e))?);
        let whole = wide.times(&size)?;
        let (rows, rest): (Vec<_>, Vec<_>) = sum.iter().cloned().partition(|t| !turn(&t) && t.holds(&whole));
        (!rows.is_empty() && self.row(&rest, count, needs)? == size).then_some(Shape::Band(wide, size))
    }

    /// In `j * n + i`, the turn is the only part that is not a number of rows: it
    /// is what is left when the index is divided by `n`.
    fn column(&self, sum: &[Term<'a>]) -> Option<Term<'a>> {
        let wide = self.product(self.wide?)?;
        let mut parts = sum.to_vec();
        let turn = parts.iter().position(|t| t.times == 1 && matches!(t.by[..], [e] if self.is_turn(e)))?;
        parts.swap_remove(turn);
        (!parts.is_empty() && parts.iter().all(|part| part.holds(&wide))).then_some(wide)
    }

    /// Are the counters and the numbers up to `end` below `size`? One counter goes
    /// through its parts, and the others stay inside one of them.
    fn fits(&self, size: &Term<'a>, counters: &[Counter<'a>], end: i64, needs: &mut Vec<Need<'a>>) -> bool {
        if counters.is_empty() {
            // One element of each row, when they have some.
            if end == 1 && size.times > 0 {
                needs.extend(size.by.iter().map(|e| Need::Some(e)));
                return true;
            }
            return size.known().is_some_and(|size| end <= size);
        }
        // With numbers only, the largest place says it.
        let most = |all: Option<i64>, (part, count): &Counter<'a>| {
            let turns = self.product(self.value(count))?.known()?;
            all?.checked_add(part.known().filter(|n| *n >= 0)?.checked_mul(turns.max(1) - 1)?)
        };
        if let (Some(size), Some(end)) = (size.known(), counters.iter().fold(Some(end), most)) {
            return end <= size;
        }
        counters.iter().enumerate().any(|(i, (part, count))| {
            let mut others = counters.to_vec();
            others.remove(i);
            let before = needs.len();
            let good = self.has(size, part, count, needs) && self.fits(part, &others, end, needs);
            if !good {
                needs.truncate(before);
            }
            good
        })
    }

    /// Are there `count` parts, or more, in `size`? It can be many times them, by a
    /// number that then must not be 0.
    fn has(&self, size: &Term<'a>, part: &Term<'a>, count: &'a TExpr, needs: &mut Vec<Need<'a>>) -> bool {
        // `1...n - 1` stays below `n` too.
        let mut count = self.value(count);
        while let TKind::Bin(BinOp::Sub, n, less) = &count.kind
            && matches!(less.kind, TKind::Int(0..))
        {
            count = self.value(n);
        }
        let whole = || self.product(count)?.times(part);
        let known = |all: &Term| all.known().zip(size.known()).is_some_and(|(all, size)| all <= size);
        // `n / 8` parts of 8 elements.
        let division = || {
            let TKind::Bin(BinOp::Div, n, d) = &count.kind else { return None };
            let fits = part.known()? <= self.product(d)?.known()?;
            Some(fits && self.product(n)? == *size)
        };
        let times = |all: &Term<'a>| {
            let mut left = size.by.clone();
            let mut has = |e: &&TExpr| left.iter().position(|b| same(e, b)).map(|i| left.swap_remove(i)).is_some();
            let many = all.times > 0 && size.times >= all.times && size.times % all.times == 0;
            (many && all.by.iter().all(&mut has)).then_some(left)
        };
        if whole().is_some_and(|all| known(&all)) || division().unwrap_or(false) {
            return true;
        }
        let left = whole().and_then(|all| times(&all));
        needs.extend(left.iter().flatten().map(|e| Need::Some(e)));
        left.is_some()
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
pub fn same(a: &TExpr, b: &TExpr) -> bool {
    match (&a.kind, &b.kind) {
        (TKind::Int(a), TKind::Int(b)) => a == b,
        (TKind::Var(a), TKind::Var(b)) => a == b,
        (TKind::Field(a, i), TKind::Field(b, j)) => i == j && same(a, b),
        (TKind::Bin(o, a, b), TKind::Bin(p, c, d)) => o == p && same(a, c) && same(b, d),
        _ => false,
    }
}
