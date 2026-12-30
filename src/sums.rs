//! Totals of small numbers.
//!
//!     for i in 0...32
//!       total += a[i] * b[i]        # two `Int8[]`
//!     end
//!
//! Each addition has to stop the program when 64 bits are not enough, and a loop
//! that may stop at any turn runs one turn after the other. But the product of
//! two `Int8` is at most 16384: a loop would need centuries to get there. So the
//! total of a loop is added on 32 bits, without a check, in parts that cannot be
//! too large, and the processor computes many turns with one instruction.

use std::collections::{HashMap, HashSet};

use crate::ast::BinOp;
use crate::ir::*;

/// The most turns of a loop, and the largest total before it, for which no sum
/// is too large. See `Gen::totals`.
pub const LARGEST: u64 = 1 << 62;

/// The most that a turn adds, for the graphics card to add it up without a check
/// at each turn: it has 32 bits.
pub const SMALL: u64 = 1 << 20;

pub struct Total {
    pub var: usize,
    /// What one turn adds is not larger, with or without its sign.
    pub most: u64,
}

/// The totals of a loop, when its lines do nothing else than computing them and
/// cannot fail. `sure` has the indexes and the numbers checked before the loop.
pub fn find(body: &[TStmt], sure: &HashSet<*const TExpr>) -> Vec<Total> {
    find_with(body, sure, sure)
}

/// The same, with the indexes that are right apart from the numbers that fit.
pub fn find_with(body: &[TStmt], sure: &HashSet<*const TExpr>, fits: &HashSet<*const TExpr>) -> Vec<Total> {
    let mut totals: Vec<Total> = Vec::new();
    // What a turn computes first, and how large it can be.
    let mut known: HashMap<usize, Option<u64>> = HashMap::new();
    for s in body {
        let TStmt::Set { var, path, value } = s else { return Vec::new() };
        if !path.is_empty() || known.contains_key(var) || totals.iter().any(|t| t.var == *var) {
            return Vec::new();
        }
        let added = match &value.kind {
            TKind::Bin(BinOp::Add | BinOp::Sub, l, r) if value.ty == Ty::Int => match (&l.kind, &r.kind) {
                (TKind::Var(v), _) if v == var => Some(r),
                (_, TKind::Var(v)) if v == var && matches!(value.kind, TKind::Bin(BinOp::Add, ..)) => Some(l),
                _ => None,
            },
            _ => None,
        };
        let look = Look { known: &known, sure, fits };
        if let Some(e) = added {
            match look.most(e) {
                Some(most) if look.calm(e) && !reads(e, *var) => totals.push(Total { var: *var, most: most.max(1) }),
                _ => return Vec::new(),
            }
        } else if look.calm(value) {
            let most = look.most(value);
            known.insert(*var, most);
        } else {
            return Vec::new();
        }
    }
    // A total is only read by its own line.
    let alone = |t: &Total| {
        let mut n = 0;
        walk(body, &mut |x| n += matches!(x, Node::Expr(TExpr { kind: TKind::Var(v), .. }) if *v == t.var) as usize);
        n == 1
    };
    if totals.iter().all(alone) { totals } else { Vec::new() }
}

/// The largest that this whole number can be, with or without its sign, from the
/// types of what it is made of.
pub fn most(e: &TExpr) -> Option<u64> {
    Look { known: &HashMap::new(), sure: &HashSet::new(), fits: &HashSet::new() }.most(e)
}

struct Look<'a> {
    known: &'a HashMap<usize, Option<u64>>,
    sure: &'a HashSet<*const TExpr>,
    fits: &'a HashSet<*const TExpr>,
}

impl Look<'_> {
    fn most(&self, e: &TExpr) -> Option<u64> {
        let of_type = match e.ty {
            Ty::Byte => Some(255),
            Ty::Int8 => Some(1 << 7),
            Ty::Int16 => Some(1 << 15),
            Ty::Int32 => Some(1 << 31),
            Ty::Int => None,
            _ => return None,
        };
        let found = match &e.kind {
            TKind::Int(n) => Some(n.unsigned_abs()),
            TKind::Var(v) => self.known.get(v).copied().flatten(),
            TKind::Builtin(Builtin::Widen | Builtin::Abs, a) => self.most(&a[0]),
            TKind::Bin(op, l, r) => {
                let (l, r) = (self.most(l), self.most(r));
                match op {
                    BinOp::Add | BinOp::Sub => l?.checked_add(r?),
                    BinOp::Mul => l?.checked_mul(r?),
                    _ => None,
                }
            }
            _ => None,
        };
        found.or(of_type).filter(|n| *n < LARGEST)
    }

    /// Nothing in it can fail or be seen from outside.
    fn calm(&self, e: &TExpr) -> bool {
        match &e.kind {
            TKind::Int(_) | TKind::Float(_) | TKind::Bool(_) => true,
            TKind::Var(_) => e.ty.is_number(),
            TKind::Index(arr, idx) => {
                matches!(arr.kind, TKind::Var(_)) && self.sure.contains(&(&**idx as *const _)) && e.ty.is_number()
            }
            TKind::Builtin(Builtin::Widen | Builtin::ToFloat | Builtin::Abs, a) => {
                self.calm(&a[0]) && (!e.ty.is_whole() || self.most(e).is_some())
            }
            TKind::Bin(op, l, r) => {
                let good = match op {
                    BinOp::Add | BinOp::Sub | BinOp::Mul => {
                        !e.ty.is_whole() || self.fits.contains(&(e as *const _)) || self.most(e).is_some()
                    }
                    BinOp::Div => !e.ty.is_whole(),
                    _ => false,
                };
                good && e.ty.is_number() && self.calm(l) && self.calm(r)
            }
            _ => false,
        }
    }
}

fn reads(e: &TExpr, var: usize) -> bool {
    let mut found = false;
    walk_expr(e, &mut |n| found |= matches!(n, Node::Expr(TExpr { kind: TKind::Var(v), .. }) if *v == var));
    found
}
