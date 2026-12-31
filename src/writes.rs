//! Which array parameters a function may change. A host that has to copy an
//! array to hand it over then copies back only what can have changed.
//!
//! The answer errs on the side of "changed": an array that is stored inside
//! another one is no longer followed, and counts as written.
//!
//! The same analysis finds what a turn of a parallel loop writes and shares with
//! the others.

use std::collections::BTreeSet;

use crate::ast::FnKind;
use crate::diag::{Diag, Span};
use crate::ir::*;
use crate::natives::System;
use crate::places::Places;

/// What a function does with one of its parameters.
#[derive(Clone, Copy, Default, PartialEq)]
struct Use {
    writes: bool,
    /// Put inside another container or untracked call: may change, though not proven written.
    lost: bool,
    /// It may give back this array, or one that is in it.
    gives: bool,
}

/// For each function, whether it may write each of its parameters.
pub fn written(m: &Module) -> Vec<Vec<bool>> {
    uses(m).iter().map(|f| f.iter().map(|u| u.writes || u.lost).collect()).collect()
}

/// For each function and parameter, where it is written or lost (`true` = lost track, not directly written).
pub fn details(m: &Module) -> Vec<Vec<Option<(Span, bool)>>> {
    let known = uses(m);
    m.fns
        .iter()
        .map(|f| {
            let mut alias = vec![Roots::new(); f.vars.len()];
            for (i, a) in alias.iter_mut().enumerate().take(f.params.len()) {
                a.insert(i);
            }
            let mut w =
                Walk { m, known: &known, alias, hit: vec![None; f.params.len()], back: Roots::new(), turn: None };
            w.settle(&f.body);
            w.hit.into_iter().map(|h| h.map(|(span, how)| (span, matches!(how, How::Lost(_))))).collect()
        })
        .collect()
}

/// What each function does with its parameters, to ask `changed`.
pub struct Known(Vec<Vec<Use>>);

pub fn known(m: &Module) -> Known {
    Known(uses(m))
}

impl Known {
    /// These functions say themselves what they write.
    pub fn forget(&mut self, those: &[bool]) {
        for (f, _) in self.0.iter_mut().zip(those).filter(|(_, yes)| **yes) {
            f.iter_mut().for_each(|u| (u.writes, u.lost) = (false, false));
        }
    }
    /// Does the function `id` only read the array it gets there, and forget it?
    pub fn only_reads(&self, id: usize, param: usize) -> bool {
        self.0[id].get(param).is_some_and(|u| !u.writes && !u.lost && !u.gives)
    }
}

/// The variables of a function whose arrays these lines may write.
pub fn changed(m: &Module, known: &Known, f: &Func, lines: &[TStmt]) -> BTreeSet<usize> {
    let alias = (0..f.vars.len()).map(|v| [v].into()).collect();
    let mut w = Walk { m, known: &known.0, alias, hit: vec![None; f.vars.len()], back: Roots::new(), turn: None };
    w.settle(lines);
    (0..f.vars.len()).filter(|v| w.hit[*v].is_some()).collect()
}

