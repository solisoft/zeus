//! Parallel loops. The result has to be the one of the same loop on one core, so
//! a turn writes only its own elements of an array, and reads nothing that
//! another turn writes. What the functions it calls may write is for `writes`.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::ops::Range;

use super::Checker;
use crate::ast::*;
use crate::diag::{Diag, Span};
use crate::ir::*;
use crate::places::{Inside, Need, Place, Places, Term};

/// The body of a loop, once checked.
pub struct Turns {
    /// The number of the turn.
    pub var: usize,
    pub body: Vec<TStmt>,
    pub guards: Vec<TStmt>,
    pub own: Range<usize>,
}

/// The end of a loop that has only turns of `0...to`.
pub fn below(from: &TExpr, to: &TExpr, inclusive: bool) -> Option<TExpr> {
    (!inclusive && matches!(from.kind, TKind::Int(0..))).then(|| to.clone())
}

impl Checker<'_> {
    pub fn parallel(
        &mut self,
        by: By,
        name: (&str, Span),
        (from, to, inclusive): (TExpr, TExpr, bool),
        body: &[Stmt],
        span: Span,
        out: &mut Vec<TStmt>,
    ) {
        if let Some((word, at)) = body.iter().find_map(|s| leaves(s, &["break"])) {
            let msg = format!("`{word}` cannot leave a parallel loop: other turns are running");
            self.err(Diag::new("E0206", at, msg).help("use `for` alone, or `next` to end this turn"));
        }
        let totals = self.totals(body);
        let wide = below(&from, &to, inclusive);
        if !totals.is_empty() {
            let turns = |c: &mut Self, first| c.turns(name, body, first, wide.as_ref(), span);
            return self.adding_up(by, totals, (from, to, inclusive), span, turns, out);
        }
        let first = self.vars.len();
        let ends = [0, 1].map(|_| self.new_var("", Ty::Int, Region::NONE, SetBy::Loop));
        let Turns { var, body, guards, own } = self.turns(name, body, first, wide.as_ref(), span);
        let [from_part, to_part] = ends.map(|v| self.read(v, span));
        let body = vec![TStmt::ForRange { var, from: from_part, to: to_part, inclusive: true, body }];
        let turns = Block { params: ends.to_vec(), own, body, ret: Ty::Void };
        out.push(TStmt::Parallel(Box::new(Parallel {
            card: by == By::Card,
            var,
            part: None,
            from,
            to,
            inclusive,
            wide,
            guards,
            turns,
            span,
        })));
    }

    /// Checks the body. The variables from `first` on are those of the loop.
    fn turns(
        &mut self,
        (name, at): (&str, Span),
        body: &[Stmt],
        first: usize,
        wide: Option<&TExpr>,
        span: Span,
    ) -> Turns {
        self.scopes.push(HashMap::new());
        let var = self.bind(name, at, Ty::Int, Region::NONE, SetBy::Loop);
        self.level += 1;
        let outer = self.turn.replace(self.level);
        let body = self.body(body);
        self.turn = outer;
        self.level -= 1;
        self.scopes.pop();
        let own = first..self.vars.len();
        let guards = self.apart(&body, var, &own, wide, span);
        Turns { var, body, guards, own }
    }

    /// Checks what the turns share. Two variables can hold the same array, which
    /// only the running program knows: the answer is what it has to check.
    fn apart<'b>(
        &mut self,
        body: &'b [TStmt],
        turn: usize,
        own: &Range<usize>,
        wide: Option<&'b TExpr>,
        span: Span,
    ) -> Vec<TStmt> {
        let outside = |e: &TExpr| match e.kind {
            TKind::Var(v) if !own.contains(&v) => Some(v),
            _ => None,
        };
        let places = Places::new(turn, own.clone().collect(), wide, body);
        // Whether a turn has one element of an array or a row.
        let mut has: HashMap<usize, Place> = HashMap::new();
        let place = |idx: &'b TExpr, lanes: Option<&Ty>| {
            places.of(idx, lanes.and_then(Ty::lanes).map_or(1, |(_, count)| count))
        };
        let mut needs: HashMap<usize, Vec<Need>> = HashMap::new();
        let mut mine = |arr: &TExpr, idx: &'b TExpr, lanes: Option<&Ty>| {
            let (v, place) = (outside(arr)?, place(idx, lanes)?);
            needs.entry(v).or_default().extend(place.needs.iter().cloned());
            (*has.entry(v).or_insert_with(|| place.clone()) == place).then_some(v)
        };
        // An expression of the turn's own element, or of the length, is no risk.
        let mut safe: HashSet<*const TExpr> = HashSet::new();
        let (mut written, mut read, mut used) = (BTreeMap::new(), BTreeMap::new(), BTreeMap::new());
        let mut errors = Vec::new();
        walk(body, &mut |n| match n {
            Node::Sets(v, at) if !own.contains(&v) => {
                let msg =
                    format!("every turn would change `{}`, and the turns run at the same time", self.vars[v].name);
                let help = match self.vars[v].ty {
                    Ty::Int | Ty::Float | Ty::Float32 => {
                        "a loop adds up with `total += x`, or keeps `best = [best, x].min`. For something else, give \
                         each turn its own element: `parts[i] = …`"
                    }
                    _ => "give each turn its own element, as in `parts[i] = …`, and put them together after the loop",
                };
                errors.push(Diag::new("E0214", at, msg).help(help));
            }
            Node::Store(arr, idx) if matches!(arr.ty, Ty::Array(_)) => {
                if mine(arr, idx, None).is_some() {
                    safe.insert(arr);
                }
                if let (Some(v), Some(_)) = (outside(arr), places.of(idx, 1)) {
                    written.entry(v).or_insert(arr.span);
                }
            }
            Node::Expr(e) => match &e.kind {
                TKind::Index(a, i) if matches!(a.ty, Ty::Array(_)) && mine(a, i, None).is_some() => {
                    safe.insert(&**a);
                }
                TKind::Builtin(Builtin::Load, args) if mine(&args[0], &args[1], Some(&e.ty)).is_some() => {
                    safe.insert(&args[0]);
                }
                TKind::Builtin(Builtin::Store, args) => {
                    let of = Some(&args[2].ty);
                    if mine(&args[0], &args[1], of).is_some() {
                        safe.insert(&args[0]);
                    }
                    if let (Some(v), Some(_)) = (outside(&args[0]), place(&args[1], of)) {
                        written.entry(v).or_insert(args[0].span);
                    }
                }
                TKind::Builtin(Builtin::ArrayLen | Builtin::HashLen, args) => {
                    safe.insert(&args[0]);
                }
                TKind::Var(v) if !own.contains(v) => {
                    if matches!(e.ty, Ty::Fn(..)) {
                        let msg =
                            format!("`{}` is a block, which may change what the other turns use", self.vars[*v].name);
                        errors.push(Diag::new("E0214", e.span, msg).help("write what it does in the loop"));
                    }
                    used.entry(*v).or_insert(e.span);
                    if !safe.contains(&std::ptr::from_ref(e)) {
                        read.entry(*v).or_insert(e.span);
                    }
                }
                _ => {}
            },
            _ => {}
        });
        for (v, at) in written.keys().filter_map(|v| Some((v, read.get(v)?))) {
            let name = &self.vars[*v].name;
            let i = &self.vars[turn].name;
            let idx = has[v].text(i, |e| self.src.slice(e.span).to_string());
            let msg = format!("the turns write `{name}` at the same time, so a turn can only use `{name}[{idx}]`");
            errors.push(Diag::new("E0214", *at, msg).help("read one array and write another"));
        }
        let failed = !errors.is_empty();
        self.diags.extend(errors);
        let mut guards = Vec::new();
        if failed {
            return guards;
        }
        let (mut some, mut rows) = (Vec::new(), Vec::new());
        for need in written.keys().flat_map(|v| needs.remove(v).unwrap_or_default()) {
            match need {
                Need::Some(e) => some.push(e),
                Need::Inside(row) => rows.push(row),
            }
        }
        some.sort_by_key(|e| (e.span.start, e.span.end));
        some.dedup_by_key(|e| self.src.slice(e.span));
        for e in some {
            let zero = self.plain(TKind::Int(0), Ty::Int, span);
            let is_zero = TKind::Bin(BinOp::Eq, Box::new(e.clone()), Box::new(zero));
            let msg = format!("`{}` is 0: two turns would write the same element", self.src.slice(e.span));
            guards.push(self.stop_if(is_zero, &msg, span));
        }
        rows.sort_by_key(|row| (row.at.start, row.at.end));
        rows.dedup_by_key(|row| self.src.slice(row.at));
        for row in rows {
            guards.push(self.stop_outside(&row, span));
        }
        for (&w, &at) in &written {
            let Ty::Array(t) = self.vars[w].ty.clone() else { continue };
            if self.may_hold(&t, &self.vars[w].ty, &mut Vec::new()) {
                let msg =
                    format!("an element of `{0}` can hold `{0}` itself, so a turn cannot write one", self.vars[w].name);
                self.err(
                    Diag::new("E0214", at, msg).help("write numbers to another array, and use them after the loop"),
                );
                continue;
            }
            for (&r, &at) in used.iter().filter(|(r, _)| **r != w) {
                let same = self.vars[r].ty == self.vars[w].ty;
                let alike = has.get(&r).is_none_or(|place| *place == has[&w]);
                if same && !read.contains_key(&r) && alike
                    || !self.may_hold(&self.vars[r].ty, &self.vars[w].ty, &mut Vec::new())
                {
                    continue;
                }
                let (a, b) = (&self.vars[w].name, &self.vars[r].name);
                let what =
                    if same { format!("`{a}` and `{b}` are the same array") } else { format!("`{b}` holds `{a}`") };
                let msg = format!("{what}: a turn would read what another one writes");
                let (r, w) = (self.read(r, span), self.read(w, span));
                if !self.search(r, &w, &msg, &mut Vec::new(), &mut guards) {
                    let msg = format!("{what}, perhaps at any depth, and a parallel loop cannot check it");
                    self.err(Diag::new("E0214", at, msg.replacen("holds", "may hold", 1)));
                }
            }
        }
        guards
    }

    /// Can a value of type `t` give an array of type `inner`?
    fn may_hold(&self, t: &Ty, inner: &Ty, seen: &mut Vec<usize>) -> bool {
        t == inner
            || match t {
                Ty::Array(t) | Ty::Hash(_, t) | Ty::Opt(t) => self.may_hold(t, inner, seen),
                Ty::Struct(i) if !seen.contains(i) => {
                    seen.push(*i);
                    self.structs[*i].fields.iter().any(|(_, t)| self.may_hold(t, inner, seen))
                }
                _ => false,
            }
    }

    /// Stops the program when what a turn uses is not all in its row.
    fn stop_outside(&self, row: &Inside, span: Span) -> TStmt {
        let int = |kind| self.plain(kind, Ty::Int, span);
        let number = |n: i64| int(TKind::Int(n));
        let bin = |op, a: TExpr, b: TExpr| TKind::Bin(op, Box::new(a), Box::new(b));
        let product = |t: &Term| {
            t.by.iter().fold(number(t.times), |all, e| match all.kind {
                TKind::Int(1) => (*e).clone(),
                _ => int(bin(BinOp::Mul, all, (*e).clone())),
            })
        };
        let add = |a: TExpr, b: TExpr| match a.kind {
            TKind::Int(0) => b,
            _ => int(bin(BinOp::Add, a, b)),
        };
        let from = row.from.iter().fold(number(0), |all, t| add(all, product(t)));
        let mut last = from.clone();
        for (part, count) in &row.counters {
            let turns = int(bin(BinOp::Sub, (*count).clone(), number(1)));
            last = add(last, int(bin(BinOp::Mul, product(part), turns)));
        }
        last = add(last, number(row.last));
        let size = product(&row.size);
        let bool = |kind| Box::new(self.plain(kind, Ty::Bool, span));
        let mut outside = TKind::Or(bool(bin(BinOp::Lt, from, number(0))), bool(bin(BinOp::Ge, last, size)));
        // A loop without turns uses nothing.
        for (_, count) in &row.counters {
            let some = bin(BinOp::Gt, (*count).clone(), number(0));
            outside = TKind::And(bool(some), bool(outside));
        }
        let text = |e: &TExpr| self.src.slice(e.span).to_string();
        let msg = format!(
            "`{}` goes out of the `{}` elements that each turn has: two turns would write the same element",
            self.src.slice(row.at),
            row.size.text(text)
        );
        self.stop_if(outside, &msg, span)
    }

    fn stop_if(&self, cond: TKind, msg: &str, span: Span) -> TStmt {
        let text = self.plain(TKind::Str(msg.to_string()), Ty::Str, span);
        let stop = self.plain(TKind::Builtin(Builtin::Panic, vec![text]), Ty::Void, span);
        let cond = self.plain(cond, Ty::Bool, span);
        TStmt::If { cond, then: vec![TStmt::Expr(stop)], els: Vec::new() }
    }

    /// Writes what stops the program if `e` is `w`, or holds it. `false` when a
    /// struct holds others like itself, and there is no end to the search.
    fn search(&mut self, e: TExpr, w: &TExpr, msg: &str, path: &mut Vec<usize>, out: &mut Vec<TStmt>) -> bool {
        let span = w.span;
        if e.ty == w.ty {
            let same = TKind::Builtin(Builtin::SameArray, vec![e, w.clone()]);
            let stop = self.stop_if(same, msg, span);
            out.push(stop);
            return true;
        }
        if !self.may_hold(&e.ty, &w.ty, &mut Vec::new()) {
            return true;
        }
        let mut body = Vec::new();
        match e.ty.clone() {
            Ty::Array(t) => {
                let var = self.new_var("", *t, e.reg, SetBy::Loop);
                let ok = self.search(self.read(var, span), w, msg, path, &mut body);
                out.push(TStmt::ForEach { var, index: None, arr: e, body });
                ok
            }
            Ty::Hash(k, t) => {
                let (key, value) = (self.new_var("", *k, e.reg, SetBy::Loop), self.new_var("", *t, e.reg, SetBy::Loop));
                let ok = self.search(self.read(value, span), w, msg, path, &mut body);
                out.push(TStmt::ForHash { key, value: Some(value), hash: e, body });
                ok
            }
            Ty::Opt(_) => {
                let cond = self.plain(TKind::Field(Box::new(e.clone()), 0), Ty::Bool, span);
                let ok = self.search(self.inner(e), w, msg, path, &mut body);
                out.push(TStmt::If { cond, then: body, els: Vec::new() });
                ok
            }
            Ty::Struct(i) if !path.contains(&i) => {
                path.push(i);
                let fields = self.structs[i].fields.clone();
                let ok = fields.into_iter().enumerate().all(|(n, (_, t))| {
                    let field = self.mk(TKind::Field(Box::new(e.clone()), n), t, e.reg, span);
                    self.search(field, w, msg, path, out)
                });
                path.pop();
                ok
            }
            _ => false,
        }
    }
}

/// The first statement in `s` that would leave the function, or the loop around
/// with one of these `words`.
pub fn leaves(s: &Stmt, words: &[&str]) -> Option<(&'static str, Span)> {
    let inside = matches!(s.kind, StmtKind::While { .. } | StmtKind::ForRange { .. } | StmtKind::ForEach { .. });
    match &s.kind {
        StmtKind::Return(_) => Some(("return", s.span)),
        StmtKind::Break if words.contains(&"break") => Some(("break", s.span)),
        StmtKind::Next if words.contains(&"next") => Some(("next", s.span)),
        StmtKind::Each { .. } => None,
        _ => s
            .choices()
            .into_iter()
            .find_map(|s| leaves(s, words))
            .or_else(|| s.bodies().into_iter().flatten().find_map(|s| leaves(s, if inside { &[] } else { words }))),
    }
}
