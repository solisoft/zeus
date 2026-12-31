//! What a loop checks once, before its first turn.
//!
//!     i = 0
//!     while i + 2 <= xs.length
//!       out.push(xs[i] * xs[i + 1])
//!       n += 1
//!       i += 2
//!     end
//!
//! The number that the loop counts goes from its first value to its last one,
//! and always by the same step. So an index made of it by additions is right at
//! each turn if it is at the first one and at the last one. The number of turns
//! is known too: `n` has room for as many additions, and `out` can be given its
//! place at once.
//!
//! The numbers on the way have bounds as well: `i * 7` fits when `i` is small, and
//! `(x * 31 + 7) % 1000` when `x` was less than 1000 before the loop. In the same
//! way, `count[byte]` is right at each turn if `count` has more than 255 elements.
//!
//! When all of it is right, a copy of the loop runs that checks nothing more, and
//! LLVM can use vectors. When it is not, the other copy does, and stops at the
//! right turn. So this may give up on any loop, and may hope too much.

use std::collections::{HashMap, HashSet};

use super::bounds::{Bounds, Size};
use super::{Gen, exits, has_loop, plain};
use crate::ast::BinOp;
use crate::ir::*;
use crate::sums::{self, Total};

/// How many times a turn sets each variable, at most.
type Sets = HashMap<usize, usize>;

/// What needs no check any more. An addition can fit and be a wrong index.
#[derive(Default)]
pub struct Sure {
    /// The indexes that are right, and the pushes that have their place.
    pub right: HashSet<*const TExpr>,
    /// The operations whose result has room in 64 bits.
    pub fits: HashSet<*const TExpr>,
    /// The variables that fit in 32 bits without a sign, and the most they are.
    pub narrow: HashMap<usize, u64>,
}

/// The most elements that a loop asks for before it starts. A loop that wants
/// more may well stop before.
const MANY: u64 = 1 << 28;

/// The most elements that a loop hopes to find in an array because of the bound of
/// an index. Beyond, the bound tells little about the numbers.
const TABLE: u64 = 1 << 20;

/// A loop that goes on while a number has not reached another one.
struct Counted<'a> {
    var: usize,
    up: bool,
    /// The side of the condition with the number, and the other one.
    near: &'a TExpr,
    far: &'a TExpr,
    /// The number cannot be equal to the other side.
    strict: bool,
    /// By how much it moves, the line that does it, and the place of this line.
    step: &'a TExpr,
    moves: &'a TExpr,
    at: usize,
}

/// The indexes of some lines that go up or down with a number.
struct Steady<'a> {
    /// The number that the loop counts.
    var: usize,
    /// No array changes its length, but these ones.
    lengths: bool,
    grown: Vec<&'a TExpr>,
    /// The variables that a turn sets once, and to what.
    defs: HashMap<usize, &'a TExpr>,
    /// Arrays, and an index in each.
    items: Vec<(&'a TExpr, &'a TExpr)>,
}

/// All that a loop can check once.
pub struct Once<'a> {
    /// The indexes, before the number moves and after that. A `for` moves it at
    /// the end of a turn.
    before: Steady<'a>,
    after: Option<Steady<'a>>,
    /// The variables that a turn only adds small numbers to, and these additions.
    totals: Vec<Total>,
    added: Vec<&'a TExpr>,
    /// Arrays, an index in each, and the most that this one can be.
    tables: Vec<(&'a TExpr, &'a TExpr, u64)>,
    /// Other additions and products that fit, when these variables are not larger
    /// than that before the loop.
    fits: Vec<&'a TExpr>,
    bounds: Vec<(usize, Size)>,
    /// Variables that always fit in 32 bits without a sign.
    narrow: Vec<(usize, u64)>,
    /// The elements that each turn adds to an array, and all the arrays that get one.
    pushes: Vec<&'a TExpr>,
    lengths: bool,
    pub grown: Vec<&'a TExpr>,
}

/// The first and the last value of the number that a loop counts, and the
/// distance between them.
pub struct Ends<'a> {
    pub first: &'a str,
    pub last: &'a str,
    /// The number of turns, less one.
    pub turns: &'a str,
}