fn uses(m: &Module) -> Vec<Vec<Use>> {
    let mut out: Vec<Vec<Use>> = m.fns.iter().map(|f| vec![Use::default(); f.params.len()]).collect();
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

/// The functions that a page can come to: those it can call, the program itself,
/// which is the last one, and what they call.
fn reached(m: &Module) -> impl Iterator<Item = &Func> {
    let main = m.fns.len() - 1;
    let mut used: Vec<usize> = (0..=main).filter(|&i| i == main || m.fns[i].kind == FnKind::Export).collect();
    let mut seen: BTreeSet<usize> = used.iter().copied().collect();
    std::iter::from_fn(move || {
        let f = &m.fns[used.pop()?];
        used.extend(f.calls.iter().filter(|&&g| seen.insert(g)));
        Some(f)
    })
}

/// Where a program first uses the files, the input, the environment or its
/// arguments, or ends itself. A page has none of them.
pub fn uses_system(m: &Module) -> Option<Span> {
    let mut first: Option<Span> = None;
    for f in reached(m) {
        walk(&f.body, &mut |n| {
            let Node::Expr(e) = n else { return };
            let uses = match &e.kind {
                TKind::Builtin(Builtin::Exit, _) => true,
                TKind::Builtin(Builtin::Native(n), _) => matches!(n.system, System::Reads | System::Changes),
                _ => false,
            };
            if uses && first.is_none_or(|s| e.span.start < s.start) {
                first = Some(e.span);
            }
        });
    }
    first
}

/// Does it have a parallel loop?
pub fn uses_threads(m: &Module) -> bool {
    let mut any = false;
    for f in reached(m) {
        walk(&f.body, &mut |n| any |= matches!(n, Node::Parallel(_)));
    }
    any
}

/// The errors of the parallel loops that write more than their own elements, or
/// that print.
pub fn races(m: &Module) -> Vec<Diag> {
    let mut out = Vec::new();
    let mut known = None;
    for f in m.fns.iter().filter(|f| !f.generic) {
        walk(&f.body, &mut |n| {
            if let Node::Parallel(p) = n {
                race(m, f, p, known.get_or_insert_with(|| uses(m)), &mut out);
            }
        });
    }
    out
}

fn race(m: &Module, f: &Func, p: &Parallel, known: &[Vec<Use>], out: &mut Vec<Diag>) {
    // The variables from outside are to the loop what its parameters are to a
    // function.
    let alias = (0..f.vars.len()).map(|v| if p.turns.own.contains(&v) { Roots::new() } else { [v].into() }).collect();
    let places = Places::new(p.var, p.turns.own.clone().collect(), p.wide.as_ref(), &p.turns.body);
    let mut w = Walk { m, known, alias, hit: vec![None; f.vars.len()], back: Roots::new(), turn: Some((p, places)) };
    w.settle(&p.turns.body);
    let turn = &f.vars[p.var].name;
    for (v, (at, how)) in w.hit.iter().enumerate().filter_map(|(v, h)| Some((v, (*h)?))) {
        let name = &f.vars[v].name;
        let (own, nested) = match &f.vars[v].ty {
            Ty::Array(t) => (Some(format!("`{name}[{turn}]`")), w.arrays(t)),
            _ => (None, false),
        };
        let (msg, help) = match (how, own) {
            (How::Call(g) | How::Lost(Some(g)), own) => {
                let g = m.fns[g].name.split('<').next().unwrap_or_default();
                let help = match own {
                    Some(own) if !nested => format!("let it return a value, for {own}"),
                    _ => "let it return a value, and use it after the loop".into(),
                };
                (format!("`{g}` may change `{name}`, which the other turns use at the same time"), help)
            }
            (_, Some(_)) if nested => (
                format!("two elements of `{name}` can be the same array, so a turn cannot change what is in one"),
                "use one flat array, with one turn for each element".into(),
            ),
            (How::Store, Some(own)) => (format!("a turn of a parallel loop can only write its own element, {own}"), {
                let (n, j) = (if turn == "n" { "size" } else { "n" }, if turn == "j" { "k" } else { "j" });
                format!(
                    "or its own row, `{name}[{turn} * {n} + {j}]` with `{j}` in `0...{n}`, where `{n}` is the \
                         same for all, or its own column, `{name}[{j} * {n} + {turn}]`, when the loop is on `0...{n}`"
                )
            }),
            (_, Some(own)) => (
                format!("this may change `{name}`, which the other turns use at the same time"),
                format!("a turn can only write its own element, {own}"),
            ),
            (_, None) => (
                format!("this changes `{name}`, which the other turns use at the same time"),
                "write each result to its own element of an array, and use them after the loop".into(),
            ),
        };
        out.push(Diag::new("E0214", at, msg).help(help));
    }
    walk(&p.turns.body, &mut |n| {
        let Node::Expr(e) = n else { return };
        let (prints, changes) = match &e.kind {
            TKind::Builtin(Builtin::Print, _) => (true, false),
            TKind::Builtin(Builtin::Exit, _) => (false, true),
            TKind::Builtin(Builtin::Native(n), _) => (false, n.system == System::Changes),
            TKind::Call(g, _) => (m.fns[*g].effects.prints, m.fns[*g].effects.changes_system),
            _ => (false, false),
        };
        if prints {
            let msg = "a turn of a parallel loop cannot print: the lines would come in any order";
            let help = "keep the values in an array, and print them after the loop";
            out.push(Diag::new("E0214", e.span, msg).help(help));
        } else if changes {
            let msg = "a turn of a parallel loop cannot change files, read the input or end the program";
            let help = "the turns would do it in any order: do it after the loop, or before";
            out.push(Diag::new("E0214", e.span, msg).help(help));
        }
    });
}

type Roots = BTreeSet<usize>;

/// What writes an array.
#[derive(Clone, Copy)]
enum How {
    Store,
    Call(usize),
    Other,
    /// Stored inside another container or untracked call where Zeus stops following it.
    Lost(Option<usize>),
}

struct Walk<'a> {
    m: &'a Module,
    known: &'a [Vec<Use>],
    /// The parameters whose memory each variable may reach.
    alias: Vec<Roots>,
    /// Where each parameter is written first.
    hit: Vec<Option<(Span, How)>>,
    /// The parameters that a `return` may give.
    back: Roots,
    /// The loop to follow: a turn may write the element it counts of an array
    /// from outside, if it names it. `ys = xs` then `ys[i] = 0` hides `xs`.
    turn: Option<(&'a Parallel, Places<'a>)>,
}

