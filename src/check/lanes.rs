//! Vectors: a few floats that one instruction computes with, `Float32x8` and
//! `Floatx4`.

use super::Checker;
use crate::ast::*;
use crate::diag::{Diag, Span};
use crate::ir::*;

/// The methods of a vector, for a message.
pub const METHODS: &[&str] = &["sum", "min", "max", "abs", "sqrt", "to_a", "to_s"];

impl Checker<'_> {
    /// `Float32x8.new(x)`, or one number for each lane.
    pub fn new_lanes(&mut self, t: Ty, (method, at): (&str, Span), args: &[Arg], span: Span) -> TExpr {
        let (lane, count) = t.lanes().unwrap_or((Ty::Error, 0));
        let name = self.name(&t).trim_matches('`').to_string();
        if method != "new" {
            self.err(Diag::new("E0204", at, format!("`{name}` only has `new`")));
        }
        let given: Vec<TExpr> = args.iter().map(|a| self.typed(&a.value, &lane)).collect();
        if method != "new" {
            return self.bad(span);
        }
        if given.len() != 1 && given.len() != count {
            let msg = format!("`{name}.new` takes one number for all its lanes, or {count}, and got {}", given.len());
            self.err(Diag::new("E0203", span, msg));
            return self.bad(span);
        }
        self.plain(TKind::Builtin(Builtin::Lanes, given), t, span)
    }

    /// A number in every lane, where a vector is needed.
    fn spread(&mut self, e: TExpr, t: &Ty) -> TExpr {
        let e = self.wide(e);
        if e.ty == *t || !e.ty.is_number() {
            return self.coerce(e, t);
        }
        let (span, lane) = (e.span, t.lanes().map_or(Ty::Error, |l| l.0));
        let e = self.coerce(e, &lane);
        self.plain(TKind::Builtin(Builtin::Lanes, vec![e]), t.clone(), span)
    }

    /// An operator with a vector on one side at least.
    pub fn lanes_bin(&mut self, op: BinOp, l: TExpr, r: TExpr, span: Span) -> TExpr {
        let t = if l.ty.lanes().is_some() { l.ty.clone() } else { r.ty.clone() };
        let fits = |e: &TExpr| e.ty == t || e.ty.is_number();
        let same = matches!(op, BinOp::Eq | BinOp::Ne) && l.ty == r.ty;
        let ok = matches!(op, BinOp::Add | BinOp::Sub | BinOp::Mul | BinOp::Div) && fits(&l) && fits(&r);
        if !ok && !same {
            let msg = format!("`{}` does not go with {} and {}", op.text(), self.name(&l.ty), self.name(&r.ty));
            let mut d = Diag::new("E0202", span, msg);
            if op.is_compare() && fits(&l) && fits(&r) {
                d = d.help("`[a, b].min` and `[a, b].max` keep the lowest or the highest of each lane");
            }
            self.err(d);
            return self.bad(span);
        }
        if same {
            let same = self.plain(TKind::Builtin(Builtin::LanesSame, vec![l, r]), Ty::Bool, span);
            return if op == BinOp::Ne { self.plain(TKind::Not(Box::new(same)), Ty::Bool, span) } else { same };
        }
        let (l, r) = (self.spread(l, &t), self.spread(r, &t));
        if l.ty == Ty::Error || r.ty == Ty::Error {
            return self.bad(span);
        }
        self.plain(TKind::Bin(op, Box::new(l), Box::new(r)), t, span)
    }

    /// `[a, b].min` with vectors: the lowest of each lane.
    pub fn lanes_extreme(&mut self, values: Vec<TExpr>, t: &Ty, name: &str, span: Span) -> TExpr {
        let b = if name == "min" { Builtin::LanesLeast } else { Builtin::LanesMost };
        let mut best: Option<TExpr> = None;
        for v in values {
            let v = self.present(v);
            let v = self.spread(v, t);
            if v.ty == Ty::Error {
                return self.bad(span);
            }
            best = Some(match best {
                Some(best) => self.plain(TKind::Builtin(b, vec![best, v]), t.clone(), span),
                None => v,
            });
        }
        best.unwrap_or_else(|| self.bad(span))
    }

    /// `v[i]`
    pub fn lane(&mut self, v: TExpr, i: TExpr, span: Span) -> TExpr {
        let lane = v.ty.lanes().map_or(Ty::Error, |l| l.0);
        self.plain(TKind::Builtin(Builtin::Lane, vec![v, i]), lane, span)
    }

    /// `v.to_a`: an array of the lanes.
    pub fn lanes_array(&mut self, v: TExpr, span: Span) -> TExpr {
        let (lane, count) = v.ty.lanes().unwrap_or((Ty::Error, 0));
        let mut out = Vec::new();
        let v = self.hold(v, &mut out);
        let items = (0..count as i64).map(|i| {
            let at = self.plain(TKind::Int(i), Ty::Int, span);
            self.lane(v.clone(), at, span)
        });
        let items = items.collect();
        self.effects.allocates = true;
        let array = self.mk(TKind::Array(items), Ty::Array(Box::new(lane)), self.fresh(), span);
        self.after(out, array)
    }
}