impl Gen<'_> {
    /// What the loop on `var` can check once, if it is worth another copy of it.
    /// `at` is the line of a `while` that moves the number, and `item` the variable
    /// that takes the elements in a `for x in xs`. Only for a short loop without
    /// another one in it.
    pub fn once<'b>(
        &self,
        var: Option<usize>,
        item: Option<usize>,
        body: &'b [TStmt],
        at: Option<usize>,
    ) -> Option<Once<'b>> {
        use Builtin as B;
        if !self.opts.fast || has_loop(body) {
            return None;
        }
        // `calls`: something that is not in these lines runs. `any`: it can make
        // any array longer.
        let (mut size, mut simple, mut calls, mut any) = (0, true, false, false);
        let mut sets: Sets = item.map(|v| (v, 1)).into_iter().collect();
        let mut values: Vec<(usize, &TExpr)> = Vec::new();
        let mut pushes: Vec<&TExpr> = Vec::new();
        let (mut leaves, mut skips) = (exits(body), next(body));
        walk(body, &mut |n| {
            size += 1;
            match n {
                Node::Sets(v, _) => *sets.entry(v).or_default() += 1,
                Node::Value(v, e) => values.push((v, e)),
                Node::Store(..) | Node::Counts(..) | Node::Each(..) => {}
                Node::Parallel(_) | Node::Try(_) => simple = false,
                Node::Expr(e) => match &e.kind {
                    TKind::Builtin(B::Pop | B::SetLen, _) | TKind::Block(_) | TKind::CallBlock(..) => simple = false,
                    TKind::Do(first, _) => {
                        simple &= !has_loop(first);
                        leaves |= exits(first);
                        skips |= next(first);
                    }
                    TKind::Call(f, _) => {
                        let effects = &self.m.fns[*f].effects;
                        simple &= !effects.shortens;
                        any |= effects.allocates;
                        calls = true;
                    }
                    TKind::Builtin(B::Push | B::PushCopy, _) => pushes.push(e),
                    TKind::Builtin(B::Append, _) => any = true,
                    TKind::Var(_) if matches!(e.ty, Ty::Fn(..)) => simple = false,
                    _ => {}
                },
            }
        });
        if !simple || size > 200 {
            return None;
        }
        let array = |e: &'b TExpr| match &e.kind {
            TKind::Builtin(_, a) => &a[0],
            _ => e,
        };
        let lengths = !any && pushes.iter().all(|e| stays(array(e), &sets));
        let grown: Vec<&TExpr> = if lengths { pushes.iter().map(|e| array(e)).collect() } else { Vec::new() };
        let lines = |part: &'b [TStmt]| {
            let start = Steady { lengths, grown: grown.clone(), ..Steady::on(var.unwrap_or(usize::MAX)) };
            start.read(part, &sets)
        };
        let (before, after) = match at {
            Some(at) => (lines(&body[..at]), Some(lines(&body[at + 1..]))),
            None => (lines(body), None),
        };
        let bounds = Bounds::read(self.m, var, &sets, &values);
        let (totals, added, pushed) = (Vec::new(), Vec::new(), Vec::new());
        let (tables, fits, first, narrow) = (Vec::new(), Vec::new(), Vec::new(), Vec::new());
        let mut once =
            Once { before, after, totals, added, tables, fits, bounds: first, narrow, pushes: pushed, lengths, grown };
        // A turn of a `while` that skips its last lines does not count.
        if at.is_none() || !skips {
            for (v, n) in &sets {
                let mine: Vec<&TExpr> = values.iter().filter(|(w, _)| w == v).map(|(_, e)| *e).collect();
                let mut from = Vec::new();
                let most = mine.iter().try_fold(0u64, |all, e| {
                    let (size, vars) = bounds.of(addend(*v, e)?)?;
                    from.extend(vars);
                    all.checked_add(size.most)
                });
                // With larger numbers, there would not be room for many turns.
                if let Some(most) = most.filter(|m| Some(*v) != var && mine.len() == *n && *m <= 1 << 36) {
                    once.totals.push(Total { var: *v, most: most.max(1) });
                    once.added.extend(mine);
                    once.bounds.extend(from);
                }
            }
            once.totals.sort_by_key(|t| t.var);
        }
        let indexed = |e: &TExpr| {
            let mut found = false;
            for part in [Some(&once.before), once.after.as_ref()].into_iter().flatten() {
                part.items.iter().for_each(|(_, i)| walk_expr(i, &mut |n| found |= is(n, e)));
            }
            found || once.added.iter().any(|a| std::ptr::eq(*a, e))
        };
        let (mut fits, mut first) = (Vec::new(), Vec::new());
        walk(body, &mut |n| {
            let Node::Expr(e) = n else { return };
            if let TKind::Bin(BinOp::Add | BinOp::Sub | BinOp::Mul, ..) = &e.kind
                && e.ty == Ty::Int
                && let Some((_, vars)) = bounds.of(e)
                && !vars.is_empty()
                && !indexed(e)
            {
                fits.push(e);
                first.extend(vars);
            }
        });
        let mut tables = Vec::new();
        walk(body, &mut |n| {
            indexes(n, &mut |arr, idx| {
                if matches!(arr.ty, Ty::Array(_))
                    && stays(arr, &sets)
                    && !matches!(idx.kind, TKind::Int(_))
                    && !once.steady(idx)
                    && let Some((size, vars)) = bounds.of(idx)
                    && size.up
                    && size.most < TABLE
                {
                    tables.push((arr, idx, size.most));
                    first.extend(vars);
                }
            });
        });
        once.tables = tables;
        once.fits = fits;
        once.bounds.extend(first);
        let narrow = bounds.narrow();
        if (1..=40).contains(&narrow.len()) {
            once.narrow = narrow.iter().filter(|(_, s)| s.up).map(|(v, s)| (*v, s.most)).collect();
            once.bounds.extend(narrow);
        }
        once.bounds.sort_unstable();
        once.bounds.dedup();
        if lengths && !leaves {
            // The arrays that every turn makes longer. A push that a turn may not
            // reach has its place too.
            let each = |s: &'b TStmt| match s {
                TStmt::Expr(e) if matches!(e.kind, TKind::Builtin(B::Push | B::PushCopy, _)) => Some(array(e)),
                _ => None,
            };
            let each: Vec<&TExpr> = body.iter().filter_map(each).collect();
            once.pushes = pushes.iter().copied().filter(|e| each.iter().any(|a| same(a, array(e)))).collect();
        }
        let items = !once.before.items.is_empty()
            || once.after.as_ref().is_some_and(|a| !a.items.is_empty())
            || !once.tables.is_empty();
        let numbers = !once.totals.is_empty() || !once.fits.is_empty();
        (items || !once.pushes.is_empty() || (!calls && numbers)).then_some(once)
    }

    /// Computes whether all is right, for the numbers of the first and of the last
    /// turn, and the same two after the line of a `while` that moves it. With all
    /// that is sure then.
    pub fn all_right(
        &mut self,
        once: &Once,
        ends: &Ends,
        moved: Option<(&str, &str)>,
        mut ok: String,
    ) -> (String, Sure) {
        let mut sure = Sure::default();
        let parts = [(Some(&once.before), Some((ends.first, ends.last))), (once.after.as_ref(), moved)];
        for (part, turns) in parts.into_iter().filter_map(|(p, t)| p.zip(t)) {
            for (arr, idx) in &part.items {
                let x = self.expr(arr);
                let len = self.header(&x, 1);
                for turn in [turns.0, turns.1] {
                    let i = self.at_turn(idx, part, turn, &mut ok, &mut sure);
                    let fits = self.tmp(&format!("icmp ult i64 {i}, {len}"));
                    ok = self.tmp(&format!("and i1 {ok}, {fits}"));
                }
                sure.right.insert(*idx);
            }
        }
        let mut seen: Vec<(&TExpr, u64)> = Vec::new();
        for (arr, idx, most) in &once.tables {
            sure.right.insert(*idx);
            if seen.iter().any(|(a, m)| m >= most && same(a, arr)) {
                continue;
            }
            seen.push((arr, *most));
            let x = self.expr(arr);
            let len = self.header(&x, 1);
            let fits = self.tmp(&format!("icmp ult i64 {most}, {len}"));
            ok = self.tmp(&format!("and i1 {ok}, {fits}"));
        }
        for t in &once.totals {
            ok = self.has_room(t, ends.turns, &ok);
        }
        for (var, size) in &once.bounds {
            // A variable of the loop itself has no value yet, and needs none.
            let slot = self.vars[*var].clone();
            let before = self.tmp(&format!("load i64, ptr {slot}"));
            let mut ends_of = vec![self.tmp(&format!("freeze i64 {before}"))];
            if *var == once.before.var {
                ends_of = vec![ends.first.into(), ends.last.into()];
                ends_of.extend(moved.map(|(_, past)| past.into()));
            }
            for mut x in ends_of {
                let mut range = size.most;
                if !size.up {
                    x = self.tmp(&format!("add i64 {x}, {range}"));
                    range *= 2;
                }
                let good = self.tmp(&format!("icmp ule i64 {x}, {range}"));
                ok = self.tmp(&format!("and i1 {ok}, {good}"));
            }
        }
        sure.narrow = once.narrow.iter().copied().collect();
        sure.fits.extend(once.added.iter().chain(&once.fits).map(|e| *e as *const TExpr));
        if !once.pushes.is_empty() {
            let few = self.tmp(&format!("icmp ult i64 {}, {}", ends.turns, MANY / once.pushes.len() as u64));
            ok = self.tmp(&format!("and i1 {ok}, {few}"));
            // Two names of one array would share the place of one.
            for (i, e) in once.pushes.iter().enumerate() {
                let TKind::Builtin(_, a) = &e.kind else { continue };
                if once.pushes[..i].iter().any(|p| matches!(&p.kind, TKind::Builtin(_, b) if same(&a[0], &b[0]))) {
                    continue;
                }
                let x = self.expr(&a[0]);
                ok = self.apart_from((&a[0], &x), &once.grown, ok);
            }
            sure.right.extend(once.pushes.iter().map(|e| *e as *const TExpr));
        }
        (ok, sure)
    }

    /// Is the array `a`, that `array` gives, none of the others, but those of the
    /// same name?
    pub fn apart_from(&mut self, (array, a): (&TExpr, &str), others: &[&TExpr], mut ok: String) -> String {
        let mut seen: Vec<&TExpr> = vec![array];
        for o in others {
            if o.ty == array.ty && !seen.iter().any(|s| same(s, o)) {
                let b = self.expr(o);
                let two = self.tmp(&format!("icmp ne ptr {a}, {b}"));
                ok = self.tmp(&format!("and i1 {ok}, {two}"));
                seen.push(o);
            }
        }
        ok
    }

    /// Gives the arrays the place of what all the turns push.
    pub fn make_room(&mut self, once: &Once, turns: &str) {
        let mut done: Vec<&TExpr> = Vec::new();
        for e in &once.pushes {
            let TKind::Builtin(_, a) = &e.kind else { continue };
            let Ty::Array(t) = &a[0].ty else { continue };
            if done.iter().any(|d| same(d, &a[0])) {
                continue;
            }
            done.push(&a[0]);
            let each = once.pushes.iter();
            let each = each.filter(|p| matches!(&p.kind, TKind::Builtin(_, b) if same(&a[0], &b[0]))).count();
            let x = self.expr(&a[0]);
            let count = self.tmp(&format!("add nuw nsw i64 {turns}, 1"));
            let more = self.tmp(&format!("mul nuw nsw i64 {count}, {each}"));
            let size = self.size(t);
            self.room_for(&x, &more, &size);
        }
    }

    /// Makes an array longer inside, unless it has room for `more` elements.
    pub fn room_for(&mut self, x: &str, more: &str, size: &str) {
        let (len, cap) = (self.header(x, 1), self.header(x, 2));
        let end = self.tmp(&format!("add nuw nsw i64 {len}, {more}"));
        let fits = self.tmp(&format!("icmp ule i64 {end}, {cap}"));
        let (grow, go) = (self.label("grow"), self.label("room"));
        self.branch(&fits, &go, &grow);
        self.open(&grow);
        self.line(&format!("call void @zs_array_room(ptr {x}, i64 {more}, i64 {size}) cold"));
        self.jump(&go);
        self.open(&go);
    }

    /// Only speculate on a pure reduction, after both ranges have been
    /// checked. No other statement may observe the speculative reads.
    pub fn try_dot(&mut self, index: usize, n: &str, body: &[TStmt], stop: &str) {
        if self.opts.wasm || self.opts.debug || !self.opts.overflow || self.held.is_some() || !self.apart.is_empty() {
            return;
        }
        let [TStmt::Set { var, path, value }] = body else { return };
        if !path.is_empty() || !matches!(value.kind, TKind::Bin(BinOp::Add, ..)) {
            return;
        }
        let Some(product) = addend(*var, value) else { return };
        let TKind::Bin(BinOp::Mul, l, r) = &product.kind else { return };
        let array = |e: &TExpr| {
            let TKind::Index(a, i) = &e.kind else { return None };
            let TKind::Var(v) = a.kind else { return None };
            (e.ty == Ty::Int
                && matches!(a.ty, Ty::Array(_))
                && matches!(i.kind, TKind::Var(k) if k == index)
                && self.is_right(i))
            .then_some(v)
        };
        let (Some(a), Some(b)) = (array(l), array(r)) else { return };
        let [a, b] = [a, b].map(|v| {
            let arr = self.tmp(&format!("load ptr, ptr {}", self.vars[v]));
            self.header(&arr, 0)
        });
        let slot = self.vars[*var].clone();
        let initial = self.tmp(&format!("load i64, ptr {slot}"));
        let sum = self.tmp(&format!("call i64 @zs_small_dot(ptr {a}, ptr {b}, i64 {n}, i64 {initial})"));
        let ok = self.tmp(&format!("icmp sge i64 {sum}, 0"));
        let (done, retry) = (self.label("dot"), self.label("retry"));
        self.branch(&ok, &done, &retry);
        self.open(&done);
        self.line(&format!("store i64 {sum}, ptr {slot}"));
        self.jump(stop);
        self.open(&retry);
    }

    /// A `while`, twice when it can check once for all its turns.
    pub fn while_loop(&mut self, cond: &TExpr, body: &[TStmt]) {
        let stop = self.label("end");
        if let Some(c) = counted(cond, body)
            && let Some(once) = self.once(Some(c.var), None, body, Some(c.at))
            && [c.far, c.near].iter().all(|e| once.keeps_lengths(e))
        {
            let mut ok = String::from("true");
            let mut sure = Sure::default();
            let slot = self.vars[c.var].clone();
            let first = self.tmp(&format!("load i64, ptr {slot}"));
            // The other side of the condition, which stays the same.
            let still = Steady { grown: once.grown.clone(), ..Steady::on(c.var) };
            let far = self.at_turn(c.far, &still, &first, &mut ok, &mut sure);
            // Where the number can go, from `i + k < far`.
            let mut end = match &c.near.kind {
                TKind::Bin(op, a, b) => {
                    let k = if matches!(a.kind, TKind::Var(v) if v == c.var) { b } else { a };
                    let k = self.at_turn(k, &still, &first, &mut ok, &mut sure);
                    self.careful(if *op == BinOp::Add { "sub" } else { "add" }, &far, &k, &mut ok)
                }
                _ => far,
            };
            if c.strict {
                end = self.careful(if c.up { "sub" } else { "add" }, &end, "1", &mut ok);
            }
            let step = self.at_turn(c.step, &still, &first, &mut ok, &mut sure);
            let (from, to) = if c.up { (&first, &end) } else { (&end, &first) };
            let far = self.careful("sub", to, from, &mut ok);
            let runs = self.tmp(&format!("icmp sge i64 {far}, 0"));
            ok = self.tmp(&format!("and i1 {ok}, {runs}"));
            let mut turns = far.clone();
            match step.parse::<u64>() {
                Ok(1) => {}
                Ok(n) => {
                    // The last value that it takes is not always the last that it could.
                    turns = self.tmp(&format!("udiv i64 {far}, {n}"));
                    let over = self.tmp(&format!("urem i64 {far}, {n}"));
                    end = self.tmp(&format!("{} i64 {end}, {over}", if c.up { "sub" } else { "add" }));
                }
                Err(_) => {
                    let moves = self.tmp(&format!("icmp sgt i64 {step}, 0"));
                    ok = self.tmp(&format!("and i1 {ok}, {moves}"));
                }
            }
            let go = if c.up { "add" } else { "sub" };
            let second = self.careful(go, &first, &step, &mut ok);
            let past = self.careful(go, &end, &step, &mut ok);
            // The condition is computed once more after the last turn.
            for turn in [&first, &past] {
                self.at_turn(c.near, &still, turn, &mut ok, &mut sure);
            }
            sure.fits.insert(c.moves);
            let ends = Ends { first: &first, last: &end, turns: &turns };
            let (ok, more) = self.all_right(&once, &ends, Some((&second, &past)), ok);
            sure.right.extend(more.right);
            sure.fits.extend(more.fits);
            sure.narrow = more.narrow;
            let (quick, checked) = (self.label("quick"), self.label("checked"));
            self.branch(&ok, &quick, &checked);
            self.open(&quick);
            self.make_room(&once, &turns);
            let outer = std::mem::replace(&mut self.sure, sure);
            self.turns_of_while(cond, body, &stop);
            self.sure = outer;
            self.open(&checked);
        }
        // In `while i < limit and ...`, even an early exit leaves the
        // unit step safe. Only use the guard when evaluating the other
        // operand cannot change i. counted checks for writes in the body.
        let mut proven = None;
        if self.opts.fast
            && let TKind::And(guard, rest) = &cond.kind
            && let Some(c) = counted(guard, body)
            && c.strict
            && matches!(c.near.kind, TKind::Var(_))
            && matches!(c.step.kind, TKind::Int(1))
        {
            let mut pure = true;
            walk_expr(rest, &mut |node| {
                pure &= matches!(
                    node,
                    Node::Expr(TExpr {
                        kind: TKind::Var(_) | TKind::Int(_) | TKind::Float(_) | TKind::Bool(_) | TKind::Bin(..),
                        ..
                    })
                );
            });
            if pure && self.sure.fits.insert(c.moves) {
                proven = Some(c.moves);
            }
        }
        self.turns_of_while(cond, body, &stop);
        if let Some(step) = proven {
            self.sure.fits.remove(&(step as *const _));
        }
        self.open(&stop);
    }

    fn turns_of_while(&mut self, cond: &TExpr, body: &[TStmt], stop: &str) {
        let (test, run) = (self.label("while"), self.label("do"));
        self.jump(&test);
        self.open(&test);
        let asks = self.ask_value(cond);
        self.test(cond, &run, stop);
        self.asks = asks;
        self.open(&run);
        self.loop_body(body, &test, stop);
        self.jump(&test);
    }

    /// The index `e` at the turn where the loop counts `turn`. `ok` becomes false
    /// if a number on the way does not fit.
    fn at_turn(&mut self, e: &TExpr, s: &Steady, turn: &str, ok: &mut String, sure: &mut Sure) -> String {
        match &e.kind {
            TKind::Var(v) if *v == s.var => turn.into(),
            TKind::Var(v) if s.defs.contains_key(v) => self.at_turn(s.defs[v], s, turn, ok, sure),
            TKind::Bin(BinOp::Div, l, r) => {
                let a = self.at_turn(l, s, turn, ok, sure);
                let b = self.expr(r);
                self.tmp(&format!("sdiv i64 {a}, {b}"))
            }
            TKind::Bin(op, l, r) => {
                let a = self.at_turn(l, s, turn, ok, sure);
                let b = self.at_turn(r, s, turn, ok, sure);
                sure.fits.insert(e);
                self.careful(plain(*op), &a, &b, ok)
            }
            TKind::Builtin(Builtin::ArrayLen, a) => {
                let x = self.expr(&a[0]);
                *ok = self.apart_from((&a[0], &x), &s.grown, std::mem::take(ok));
                self.header(&x, 1)
            }
            _ => self.expr(e),
        }
    }

    /// The result of an operation. `ok` becomes false if it does not fit.
    fn careful(&mut self, op: &str, a: &str, b: &str, ok: &mut String) -> String {
        let p = self.tmp(&format!("call {{i64, i1}} @llvm.s{op}.with.overflow.i64(i64 {a}, i64 {b})"));
        let o = self.tmp(&format!("extractvalue {{i64, i1}} {p}, 1"));
        let fits = self.tmp(&format!("xor i1 {o}, true"));
        *ok = self.tmp(&format!("and i1 {ok}, {fits}"));
        self.tmp(&format!("extractvalue {{i64, i1}} {p}, 0"))
    }

    /// Is there room for a total of small numbers, whatever they are? It then has
    /// no addition to check.
    pub fn has_room(&mut self, t: &Total, turns: &str, ok: &str) -> String {
        let slot = self.vars[t.var].clone();
        let before = self.tmp(&format!("load i64, ptr {slot}"));
        let up = self.tmp(&format!("add i64 {before}, {}", sums::LARGEST));
        let small = self.tmp(&format!("icmp ult i64 {up}, {}", i64::MIN)); // 2^63
        let few = self.tmp(&format!("icmp ult i64 {turns}, {}", sums::LARGEST / t.most));
        let both = self.tmp(&format!("and i1 {small}, {few}"));
        self.tmp(&format!("and i1 {ok}, {both}"))
    }

    /// Is this index right, or does this push have its place?
    pub fn is_right(&self, e: &TExpr) -> bool {
        self.sure.right.contains(&(e as *const _))
    }

    /// Does the result of this operation have room?
    pub fn fits(&self, e: &TExpr) -> bool {
        self.sure.fits.contains(&(e as *const _))
    }
}

