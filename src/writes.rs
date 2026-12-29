//! Which array parameters a function may change. A host that has to copy an
//! array to hand it over then copies back only what can have changed.
//!
//! The answer errs on the side of "changed": an array that is stored inside
//! another one is no longer followed, and counts as written.

use std::collections::BTreeSet;

use crate::ir::*;

/// For each function, whether it may write each of its parameters.
pub fn written(m: &Module) -> Vec<Vec<bool>> {
    let mut out: Vec<Vec<bool>> = m.fns.iter().map(|f| vec![false; f.params.len()]).collect();
    loop {
        let mut changed = false;
        for (i, f) in m.fns.iter().enumerate() {
            let now = function(m, f, &out);
            changed |= now != out[i];
            out[i] = now;
        }
        if !changed {
            return out;
        }
    }
}

type Roots = BTreeSet<usize>;

struct Walk<'a> {
    m: &'a Module,
    known: &'a [Vec<bool>],
    /// The parameters whose memory each variable may reach.
    alias: Vec<Roots>,
    hit: Vec<bool>,
}

fn function(m: &Module, f: &Func, known: &[Vec<bool>]) -> Vec<bool> {
    let mut alias = vec![Roots::new(); f.vars.len()];
    for (i, a) in alias.iter_mut().enumerate().take(f.params.len()) {
        a.insert(i);
    }
    let mut w = Walk { m, known, alias, hit: vec![false; f.params.len()] };
    loop {
        let before = w.alias.clone();
        w.block(&f.body);
        if w.alias == before {
            return w.hit;
        }
    }
}

impl Walk<'_> {
    fn arrays(&self, t: &Ty) -> bool {
        match t {
            Ty::Array(_) | Ty::Hash(..) => true,
            Ty::Struct(i) => self.m.structs[*i].fields.iter().any(|(_, t)| self.arrays(t)),
            _ => false,
        }
    }
    fn write(&mut self, roots: Roots) {
        for r in roots {
            self.hit[r] = true;
        }
    }

    /// Visits an expression, and returns the parameters its arrays may be.
    fn expr(&mut self, e: &TExpr) -> Roots {
        let mut r = Roots::new();
        match &e.kind {
            TKind::Var(v) => r = self.alias[*v].clone(),
            TKind::Bin(_, a, b) | TKind::And(a, b) | TKind::Or(a, b) => {
                self.expr(a);
                self.expr(b);
            }
            TKind::Not(a) | TKind::Neg(a) => {
                self.expr(a);
            }
            TKind::Index(a, i) => {
                r = self.expr(a);
                self.expr(i);
            }
            TKind::Field(a, _) => r = self.expr(a),
            TKind::Concat(items) => items.iter().for_each(|i| drop(self.expr(i))),
            TKind::Array(items) => {
                for i in items {
                    let inner = self.expr(i);
                    self.write(inner);
                }
            }
            TKind::Hash(items) => {
                for (k, v) in items {
                    self.expr(k);
                    let inner = self.expr(v);
                    self.write(inner);
                }
            }
            TKind::ArrayFill(n, v) => {
                self.expr(n);
                let inner = self.expr(v);
                self.write(inner);
            }
            TKind::Struct(fields) => {
                for (_, f) in fields {
                    r.extend(self.expr(f));
                }
            }
            TKind::With(b, fields) => {
                r = self.expr(b);
                for (_, f) in fields {
                    r.extend(self.expr(f));
                }
            }
            TKind::Call(f, args) => {
                let mut given = Roots::new();
                for a in args.iter().filter(|a| !matches!(a.kind, TKind::Block(_))) {
                    given.extend(self.expr(a));
                }
                for (i, a) in args.iter().enumerate() {
                    if let TKind::Block(b) = &a.kind {
                        b.params.iter().for_each(|v| self.alias[*v].extend(&given));
                    }
                    let roots = self.expr(a);
                    if self.known[*f][i] {
                        self.write(roots.clone());
                    }
                    r.extend(roots);
                }
            }
            TKind::Builtin(b, args) => {
                let roots: Vec<Roots> = args.iter().map(|a| self.expr(a)).collect();
                if *b == Builtin::HashGet {
                    r = roots.iter().flatten().copied().collect();
                }
                if matches!(b, Builtin::Push | Builtin::PushCopy | Builtin::Pop | Builtin::Swap) {
                    roots.iter().for_each(|x| self.write(x.clone()));
                    r = roots.into_iter().next().unwrap_or_default();
                }
            }
            TKind::ArrayRoom(n) => {
                self.expr(n);
            }
            TKind::Do(first, value) => {
                self.block(first);
                r = self.expr(value);
            }
            // The function may write an array that its block gives, and this may
            // be any one that the block can see.
            TKind::Block(b) => {
                self.block(&b.body);
                if self.arrays(&b.ret) {
                    walk(&b.body, &mut |n| {
                        if let Node::Expr(TExpr { kind: TKind::Var(v), .. }) = n {
                            r.extend(&self.alias[*v]);
                        }
                    });
                    self.write(r.clone());
                }
                return r;
            }
            TKind::CallBlock(_, args) => {
                for a in args {
                    r.extend(self.expr(a));
                }
                self.write(r.clone());
            }
            TKind::Int(_) | TKind::Float(_) | TKind::Bool(_) | TKind::Str(_) | TKind::Error => {}
        }
        if self.arrays(&e.ty) { r } else { Roots::new() }
    }

    fn block(&mut self, b: &[TStmt]) {
        for s in b {
            match s {
                TStmt::Set { var, value, .. } => {
                    let r = self.expr(value);
                    self.alias[*var].extend(r);
                }
                TStmt::Store { arr, idx, value, .. } => {
                    let r = self.expr(arr);
                    self.write(r);
                    self.expr(idx);
                    let inner = self.expr(value);
                    self.write(inner);
                }
                TStmt::Expr(e) | TStmt::Return(Some(e)) => {
                    self.expr(e);
                }
                TStmt::If { cond, then, els } => {
                    self.expr(cond);
                    self.block(then);
                    self.block(els);
                }
                TStmt::While { cond, body } => {
                    self.expr(cond);
                    self.block(body);
                }
                TStmt::ForRange { from, to, body, .. } => {
                    self.expr(from);
                    self.expr(to);
                    self.block(body);
                }
                TStmt::ForEach { var, arr, body, .. } => {
                    let r = self.expr(arr);
                    if self.arrays(&arr.ty) {
                        self.alias[*var].extend(r);
                    }
                    self.block(body);
                }
                TStmt::ForHash { value, hash, body, .. } => {
                    let r = self.expr(hash);
                    if let Some(v) = value {
                        self.alias[*v].extend(r);
                    }
                    self.block(body);
                }
                TStmt::Arena(b) => self.block(b),
                TStmt::Return(None) | TStmt::Break | TStmt::Next => {}
            }
        }
    }
}