fn function(m: &Module, f: &Func, known: &[Vec<Use>]) -> Vec<Use> {
    let mut alias = vec![Roots::new(); f.vars.len()];
    for (i, a) in alias.iter_mut().enumerate().take(f.params.len()) {
        a.insert(i);
    }
    let mut w = Walk { m, known, alias, hit: vec![None; f.params.len()], back: Roots::new(), turn: None };
    w.settle(&f.body);
    w.hit
        .iter()
        .enumerate()
        .map(|(i, h)| Use {
            writes: h.is_some_and(|(_, how)| !matches!(how, How::Lost(_))),
            lost: h.is_some_and(|(_, how)| matches!(how, How::Lost(_))),
            gives: w.back.contains(&i),
        })
        .collect()
}

impl<'a> Walk<'a> {
    fn arrays(&self, t: &Ty) -> bool {
        match t {
            Ty::Array(_) | Ty::Hash(..) => true,
            Ty::Struct(i) => self.m.structs[*i].fields.iter().any(|(_, t)| self.arrays(t)),
            Ty::Opt(t) => self.arrays(t),
            _ => false,
        }
    }
    fn write(&mut self, roots: Roots, at: Span, how: How) {
        for r in roots {
            match self.hit[r] {
                None => self.hit[r] = Some((at, how)),
                // A direct/transitive write always takes precedence over merely losing track.
                Some((_, How::Lost(_))) if !matches!(how, How::Lost(_)) => self.hit[r] = Some((at, how)),
                _ => {}
            }
        }
    }
    /// Visits the statements until nothing new comes out: a loop can give to a
    /// variable what the lines above already used.
    fn settle(&mut self, b: &'a [TStmt]) {
        loop {
            let before = self.alias.clone();
            self.block(b);
            if self.alias == before {
                return;
            }
        }
    }

