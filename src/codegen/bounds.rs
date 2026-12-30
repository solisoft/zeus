//! How large a whole number can be, with or without its sign. An operation whose
//! result has room in 64 bits needs no check.
//!
//! The types tell some of it, as a `Byte` is at most 255, and operations such as
//! `x & 1023` and `x % 1000` the rest. In a loop, so do the variables, when they
//! are small enough before it.

use std::collections::HashMap;

use crate::ast::BinOp;
use crate::ir::*;
use crate::sums::LARGEST;

/// The most that a loop hopes for the variables that it does not set.
const SMALL: u64 = 1 << 31;

/// No array and no text has as many bytes.
const MEMORY: u64 = 1 << 48;

/// Any `Int`.
const ANY: u64 = 1 << 63;

/// How large a number can be, and whether it is never less than 0.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct Size {
    pub most: u64,
    pub up: bool,
}

const fn up(most: u64) -> Size {
    Size { most, up: true }
}

/// Variables, and what each has to be before a loop.
type Vars = Vec<(usize, Size)>;

/// The bounds of the variables in a loop.
#[derive(Default)]
pub struct Bounds<'a> {
    /// The functions of the program, to know what they give.
    program: Option<&'a Module>,
    /// The variables that a turn sets, when all their values have bounds.
    set: HashMap<usize, (Size, Vars)>,
    /// How many times a turn sets each. A loop counts one more.
    sets: HashMap<usize, usize>,
    in_loop: bool,
    /// A variable that is supposed to be no larger than that.
    given: Option<(usize, u64)>,
}

impl<'a> Bounds<'a> {
    /// `values` has what the turns give to whole variables.
    pub fn read(
        program: &'a Module,
        counts: Option<usize>,
        sets: &HashMap<usize, usize>,
        values: &[(usize, &TExpr)],
    ) -> Self {
        let mut sets = sets.clone();
        // The number that a loop counts goes no further than its two ends.
        counts.map(|v| sets.remove(&v));
        let mut found = Bounds { program: Some(program), sets, in_loop: true, ..Bounds::default() };
        // Each time, some have bounds because others do.
        loop {
            let mut more = Vec::new();
            for (v, n) in &found.sets {
                let mine: Vec<&TExpr> = values.iter().filter(|(w, _)| w == v).map(|(_, e)| *e).collect();
                if found.set.contains_key(v) || mine.len() != *n {
                    continue;
                }
                let all: Option<Vec<_>> = mine.iter().map(|e| found.of(e)).collect();
                if let Some(all) = all {
                    let most = all.iter().map(|(s, _)| s.most).max().unwrap_or(0);
                    let size = Size { most, up: all.iter().all(|(s, _)| s.up) };
                    let mut vars: Vars = all.into_iter().flat_map(|(_, vars)| vars).collect();
                    vars.push((*v, size));
                    more.push((*v, (size, vars)));
                }
            }
            if more.is_empty() {
                return found;
            }
            found.set.extend(more);
        }
    }

    /// How large a number can be, when these variables are what they have to be
    /// before the loop.
    pub fn of(&self, e: &TExpr) -> Option<(Size, Vars)> {
        let mut vars = Vars::new();
        let size = self.size(e, &mut vars);
        (size.most < LARGEST).then_some((size, vars))
    }

    /// The variables that a turn sets, and that always fit in 32 bits without a
    /// sign: LLVM knows better instructions for them.
    pub fn narrow(&self) -> Vars {
        let mut all: Vars = Vec::new();
        for (size, vars) in self.set.values() {
            if size.up && size.most > 0xffff && size.most <= u64::from(u32::MAX) {
                all.extend(vars);
            }
        }
        all
    }

    fn size(&self, e: &TExpr, vars: &mut Vars) -> Size {
        let of_type = match e.ty {
            Ty::Byte => up(255),
            Ty::Int8 => Size { most: 1 << 7, up: false },
            Ty::Int16 => Size { most: 1 << 15, up: false },
            Ty::Int32 => Size { most: 1 << 31, up: false },
            _ => Size { most: ANY, up: false },
        };
        let before = vars.len();
        match self.look(e, vars).filter(|s| s.most < of_type.most) {
            Some(s) => Size { up: s.up || of_type.up, ..s },
            None => {
                // Nothing depends on them.
                vars.truncate(before);
                of_type
            }
        }
    }