impl Once<'_> {
    /// Is this index looked at for the first turn and the last one?
    fn steady(&self, idx: &TExpr) -> bool {
        let parts = [Some(&self.before), self.after.as_ref()];
        parts.into_iter().flatten().any(|p| p.items.iter().any(|(_, i)| std::ptr::eq(*i, idx)))
    }

    /// Can this array stay as long?
    pub fn keeps(&self, array: &TExpr) -> bool {
        keeps(self.lengths, &self.grown, array)
    }

    /// Do the arrays whose length is in this number stay as long?
    fn keeps_lengths(&self, e: &TExpr) -> bool {
        let mut good = true;
        walk_expr(e, &mut |n| {
            if let Node::Expr(TExpr { kind: TKind::Builtin(Builtin::ArrayLen, a), .. }) = n {
                good &= keeps(self.lengths, &self.grown, &a[0]);
            }
        });
        good
    }
}

/// Can an array stay as long, when only `grown` get longer? Two names can still
/// be those of one array: `apart_from` looks at that when the program runs.
fn keeps(lengths: bool, grown: &[&TExpr], array: &TExpr) -> bool {
    lengths && !grown.iter().any(|g| same(g, array))
}

impl<'a> Steady<'a> {
    fn on(var: usize) -> Self {
        Steady { var, lengths: true, grown: Vec::new(), defs: HashMap::new(), items: Vec::new() }
    }

