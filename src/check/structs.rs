//! Structs and enums for any type: `struct Stack<T>`. The declaration is kept
//! with types that are not known, for the functions that are generic too. Each
//! use with other types, as `Stack<Int>`, is a struct of its own.

use super::generics::{Types, doubt, mentions};
use super::{Checker, TYPES, nearest};
use crate::ast::*;
use crate::builtins;
use crate::diag::{Diag, Span};
use crate::ir::*;

/// More structs, or a longer name, come from one that holds itself with a
/// larger type each time.
const MOST: usize = 10_000;
const LONGEST: usize = 1000;

impl<'a> Checker<'a> {
    // ---- declarations -------------------------------------------------------

    /// Gives their fields to all that the program declares.
    pub fn fill_structs(&mut self) {
        let decls = self.decls;
        for d in decls {
            let used = |n: &str| {
                let variants = d.variants.iter().flatten().flat_map(|v| &v.fields);
                d.fields.iter().chain(variants).any(|f| mentions(&f.ty, n))
            };
            for (name, span) in self.type_names(&d.generics, 0) {
                if !used(name) {
                    let msg = format!("nothing in `{}` has the type `{name}`", d.name);
                    self.err(Diag::new("E0213", *span, msg));
                }
            }
        }
        // What is wrong with a declaration comes before what is wrong with a
        // use of it.
        self.asked = Some(Vec::new());
        (0..decls.len()).for_each(|i| self.fill(i));
        let asked = self.asked.take().unwrap_or_default();
        for (i, at) in asked {
            self.finish(i);
            self.blame(i, at);
        }
        for (i, d) in decls.iter().enumerate() {
            if self.contains(i, i, 0) {
                let mut d = Diag::new("E0209", d.name_span, format!("`{}` contains itself, so it has no size", d.name));
                d = d.help(format!("hold a `{0}[]`, or keep an index into one", self.name(&Ty::Struct(i))));
                self.err(d);
                self.endless.insert(i);
                self.growing.retain(|g| *g != i);
                for s in self.structs.iter_mut().filter(|s| s.of.as_ref().map(|(t, _)| *t) == Some(i)) {
                    forget(s);
                }
                forget(&mut self.structs[i]);
            }
        }
    }

