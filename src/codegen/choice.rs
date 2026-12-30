//! `x = if c then a + 1 else b end` without a jump.
//!
//! LLVM computes both sides of a short `if` and keeps one, which is much faster
//! than a jump that the processor cannot foresee. It does not when a side can stop
//! the program. So this does it here, when all the numbers depend on one variable:
//! they fit if it is small, and that is one test for both sides. When it is not,
//! the lines run as they are written, and stop at the right place. With a test for
//! each number, a jump that can be foreseen would be faster.
//!
//! A total is simpler: `n += x if c` always adds something, which is `x` or 0.
//!
//! `c == 3 or a[i] == 1` reads the element even when `c` is 3, if the loop knows
//! that the index is right at each turn. LLVM cannot know that.
//!
//! `a[i] = x if x < a[i]` always writes the element, with what it had when `x` is
//! not less. LLVM does not dare, as another thread could write it in between. Here
//! none can: a loop on several cores is refused as soon as a turn may write what
//! another one uses, whatever the condition.

use super::turns::{addend, same};
use super::{Gen, plain};
use crate::ast::BinOp;
use crate::ir::*;

/// The most operations of a side, as LLVM has it.
const SHORT: usize = 3;

impl Gen<'_> {
    /// Generates an `if` that way. False when it has to be a jump.
    pub fn choice(&mut self, cond: &TExpr, then: &[TStmt], els: &[TStmt]) -> bool {
        if self.opts.fast
            && els.is_empty()
            && let Some((place, value)) = kept(cond, then)
        {
            self.keep(cond, place, value);
            return true;
        }
        if !self.opts.fast || !self.opts.overflow || !self.apart.is_empty() {
            return false;
        }
        let (Some(yes), Some(no)) = (sets(then), sets(els)) else { return false };
        if let Some(totals) = totals(&yes, &no)
            && totals.iter().all(|t| self.adds_easily(t, cond))
        {
            self.add_either(cond, &totals);
            return true;
        }
        let mut stops = false;
        for side in [&yes, &no] {
            let mut size = 0;
            if side.len() > 2 || !side.iter().all(|(_, e)| self.easy(e, cond, &mut size, &mut stops)) || size > SHORT {
                return false;
            }
        }
        // Without anything to check, LLVM does it by itself. It also does for what
        // the condition has checked, as in `x = y + 1 if y + 1 < x`.
        if !stops {
            return false;
        }
        let all: Vec<&TExpr> = yes.iter().chain(&no).map(|(_, e)| *e).collect();
        let Some((alone, k)) = super::bounds::alone(&all) else { return false };
        let asks = self.ask_value(cond);
        let c = self.expr(cond);
        self.asks = asks;
        let sides = [(&yes, true), (&no, false)].map(|(side, holds)| {
            self.exact = multiple(cond, holds);
            let values = side.iter().map(|(v, e)| (*v, self.both(e))).collect::<Vec<(usize, String)>>();
            self.exact = None;
            values
        });
        // Hardly any number is not that small.
        let slot = self.vars[alone].clone();
        let x = self.tmp(&format!("load i64, ptr {slot}"));
        let up = self.tmp(&format!("add i64 {x}, {}", 1u64 << k));
        let small = self.tmp(&format!("icmp ule i64 {up}, {}", 1u64 << (k + 1)));
        let (rare, fine, end) = (self.label("large"), self.label("small"), self.label("end"));
        self.likely(&small, &fine, &rare);
        self.open(&rare);
        let (a, b) = (self.label("then"), self.label("else"));
        self.branch(&c, &a, &b);
        for (label, lines, holds) in [(a, then, true), (b, els, false)] {
            self.open(&label);
            // LLVM makes one of the two halves, and keeps what is true of both.
            self.exact = multiple(cond, holds);
            self.block(lines);
            self.exact = None;
            self.jump(&end);
        }
        self.open(&fine);
        let mut done: Vec<(usize, String)> = Vec::new();
        for (v, _) in yes.iter().chain(&no) {
            if done.iter().any(|(w, _)| w == v) {
                continue;
            }
            let ty = self.var_types[*v].clone();
            let slot = self.vars[*v].clone();
            let reg = self.reg(&ty);
            let mut of = |values: &[(usize, String)]| match values.iter().find(|(w, _)| w == v) {
                Some((_, x)) => x.clone(),
                None => self.load(&ty, &slot, ""),
            };
            let (a, b) = (of(&sides[0]), of(&sides[1]));
            let x = self.tmp(&format!("select i1 {c}, {reg} {a}, {reg} {b}"));
            done.push((*v, x));
        }
        for (v, x) in done {
            let (ty, slot) = (self.var_types[v].clone(), self.vars[v].clone());
            self.store(&ty, &x, &slot, "");
        }
        self.jump(&end);
        self.open(&end);
        true
    }

    /// Writes the least or the greatest of a number and an element there.
    fn keep(&mut self, cond: &TExpr, place: &TExpr, value: &TExpr) {
        let c = self.expr(cond);
        let v = self.expr(value);
        // LLVM sees that it is the element of the condition.
        let Some((p, _)) = self.addr(place) else { return };
        let (reg, tag) = (self.reg(&place.ty), Self::tag(&place.ty));
        let old = self.load(&place.ty, &p, tag);
        let x = self.tmp(&format!("select i1 {c}, {reg} {v}, {reg} {old}"));
        self.store(&place.ty, &x, &p, tag);
    }

    /// Can both numbers be computed, with nothing to check in them?
    fn adds_easily(&self, t: &Total, cond: &TExpr) -> bool {
        [t.yes, t.no].into_iter().flatten().all(|(x, _)| {
            let (mut size, mut stops) = (0, false);
            self.easy(x, cond, &mut size, &mut stops) && !stops && size <= SHORT
        })
    }

    /// Adds one number or the other to each total.
    fn add_either(&mut self, cond: &TExpr, totals: &[Total]) {
        let asks = self.ask_value(cond);
        let c = self.expr(cond);
        self.asks = asks;
        for t in totals {
            let [a, b] = [t.yes, t.no].map(|x| x.map_or("0".into(), |(x, _)| self.both(x)));
            let x = self.tmp(&format!("select i1 {c}, i64 {a}, i64 {b}"));
            let slot = self.vars[t.var].clone();
            let before = self.tmp(&format!("load i64, ptr {slot}"));
            let after = if [t.yes, t.no].into_iter().flatten().all(|(_, e)| self.fits(e)) {
                self.tmp(&format!("{} nsw i64 {before}, {x}", t.op))
            } else {
                let p = self.tmp(&format!("call {{i64, i1}} @llvm.s{}.with.overflow.i64(i64 {before}, i64 {x})", t.op));
                let o = self.tmp(&format!("extractvalue {{i64, i1}} {p}, 1"));
                let (bad, fine) = (self.label("bad"), self.label("fits"));
                self.branch(&o, &bad, &fine);
                self.open(&bad);
                let [a, b] = [t.yes, t.no].map(|x| x.map_or("0".into(), |(_, e)| self.at(e.span)));
                let at = |s: &str| s.trim_start_matches("i64 ").to_string();
                let at = self.tmp(&format!("select i1 {c}, i64 {}, i64 {}", at(&a), at(&b)));
                self.line(&format!("call void @zs_fail_overflow(i64 {at})"));
                self.line("unreachable");
                self.open(&fine);
                self.tmp(&format!("extractvalue {{i64, i1}} {p}, 0"))
            };
            self.line(&format!("store i64 {after}, ptr {slot}"));
        }
    }

    /// The value of `and` and `or` without a jump: all the parts are computed. None
    /// when one of them must not be, or would take long.
    pub fn at_once(&mut self, cond: &TExpr) -> Option<String> {
        let (TKind::And(l, r) | TKind::Or(l, r)) = &cond.kind else { return None };
        if !self.opts.fast || !self.flat(cond) {
            return None;
        }
        let mut part = |e: &TExpr| match self.at_once(e) {
            Some(c) => c,
            None => self.expr(e),
        };
        let (a, b) = (part(l), part(r));
        let op = if matches!(cond.kind, TKind::And(..)) { "and" } else { "or" };
        Some(self.tmp(&format!("{op} i1 {a}, {b}")))
    }

    /// Is everything after the first part free?
    fn flat(&self, cond: &TExpr) -> bool {
        match &cond.kind {
            TKind::And(l, r) | TKind::Or(l, r) => self.flat(l) && self.free(r, &mut 0, &mut 0),
            _ => true,
        }
    }

    /// Is it a short condition that cannot stop the program? With how many
    /// operations and elements it has.
    fn free(&self, e: &TExpr, size: &mut usize, reads: &mut usize) -> bool {
        let number = |t: &Ty| t.is_whole() || matches!(t, Ty::Int | Ty::Float | Ty::Bool);
        let good = match &e.kind {
            TKind::Int(_) | TKind::Bool(_) | TKind::Float(_) | TKind::Var(_) => number(&e.ty),
            TKind::Not(a) => self.free(a, size, reads),
            TKind::Builtin(Builtin::Widen, a) => self.free(&a[0], size, reads),
            TKind::Index(arr, idx) => {
                *reads += 1;
                number(&e.ty)
                    && matches!(arr.ty, Ty::Array(_))
                    && matches!(arr.kind, TKind::Var(_))
                    && self.is_right(idx)
                    && self.free(idx, size, reads)
            }
            TKind::And(a, b) | TKind::Or(a, b) => {
                *size += 1;
                self.free(a, size, reads) && self.free(b, size, reads)
            }
            TKind::Bin(op, a, b) => {
                *size += 1;
                let known = match op {
                    BinOp::Eq | BinOp::Ne | BinOp::Lt | BinOp::Le | BinOp::Gt | BinOp::Ge => true,
                    BinOp::Add | BinOp::Sub | BinOp::Mul => {
                        e.ty == Ty::Int && (self.fits(e) || super::bounds::most(e).is_some())
                    }
                    BinOp::BitAnd | BinOp::BitOr | BinOp::BitXor => e.ty == Ty::Int,
                    _ => false,
                };
                known && number(&a.ty) && self.free(a, size, reads) && self.free(b, size, reads)
            }
            _ => false,
        };
        good && *size <= 2 * SHORT && *reads <= 1
    }

    /// Can this be computed where it may not be needed? Counts its operations,
    /// and tells whether one of them can be too large.
    fn easy(&self, e: &TExpr, cond: &TExpr, size: &mut usize, stops: &mut bool) -> bool {
        match &e.kind {
            TKind::Int(_) | TKind::Bool(_) => true,
            TKind::Float(_) => e.ty == Ty::Float,
            TKind::Var(_) => matches!(e.ty, Ty::Int | Ty::Float | Ty::Bool),
            TKind::Builtin(Builtin::Widen, a) => {
                matches!(a[0].kind, TKind::Var(_)) || self.easy(&a[0], cond, size, stops)
            }
            TKind::Bin(op, l, r) if e.ty == Ty::Int && l.ty == Ty::Int => {
                *size += 1;
                let known = match op {
                    BinOp::Add | BinOp::Sub | BinOp::Mul => {
                        *stops |= !self.fits(e) && super::bounds::most(e).is_none() && !has(cond, e);
                        true
                    }
                    BinOp::BitAnd | BinOp::BitOr | BinOp::BitXor | BinOp::Shl | BinOp::Shr => true,
                    // A quotient takes long, but for a power of two.
                    BinOp::Div | BinOp::Rem => matches!(r.kind, TKind::Int(n) if n > 1 && n & (n - 1) == 0),
                    _ => false,
                };
                known && self.easy(l, cond, size, stops) && self.easy(r, cond, size, stops)
            }
            _ => false,
        }
    }

    /// Without a rest, half of a number is one instruction, and not three.
    pub fn without_rest(&self, l: &TExpr, r: &TExpr) -> &'static str {
        match (self.exact, &l.kind, &r.kind) {
            (Some((v, by)), TKind::Var(w), TKind::Int(n @ 1..)) if v == *w && by % n == 0 => " exact",
            _ => "",
        }
    }

    /// The value of an easy expression, whose numbers fit when it is of use.
    fn both(&mut self, e: &TExpr) -> String {
        let TKind::Bin(op, l, r) = &e.kind else { return self.expr(e) };
        let (a, b) = (self.both(l), self.both(r));
        match op {
            BinOp::Add | BinOp::Sub | BinOp::Mul => self.tmp(&format!("{} i64 {a}, {b}", plain(*op))),
            BinOp::BitAnd => self.tmp(&format!("and i64 {a}, {b}")),
            BinOp::BitOr => self.tmp(&format!("or i64 {a}, {b}")),
            BinOp::BitXor => self.tmp(&format!("xor i64 {a}, {b}")),
            BinOp::Shl | BinOp::Shr => {
                let b = self.tmp(&format!("and i64 {b}, 63"));
                self.tmp(&format!("{} i64 {a}, {b}", if *op == BinOp::Shl { "shl" } else { "ashr" }))
            }
            BinOp::Div => self.tmp(&format!("sdiv{} i64 {a}, {b}", self.without_rest(l, r))),
            _ => self.tmp(&format!("srem i64 {a}, {b}")),
        }
    }
}

