//! Generic functions. Their body is checked once with types that are not known,
//! which finds the errors that every call would have. Each call then decides the
//! types, and a version of the function is compiled for them.

use super::{Checker, Sig};
use crate::ast::*;
use crate::diag::{Diag, Span};
use crate::ir::*;
use crate::source::USED;

/// A generic function with its types.
pub struct Version {
    /// Its place in the program.
    of: usize,
    types: Vec<Ty>,
    /// The call that needed it first, and the version that has this call.
    call: Span,
    from: Option<usize>,
}

/// More versions than that come from a function that calls itself with a larger
/// type each time.
const MOST: usize = 1000;
/// So does a type with more types than that inside each other.
const DEEPEST: usize = 40;

/// What a call knows of the types so far.
pub type Types = Vec<(String, Option<Ty>)>;

impl<'a> Checker<'a> {
    pub fn generic_names(&mut self, f: &FnDecl) {
        for (name, span) in self.type_names(&f.generics, f.outer) {
            // The checker itself decides the types of its own functions.
            if !f.params.iter().any(|p| mentions(&p.ty, name)) && !self.is_own(*span) {
                let msg = format!("no parameter has the type `{name}`, so a call cannot tell what it is");
                self.err(Diag::new("E0213", *span, msg));
            }
        }
        if let (FnKind::Export | FnKind::Extern, Some((_, span))) = (f.kind, f.generics.first()) {
            let msg = "a function that C can call has only one version, so its types are written";
            self.err(Diag::new("E0211", *span, msg));
        }
    }

    pub fn shape(&mut self, f: &FnDecl) -> (Vec<(String, Ty)>, Ty) {
        let params = f.params.iter().map(|p| (p.name.clone(), self.param_ty(&p.ty))).collect();
        (params, f.ret.as_ref().map_or(Ty::Void, |t| self.ty(t)))
    }

    /// Runs `what` while the types of `f` are not known: nothing that depends on
    /// them is an error.
    pub fn with_unknown<T>(&mut self, f: &FnDecl, what: impl FnOnce(&mut Self) -> T) -> T {
        self.generics = f.generics.iter().map(|(n, _)| (n.clone(), Ty::Error)).collect();
        let out = what(self);
        self.generics.clear();
        out
    }

    /// The type written in a function, once a call has decided what it needs.
    /// What is wrong with it was reported with the function.
    fn written<T>(&mut self, types: &Types, what: impl FnOnce(&mut Self) -> T) -> T {
        let known = types.iter().map(|(n, t)| (n.clone(), t.clone().unwrap_or(Ty::Error))).collect();
        let outer = std::mem::replace(&mut self.generics, known);
        let before = self.diags.len();
        let out = what(self);
        self.diags.truncate(before);
        self.generics = outer;
        out
    }
    fn decided(&mut self, t: &TypeExpr, types: &Types) -> Option<Ty> {
        let open = types.iter().any(|(n, known)| known.is_none() && mentions(t, n));
        if open { None } else { Some(self.written(types, |c| c.ty(t))) }
    }

    // ---- calls --------------------------------------------------------------