    /// Visits an expression, and returns the parameters its arrays may be.
    fn expr(&mut self, e: &'a TExpr) -> Roots {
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
                    self.write(inner, i.span, How::Lost(None));
                }
            }
            TKind::Hash(items) => {
                for (k, v) in items {
                    self.expr(k);
                    let inner = self.expr(v);
                    self.write(inner, v.span, How::Lost(None));
                }
            }
            TKind::ArrayFill(n, v) => {
                self.expr(n);
                let inner = self.expr(v);
                self.write(inner, v.span, How::Lost(None));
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
                    if self.known[*f][i].writes {
                        self.write(roots.clone(), e.span, How::Call(*f));
                    } else if self.known[*f][i].lost {
                        self.write(roots.clone(), e.span, How::Lost(Some(*f)));
                    }
                    if self.known[*f][i].gives || matches!(a.kind, TKind::Block(_)) {
                        r.extend(roots);
                    }
                }
            }
            TKind::Builtin(b, args) => {
                let roots: Vec<Roots> = args.iter().map(|a| self.expr(a)).collect();
                if *b == Builtin::Store {
                    let count = args[2].ty.lanes().map_or(0, |l| l.1);
                    let mine = self.turn.as_ref().is_some_and(|(p, places)| {
                        matches!(args[0].kind, TKind::Var(a) if !p.turns.own.contains(&a))
                            && places.of(&args[1], count).is_some()
                    });
                    if !mine {
                        self.write(roots[0].clone(), args[0].span, How::Store);
                    }
                }
                // A new array can hold arrays that were in another one.
                let inside = matches!(&e.ty, Ty::Array(t) if self.arrays(t));
                if *b == Builtin::HashGet || inside {
                    r = roots.iter().flatten().copied().collect();
                }
                use Builtin::*;
                if matches!(b, Push | PushCopy | Append | Pop | Swap | HashDelete | SetLen) {
                    if let Some(first) = roots.first() {
                        self.write(first.clone(), e.span, How::Other);
                    }
                    for other in roots.iter().skip(1) {
                        self.write(other.clone(), e.span, How::Lost(None));
                    }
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
                    self.write(r.clone(), e.span, How::Lost(None));
                }
                return r;
            }
            TKind::CallBlock(_, args) => {
                for a in args {
                    r.extend(self.expr(a));
                }
                self.write(r.clone(), e.span, How::Lost(None));
            }
            TKind::Int(_) | TKind::Float(_) | TKind::Bool(_) | TKind::Str(_) | TKind::Nothing | TKind::Error => {}
        }
        if self.arrays(&e.ty) { r } else { Roots::new() }
    }

    fn block(&mut self, b: &'a [TStmt]) {
        for s in b {
            match s {
                TStmt::Set { var, value, .. } => {
                    let r = self.expr(value);
                    self.alias[*var].extend(r);
                }
                TStmt::Store { arr, idx, value, .. } => {
                    let r = self.expr(arr);
                    let part = |p: &Parallel| matches!(idx.kind, TKind::Var(i) if p.part == Some(i));
                    let mine = self.turn.as_ref().is_some_and(|(p, places)| {
                        matches!(arr.kind, TKind::Var(a) if !p.turns.own.contains(&a))
                            && (part(p) || places.of(idx, 1).is_some())
                    });
                    let mine = mine && matches!(arr.ty, Ty::Array(_));
                    self.expr(idx);
                    let inner = self.expr(value);
                    if !mine {
                        self.write(r, arr.span, How::Store);
                        self.write(inner, value.span, How::Lost(None));
                    }
                }
                TStmt::Expr(e) => {
                    self.expr(e);
                }
                TStmt::Return(Some(e)) => {
                    let r = self.expr(e);
                    self.back.extend(r);
                }
                TStmt::If { cond, then, els } => {
                    self.expr(cond);
                    self.block(then);
                    self.block(els);
                }
                TStmt::While { cond, body, .. } => {
                    self.expr(cond);
                    self.block(body);
                }
                TStmt::ForRange { from, to, body, .. } => {
                    self.expr(from);
                    self.expr(to);
                    self.block(body);
                }
                TStmt::Parallel(p) => {
                    self.expr(&p.from);
                    self.expr(&p.to);
                    self.block(&p.turns.body);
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
                TStmt::Try(t) => {
                    self.block(&t.body);
                    self.block(t.after());
                }
                TStmt::Return(None) | TStmt::Break | TStmt::Next => {}
            }
        }
    }
}