    /// Finds the indexes of these lines that the loop can check before its first
    /// turn: the array stays the same one, nothing makes it shorter, and the index
    /// is the number that the loop counts, or advances with it.
    fn read(mut self, lines: &'a [TStmt], sets: &Sets) -> Self {
        // The indexes that a turn may not reach, because of the number itself.
        let mut maybe: Vec<*const TExpr> = Vec::new();
        let mut skipped: Vec<(&TExpr, &TExpr)> = Vec::new();
        let mut left = false;
        for s in lines {
            let one = std::slice::from_ref(s);
            if left {
                walk(one, &mut |n| indexes(n, &mut |_, i| maybe.push(i)));
            } else {
                left = self.doubts(one, &mut maybe);
            }
            walk(one, &mut |n| {
                indexes(n, &mut |arr, idx| {
                    if !matches!(arr.ty, Ty::Array(_)) || !stays(arr, sets) || self.advance(idx, sets).is_none() {
                        return;
                    }
                    let counts = matches!(idx.kind, TKind::Var(v) if v == self.var);
                    let list =
                        if counts || !maybe.contains(&(idx as *const _)) { &mut self.items } else { &mut skipped };
                    list.push((arr, idx));
                });
            });
            // What a turn computes once, and uses after that.
            if let TStmt::Set { var, path, value } = s
                && path.is_empty()
                && sets[var] == 1
                && *var != self.var
                && self.advance(value, sets).is_some_and(|(_, size)| size < 20)
            {
                self.defs.insert(*var, value);
            }
        }
        let again: Vec<_> =
            skipped.into_iter().filter(|(a, i)| self.items.iter().any(|(b, j)| same(a, b) && same(i, j))).collect();
        self.items.extend(again);
        if !self.items.iter().any(|(_, i)| self.advance(i, sets).is_some_and(|(moves, _)| moves)) {
            self.items.clear();
        }
        self
    }

