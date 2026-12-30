//! An array stays on the graphics card after a `gpu for`, and the next one finds
//! it there. This says where the cores touch the elements of which arrays, so
//! that the program asks for them just before.
//!
//! Only a function that comes to such a loop has to know: the card holds
//! nothing yet when another one starts, and who calls it speaks for it.

use std::collections::{BTreeMap, BTreeSet};

use crate::ir::*;
use crate::writes::{self, Known};

pub struct Held<'a> {
    m: &'a Module,
    known: Known,
    /// The functions that come to a loop for the card.
    pub comes: Vec<bool>,
    /// How many times each of these sets each of its variables.
    sets: Vec<BTreeMap<usize, usize>>,
}

/// How many times these lines set each variable.
fn sets(lines: &[TStmt]) -> BTreeMap<usize, usize> {
    let mut all = BTreeMap::new();
    walk(lines, &mut |n| {
        if let Node::Value(v, _) = n {
            *all.entry(v).or_default() += 1;
        }
    });
    all
}

/// What some code touches: these arrays, and whether it writes them, or any.
#[derive(Debug, Clone, PartialEq)]
pub enum Touch {
    These(BTreeMap<usize, bool>),
    Any,
}

impl Touch {
    pub fn nothing(&self) -> bool {
        matches!(self, Touch::These(all) if all.is_empty())
    }
}

impl<'a> Held<'a> {
    pub fn new(m: &'a Module) -> Held<'a> {
        let mut h = Held { m, known: writes::known(m), comes: vec![false; m.fns.len()], sets: Vec::new() };
        loop {
            let now: Vec<bool> = m.fns.iter().map(|f| !f.generic && h.inside(&f.body)).collect();
            if now == h.comes {
                break;
            }
            h.comes = now;
        }
        let one = |(f, comes): (&Func, &bool)| {
            let mut all = if *comes { sets(&f.body) } else { BTreeMap::new() };
            // Who calls sets the parameters.
            (0..f.params.len()).for_each(|p| *all.entry(p).or_default() += 1);
            all
        };
        h.sets = m.fns.iter().zip(&h.comes).map(one).collect();
        h
    }

    /// Is there a loop for the card in these lines, or in what they call?
    pub fn inside(&self, lines: &[TStmt]) -> bool {
        let mut any = false;
        walk(lines, &mut |n| {
            any |= match n {
                Node::Parallel(p) => p.card,
                Node::Expr(TExpr { kind: TKind::Call(g, _), .. }) => self.comes[*g],
                _ => false,
            }
        });
        any
    }

    /// What these lines of the function `id` touch.
    pub fn touched(&self, id: usize, lines: &[TStmt]) -> Touch {
        let f = &self.m.fns[id];
        // The new values of the variables that the lines set, and those that
        // come from inside something else.
        let mut values: BTreeMap<usize, Vec<&TExpr>> = BTreeMap::new();
        let mut taken: BTreeSet<usize> = BTreeSet::new();
        let (mut used, mut any): (Vec<&TExpr>, bool) = (Vec::new(), false);
        walk(lines, &mut |n| match n {
            Node::Value(v, e) => values.entry(v).or_default().push(e),
            Node::Store(arr, _) => used.push(arr),
            Node::Each(var, arr) => {
                taken.insert(var);
                used.push(arr);
            }
            Node::Expr(e) => match &e.kind {
                TKind::Index(arr, _) => used.push(arr),
                TKind::Block(b) => taken.extend(&b.params),
                TKind::CallBlock(..) => any = true,
                TKind::Builtin(Builtin::ArrayLen | Builtin::SameArray, _) => {}
                TKind::Call(g, _) if self.comes[*g] => {}
                TKind::Builtin(_, args) | TKind::Call(_, args) => {
                    // A function can look in the arrays that are in what it gets.
                    any |= args.iter().any(|a| self.deep(&a.ty));
                    used.extend(args);
                }
                _ => {}
            },
            _ => {}
        });
        let mut all = BTreeSet::new();
        while let Some(e) = used.pop().filter(|_| !any) {
            if !matches!(e.ty, Ty::Array(_)) || self.deep(&e.ty) {
                continue;
            }
            match &e.kind {
                TKind::Var(v) if taken.contains(v) => any = true,
                TKind::Var(v) => {
                    if all.insert(*v) {
                        used.extend(values.get(v).into_iter().flatten());
                    }
                }
                TKind::Array(_) | TKind::ArrayFill(..) | TKind::ArrayRoom(_) => {}
                // It is new, or one of those that they are given.
                TKind::Call(g, _) if !self.comes[*g] => {}
                TKind::Builtin(..) => {}
                TKind::Do(_, value) => used.push(value),
                _ => any = true,
            }
        }
        if any {
            return Touch::Any;
        }
        // One that only these lines set has no array yet, or one that is gone.
        let here = sets(lines);
        all.retain(|v| here.get(v).is_none_or(|n| *n < self.sets[id].get(v).copied().unwrap_or(0)));
        let written = if all.is_empty() { BTreeSet::new() } else { writes::changed(self.m, &self.known, f, lines) };
        Touch::These(all.into_iter().map(|v| (v, written.contains(&v))).collect())
    }

    fn arrays(&self, t: &Ty) -> bool {
        match t {
            Ty::Array(_) | Ty::Hash(..) => true,
            Ty::Struct(i) => self.m.structs[*i].fields.iter().any(|(_, t)| self.arrays(t)),
            Ty::Opt(t) => self.arrays(t),
            _ => false,
        }
    }
    /// Are there arrays inside it?
    fn deep(&self, t: &Ty) -> bool {
        match t {
            Ty::Array(t) => self.arrays(t),
            Ty::Hash(k, v) => self.arrays(k) || self.arrays(v),
            _ => self.arrays(t),
        }
    }
}
