//! Blocks. The one of `map` or `filter` is copied in the loop that the method
//! stands for. The one of a function of the program stays a block, which the
//! function calls.

use std::collections::{BTreeSet, HashMap};

use super::{Checker, always, end_with, returns};
use crate::ast::*;
use crate::diag::{Diag, Span};
use crate::ir::*;

/// The methods of an array that take a block and give a value.
pub const METHODS: &[&str] = &["map", "filter", "select", "reduce", "sort_by", "any?", "all?", "find"];

pub const STRAY: &str = "nothing takes a block here";

/// Where the value of a block goes. It must live as long as `level`.
#[derive(Clone)]
pub enum Give {
    /// A variable, made for the first value when there are several.
    Var { var: Option<usize>, want: Option<Ty>, level: usize },
    /// The function that called the block. `reg` covers all that it was given.
    /// Nobody knows the type `ret` before the first value when a generic
    /// function leaves it to its block.
    Caller { ret: Option<Ty>, level: usize, reg: Region },
    /// The value of an `if` or of a `match`, which nothing changes after.
    Choice { var: Option<usize>, want: Option<Ty> },
    /// Nothing wants it.
    Nobody,
}

type Lines<'e> = (Vec<(String, Span)>, std::borrow::Cow<'e, [Stmt]>);