    /// None for a number that can change in any way from a turn to the next.
    /// Otherwise, does it change? It then goes up or down by the same step, as
    /// every number that it is computed from. With how many they are.
    fn advance(&self, e: &TExpr, sets: &Sets) -> Option<(bool, usize)> {
        use Builtin as B;
        match &e.kind {
            TKind::Int(_) => Some((false, 1)),
            TKind::Var(v) if *v == self.var => Some((true, 1)),
            TKind::Var(v) if self.defs.contains_key(v) => self.advance(self.defs[v], sets),
            TKind::Var(_) | TKind::Field(..) if e.ty == Ty::Int && stays(e, sets) => Some((false, 1)),
            TKind::Builtin(B::ArrayLen, a) if stays(&a[0], sets) && keeps(self.lengths, &self.grown, &a[0]) => {
                Some((false, 1))
            }
            TKind::Builtin(B::StrByteSize, a) if stays(&a[0], sets) => Some((false, 1)),
            TKind::Bin(op @ (BinOp::Add | BinOp::Sub | BinOp::Mul), l, r) if e.ty == Ty::Int => {
                let ((a, m), (b, n)) = (self.advance(l, sets)?, self.advance(r, sets)?);
                (*op != BinOp::Mul || !a || !b).then_some((a || b, m + n))
            }
            TKind::Bin(BinOp::Div, l, r) if e.ty == Ty::Int && matches!(r.kind, TKind::Int(1..)) => {
                self.advance(l, sets).filter(|(moves, _)| !moves)
            }
            _ => None,
        }
    }