    /// `me` is the value that a method runs on.
    pub fn call_function(&mut self, f: usize, name: &str, args: &[&Expr], me: Option<TExpr>, span: Span) -> TExpr {
        let decl = self.fns.get(f).filter(|f| !f.generics.is_empty());
        let mut types: Types = decl.map_or(Vec::new(), |f| {
            f.generics.iter().map(|(n, _)| (n.clone(), (n == USED).then_some(Ty::Void))).collect()
        });
        // `Stack<Int>` tells what `T` is in its methods.
        if let Some(Ty::Struct(s)) = me.as_ref().map(|me| &me.ty)
            && let Some((_, of)) = &self.structs[*s].of
        {
            types.iter_mut().zip(of).for_each(|((_, t), of)| *t = Some(of.clone()));
        }
        let (params, mut ret) = (self.sigs[f].params.clone(), self.sigs[f].packed.clone());
        if decl.is_none() {
            self.calls.push(f);
            self.may_use_kept(f, span);
        }
        if !self.count(&format!("`{name}`"), params.len(), args.len(), span) {
            return TExpr { ty: if ret == Ty::Void { Ty::Error } else { ret }, ..self.bad(span) };
        }
        let block = |t: &Ty| matches!(t, Ty::Fn(..));
        let mut out: Vec<TExpr> = args.iter().map(|a| self.bad(a.span)).collect();
        // A literal takes the type that the other arguments decide, and nil has
        // none of its own.
        for turn in 0..3 {
            for (i, (a, (_, t))) in args.iter().zip(&params).enumerate() {
                if block(t) || turn != if decl.is_some() { doubt(a) } else { 0 } {
                    continue;
                }
                out[i] = match decl {
                    Some(d) => self.argument(a, &d.params[i].ty, &mut types),
                    None => self.typed(a, t),
                };
            }
        }
        // The result is new, or was reached through an argument. So is what the
        // function gives to a block, and what the block gives back may be old.
        let mut reg = out.iter().chain(&me).fold(self.fresh(), |r, a| r.join(a.reg));
        let mut takes_reg = reg;
        if params.iter().any(|(_, t)| matches!(t, Ty::Fn(_, gives) if **gives == Ty::Error || self.holds_refs(gives))) {
            takes_reg.lo = 0;
        }
        for (i, (a, (_, t))) in args.iter().zip(&params).enumerate() {
            let Ty::Fn(takes, gives) = t else { continue };
            let (block, gave) = match decl.map(|d| &d.params[i].ty) {
                Some(TypeExpr::Fn(takes, gives, _)) => {
                    self.block_argument(name, a, (takes, gives), &mut types, takes_reg)
                }
                _ => self.closure(name, a, takes, Some(gives), takes_reg),
            };
            out[i] = block;
            reg = reg.join(gave);
        }
        let mut f = f;
        if let Some(d) = decl {
            (f, ret) = match self.version(f, d, &types, span) {
                Some(v) => (v, self.sigs[v].packed.clone()),
                None => {
                    self.calls.push(f);
                    let ty = d.ret.as_ref().map(|t| self.written(&types, |c| c.ty(t)));
                    return TExpr { ty: ty.unwrap_or(Ty::Void), ..self.bad(span) };
                }
            };
            self.calls.push(f);
        }
        out.extend(me);
        self.may_keep(f, name, reg, span);
        self.mk(TKind::Call(f, out), ret, reg, span)
    }

    /// An argument whose type `t` may depend on the call.
    pub fn argument(&mut self, a: &Expr, t: &TypeExpr, types: &mut Types) -> TExpr {
        let before = self.diags.len();
        let value = match self.decided(t, types) {
            Some(want) => self.typed(a, &want),
            None => {
                let value = self.value(a, None);
                self.learn(t, &value.ty, types);
                match self.decided(t, types) {
                    Some(want) => self.coerce(value, &want),
                    None if value.ty == Ty::Error => value,
                    None => {
                        let msg =
                            format!("`{}` is needed here, and this is {}", self.text(t.span()), self.name(&value.ty));
                        self.err(Diag::new("E0202", a.span, msg));
                        self.bad(a.span)
                    }
                }
            }
        };
        let known = types.iter().find(|(n, known)| known.is_some() && mentions(t, n)).cloned();
        if let (Some((n, Some(ty))), Some(i)) = (known, (self.diags.len() > before).then_some(self.diags.len() - 1)) {
            let help = format!("`{n}` is {} in this call", self.name(&ty));
            self.diags[i].help.get_or_insert(help);
        }
        value
    }