    /// Checks the names in `<T, U>`, and gives those that a call or a value has
    /// to decide.
    pub fn type_names<'n>(&mut self, all: &'n [(String, Span)], outer: usize) -> Vec<&'n (String, Span)> {
        let mut good = Vec::new();
        for (i, one) in all.iter().enumerate().skip(outer) {
            let (name, span) = one;
            // The compiler's own functions do not know the structs of the program.
            if self.is_own(*span) {
                good.push(one);
                continue;
            }
            // A program can give another meaning to `Json`.
            let by_program = |s: &Struct| s.name == *name && !self.is_own(s.span);
            let taken = TYPES.contains(&name.as_str()) || self.structs.iter().any(by_program);
            if taken || all[..i].iter().any(|(n, _)| n == name) {
                self.err(Diag::new("E0207", *span, format!("the type `{name}` already exists")));
            } else if !name.starts_with(|c: char| c.is_ascii_uppercase()) {
                self.err(Diag::new("E0207", *span, "the name of a type starts with a capital letter"));
            } else {
                good.push(one);
            }
        }
        good
    }

    fn fill(&mut self, i: usize) {
        let (d, types) = self.structs[i].of.clone().unwrap_or((i, Vec::new()));
        let decl = &self.decls[d];
        let known = decl.generics.iter().map(|(n, _)| n.clone()).zip(types).collect();
        let outer = std::mem::replace(&mut self.generics, known);
        if let Some(list) = &decl.variants {
            self.variants(i, decl, list);
        } else {
            let mut fields: Vec<(String, Ty)> = Vec::new();
            for f in &decl.fields {
                if fields.iter().any(|(n, _)| *n == f.name) {
                    self.err(Diag::new("E0207", f.span, format!("the field `{}` is declared twice", f.name)));
                }
                fields.push((f.name.clone(), self.ty(&f.ty)));
            }
            self.structs[i].fields = fields;
        }
        self.generics = outer;
    }

    fn contains(&self, at: usize, target: usize, depth: usize) -> bool {
        depth <= self.structs.len()
            && self.structs[at].fields.iter().any(|(_, t)| match if let Ty::Opt(t) = t { t } else { t } {
                Ty::Struct(j) => self.origin(*j) == target || self.contains(*j, target, depth + 1),
                _ => false,
            })
    }

    // ---- uses ---------------------------------------------------------------

    /// The struct as the program declares it.
    pub fn origin(&self, i: usize) -> usize {
        self.structs[i].of.as_ref().map_or(i, |(t, _)| *t)
    }

    /// `Stack<Int>`, written as a type or before `.new`.
    pub fn applied(&mut self, name: &str, at: Span, types: &[TypeExpr], span: Span) -> Ty {
        let given: Vec<Ty> = types.iter().map(|t| self.ty(t)).collect();
        if let ("Array", [t]) = (name, types) {
            let text = format!("{}[]", self.text(t.span()));
            let d = Diag::new("E0201", span, "the type of an array is written with brackets");
            self.err(d.help(format!("write `{text}`")).fix(span, text, false));
            return Ty::Error;
        }
        let Some(i) = self.struct_named(name, at) else {
            if TYPES.contains(&name) || self.generics.contains_key(name) {
                self.err(Diag::new("E0203", span, format!("`{name}` takes no type")));
            } else {
                self.no_type(name, &[], at);
            }
            return Ty::Error;
        };
        let want = self.structs[i].generics.len();
        if want != given.len() {
            let takes = match want {
                0 => "no type".to_string(),
                1 => "1 type".to_string(),
                n => format!("{n} types"),
            };
            self.err(Diag::new("E0203", span, format!("`{name}` takes {takes}, and got {}", given.len())));
            return Ty::Error;
        }
        Ty::Struct(self.instance(i, given, span))
    }

    /// `Stack` alone, where `Stack<Int>` is needed.
    pub fn no_types(&mut self, i: usize, span: Span) {
        let s = &self.structs[i];
        let (name, open) = (s.name.clone(), s.generics.join("`, `"));
        let types = vec!["Int"; s.generics.len()].join(", ");
        let what = if s.generics.len() == 1 { "the type" } else { "the types" };
        let msg = format!("`{name}` does not say {what} `{open}` here");
        self.err(Diag::new("E0201", span, msg).help(format!("write it as `{name}<{types}>`")));
    }

    /// The struct `t` with these types.
    pub fn instance(&mut self, t: usize, types: Vec<Ty>, at: Span) -> usize {
        if types.iter().all(|a| *a == Ty::Error) || self.endless.contains(&t) {
            return t;
        }
        let key = (t, types);
        let i = match self.made.get(&key) {
            Some(i) => *i,
            None => {
                let names: Vec<String> = key.1.iter().map(|a| ty_name(&self.structs, a)).collect();
                let name = format!("{}<{}>", self.structs[t].name, names.join(", "));
                if name.len() > LONGEST || self.made.len() == MOST {
                    self.endless.insert(t);
                    self.growing.push(t);
                    return t;
                }
                let open = key.1.iter().any(|a| self.unknown_type(a));
                let span = self.structs[t].span;
                self.structs.push(Struct { name, of: Some(key.clone()), open, span, ..Struct::default() });
                self.made.insert(key, self.structs.len() - 1);
                self.unfilled.insert(self.structs.len() - 1);
                self.structs.len() - 1
            }
        };
        match &mut self.asked {
            Some(asked) => asked.push((i, at)),
            None => {
                self.finish(i);
                self.blame(i, at);
            }
        }
        i
    }

    /// Gives its fields to one that has none yet.
    fn finish(&mut self, i: usize) {
        if !self.unfilled.remove(&i) {
            return;
        }
        let before = self.diags.len();
        self.fill(i);
        let errors = self.diags.split_off(before);
        let decl = &self.decls[self.origin(i)];
        let broken = self.diags.iter().any(|d| decl.span.start <= d.span.start && d.span.end <= decl.span.end);
        if let (Some(d), false) = (errors.into_iter().min_by_key(|d| d.span.start), broken) {
            let types = self.structs[i].of.iter().flat_map(|(_, types)| types);
            let types: Vec<String> =
                decl.generics.iter().zip(types).map(|((n, _), t)| format!("`{n}` = {}", self.name(t))).collect();
            let (file, line, _) = self.src.at(d.span.start);
            let msg = format!("`{}` does not work with {}", decl.name, types.join(" and "));
            self.wrong.insert(i, (msg, format!("at {}:{line}, {}", file.path, d.message)));
        }
    }

    /// Reports what is wrong with these types where the program asks for them.
    fn blame(&mut self, i: usize, at: Span) {
        if let Some((msg, help)) = self.wrong.get(&i) {
            let d = Diag::new("E0213", at, msg.clone()).help(help.clone());
            self.err(d);
        }
    }

    /// The structs that hold themselves with a larger type each time.
    pub fn too_many(&mut self) {
        for t in std::mem::take(&mut self.growing) {
            let msg = format!("`{}` needs a new type each time it holds itself", self.decls[t].name);
            self.err(Diag::new("E0213", self.decls[t].name_span, msg));
        }
    }

    pub fn unknown_type(&self, t: &Ty) -> bool {
        match t {
            Ty::Error => true,
            Ty::Array(t) | Ty::Opt(t) => self.unknown_type(t),
            Ty::Hash(k, v) => self.unknown_type(k) || self.unknown_type(v),
            Ty::Struct(i) => self.structs[*i].open,
            _ => false,
        }
    }

    // ---- values -------------------------------------------------------------

    /// `Stack.new(items: xs)`: the values tell what `T` is.
    pub fn infer(&mut self, t: usize, (name, at): (&str, Span), args: &[Arg], span: Span) -> TExpr {
        if self.endless.contains(&t) {
            return self.bad(span);
        }
        let decl = &self.decls[t];
        let params = match &decl.variants {
            Some(list) => match list.iter().position(|v| v.name == name) {
                Some(k) => {
                    self.note_variant(t, k, at);
                    &list[k].fields
                }
                None => {
                    self.no_variant(t, name, at);
                    return self.bad(span);
                }
            },
            None if name == "new" => &decl.fields,
            None => return self.only_new(t, name, at, span),
        };
        self.note_arguments(t, name, args);
        self.note_known(at, name, builtins::MADE);
        let (before, what) = (self.diags.len(), format!("`{}.{name}`", decl.name));
        let names: Vec<&str> = params.iter().map(|p| p.name.as_str()).collect();
        let slots = self.slots(&names, &what, args, false);
        if self.diags.len() == before {
            let mut given = slots.iter().flatten().map(|i| (*i, self.bad(span))).collect();
            self.missing(&self.fields_of(t, name), &what, args.len(), &mut given, span);
        }
        let mut types: Types = decl.generics.iter().map(|(n, _)| (n.clone(), None)).collect();
        let mut values: Vec<Option<TExpr>> = vec![None; args.len()];
        for turn in 0..3 {
            for (k, (a, slot)) in args.iter().zip(&slots).enumerate().filter(|(_, (a, _))| doubt(&a.value) == turn) {
                values[k] = slot.map(|i| self.argument(&a.value, &params[i].ty, &mut types));
            }
        }
        if let Some((n, _)) = types.iter().find(|(_, t)| t.is_none()) {
            // An empty array tells nothing, and what to write is not about it.
            if self.diags[before..].iter().all(|d| d.code == "E0212") {
                self.diags.truncate(before);
                let (some, dots) = (vec!["Int"; types.len()].join(", "), if args.is_empty() { "" } else { "(…)" });
                let msg = format!("nothing tells here what `{n}` is in `{}`", decl.name);
                let help = format!("write `{}<{some}>.{name}{dots}`, with the type it has", decl.name);
                self.err(Diag::new("E0213", span, msg).help(help));
            }
            return self.bad(span);
        }
        let s = self.instance(t, types.into_iter().map(|(_, t)| t.unwrap_or(Ty::Error)).collect(), span);
        let mut given: Vec<(usize, TExpr)> =
            slots.iter().zip(values).filter_map(|(slot, v)| Some(((*slot)?, v?))).collect();
        if self.diags.len() == before {
            self.missing(&self.fields_of(s, name), &what, args.len(), &mut given, span);
        }
        self.build(s, name, given, span)
    }

    /// The fields that `Stack.new` or `Result.Ok` takes.
    fn fields_of(&self, s: usize, name: &str) -> Vec<(String, Ty)> {
        let s = &self.structs[s];
        s.variants.iter().find(|v| v.name == name).map_or(&s.fields, |v| &v.fields).clone()
    }

    /// The value of a struct or of a variant, from those of its fields.
    pub fn build(&mut self, s: usize, name: &str, given: Vec<(usize, TExpr)>, span: Span) -> TExpr {
        let variants = &self.structs[s].variants;
        let fields = match variants.iter().position(|v| v.name == name) {
            Some(k) => {
                let slots = variants[k].slots.clone();
                let number = self.plain(TKind::Int(k as i64), Ty::Byte, span);
                [(0, number)].into_iter().chain(given.into_iter().map(|(i, e)| (slots[i], e))).collect()
            }
            None => given,
        };
        let reg = fields.iter().fold(Region::NONE, |r, (_, e)| r.join(e.reg));
        self.mk(TKind::Struct(fields), Ty::Struct(s), reg, span)
    }

    /// `Point.make`, when only `new` makes one.
    pub fn only_new(&mut self, s: usize, method: &str, at: Span, span: Span) -> TExpr {
        let mut d = Diag::new("E0204", at, format!("`{}` only has `new`", self.structs[s].name));
        if self.method_of(&Ty::Struct(s), method).is_some() {
            d = d.help(format!("`{method}` is for a value: `x.{method}`"));
        }
        self.err(d);
        self.bad(span)
    }

    /// The field that each argument is for.
    pub fn slots(&mut self, all: &[&str], what: &str, args: &[Arg], partial: bool) -> Vec<Option<usize>> {
        let mut out: Vec<Option<usize>> = Vec::new();
        for (pos, a) in args.iter().enumerate() {
            let slot = match &a.name {
                Some((n, sp)) => {
                    let i = all.iter().position(|f| f == n);
                    if i.is_none() {
                        let near = nearest(n, all.iter().map(|f| f.to_string()));
                        let of = what.trim_end_matches(".new`").trim_matches('`');
                        self.unknown("E0204", *sp, format!("{of} has no field `{n}`"), near);
                    }
                    i
                }
                None if partial => {
                    self.err(Diag::new("E0203", a.value.span, "`with` takes named fields: `p.with(x: 1.0)`"));
                    None
                }
                None => Some(pos).filter(|i| *i < all.len()),
            };
            match slot {
                None => drop(self.expr(&a.value, None)),
                Some(i) if out.contains(&slot) => {
                    self.err(Diag::new("E0203", a.value.span, format!("the field `{}` is given twice", all[i])));
                }
                _ => {}
            }
            out.push(slot);
        }
        out
    }

    /// Adds the fields that can be left out, and reports the others.
    pub fn missing(&mut self, all: &[(String, Ty)], what: &str, n: usize, out: &mut Vec<(usize, TExpr)>, span: Span) {
        if n > all.len() {
            self.count(what, all.len(), n, span);
            return;
        }
        for (i, (_, t)) in all.iter().enumerate() {
            if let (Ty::Opt(t), false) = (t, out.iter().any(|(j, _)| *j == i)) {
                out.push((i, self.nil(t, span)));
            }
        }
        let missing: Vec<String> =
            (0..all.len()).filter(|i| !out.iter().any(|(j, _)| j == i)).map(|i| format!("`{}`", all[i].0)).collect();
        if !missing.is_empty() {
            let msg = format!("{what} is missing {}", missing.join(", "));
            self.err(Diag::new("E0203", span, msg));
        }
    }
}

/// Drops the types of the fields, so that nothing follows them for ever.
fn forget(s: &mut Struct) {
    s.fields.retain(|_| !s.variants.is_empty());
    let all = s.variants.iter_mut().flat_map(|v| &mut v.fields).chain(s.fields.iter_mut().skip(1));
    all.for_each(|(_, t)| *t = Ty::Error);
}