    /// Notes the indexes of these lines that a turn may not reach, when it depends
    /// on the number that the loop counts: `xs[i - 1] if i > 0`. A condition on the
    /// elements tells nothing about the indexes. Gives whether such a condition can
    /// also leave the turn, before the lines that follow.
    fn doubts(&self, lines: &'a [TStmt], maybe: &mut Vec<*const TExpr>) -> bool {
        let mut left = false;
        for s in lines {
            let one = std::slice::from_ref(s);
            if left {
                walk(one, &mut |n| indexes(n, &mut |_, i| maybe.push(i)));
                continue;
            }
            match s {
                TStmt::If { cond, then, els } if self.looks(cond) => {
                    for b in [then, els] {
                        walk(b, &mut |n| indexes(n, &mut |_, i| maybe.push(i)));
                    }
                    left |= exits(one);
                }
                TStmt::If { then, els, .. } => {
                    for b in [then, els] {
                        left |= self.doubts(b, maybe);
                    }
                }
                TStmt::Arena(b) => left |= self.doubts(b, maybe),
                _ => {}
            }
            let mut parts: Vec<&'a [TStmt]> = Vec::new();
            walk(one, &mut |n| match n {
                Node::Expr(TExpr { kind: TKind::And(a, b) | TKind::Or(a, b), .. }) if self.looks(a) => {
                    walk_expr(b, &mut |n| indexes(n, &mut |_, i| maybe.push(i)));
                }
                Node::Expr(TExpr { kind: TKind::Do(first, _), .. }) => parts.push(first),
                _ => {}
            });
            for p in parts {
                self.doubts(p, maybe);
            }
        }
        left
    }