    /// A block whose types may depend on the call. What it gives can decide one.
    fn block_argument(
        &mut self,
        name: &str,
        a: &Expr,
        (takes, gives): (&[TypeExpr], &TypeExpr),
        types: &mut Types,
        reg: Region,
    ) -> (TExpr, Region) {
        // The parameter of the caller has all its types.
        if let ExprKind::Name(n) = &a.kind
            && let Some(v) = self.lookup(n)
            && let Ty::Fn(own, _) = self.vars[v].ty.clone()
        {
            takes.iter().zip(&own).for_each(|(t, own)| self.learn(t, own, types));
        }
        let mut known = Vec::new();
        for t in takes {
            let Some(t) = self.decided(t, types) else {
                let msg = format!("the other arguments do not tell what `{}` is", self.text(t.span()));
                self.err(Diag::new("E0213", a.span, msg));
                return (self.bad(a.span), Region::NONE);
            };
            known.push(t);
        }
        let want = match gives {
            TypeExpr::Name(n, _) if n == "Void" => Some(Ty::Void),
            t => self.decided(t, types),
        };
        let (block, gave) = self.closure(name, a, &known, want.as_ref(), reg);
        if let (None, Ty::Fn(_, own)) = (want, &block.ty) {
            self.learn(gives, own, types);
            if self.decided(gives, types).is_none_or(|t| !self.same(&t, own)) {
                let msg = format!("this block gives {}, and `{}` is needed", self.name(own), self.text(gives.span()));
                self.err(Diag::new("E0202", a.span, msg));
            }
        }
        (block, gave)
    }

    /// Finds in the type of a value the types that `t` leaves open.
    fn learn(&self, t: &TypeExpr, ty: &Ty, types: &mut Types) {
        match (t, ty) {
            (TypeExpr::Name(n, _), ty) => {
                if let Some((_, known)) = types.iter_mut().find(|(m, known)| m == n && known.is_none()) {
                    *known = Some(ty.clone());
                }
            }
            (TypeExpr::Array(t, _), Ty::Array(ty)) | (TypeExpr::Opt(t, _), Ty::Opt(ty)) => self.learn(t, ty, types),
            (TypeExpr::Opt(t, _), ty) => self.learn(t, ty, types),
            (TypeExpr::Hash(k, v, _), Ty::Hash(key, value)) => {
                self.learn(k, key, types);
                self.learn(v, value, types);
            }
            (TypeExpr::Of(name, _, inside, _), Ty::Struct(s)) => {
                if let Some((origin, of)) = &self.structs[*s].of
                    && self.structs[*origin].name == *name
                {
                    inside.iter().zip(of).for_each(|(t, ty)| self.learn(t, ty, types));
                }
            }
            _ => {}
        }
    }

    // ---- versions -----------------------------------------------------------

    /// The function `f` for these types. `None` when one of them is not known,
    /// because of an error or because the caller is generic itself.
    pub fn version(&mut self, f: usize, decl: &FnDecl, types: &Types, call: Span) -> Option<usize> {
        let types: Vec<Ty> =
            types.iter().map(|(_, t)| t.clone().filter(|t| !self.unknown_type(t))).collect::<Option<_>>()?;
        let first = self.sigs.len() - self.versions.len();
        if let Some(i) = self.versions.iter().position(|v| v.of == f && v.types == types) {
            return Some(first + i);
        }
        let names: Vec<String> = types.iter().map(|t| self.name(t)).collect();
        let known = decl.generics.iter().map(|(n, _)| n.clone()).zip(types.iter().cloned().map(Some)).collect();
        let (params, ret) = self.written(&known, |c| c.shape(decl));
        let owner = match self.sigs[f].owner {
            Some(Ty::Struct(s)) => Some(Ty::Struct(self.instance(s, types[..decl.outer].to_vec(), call))),
            _ => None,
        };
        let changes = self.changes_of(f, owner.as_ref());
        // No call can write this name.
        let mut name = self.sigs[f].name.clone();
        if let (Some(owner), true) = (&owner, decl.outer > 0) {
            name = format!("{}.{}", self.name(owner), decl.name);
        }
        if names.len() > decl.outer {
            name = format!("{name}<{}>", names[decl.outer..].join(", "));
        }
        let packed = self.packed(owner.as_ref(), &changes, &name, &ret, decl.name_span);
        let sig = Sig {
            name,
            private: self.sigs[f].private,
            params,
            ret,
            name_span: decl.name_span,
            generic: false,
            owner,
            changes,
            packed,
        };
        self.sigs.push(sig);
        self.versions.push(Version { of: f, types, call, from: self.current });
        Some(self.sigs.len() - 1)
    }

