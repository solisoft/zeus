//! Methods of structs. A method is a function whose last parameter is the value
//! it runs on, a copy as always. One that writes `@x` also returns the fields it
//! may have changed, and the call puts them back where the value came from. So a
//! method can do what it wants to the array that its value is in, and changing
//! one number asks nothing of the lifetimes of the other fields.

use std::collections::BTreeSet;

use super::{Checker, Place, returns};
use crate::ast::*;
use crate::diag::{Diag, Span};
use crate::ir::*;

/// These names mean something for every struct.
const TAKEN: &[&str] = &["new", "with", "nil?"];

/// What the method being checked returns.
#[derive(Clone)]
pub struct Packed {
    me: usize,
    changes: Vec<usize>,
    ty: Ty,
}

impl Checker<'_> {
    pub fn owner(&self, f: &FnDecl) -> Option<Ty> {
        let (name, span) = f.owner.as_ref()?;
        self.struct_named(name, *span).map(Ty::Struct)
    }

    /// Can a method have this name?
    pub fn method_name(&mut self, f: &FnDecl, owner: &Ty) -> bool {
        let Ty::Struct(s) = owner else { return false };
        let s = &self.structs[*s];
        let of_enum = !s.variants.is_empty();
        let msg = if of_enum && matches!(f.name.as_str(), "variant" | "nil?") {
            format!("every enum already has `{}`", f.name)
        } else if TAKEN.contains(&f.name.as_str()) && !of_enum {
            format!("every struct already has `{}`", f.name)
        } else if !of_enum && s.fields.iter().any(|(n, _)| *n == f.name) {
            format!("`{}` is already a field of `{}`", f.name, s.name)
        } else {
            return true;
        };
        self.err(Diag::new("E0207", f.name_span, msg));
        false
    }

    pub fn method_of(&self, ty: &Ty, name: &str) -> Option<usize> {
        self.methods.get(ty)?.get(name).copied()
    }

    // ---- what a method changes ----------------------------------------------

    /// The fields that lead from `self` to this expression, and its type. `None`
    /// when it is not a part of the value itself.
    fn inside_self(&self, e: &Expr, owner: &Ty) -> Option<(Vec<usize>, Ty)> {
        match &e.kind {
            ExprKind::Name(n) if n == "self" => Some((Vec::new(), owner.clone())),
            ExprKind::Method { recv, name, args, .. } if args.is_empty() => {
                let (mut path, ty) = self.inside_self(recv, owner)?;
                let Ty::Struct(s) = present(ty) else { return None };
                let i = self.structs[s].fields.iter().position(|(n, _)| n == name)?;
                path.push(i);
                Some((path, self.structs[s].fields[i].1.clone()))
            }
            _ => None,
        }
    }

    /// Finds the fields that each method writes, itself or with other methods.
    pub fn changes(&mut self, fns: &[FnDecl]) {
        // The methods called on a field of `self`, or on itself.
        let mut through: Vec<(usize, Option<usize>, usize)> = Vec::new();
        for (i, f) in fns.iter().enumerate() {
            let Some(owner) = self.sigs[i].owner.clone() else { continue };
            let mut own = BTreeSet::new();
            visit(&f.body, &mut |part| match part {
                Part::Target(t) => own.extend(self.inside_self(t, &owner).and_then(|(path, _)| path.first().copied())),
                Part::Expr(Expr { kind: ExprKind::Method { recv, name, .. }, .. }) => {
                    if let Some((path, ty)) = self.inside_self(recv, &owner)
                        && let Some(g) = self.method_of(&present(ty), name)
                    {
                        through.push((i, path.first().copied(), g));
                    }
                }
                Part::Expr(_) => {}
            });
            self.sigs[i].changes = own;
        }
        loop {
            let mut more = false;
            for (f, field, g) in &through {
                let theirs = self.sigs[*g].changes.clone();
                let mine = &mut self.sigs[*f].changes;
                let before = mine.len();
                match field {
                    Some(i) if !theirs.is_empty() => drop(mine.insert(*i)),
                    Some(_) => {}
                    None => mine.extend(theirs),
                }
                more |= mine.len() > before;
            }
            if !more {
                return;
            }
        }
    }

    /// What the compiled function returns: the fields it changes, then its own
    /// value.
    pub fn packed(&mut self, owner: Option<&Ty>, changes: &BTreeSet<usize>, name: &str, ret: &Ty, span: Span) -> Ty {
        let Some(Ty::Struct(s)) = owner else { return ret.clone() };
        let mut fields: Vec<(String, Ty)> = changes.iter().map(|i| self.structs[*s].fields[*i].clone()).collect();
        if *ret != Ty::Void {
            fields.push(("(value)".into(), ret.clone()));
        }
        match fields.len() {
            0 => Ty::Void,
            1 => fields.remove(0).1,
            _ => {
                // No program can write a name with a dot.
                self.structs.push(Struct { name: name.to_string(), fields, variants: Vec::new(), span });
                Ty::Struct(self.structs.len() - 1)
            }
        }
    }

    /// Starts the body of the function `f`, whose parameters are in scope.
    pub fn receive(&mut self, f: usize) {
        self.pack = None;
        let Some(owner) = self.sigs[f].owner.clone() else { return };
        let me = self.bind("self", owner, Region { lo: 0, hi: 1 }, SetBy::Program);
        if !self.sigs[f].changes.is_empty() {
            let (changes, ty) = (self.sigs[f].changes.iter().copied().collect(), self.sigs[f].packed.clone());
            self.pack = Some(Packed { me, changes, ty });
        }
    }

    /// The value of a `return`, with the fields that the method may change.
    pub fn pack(&mut self, value: Option<TExpr>, span: Span) -> Option<TExpr> {
        let Some(p) = self.pack.clone() else { return value };
        let Ty::Struct(owner) = self.vars[p.me].ty else { return value };
        let mut parts = Vec::new();
        for &i in &p.changes {
            let me = self.read(p.me, span);
            let (ty, reg) = (self.structs[owner].fields[i].1.clone(), me.reg);
            parts.push(self.mk(TKind::Field(Box::new(me), i), ty, reg, span));
        }
        // The value runs first: it can still change a field.
        let mut fields: Vec<(usize, TExpr)> = value.map(|v| (parts.len(), v)).into_iter().collect();
        if fields.is_empty() && parts.len() == 1 {
            return parts.pop();
        }
        fields.extend(parts.into_iter().enumerate());
        let reg = fields.iter().fold(Region::NONE, |r, (_, e)| r.join(e.reg));
        Some(self.mk(TKind::Struct(fields), p.ty, reg, span))
    }

    /// A method that gives nothing gives back the fields when it ends.
    pub fn pack_at_end(&mut self, body: &mut Vec<TStmt>, span: Span) {
        if self.pack.is_some() && self.ret == Ty::Void && !returns(body) {
            let value = self.pack(None, Span::new(span.end.saturating_sub(3), span.end));
            body.push(TStmt::Return(value));
        }
    }

    // ---- calls --------------------------------------------------------------

    /// `recv.name(args)`, where `value` is `recv` and `f` the method.
    pub fn call_method(
        &mut self,
        f: usize,
        (recv, value): (&Expr, TExpr),
        (name, name_span): (&str, Span),
        args: &[Arg],
        span: Span,
    ) -> TExpr {
        let decl = self.sigs[f].name_span;
        if name.starts_with('_') && !self.sees(name_span, decl, true) {
            self.out_of_sight(name, name_span, decl, true);
            return self.bad(span);
        }
        if let Some((_, s)) = args.iter().find_map(|a| a.name.as_ref()) {
            self.err(Diag::new("E0101", *s, "only `Struct.new` and `with` take named arguments"));
            return self.bad(span);
        }
        let args: Vec<&Expr> = args.iter().map(|a| &a.value).collect();
        let mut out = Vec::new();
        if self.sigs[f].changes.is_empty() {
            // The value is read after the arguments, which can change it.
            let me = if args.is_empty() || is_place(&value) { value } else { self.hold(value, &mut out) };
            let call = self.call_function(f, name, &args, Some(me), span);
            if out.is_empty() {
                return call;
            }
            let (ty, reg) = (call.ty.clone(), call.reg);
            return self.mk(TKind::Do(out, Box::new(call)), ty, reg, span);
        }
        if !is_place(&value) {
            let msg =
                format!("`{name}` changes the {} it is called on, and nothing keeps this one", self.name(&value.ty));
            self.err(Diag::new("E0207", recv.span, msg).help("put it in a variable first, and call the method on it"));
            return self.bad(span);
        }
        let mut place = self.place(recv);
        self.open(&mut place);
        self.once(&mut place, &mut out);
        let me = self.read_place(&place, recv.span);
        if me.ty == Ty::Error {
            return me;
        }
        let call = self.call_function(f, name, &args, Some(me), span);
        let (TKind::Call(f, _), Ty::Struct(owner)) = (&call.kind, &value.ty) else { return call };
        let (f, owner) = (*f, *owner);
        let (changes, ret) = (self.sigs[f].changes.clone(), self.sigs[f].ret.clone());
        if let (Place::Var(var, ..), TKind::Call(_, given)) = (&place, &call.kind) {
            let mut twice = None;
            for a in given.iter().filter(|a| matches!(a.kind, TKind::Block(_))) {
                walk_expr(a, &mut |n| twice = twice.or(matches!(n, Node::Sets(v, _) if v == *var).then_some(a.span)));
            }
            if let Some(at) = twice {
                let what = self.vars[*var].name.clone();
                let msg = format!("this block changes `{what}`, and so does `{name}` while it runs the block");
                self.err(
                    Diag::new("E0207", at, msg)
                        .help("the change of the block would be lost: keep it in another variable"),
                );
            }
        }
        let whole = self.hold(call, &mut out);
        let alone = changes.len() == 1 && ret == Ty::Void;
        let part = |c: &Self, i: usize, ty: Ty| {
            if alone { whole.clone() } else { c.mk(TKind::Field(Box::new(whole.clone()), i), ty, whole.reg, span) }
        };
        for (n, &i) in changes.iter().enumerate() {
            let value = part(self, n, self.structs[owner].fields[i].1.clone());
            match &place {
                Place::Var(var, path, _) => {
                    self.fits_var(*var, &value);
                    let path = path.iter().copied().chain([i]).collect();
                    out.push(TStmt::Set { var: *var, path, value });
                }
                Place::Elem(arr, idx, path, _) => {
                    self.fits_array(arr, &value, None);
                    let path = path.iter().copied().chain([i]).collect();
                    out.push(TStmt::Store { arr: arr.clone(), idx: idx.clone(), path, value, known: false });
                }
                Place::Bad => {}
            }
        }
        let value = match ret {
            Ty::Void => self.plain(TKind::Nothing, Ty::Void, span),
            ret => part(self, changes.len(), ret),
        };
        let (ty, reg) = (value.ty.clone(), value.reg);
        self.mk(TKind::Do(out, Box::new(value)), ty, reg, span)
    }

    /// Does this expression call a method that changes its value? It is then a
    /// statement, even when nobody uses what it gives.
    pub fn changes_something(&self, e: &TExpr) -> bool {
        let TKind::Do(first, _) = &e.kind else { return false };
        first.iter().any(|s| {
            matches!(s, TStmt::Set { value: TExpr { kind: TKind::Call(f, _), .. }, .. } if !self.sigs[*f].changes.is_empty())
        })
    }

    /// A function that does not exist, but a method has its name.
    pub fn method_named(&mut self, name: &str, at: Span) -> bool {
        let Some(owner) = self.methods.iter().find(|(_, m)| m.contains_key(name)).map(|(t, _)| t.clone()) else {
            return false;
        };
        let mine = self.lookup("self").is_some_and(|v| self.vars[v].ty == owner);
        let d = Diag::new("E0201", at, format!("`{name}` is a method of {}", self.name(&owner)));
        self.err(if mine {
            d.help(format!("write `@{name}`")).fix(at, format!("@{name}"), false)
        } else {
            d.help(format!("call it on a value: `x.{name}`"))
        });
        true
    }
}

fn present(t: Ty) -> Ty {
    if let Ty::Opt(t) = t { *t } else { t }
}

/// Is it a variable, an element of an array, or a field of one?
fn is_place(e: &TExpr) -> bool {
    match &e.kind {
        TKind::Var(_) | TKind::Index(..) => true,
        TKind::Field(e, _) => is_place(e),
        _ => false,
    }
}