    /// Does this condition depend on the number, and not only through elements?
    fn looks(&self, cond: &TExpr) -> bool {
        match &cond.kind {
            TKind::Var(v) if *v == self.var => true,
            TKind::Var(v) => self.defs.get(v).is_some_and(|d| self.looks(d)),
            TKind::Bin(_, a, b) | TKind::And(a, b) | TKind::Or(a, b) => self.looks(a) || self.looks(b),
            TKind::Not(a) | TKind::Neg(a) => self.looks(a),
            TKind::Builtin(_, items) => items.iter().any(|e| self.looks(e)),
            _ => false,
        }
    }
}

/// Reads `while i + k < n`, with a line of the body that moves `i`.
fn counted<'a>(cond: &'a TExpr, body: &'a [TStmt]) -> Option<Counted<'a>> {
    let TKind::Bin(op @ (BinOp::Lt | BinOp::Le | BinOp::Gt | BinOp::Ge), l, r) = &cond.kind else { return None };
    if l.ty != Ty::Int || r.ty != Ty::Int {
        return None;
    }
    let mut sets = Sets::new();
    walk(body, &mut |n| {
        if let Node::Sets(v, _) = n {
            *sets.entry(v).or_default() += 1;
        }
    });
    let var = |e: &TExpr| if let TKind::Var(v) = e.kind { Some(v) } else { None };
    for (near, far, left) in [(l, r, true), (r, l, false)] {
        let (v, others) = match &near.kind {
            TKind::Var(v) => (*v, None),
            TKind::Bin(BinOp::Add, a, b) => match (var(a), var(b)) {
                (Some(v), _) if sets.contains_key(&v) => (v, Some(b)),
                (_, Some(v)) => (v, Some(a)),
                _ => continue,
            },
            TKind::Bin(BinOp::Sub, a, b) => match var(a) {
                Some(v) => (v, Some(b)),
                None => continue,
            },
            _ => continue,
        };
        // `keeps_lengths` tells later whether the arrays in it stay as long.
        let still = Steady::on(v);
        let fixed = |e: &TExpr| still.advance(e, &sets).is_some_and(|(moves, _)| !moves);
        if sets.get(&v) != Some(&1) || !fixed(far) || !others.is_none_or(|k| fixed(k)) {
            continue;
        }
        let up = left == matches!(op, BinOp::Lt | BinOp::Le);
        for (at, s) in body.iter().enumerate() {
            let TStmt::Set { var: w, path, value } = s else { continue };
            if *w != v || !path.is_empty() {
                continue;
            }
            let step = match &value.kind {
                TKind::Bin(BinOp::Add, a, b) if up && var(a) == Some(v) => b,
                TKind::Bin(BinOp::Add, a, b) if up && var(b) == Some(v) => a,
                TKind::Bin(BinOp::Sub, a, b) if !up && var(a) == Some(v) => b,
                _ => return None,
            };
            let good = match step.kind {
                TKind::Int(n) => n > 0,
                _ => matches!(step.kind, TKind::Var(_)) && fixed(step),
            };
            let strict = matches!(op, BinOp::Lt | BinOp::Gt);
            return good.then_some(Counted { var: v, up, near, far, strict, step, moves: value, at });
        }
        return None;
    }
    None
}