impl Checker<'_> {
    pub fn param_ty(&mut self, t: &TypeExpr) -> Ty {
        let TypeExpr::Fn(params, ret, span) = t else { return self.ty(t) };
        self.known_type("Fn", Span::new(span.start, span.start + 2));
        let params = params.iter().map(|t| self.ty(t)).collect();
        let ret = match &**ret {
            TypeExpr::Name(n, span) if n == "Void" => {
                self.known_type(n, *span);
                Ty::Void
            }
            t => self.ty(t),
        };
        Ty::Fn(params, Box::new(ret))
    }

    pub fn has_order(&self, t: &Ty) -> bool {
        t.is_number() || matches!(t, Ty::Bool | Ty::Str | Ty::Error)
    }

    pub fn no_return(&mut self, body: &[Stmt]) {
        if let Some(span) = body.iter().find_map(find_return) {
            let msg = "`return` in a block leaves only the block in Soli, so Zeus refuses it";
            self.err(Diag::new("E0206", span, msg).help("use a `for` loop to leave the function from inside"));
        }
    }

    /// The variables and the lines of a block with `n` variables. The name of a
    /// function, or of a parameter that holds a block, stands for a call to it.
    fn lines<'e>(&mut self, what: &str, e: &'e Expr, n: usize) -> Option<Lines<'e>> {
        let s = if n == 1 { "" } else { "s" };
        match &e.kind {
            ExprKind::Block(params, body) => {
                if params.len() != n {
                    let msg = format!("the block of `{what}` takes {n} variable{s}, and this one has {}", params.len());
                    self.err(Diag::new("E0203", e.span, msg));
                    return None;
                }
                self.no_return(body);
                Some((params.clone(), body.into()))
            }
            ExprKind::Name(name) if self.callable(name, e.span) => {
                // No name in a program has a space.
                let params: Vec<_> = (0..n).map(|i| (format!("{i} "), e.span)).collect();
                let args = params.iter().map(|(n, s)| Expr { kind: ExprKind::Name(n.clone()), span: *s }).collect();
                let call = ExprKind::Call { name: name.clone(), name_span: e.span, args };
                let stmt = Stmt { kind: StmtKind::Expr(Expr { kind: call, span: e.span }), span: e.span };
                Some((params, vec![stmt].into()))
            }
            ExprKind::Name(name) if self.lookup(name).is_none() && !super::BUILTINS.contains(&name.as_str()) => {
                self.no_function(name, e.span);
                None
            }
            _ => {
                let msg = format!("`{what}` takes a block with {n} variable{s}");
                let vars = ["", "x", "a, b", "a, b, c"].get(n).unwrap_or(&"…");
                self.err(Diag::new("E0203", e.span, msg).help(format!("write it as `{{ |{vars}| … }}`")));
                None
            }
        }
    }

    /// Forgets that a block has no place in a call, if the call has an error
    /// that says it better.
    pub fn block_too(&mut self, before: usize) {
        if self.diags.len() > before + 1
            && let Some(i) = self.diags[before..].iter().position(|d| d.message == STRAY)
        {
            self.diags.remove(before + i);
        }
    }

    fn callable(&self, name: &str, from: Span) -> bool {
        match self.lookup(name) {
            Some(v) => matches!(self.vars[v].ty, Ty::Fn(..)),
            None => self.sigs.iter().any(|s| s.name == name && self.sees(from, s.name_span, s.private)),
        }
    }

    // ---- blocks copied in place ---------------------------------------------

    /// Names a value, so that it is computed once.
    pub fn hold(&mut self, e: TExpr, out: &mut Vec<TStmt>) -> TExpr {
        let v = self.new_var("", e.ty.clone(), e.reg, SetBy::Loop);
        let span = e.span;
        out.push(TStmt::Set { var: v, path: Vec::new(), value: e });
        self.read(v, span)
    }

    /// `each` goes through the items that are there when it starts, unlike
    /// `for`, which also meets the ones that its body adds.
    pub fn only_first_items(&mut self, each: TStmt, out: &mut Vec<TStmt>) {
        let TStmt::ForEach { var, index, arr, mut body } = each else { return out.push(each) };
        if !resizes(&body) {
            return out.push(TStmt::ForEach { var, index, arr, body });
        }
        let span = arr.span;
        let arr = self.hold(arr, out);
        let len = self.length(arr.clone(), span);
        let len = self.hold(len, out);
        let index = index.unwrap_or_else(|| self.new_var("", Ty::Int, Region::NONE, SetBy::Loop));
        self.stop_after(index, len, &mut body, span);
        out.push(TStmt::ForEach { var, index: Some(index), arr, body });
    }

    fn stop_after(&mut self, index: usize, len: TExpr, body: &mut Vec<TStmt>, span: Span) {
        let past = TKind::Bin(BinOp::Ge, Box::new(self.read(index, span)), Box::new(len));
        let cond = self.plain(past, Ty::Bool, span);
        body.insert(0, TStmt::If { cond, then: vec![TStmt::Break], els: Vec::new() });
    }

    /// The statement that gives the value of a block.
    pub fn give(&mut self, e: &Expr, out: &mut Vec<TStmt>) {
        let Some(mut to) = self.give.take() else { return };
        let level = match &to {
            Give::Var { level, .. } | Give::Caller { level, .. } => *level,
            Give::Choice { .. } | Give::Nobody => self.level,
        };
        let want = match &to {
            Give::Var { var: Some(v), .. } | Give::Choice { var: Some(v), .. } => Some(self.vars[*v].ty.clone()),
            Give::Var { want, .. } | Give::Choice { want, .. } => want.clone(),
            Give::Caller { ret, .. } => ret.clone(),
            Give::Nobody => {
                let value = self.expr(e, None);
                out.push(TStmt::Expr(value));
                self.give = Some(to);
                return;
            }
        };
        // A block inside this expression has its own.
        let value = match &want {
            Some(t) => self.typed(e, t),
            None => self.value(e, None),
        };
        if value.reg.hi > level {
            let msg = "this value is freed when its `arena` ends, before the block gives it";
            self.err(Diag::new("E0301", e.span, msg).help("build what the block gives outside the `arena`"));
        }
        let choice = matches!(to, Give::Choice { .. });
        out.push(match &mut to {
            Give::Var { var, .. } | Give::Choice { var, .. } => {
                let reg = if choice { value.reg } else { Region { lo: value.reg.lo, hi: level } };
                let v = *var.get_or_insert_with(|| self.new_var("", value.ty.clone(), reg, SetBy::Program));
                self.vars[v].reg = self.vars[v].reg.join(reg);
                TStmt::Set { var: v, path: Vec::new(), value }
            }
            Give::Caller { ret, reg, .. } => {
                ret.get_or_insert_with(|| value.ty.clone());
                *reg = reg.join(value.reg);
                TStmt::Return(Some(value))
            }
            Give::Nobody => TStmt::Expr(value),
        });
        self.give = Some(to);
    }

    /// The body of a block, and what it gives each time.
    fn inline(&mut self, body: &[Stmt], want: Option<Ty>, span: Span) -> Option<(Vec<TStmt>, TExpr)> {
        let mut body = body.to_vec();
        end_with(&mut body, &StmtKind::Give);
        let to = Give::Var { var: None, want, level: self.level };
        let (outer, loops) = (self.give.replace(to), std::mem::take(&mut self.loops));
        let before = self.diags.len();
        self.forget(&body);
        let out = self.knowing(BTreeSet::new(), |c| c.block(&body));
        self.loops = loops;
        let gave = std::mem::replace(&mut self.give, outer);
        let Some(Give::Var { var, .. }) = gave else { return None };
        let whole = var.is_some_and(|v| always(&out, &|s| matches!(s, TStmt::Set { var, .. } if *var == v)));
        if let (true, Some(v)) = (whole, var) {
            return Some((out, self.read(v, span)));
        }
        if self.diags.len() == before {
            self.no_value(span);
        }
        None
    }

    fn no_value(&mut self, span: Span) {
        self.err(
            Diag::new("E0205", span, "this block can end without a value")
                .help("every path must end with one: an `if` needs an `else`, or put the value after it"),
        );
    }

    /// `xs.map { |x| … }` and the others: the loop they stand for.
    pub fn array_block(
        &mut self,
        r: TExpr,
        elem: Ty,
        (name, name_span): (&str, Span),
        args: &[Arg],
        hint: Option<&Ty>,
        span: Span,
    ) -> TExpr {
        let folds = name == "reduce";
        if args.len() != 1 + folds as usize || folds && matches!(args[1].value.kind, ExprKind::Block(..)) {
            let shape = match name {
                "reduce" => "xs.reduce(fn(sum, x) sum + x, 0)".to_string(),
                _ => format!("xs.{name} {{ |x| … }}"),
            };
            let what = if folds { "a block and the value to start from" } else { "a block" };
            let msg = format!("`{name}` takes {what}");
            self.err(Diag::new("E0203", name_span, msg).help(format!("write it as `{shape}`")));
            return self.bad(span);
        }
        let Some((params, body)) = self.lines(name, &args[0].value, 1 + folds as usize) else {
            return self.bad(span);
        };
        let mut out = Vec::new();
        let src = self.hold(r, &mut out);
        let len = self.length(src.clone(), src.span);
        let len = self.hold(len, &mut out);
        self.scopes.push(HashMap::new());
        let index = self.new_var("", Ty::Int, Region::NONE, SetBy::Loop);
        // What `reduce` has so far.
        let sum = folds.then(|| {
            let start = self.value(&args[1].value, hint);
            let start = match (&start.kind, &elem) {
                (TKind::Int(_), Ty::Float | Ty::Float32) => self.coerce(start, &elem),
                _ => start,
            };
            let reg = Region { lo: start.reg.lo, hi: self.level };
            let var = self.bind(&params[0].0, params[0].1, start.ty.clone(), reg, SetBy::Program);
            out.push(TStmt::Set { var, path: Vec::new(), value: start });
            var
        });
        let (own, at) = &params[folds as usize];
        let var = self.bind(own, *at, elem.clone(), src.reg, SetBy::Loop);
        let want = match (name, hint) {
            ("map", Some(Ty::Array(t))) => Some((**t).clone()),
            ("map" | "sort_by", _) => None,
            ("reduce", _) => sum.map(|v| self.vars[v].ty.clone()),
            _ => Some(Ty::Bool),
        };
        let inline = self.inline(&body, want, args[0].value.span);
        self.scopes.pop();
        let Some((mut run, gave)) = inline else { return self.bad(span) };
        if gave.ty == Ty::Error {
            return self.bad(span);
        }

        // The array can change size under the loop only if the block calls
        // something. It then stops at the items that were there.
        let count = self.read(index, span);
        let resized = resizes(&run);
        if resized {
            self.stop_after(index, len.clone(), &mut run, span);
        }
        let item = self.read(var, src.span);
        let array = |t: &Ty| Ty::Array(Box::new(t.clone()));
        let set = |var, value| TStmt::Set { var, path: Vec::new(), value };
        let result = match name {
            "map" | "sort_by" => {
                self.effects.allocates = true;
                if name == "sort_by" && !self.has_order(&gave.ty) {
                    let msg =
                        format!("`sort_by` compares what its block gives, and {} has no order", self.name(&gave.ty));
                    self.err(Diag::new("E0202", args[0].value.span, msg).help("give a number or a String"));
                    return self.bad(span);
                }
                let reg = self.fresh().join(gave.reg);
                let made = self.mk(TKind::ArrayRoom(Box::new(len)), array(&gave.ty), reg, span);
                let made = self.hold(made, &mut out);
                let (arr, idx) = (made.clone(), count.clone());
                run.push(TStmt::Store { arr, idx, path: Vec::new(), value: gave, known: true });
                out.push(TStmt::ForEach { var, index: Some(index), arr: src.clone(), body: run });
                if resized {
                    let cut = TKind::Builtin(Builtin::SetLen, vec![made.clone(), count]);
                    out.push(TStmt::Expr(self.plain(cut, Ty::Void, span)));
                }
                if name == "map" {
                    made
                } else {
                    let (ty, reg) = (src.ty.clone(), self.fresh().join(src.reg));
                    self.mk(TKind::Builtin(Builtin::SortBy, vec![src, made]), ty, reg, span)
                }
            }
            "filter" | "select" => {
                self.effects.allocates = true;
                let reg = self.fresh().join(item.reg);
                let made = self.mk(TKind::Array(Vec::new()), array(&elem), reg, span);
                let made = self.hold(made, &mut out);
                let push = TKind::Builtin(Builtin::Push, vec![made.clone(), item]);
                let then = vec![TStmt::Expr(self.plain(push, Ty::Void, span))];
                run.push(TStmt::If { cond: gave, then, els: Vec::new() });
                out.push(TStmt::ForEach { var, index: Some(index), arr: src, body: run });
                made
            }
            "reduce" => {
                let sum = sum.unwrap_or(0);
                self.fits_var(sum, &gave);
                run.push(set(sum, gave));
                out.push(TStmt::ForEach { var, index: Some(index), arr: src, body: run });
                self.read(sum, span)
            }
            "count" => {
                let start = self.plain(TKind::Int(0), Ty::Int, span);
                let total = self.new_var("", Ty::Int, Region::NONE, SetBy::Program);
                out.push(set(total, start));
                let (n, one) = (self.read(total, span), self.plain(TKind::Int(1), Ty::Int, span));
                let more = self.plain(TKind::Bin(BinOp::Add, Box::new(n), Box::new(one)), Ty::Int, span);
                run.push(TStmt::If { cond: gave, then: vec![set(total, more)], els: Vec::new() });
                out.push(TStmt::ForEach { var, index: Some(index), arr: src, body: run });
                self.read(total, span)
            }
            "find" => {
                let nothing = self.nil(&elem, span);
                let (each, var) = (var, self.new_var("", nothing.ty.clone(), item.reg, SetBy::Loop));
                out.push(set(var, nothing));
                let item = self.some(item);
                run.push(TStmt::If { cond: gave, then: vec![set(var, item), TStmt::Break], els: Vec::new() });
                out.push(TStmt::ForEach { var: each, index: Some(index), arr: src, body: run });
                self.read(var, span)
            }
            // The first item that decides ends the loop.
            _ => {
                let all = name == "all?";
                let start = self.plain(TKind::Bool(all), Ty::Bool, span);
                let found = self.hold(start, &mut out);
                let TKind::Var(answer) = found.kind else { return self.bad(span) };
                let cond = if all { self.plain(TKind::Not(Box::new(gave)), Ty::Bool, span) } else { gave };
                let value = self.plain(TKind::Bool(!all), Ty::Bool, span);
                run.push(TStmt::If { cond, then: vec![set(answer, value), TStmt::Break], els: Vec::new() });
                out.push(TStmt::ForEach { var, index: Some(index), arr: src, body: run });
                found
            }
        };
        let (ty, reg) = (result.ty.clone(), result.reg);
        self.mk(TKind::Do(out, Box::new(result)), ty, reg, span)
    }

    // ---- blocks for the functions of the program ----------------------------

    /// Calls the block that the parameter `v` holds.
    pub fn call_block(&mut self, name: &str, v: usize, params: &[Ty], ret: Ty, args: &[Expr], span: Span) -> TExpr {
        if !self.count(&format!("`{name}`"), params.len(), args.len(), span) {
            return self.bad(span);
        }
        let mut out = Vec::new();
        for (a, t) in args.iter().zip(params) {
            let value = self.typed(a, t);
            if value.reg.hi > 1 {
                let msg = "this value is freed when its `arena` ends, and the block may keep it";
                self.err(Diag::new("E0301", a.span, msg).help("create it outside the `arena`"));
            }
            out.push(value);
        }
        // What a block gives belongs to the caller, like a parameter.
        self.mk(TKind::CallBlock(Box::new(self.read(v, span)), out), ret, Region { lo: 0, hi: 1 }, span)
    }

    /// The block given to a function, and what it gives back. `reg` is what the
    /// function can reach, and so what it can give to the block.
    pub fn closure(&mut self, name: &str, e: &Expr, takes: &[Ty], gives: Option<&Ty>, reg: Region) -> (TExpr, Region) {
        if let ExprKind::Name(n) = &e.kind
            && let Some(v) = self.lookup(n)
            && let Ty::Fn(own, gives_own) = self.vars[v].ty.clone()
            && own == takes
            && gives.is_none_or(|g| *g == *gives_own)
        {
            // The caller of this function may keep what its block receives.
            if reg.hi > 1 && takes.iter().any(|t| self.refs(t)) {
                let msg = format!("`{name}` may give `{n}` a value that is freed when this `arena` ends");
                self.err(Diag::new("E0301", e.span, msg).help(format!("call `{name}` outside the `arena`")));
            }
            let given = self.mk(TKind::Error, *gives_own, Region { lo: 0, hi: 1 }, e.span).reg;
            return (self.read(v, e.span), given);
        }
        let Some((params, body)) = self.lines(name, e, takes.len()) else {
            return (self.bad(e.span), Region::NONE);
        };
        let first = self.vars.len();
        self.scopes.push(HashMap::new());
        let mut vars = Vec::new();
        for ((name, at), t) in params.iter().zip(takes) {
            let reg = self.mk(TKind::Error, t.clone(), reg, e.span).reg;
            vars.push(self.bind(name, *at, t.clone(), reg, SetBy::Caller));
        }
        let mut body = body.to_vec();
        let silent = gives == Some(&Ty::Void);
        if !silent {
            end_with(&mut body, &StmtKind::Give);
        }
        let to = Give::Caller { ret: gives.cloned(), level: self.level, reg: Region::NONE };
        let (outer, loops) = (self.give.replace(to), std::mem::take(&mut self.loops));
        let before = self.diags.len();
        self.forget(&body);
        let body = self.knowing(BTreeSet::new(), |c| c.block(&body));
        self.loops = loops;
        let (gives, given) = match std::mem::replace(&mut self.give, outer) {
            Some(Give::Caller { ret, reg, .. }) => (ret.unwrap_or(Ty::Error), reg),
            _ => (Ty::Error, Region::NONE),
        };
        self.scopes.pop();
        if !silent && !returns(&body) && self.diags.len() == before {
            self.no_value(e.span);
        }
        let ty = Ty::Fn(takes.to_vec(), Box::new(gives.clone()));
        let block = Block { params: vars, own: first..self.vars.len(), body, ret: gives };
        (self.plain(TKind::Block(Box::new(block)), ty, e.span), given)
    }
}

/// Can these statements change the length of an array that is not theirs?
fn resizes(b: &[TStmt]) -> bool {
    let mut found = false;
    walk(b, &mut |n| {
        found |= matches!(n, Node::Expr(e) if matches!(
            e.kind,
            TKind::Call(..)
                | TKind::CallBlock(..)
                | TKind::Builtin(Builtin::Push | Builtin::PushCopy | Builtin::Append | Builtin::Pop | Builtin::SetLen, _)
        ));
    });
    found
}

/// The first `return` of a statement, in the blocks inside it too.
fn find_return(s: &Stmt) -> Option<Span> {
    let inside = || s.choices().into_iter().chain(s.bodies().into_iter().flatten()).find_map(find_return);
    if matches!(s.kind, StmtKind::Return(_)) { Some(s.span) } else { inside() }
}
