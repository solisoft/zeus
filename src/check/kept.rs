//! What a library keeps from one call to the next: `keep model = …`. A function
//! that the host calls sees it as a variable that was there before the call and
//! stays after it. So nothing that the call makes can go in it, and the calls
//! that use it are made one after the other: no other function sees it, and none
//! of the library calls one that does.

use std::collections::BTreeSet;

use super::Checker;
use crate::ast::*;
use crate::diag::{Diag, Span};
use crate::ir::*;

struct Kept {
    name: String,
    at: Span,
    ty: Ty,
    /// The function that makes it.
    maker: usize,
}

#[derive(Default)]
pub struct Keeping {
    all: Vec<Kept>,
    /// The function being checked is one that the host calls, or makes what the
    /// library keeps.
    pub host: bool,
    /// What it uses: the variable, and the function that makes it.
    pub here: Vec<(usize, usize)>,
    /// The calls to an exported function that would be wrong if it used some.
    calls: Vec<(usize, Span)>,
}

impl Checker<'_> {
    /// The functions that make what the library keeps, each after those that it
    /// needs.
    pub fn makers(&mut self) -> Vec<usize> {
        let fns = self.fns;
        let all: Vec<usize> = (0..fns.len()).filter(|&i| fns[i].kind == FnKind::Keep).collect();
        let named: Vec<(&str, Span, &Expr)> = all.iter().map(|&i| line(&fns[i])).collect();
        let mut out = Vec::new();
        for next in self.in_order(&named) {
            match next {
                Ok(i) => out.push(all[i]),
                Err(i) => self.now_kept(all[i], Ty::Error),
            }
        }
        for (name, at, _) in named {
            if self.constant(name, at).is_some() {
                self.err(Diag::new("E0207", at, format!("`{name}` is a constant")));
            }
        }
        out
    }

    /// A line that declares something, as it is written where it is checked.
    pub fn as_declared(&self, how: &str) -> String {
        let keeps = self.keeps.here.is_some_and(|f| self.fns.get(f).is_some_and(|f| f.kind == FnKind::Keep));
        if keeps { how.replace("`let ", "`keep ") } else { how.to_string() }
    }

    /// The type of what the function `maker` makes is known now.
    pub fn now_kept(&mut self, maker: usize, ty: Ty) {
        let (name, at, value) = line(&self.fns[maker]);
        if matches!(ty, Ty::Fn(..)) {
            let d = Diag::new("E0213", value.span, "a library cannot keep a block");
            self.err(d.help("keep the values that it uses, and write a function"));
        }
        self.kept.all.push(Kept { name: name.to_string(), at, ty, maker });
    }

    fn kept_named(&self, name: &str, from: Span) -> Option<&Kept> {
        let sees = |k: &&Kept| k.name == name && self.sees(from, k.at, name.starts_with('_'));
        self.kept.all.iter().find(sees)
    }
    pub fn is_kept(&self, name: &str, from: Span) -> bool {
        self.kept_named(name, from).is_some()
    }
    /// The names that a function called by the host can use there.
    pub fn kept_names(&self, from: Span) -> Vec<(String, Ty, Span)> {
        let all = self.kept.all.iter().filter(|k| self.kept.host && self.is_kept(&k.name, from));
        all.map(|k| (k.name.clone(), k.ty.clone(), k.at)).collect()
    }

    /// Reports the use of one by a function that cannot see it.
    pub fn not_seen(&mut self, name: &str, span: Span) -> bool {
        let Some(k) = self.kept_named(name, span) else {
            let far = self.kept.all.iter().find(|k| k.name == name).map(|k| k.at);
            if let Some(at) = far {
                self.out_of_sight(name, span, at, name.starts_with('_'));
            }
            return far.is_some();
        };
        let ty = self.name(&k.ty);
        let msg = format!("`{name}` is kept by the library, and only a function that its host calls sees it");
        let d = Diag::new("E0201", span, msg);
        self.err(d.help(format!("an `export def` can use it, and give it to a function that takes a {ty}")));
        true
    }

    /// A function that the host calls has a variable for each one that it names.
    pub fn bind_kept(&mut self, f: &FnDecl) {
        self.kept.host = matches!(f.kind, FnKind::Export | FnKind::Keep);
        self.kept.here.clear();
        if !self.kept.host || self.kept.all.is_empty() {
            return;
        }
        let mut seen: BTreeSet<&str> = BTreeSet::new();
        visit(&f.body, &mut |part| {
            let (Part::Expr(e) | Part::Target(e)) = part else { return };
            let ExprKind::Name(n) = &e.kind else { return };
            let Some(k) = self.kept_named(n, e.span) else { return };
            if !seen.insert(n) {
                return;
            }
            let (ty, at, maker) = (k.ty.clone(), k.at, k.maker);
            if let Some(p) = f.params.iter().find(|p| p.name == *n) {
                return self.err(Diag::new("E0207", p.span, format!("`{n}` is already what the library keeps")));
            }
            let var = self.bind(n, at, ty, Region { lo: 0, hi: 0 }, SetBy::Program);
            self.kept.here.push((var, maker));
            self.calls.push(maker);
            self.effects.keeps |= f.kind == FnKind::Export;
        });
    }

    /// Notes a call to `f`, which only the host can make if it uses something
    /// that the library keeps. The program itself and a test are hosts too.
    pub fn may_use_kept(&mut self, f: usize, span: Span) {
        let host = self.keeps.here.is_none() || self.in_test;
        if self.fns.get(f).is_some_and(|f| f.kind == FnKind::Export) && !(host && self.turn.is_none()) {
            self.kept.calls.push((f, span));
        }
    }
    pub fn check_kept(&mut self, fns: &[Func]) {
        let mut calls = std::mem::take(&mut self.kept.calls);
        calls.sort_by_key(|(_, at)| at.start);
        calls.dedup();
        for (f, span) in calls {
            let Some(&(var, _)) = fns[f].keeps.first() else { continue };
            let (name, kept) = (&fns[f].name, &fns[f].vars[var].name);
            let msg = format!("`{name}` uses `{kept}`, which the library keeps: only its host can call it");
            let help = format!("put the work in a function that takes `{kept}`, and call that one here");
            self.err(Diag::new("E0207", span, msg).help(help));
        }
    }
}

/// The name of what a function makes, and its value.
fn line(f: &FnDecl) -> (&str, Span, &Expr) {
    match &f.body[0].kind {
        StmtKind::Let { name, name_span, value, .. } => (name, *name_span, value),
        _ => unreachable!("the parser makes it with one line"),
    }
}