/// What `v = v + x` adds.
pub fn addend(v: usize, value: &TExpr) -> Option<&TExpr> {
    let mine = |e: &TExpr| matches!(e.kind, TKind::Var(w) if w == v);
    match &value.kind {
        TKind::Bin(BinOp::Add | BinOp::Sub, l, r) if value.ty == Ty::Int && mine(l) => Some(r),
        TKind::Bin(BinOp::Add, l, r) if value.ty == Ty::Int && mine(r) => Some(l),
        _ => None,
    }
}

fn is(n: Node, e: &TExpr) -> bool {
    matches!(n, Node::Expr(x) if std::ptr::eq(x, e))
}

/// Is it a variable, or a field in one, that no turn sets?
fn stays(e: &TExpr, sets: &Sets) -> bool {
    match &e.kind {
        TKind::Var(v) => !sets.contains_key(v),
        TKind::Field(e, _) => stays(e, sets),
        _ => false,
    }
}

/// Are they written the same way?
pub fn same(a: &TExpr, b: &TExpr) -> bool {
    match (&a.kind, &b.kind) {
        (TKind::Int(x), TKind::Int(y)) => x == y,
        (TKind::Str(x), TKind::Str(y)) => x == y,
        (TKind::Var(x), TKind::Var(y)) => x == y,
        (TKind::Index(a, i), TKind::Index(b, j)) => same(a, b) && same(i, j),
        (TKind::Field(a, x), TKind::Field(b, y)) => x == y && same(a, b),
        (TKind::Bin(x, a, b), TKind::Bin(y, c, d)) => x == y && same(a, c) && same(b, d),
        (TKind::Builtin(Builtin::ArrayLen, a), TKind::Builtin(Builtin::ArrayLen, b)) => same(&a[0], &b[0]),
        _ => false,
    }
}

/// Can it go to the next turn before its end?
fn next(b: &[TStmt]) -> bool {
    b.iter().any(|s| match s {
        TStmt::Next => true,
        TStmt::If { then, els, .. } => next(then) || next(els),
        TStmt::Arena(b) => next(b),
        TStmt::Try(t) => next(&t.body) || next(t.after()),
        _ => false,
    })
}

/// The array and the index of an element that is read or written.
fn indexes<'a>(n: Node<'a>, see: &mut dyn FnMut(&'a TExpr, &'a TExpr)) {
    match n {
        Node::Store(arr, idx) => see(arr, idx),
        Node::Expr(TExpr { kind: TKind::Index(arr, idx), .. }) => see(arr, idx),
        Node::Expr(TExpr { kind: TKind::Builtin(Builtin::Swap, a), .. }) => {
            see(&a[0], &a[1]);
            see(&a[0], &a[2]);
        }
        _ => {}
    }
}