/// The variable of `x % 4 == 0`, and 4, on the side of an `if` where it is so.
fn multiple(cond: &TExpr, holds: bool) -> Option<(usize, i64)> {
    let TKind::Bin(op, rest, zero) = &cond.kind else { return None };
    let TKind::Bin(BinOp::Rem, x, by) = &rest.kind else { return None };
    match (&x.kind, &by.kind, &zero.kind) {
        (TKind::Var(v), TKind::Int(n @ 1..), TKind::Int(0)) if *op == if holds { BinOp::Eq } else { BinOp::Ne } => {
            Some((*v, *n))
        }
        _ => None,
    }
}

/// The element and the variable of `a[i] = x if x < a[i]`, with any comparison.
fn kept<'a>(cond: &'a TExpr, then: &'a [TStmt]) -> Option<(&'a TExpr, &'a TExpr)> {
    let [TStmt::Store { arr, idx, path, value, .. }] = then else { return None };
    let TKind::Bin(BinOp::Lt | BinOp::Le | BinOp::Gt | BinOp::Ge, a, b) = &cond.kind else { return None };
    let here = |e: &TExpr| matches!(&e.kind, TKind::Index(x, i) if same(x, arr) && same(i, idx));
    let place = [a, b].into_iter().find(|e| here(e))?;
    let number = matches!(arr.ty, Ty::Array(_)) && (place.ty.is_whole() || matches!(place.ty, Ty::Int | Ty::Float));
    let other = if here(a) { b } else { a };
    (number && path.is_empty() && matches!(value.kind, TKind::Var(_)) && value.ty == place.ty && same(other, value))
        .then_some((&**place, value))
}

