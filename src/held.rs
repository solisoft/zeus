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
    /// What is in the arrays of these loops. The card has no other array, so
    /// nobody asks about one of another kind.
    kinds: Vec<Ty>,
    /// Some block with a loop for the card is given to a function.
    lent: bool,
}

/// What is in the arrays that the loops for the card use, and the functions that
/// they call.
fn kinds(m: &Module) -> Vec<Ty> {
    let (mut all, mut seen, mut left) = (Vec::new(), BTreeSet::new(), Vec::new());
    for f in m.fns.iter().filter(|f| !f.generic) {
        walk(&f.body, &mut |n| {
            if let Node::Parallel(p) = n
                && p.card
            {
                left.push(&p.turns.body[..]);
            }
        });
    }
    while let Some(lines) = left.pop() {
        walk(lines, &mut |n| {
            let Node::Expr(e) = n else { return };
            if let Ty::Array(t) = &e.ty
                && !all.contains(&**t)
            {
                all.push((**t).clone());
            }
            if let TKind::Call(g, _) = e.kind
                && seen.insert(g)
            {
                left.push(&m.fns[g].body);
            }
        });
    }
    all.retain(|t| !matches!(t, Ty::Array(_) | Ty::Hash(..) | Ty::Struct(_) | Ty::Opt(_)));
    all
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

/// What some code touches.
#[derive(Debug, Clone)]
pub enum Touch {
    These(These),
    /// Any array, that it only reads, and these.
    Reads(These),
    /// It may write any array.
    Any,
}

/// The arrays of these variables, and those that are in these fields of a variable,
/// and whether it writes them.
#[derive(Debug, Clone, Default)]
pub struct These {
    pub vars: BTreeMap<usize, bool>,
    pub fields: Vec<(TExpr, bool)>,
    /// The arrays that functions with a loop for the card give, and whether it
    /// writes them. The code asks for each when it is there.
    pub given: Option<bool>,
}

impl Touch {
    pub fn nothing(&self) -> bool {
        matches!(self, Touch::These(all) if all.vars.is_empty() && all.fields.is_empty() && all.given.is_none())
    }
}

/// The variable of `x.a.b`, and the fields. What an optional value has is not
/// a field: there may be nothing in it.
fn path(e: &TExpr) -> Option<(usize, Vec<usize>)> {
    match &e.kind {
        TKind::Var(v) => Some((*v, Vec::new())),
        TKind::Field(x, i) if matches!(x.ty, Ty::Struct(_)) => {
            let (v, mut all) = path(x)?;
            all.push(*i);
            Some((v, all))
        }
        _ => None,
    }
}

impl<'a> Held<'a> {
    pub fn new(m: &'a Module) -> Held<'a> {
        let mut h = Held {
            m,
            known: writes::known(m),
            comes: vec![false; m.fns.len()],
            sets: Vec::new(),
            kinds: kinds(m),
            lent: false,
        };
        loop {
            // What the library keeps may be there from the call before.
            let comes = |f: &Func| !f.keeps.is_empty() || !f.generic && h.inside(&f.body);
            let now: Vec<bool> = m.fns.iter().map(comes).collect();
            if now == h.comes {
                break;
            }
            h.comes = now;
        }
        h.known.forget(&h.comes);
        let one = |(f, comes): (&Func, &bool)| {
            let mut all = if *comes { sets(&f.body) } else { BTreeMap::new() };
            // Who calls sets the parameters.
            (0..f.params.len()).for_each(|p| *all.entry(p).or_default() += 1);
            // So did an earlier call.
            f.keeps.iter().for_each(|(v, _)| *all.entry(*v).or_default() += 1);
            all
        };
        h.sets = m.fns.iter().zip(&h.comes).map(one).collect();
        for f in m.fns.iter().filter(|f| !f.generic) {
            walk(&f.body, &mut |n| {
                if let Node::Expr(TExpr { kind: TKind::Block(b), .. }) = n {
                    h.lent |= h.inside(&b.body);
                }
            });
        }
        h
    }

    /// Are all the loops for the card in the blocks that these lines give?
    pub fn in_blocks(&self, lines: &[TStmt]) -> bool {
        let loops = |lines: &[TStmt]| {
            let mut all = BTreeSet::new();
            walk(lines, &mut |n| match n {
                Node::Parallel(p) if p.card => drop(all.insert(&raw const *p as usize)),
                Node::Expr(e) => {
                    if let TKind::Call(g, _) = e.kind
                        && self.comes[g]
                    {
                        all.insert(&raw const *e as usize);
                    }
                }
                _ => {}
            });
            all
        };
        let mut inside = BTreeSet::new();
        walk(lines, &mut |n| {
            if let Node::Expr(TExpr { kind: TKind::Block(b), .. }) = n {
                inside.extend(loops(&b.body));
            }
        });
        loops(lines) == inside
    }

    /// The function that these lines call with their blocks, and its other
    /// arguments, when nothing else can touch an array after a block has run.
    pub fn only_call(&self, lines: &[TStmt]) -> Option<(usize, Vec<TStmt>)> {
        let [TStmt::Expr(e) | TStmt::Set { value: e, .. } | TStmt::Return(Some(e))] = lines else { return None };
        let TKind::Call(g, args) = &e.kind else { return None };
        let others = args.iter().filter(|a| !matches!(a.kind, TKind::Block(_)));
        let others: Vec<TStmt> = others.map(|a| TStmt::Expr(a.clone())).collect();
        (!self.inside(&others)).then_some((*g, others))
    }
    /// Does this function touch no array of the card? They can stay there.
    pub fn is_blind(&self, id: usize) -> bool {
        self.blind(id, &mut BTreeSet::new())
    }
    fn blind(&self, id: usize, seen: &mut BTreeSet<usize>) -> bool {
        let mut blind = !self.comes[id];
        if !seen.insert(id) {
            return true; // the one that asks looks at the rest of it
        }
        walk(&self.m.fns[id].body, &mut |n| {
            blind &= match n {
                Node::Parallel(_) => false,
                Node::Expr(TExpr { kind: TKind::Call(g, _), ty, .. }) => {
                    !self.holds(ty, &mut Vec::new()) && self.blind(*g, seen)
                }
                Node::Expr(e) => !self.holds(&e.ty, &mut Vec::new()),
                _ => true,
            }
        });
        blind
    }

    /// Does the function `id` have to ask for its arrays after it has run a block
    /// of its caller?
    pub fn asks_after(&self, id: usize) -> bool {
        self.lent && !self.is_blind(id)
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
        let here = sets(lines);
        // The new values of the variables that the lines set, and those that
        // come from inside something else.
        let mut values: BTreeMap<usize, Vec<&TExpr>> = BTreeMap::new();
        let mut taken: BTreeSet<usize> = BTreeSet::new();
        let (mut used, mut given): (Vec<&TExpr>, Vec<&TExpr>) = (Vec::new(), Vec::new());
        // A block that this is given can do anything.
        let mut writes = false;
        // The arrays that come from a loop for the card, and those of them that
        // are only read.
        let (mut come, mut quiet) = (0, 0);
        let comes = |e: &TExpr| matches!(e.kind, TKind::Call(g, _) if self.comes[g]);
        let loud = self.loud(lines);
        walk(lines, &mut |n| match n {
            Node::Value(v, e) => values.entry(v).or_default().push(e),
            Node::Store(arr, _) => used.push(arr),
            Node::Each(var, arr) => {
                taken.insert(var);
                used.push(arr);
            }
            Node::Expr(e) => match &e.kind {
                TKind::Index(arr, _) => {
                    quiet += comes(arr) as usize;
                    used.push(arr);
                }
                TKind::Block(b) => taken.extend(&b.params),
                TKind::CallBlock(..) => writes = true,
                TKind::Builtin(Builtin::ArrayLen | Builtin::SameArray, _) => {}
                TKind::Call(g, _) if self.comes[*g] => {}
                TKind::Builtin(_, args) | TKind::Call(_, args) => {
                    if let TKind::Call(g, _) = e.kind {
                        let reads = |(i, a): &(usize, &TExpr)| comes(a) && self.known.only_reads(g, *i);
                        quiet += args.iter().enumerate().filter(reads).count();
                    }
                    // A function can look in the arrays that are in what it gets.
                    used.extend(args);
                    given.extend(args);
                }
                _ => {}
            },
            _ => {}
        });
        if writes {
            return Touch::Any;
        }
        let (mut all, mut fields, mut any) = (BTreeSet::new(), Vec::new(), false);
        // A field of a variable that the lines set may be another one then.
        let still = |e: &TExpr| path(e).is_some_and(|(v, _)| !here.contains_key(&v) && !taken.contains(&v));
        for e in given {
            any |= !self.inside_of(e, still(e), &mut fields);
        }
        while let Some(e) = used.pop() {
            if !matches!(&e.ty, Ty::Array(t) if self.kinds.contains(t)) {
                continue;
            }
            match &e.kind {
                TKind::Var(v) if taken.contains(v) => any = true,
                TKind::Var(v) => {
                    if all.insert(*v) {
                        used.extend(values.get(v).into_iter().flatten());
                    }
                }
                TKind::Field(..) if still(e) => fields.push(e.clone()),
                TKind::Array(_) | TKind::ArrayFill(..) | TKind::ArrayRoom(_) => {}
                // It is new, or one of those that they are given.
                TKind::Call(g, _) if !self.comes[*g] => {}
                TKind::Call(..) => come += 1,
                TKind::Builtin(..) => {}
                TKind::Do(_, value) => used.push(value),
                _ => any = true,
            }
        }
        let given = (come > 0).then_some(come > quiet);
        let written = match all.is_empty() && fields.is_empty() && !any {
            true => BTreeSet::new(),
            false => writes::changed(self.m, &self.known, f, lines),
        };
        let mut seen = BTreeSet::new();
        fields.retain(|e| seen.insert(path(e)));
        any |= fields.len() > 16;
        // One that is in something else could be any of them, unless each array that
        // the lines look at there is known.
        if written.iter().any(|v| taken.contains(v) || any && self.deep(&f.vars[*v].ty)) {
            return Touch::Any;
        }
        // What a variable had when a loop ran may not be what it has after it.
        if self.inside(lines) {
            let within = match lines {
                [TStmt::Set { value, .. }] => sets(&[TStmt::Expr(value.clone())]),
                _ => here.clone(),
            };
            if all.iter().any(|v| within.contains_key(v)) {
                return Touch::Any;
            }
        }
        // One that only these lines set has no array yet, or one that is gone.
        all.retain(|v| here.get(v).is_none_or(|n| *n < self.sets[id].get(v).copied().unwrap_or(0)));
        let vars = all.into_iter().map(|v| (v, written.contains(&v))).collect();
        if any {
            return Touch::Reads(These { vars, fields: Vec::new(), given });
        }
        let near = |a: &[usize], b: &[usize]| a.iter().zip(b).all(|(a, b)| a == b);
        let writes = |e: &TExpr| {
            path(e).is_none_or(|(v, all)| written.contains(&v) && loud.iter().any(|(w, p)| *w == v && near(p, &all)))
        };
        let fields = fields.into_iter().map(|e| (writes(&e), e)).map(|(writes, e)| (e, writes)).collect();
        Touch::These(These { vars, fields, given })
    }

    /// The variables and the fields that these lines do more with than read: when one
    /// field of a variable is written, the others may not be.
    fn loud(&self, lines: &[TStmt]) -> Vec<(usize, Vec<usize>)> {
        let mut uses: BTreeMap<(usize, Vec<usize>), usize> = BTreeMap::new();
        let mut reads: BTreeMap<(usize, Vec<usize>), usize> = BTreeMap::new();
        let count = |all: &mut BTreeMap<_, usize>, e: &TExpr| {
            if let Some(p) = path(e).filter(|_| self.holds(&e.ty, &mut Vec::new())) {
                *all.entry(p).or_default() += 1;
            }
        };
        walk(lines, &mut |n| match n {
            Node::Each(_, arr) => {
                if self.has(&arr.ty) {
                    count(&mut reads, arr);
                }
            }
            Node::Expr(e) => {
                count(&mut uses, e);
                match &e.kind {
                    TKind::Field(x, _) if path(e).is_some() => count(&mut reads, x),
                    TKind::Index(arr, _) if self.has(&arr.ty) => count(&mut reads, arr),
                    TKind::Builtin(Builtin::ArrayLen | Builtin::SameArray, args) => {
                        args.iter().for_each(|a| count(&mut reads, a));
                    }
                    TKind::Call(g, args) => {
                        let only = args.iter().enumerate().filter(|(i, _)| self.known.only_reads(*g, *i));
                        only.for_each(|(_, a)| count(&mut reads, a));
                    }
                    _ => {}
                }
            }
            _ => {}
        });
        uses.into_iter().filter(|(p, n)| reads.get(p).is_none_or(|r| r < n)).map(|(p, _)| p).collect()
    }

    /// Finds the arrays that are in the fields of a value, when it is `known`: a
    /// variable, or a field of one. No when there may be others.
    fn inside_of(&self, e: &TExpr, known: bool, out: &mut Vec<TExpr>) -> bool {
        match &e.ty {
            Ty::Array(t) if self.kinds.contains(t) => {
                if matches!(e.kind, TKind::Field(..)) && known {
                    out.push(e.clone());
                }
                true // `used` has the others
            }
            t if !self.deep(t) => true,
            Ty::Struct(i) if known => self.m.structs[*i].fields.iter().enumerate().all(|(n, (_, t))| {
                let field = TExpr { kind: TKind::Field(Box::new(e.clone()), n), ty: t.clone(), ..e.clone() };
                self.inside_of(&field, known, out)
            }),
            _ => false,
        }
    }

    /// Can the card have this array?
    pub fn has(&self, t: &Ty) -> bool {
        matches!(t, Ty::Array(t) if self.kinds.contains(t))
    }

    /// Can the card have an array that is inside a value of this type?
    pub fn deep(&self, t: &Ty) -> bool {
        match t {
            Ty::Array(t) => self.holds(t, &mut Vec::new()),
            _ => self.holds(t, &mut Vec::new()),
        }
    }
    fn holds(&self, t: &Ty, seen: &mut Vec<usize>) -> bool {
        match t {
            Ty::Array(t) => self.kinds.contains(t) || self.holds(t, seen),
            Ty::Hash(k, v) => self.holds(k, seen) || self.holds(v, seen),
            Ty::Opt(t) => self.holds(t, seen),
            // A struct can have an array of its own kind.
            Ty::Struct(i) if !seen.contains(i) => {
                seen.push(*i);
                self.m.structs[*i].fields.iter().any(|(_, t)| self.holds(t, seen))
            }
            _ => false,
        }
    }
}