    fn look(&self, e: &TExpr, vars: &mut Vars) -> Option<Size> {
        use Builtin as B;
        match &e.kind {
            TKind::Int(n) => Some(Size { most: n.unsigned_abs(), up: *n >= 0 }),
            TKind::Var(v) if self.given.is_some_and(|(w, _)| w == *v) => {
                self.given.map(|(_, most)| Size { most, up: false })
            }
            TKind::Var(v) if e.ty == Ty::Int && self.in_loop => match (self.set.get(v), self.sets.contains_key(v)) {
                (Some((size, from)), _) => {
                    vars.extend(from);
                    Some(*size)
                }
                (None, true) => None,
                (None, false) => {
                    let size = Size { most: SMALL, up: false };
                    vars.push((*v, size));
                    Some(size)
                }
            },
            TKind::Builtin(B::Widen, a) => Some(self.size(&a[0], vars)),
            TKind::Builtin(B::Abs, a) => Some(up(self.size(&a[0], vars).most)),
            TKind::Neg(a) => Some(Size { up: false, ..self.size(a, vars) }),
            TKind::Builtin(B::ArrayLen | B::StrByteSize | B::StrLen | B::HashLen, _) => Some(up(MEMORY)),
            TKind::Builtin(B::StrByte, _) => Some(up(255)),
            TKind::Call(f, _) if e.ty == Ty::Int => self.program.and_then(|m| given(&m.fns[*f])),
            TKind::Bin(op, l, r) if e.ty == Ty::Int && l.ty.is_whole() && r.ty.is_whole() => {
                let known = if let TKind::Int(n) = r.kind { Some(n) } else { None };
                let a = self.size(l, vars);
                let b = self.size(r, vars);
                let both = a.up && b.up;
                match (op, known) {
                    (BinOp::Add, _) => Some(Size { most: a.most.checked_add(b.most)?, up: both }),
                    (BinOp::Sub, _) => Some(Size { most: a.most.checked_add(b.most)?, up: false }),
                    (BinOp::Mul, _) => Some(Size { most: a.most.checked_mul(b.most)?, up: both }),
                    // Any number is less than what it is divided by.
                    (BinOp::Rem, Some(n)) if n != 0 => Some(Size { most: a.most.min(n.unsigned_abs() - 1), up: a.up }),
                    (BinOp::Div, Some(n)) if n != 0 => {
                        Some(Size { most: a.most / n.unsigned_abs(), up: a.up && n > 0 })
                    }
                    (BinOp::Shr, Some(n @ 0..=63)) => Some(Size { most: (a.most >> n) + u64::from(!a.up), up: a.up }),
                    (BinOp::Shl, Some(n @ 0..=62)) => Some(Size { most: a.most.checked_mul(1 << n)?, up: a.up }),
                    (BinOp::BitAnd, _) if a.up || b.up => {
                        let most = [a, b].into_iter().filter(|s| s.up).map(|s| s.most).min()?;
                        Some(up(most))
                    }
                    (BinOp::BitAnd | BinOp::BitOr | BinOp::BitXor, _) => {
                        // All the bits above the highest one are the sign.
                        let end = 1u64.checked_shl(u64::BITS - a.most.max(b.most).leading_zeros())?;
                        Some(Size { most: end - u64::from(both), up: both })
                    }
                    _ => None,
                }
            }
            _ => None,
        }
    }
}

/// What a function gives, whatever it is called with.
fn given(f: &Func) -> Option<Size> {
    fn returns(b: &[TStmt], all: &mut Vec<Option<Size>>) {
        for s in b {
            match s {
                TStmt::Return(e) => all.push(e.as_ref().and_then(|e| Bounds::default().of(e)).map(|(s, _)| s)),
                TStmt::If { then, els, .. } => {
                    returns(then, all);
                    returns(els, all);
                }
                TStmt::Set { .. } | TStmt::Store { .. } | TStmt::Expr(_) => {}
                // Not looked at.
                _ => all.push(None),
            }
        }
    }
    let mut all = Vec::new();
    returns(&f.body, &mut all);
    let all: Vec<Size> = all.into_iter().collect::<Option<_>>()?;
    let most = all.iter().map(|s| s.most).max()?;
    Some(Size { most, up: all.iter().all(|s| s.up) })
}

/// The most that a number is wherever it is computed.
pub fn most(e: &TExpr) -> Option<u64> {
    if e.ty != Ty::Int && !e.ty.is_whole() {
        return None;
    }
    Bounds::default().of(e).map(|(s, _)| s.most)
}

/// When the numbers of these expressions depend on one variable only: this one,
/// and how large it can be for all of them to fit, as a power of two.
pub fn alone(all: &[&TExpr]) -> Option<(usize, u32)> {
    let mut vars = Vec::new();
    for e in all {
        walk_expr(e, &mut |n| {
            if let Node::Expr(TExpr { kind: TKind::Var(v), ty: Ty::Int, .. }) = n
                && !vars.contains(v)
            {
                vars.push(*v);
            }
        });
    }
    let [v] = vars[..] else { return None };
    (32..=61).rev().map(|k| (v, k)).find(|(v, k)| {
        let small = Bounds { given: Some((*v, 1 << k)), ..Bounds::default() };
        let mut fits = true;
        for e in all {
            walk_expr(e, &mut |n| {
                if let Node::Expr(e) = n
                    && matches!(e.kind, TKind::Bin(BinOp::Add | BinOp::Sub | BinOp::Mul, ..))
                {
                    fits &= small.of(e).is_some();
                }
            });
        }
        fits
    })
}