    /// Checks the versions that the calls need, which may need others.
    pub fn versions(&mut self, fns: &mut Vec<Func>) {
        let broken: Vec<bool> = self
            .fns
            .iter()
            .map(|f| self.diags.iter().any(|d| f.span.start <= d.span.start && d.span.end <= f.span.end))
            .collect();
        let first = self.fns.len();
        let mut i = 0;
        while i < self.versions.len() {
            let Version { of, types, .. } = &self.versions[i];
            let (of, types) = (*of, types.clone());
            let endless = types.iter().any(|t| self.depth(t) > DEEPEST);
            let decl = &self.fns[of];
            self.generics = decl.generics.iter().map(|(n, _)| n.clone()).zip(types).collect();
            self.current = Some(i);
            let before = self.diags.len();
            let mut f = self.function(first + i, decl);
            let errors = self.diags.split_off(before);
            if let (Some(d), false) = (errors.into_iter().min_by_key(|d| d.span.start), broken[of]) {
                self.does_not_work(i, d);
            }
            f.made_from = Some(of);
            fns.push(f);
            i += 1;
            if i == MOST || endless {
                let v = &self.versions[i - 1];
                let msg = format!("`{}` needs a new type each time it calls itself", self.fns[v.of].name);
                self.err(Diag::new("E0213", self.fns[v.of].name_span, msg));
                break;
            }
        }
        self.generics.clear();
        self.current = None;
    }

    /// How many types are inside each other in this one.
    fn depth(&self, t: &Ty) -> usize {
        match t {
            Ty::Array(t) | Ty::Opt(t) => 1 + self.depth(t),
            Ty::Hash(k, v) => 1 + self.depth(k).max(self.depth(v)),
            Ty::Struct(s) => {
                let of = self.structs[*s].of.iter().flat_map(|(_, types)| types);
                1 + of.map(|t| self.depth(t)).max().unwrap_or(0)
            }
            _ => 0,
        }
    }

    /// Reports an error of a version where the program asked for these types.
    fn does_not_work(&mut self, i: usize, d: Diag) {
        let mut i = i;
        while let Some(from) = self.versions[i].from {
            i = from;
        }
        let v = &self.versions[i];
        let decl = &self.fns[v.of];
        let types: Vec<String> =
            decl.generics.iter().zip(&v.types).map(|((n, _), t)| format!("`{n}` = {}", self.name(t))).collect();
        let msg = format!("`{}` does not work with {}", decl.name, types.join(" and "));
        let (file, line, _) = self.src.at(d.span.start);
        let help = format!("at {}:{line}, {}", file.path, d.message);
        self.err(Diag::new("E0213", v.call, msg).help(help));
    }
}

pub fn mentions(t: &TypeExpr, name: &str) -> bool {
    match t {
        TypeExpr::Name(n, _) => n == name,
        TypeExpr::Array(t, _) | TypeExpr::Opt(t, _) => mentions(t, name),
        TypeExpr::Hash(k, v, _) => mentions(k, name) || mentions(v, name),
        TypeExpr::Of(_, _, types, _) => types.iter().any(|t| mentions(t, name)),
        TypeExpr::Fn(params, ret, _) => params.iter().any(|t| mentions(t, name)) || mentions(ret, name),
    }
}

/// How much doubt does it leave about its type? `1` can be a Float, and `[]` or
/// `nil` anything.
pub fn doubt(e: &Expr) -> usize {
    match &e.kind {
        ExprKind::Nil => 2,
        ExprKind::Int(_) | ExprKind::Float(_) => 1,
        ExprKind::Neg(e) => doubt(e),
        ExprKind::Array(items) if items.iter().all(|e| doubt(e) > 0) => 1,
        ExprKind::Hash(items) if items.is_empty() => 1,
        _ => 0,
    }
}