/// A variable that one side or both add a number to, with the whole operation.
struct Total<'a> {
    var: usize,
    op: &'static str,
    yes: Option<(&'a TExpr, &'a TExpr)>,
    no: Option<(&'a TExpr, &'a TExpr)>,
}

/// The totals of an `if` that does nothing else.
fn totals<'a>(yes: &[(usize, &'a TExpr)], no: &[(usize, &'a TExpr)]) -> Option<Vec<Total<'a>>> {
    // With more of them, an error could come in another order.
    if yes.len() > 1 || no.len() > 1 {
        return None;
    }
    let mut all: Vec<Total> = Vec::new();
    for (is, (v, e)) in yes.iter().map(|x| (true, x)).chain(no.iter().map(|x| (false, x))) {
        let (x, TKind::Bin(op, ..)) = (addend(*v, e)?, &e.kind) else { return None };
        let (op, x) = (plain(*op), Some((x, *e)));
        match all.iter_mut().find(|t| t.var == *v) {
            Some(t) if t.op != op => return None,
            Some(t) => t.no = x,
            None if is => all.push(Total { var: *v, op, yes: x, no: None }),
            None => all.push(Total { var: *v, op, yes: None, no: x }),
        }
    }
    (!all.is_empty()).then_some(all)
}

/// Is this computed there too?
fn has(there: &TExpr, e: &TExpr) -> bool {
    let mut found = false;
    walk_expr(there, &mut |n| found |= matches!(n, Node::Expr(x) if same(x, e)));
    found
}

/// The variables that these lines set, if they do nothing else, and none of them
/// needs what another one sets.
fn sets(lines: &[TStmt]) -> Option<Vec<(usize, &TExpr)>> {
    let mut found: Vec<(usize, &TExpr)> = Vec::new();
    for s in lines {
        let TStmt::Set { var, path, value } = s else { return None };
        let mut reads = false;
        walk_expr(value, &mut |n| {
            if let Node::Expr(TExpr { kind: TKind::Var(v), .. }) = n {
                reads |= found.iter().any(|(w, _)| w == v);
            }
        });
        if !path.is_empty()
            || reads
            || found.iter().any(|(w, _)| w == var)
            || !matches!(value.ty, Ty::Int | Ty::Float | Ty::Bool)
        {
            return None;
        }
        found.push((*var, value));
    }
    Some(found)
}
