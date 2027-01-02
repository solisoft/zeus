//! What an editor asks: what each name stands for, and what could be written
//! where the cursor is.

use std::cell::RefCell;
use std::collections::{HashMap, HashSet};

use super::Checker;
use crate::ast::{Arg, FnKind, Program};
use crate::builtins::{self, Doc};
use crate::diag::Span;
use crate::ir::*;
use crate::uses::{CURSOR, Item, Kind, Use, Uses};

#[derive(Default)]
pub struct Notes {
    uses: RefCell<Vec<Use>>,
    types: HashMap<usize, String>,
    items: Option<Vec<Item>>,
}

impl Notes {
    pub fn done(self) -> Uses {
        let mut uses = Uses { all: self.uses.into_inner(), types: self.types, items: self.items };
        uses.tidy();
        uses
    }
}

impl Checker<'_> {
    /// The name `name`, written at `at`, is what is declared at `to`.
    pub fn note(&self, at: Span, name: &str, kind: Kind, to: Span) {
        // The versions of a function are the same text, and what the compiler
        // writes itself has the place of something else.
        if let Some(n) = &self.notes
            && self.current.is_none()
            && self.src.text.get(at.start..at.end) == Some(name)
        {
            n.uses.borrow_mut().push(Use { at, kind, to });
        }
    }

    pub fn note_variable(&self, v: usize, at: Span) {
        let var = &self.vars[v];
        // `self` is not declared.
        if var.at.end > 0 {
            let kind = if var.set_by == SetBy::Caller { Kind::Parameter } else { Kind::Variable };
            self.note(at, &var.name, kind, var.at);
        }
    }

    pub fn note_known(&self, at: Span, name: &str, docs: &'static [Doc]) {
        if let Some(d) = builtins::named(docs, name) {
            self.note(at, name, Kind::Known(d), Span::default());
        }
    }

    /// The method `name` of a type that no program declares.
    pub fn note_method(&self, t: &Ty, at: Span, name: &str) {
        if self.notes.is_some()
            && let Some(d) = builtins::method(t, self.is_enum(t).is_some(), name)
        {
            self.note(at, name, Kind::Known(d), Span::default());
        }
    }

    pub fn note_struct(&self, s: usize, at: Span) {
        let decl = &self.decls[self.origin(s)];
        // `Json` is in a file that nobody can open.
        if self.is_own(decl.span) {
            self.known_type(&decl.name, at);
            return;
        }
        let kind = if decl.variants.is_some() { Kind::Enum } else { Kind::Struct };
        self.note(at, &decl.name, kind, decl.name_span);
    }

    /// The field `i` of a struct that the program declares.
    pub fn note_field(&self, s: usize, i: usize, at: Span) {
        if let Some(d) = self.decls.get(self.origin(s))
            && let Some(f) = d.fields.get(i)
        {
            self.note(at, &f.name, Kind::Field, f.span);
        }
    }

    pub fn note_variant(&self, s: usize, k: usize, at: Span) {
        let decl = &self.decls[self.origin(s)];
        let list = decl.variants.as_deref().unwrap_or_default();
        if self.is_own(decl.span) {
            list.get(k).iter().for_each(|v| self.note_known(at, &v.name, builtins::ANY_JSON));
        } else if let Some(v) = list.get(k) {
            self.note(at, &v.name, Kind::Variant, v.name_span);
        }
    }

    /// The names in `Point.new(x: 1)`, `p.with(x: 2)` and `Shape.Circle(r: 1)`.
    pub fn note_arguments(&self, s: usize, maker: &str, args: &[Arg]) {
        let decl = &self.decls[self.origin(s)];
        if self.is_own(decl.span) {
            return;
        }
        let variant = decl.variants.iter().flatten().find(|v| v.name == maker);
        let fields = variant.map_or(&decl.fields, |v| &v.fields);
        for (name, at) in args.iter().filter_map(|a| a.name.as_ref()) {
            if let Some(f) = fields.iter().find(|f| f.name == *name) {
                self.note(*at, name, Kind::Field, f.span);
            }
        }
    }

    /// The name of a type, which may come with the language.
    pub fn known_type<'n>(&self, name: &'n str, at: Span) -> &'n str {
        let all = builtins::TYPES.iter().chain(builtins::OWNERS);
        if self.notes.is_some()
            && let Some(d) = all.into_iter().find(|d| d.name() == name)
        {
            self.note(at, name, Kind::KnownType(d), Span::default());
        }
        name
    }

    /// `T`, in what is declared for any type.
    pub fn note_named(&self, name: &str, at: Span) {
        let mut all =
            self.fns.iter().map(|f| (f.span, &f.generics)).chain(self.decls.iter().map(|d| (d.span, &d.generics)));
        let around = |s: Span| s.start <= at.start && at.end <= s.end;
        if self.notes.is_some()
            && let Some((_, own)) = all.find(|(s, _)| around(*s))
            && let Some((_, to)) = own.iter().find(|(n, _)| n == name)
        {
            self.note(at, name, Kind::Type, *to);
        }
    }

    /// The types that the variables of a function have in the end.
    pub fn note_types(&mut self) {
        if self.current.is_some() || self.notes.is_none() {
            return;
        }
        let named = self.vars.iter().filter(|v| v.at.end > 0);
        let types: Vec<(usize, String)> = named.map(|v| (v.at.start, self.name(&v.ty))).collect();
        if let Some(n) = &mut self.notes {
            n.types.extend(types);
        }
    }

    /// The declarations are uses too: what an editor shows of them is the same.
    pub fn note_declarations(&self, prog: &Program) {
        for f in &prog.fns {
            let kind = match f.kind {
                FnKind::Keep => Kind::Variable,
                _ if f.owner.is_some() => Kind::Method,
                _ => Kind::Function,
            };
            self.note(f.name_span, self.text(f.name_span), kind, f.name_span);
        }
        for c in &prog.consts {
            self.note(c.name_span, &c.name, Kind::Constant, c.name_span);
        }
        for d in &prog.structs {
            let kind = if d.variants.is_some() { Kind::Enum } else { Kind::Struct };
            self.note(d.name_span, &d.name, kind, d.name_span);
            d.fields.iter().for_each(|f| self.note(f.span, &f.name, Kind::Field, f.span));
            for v in d.variants.iter().flatten() {
                self.note(v.name_span, &v.name, Kind::Variant, v.name_span);
                v.fields.iter().for_each(|f| self.note(f.span, &f.name, Kind::Field, f.span));
            }
            d.generics.iter().for_each(|(n, at)| self.note(*at, n, Kind::Type, *at));
        }
        let own = prog.fns.iter().flat_map(|f| &f.generics[f.outer.min(f.generics.len())..]);
        own.for_each(|(n, at)| self.note(*at, n, Kind::Type, *at));
    }

    // ---- what could be written here -----------------------------------------

    fn wants(&self, name: &str) -> bool {
        name == CURSOR && self.current.is_none() && self.notes.as_ref().is_some_and(|n| n.items.is_none())
    }

    fn offer(&mut self, items: Vec<Item>) {
        if let Some(n) = &mut self.notes {
            let mut seen = HashSet::new();
            n.items = Some(items.into_iter().filter(|i| seen.insert(i.name.clone())).collect());
        }
    }

    /// After the dot of a value of type `t`.
    pub fn offer_members(&mut self, t: &Ty, name: &str) {
        if !self.wants(name) {
            return;
        }
        let mut items: Vec<Item> = Vec::new();
        // It has to be tested first, and then it is what it holds.
        let t = if let Ty::Opt(inside) = t {
            items.extend(builtins::of_type(t, false).into_iter().map(|d| known(d, Kind::Known(d))));
            inside
        } else {
            t
        };
        if let Ty::Struct(s) = t {
            let decl = &self.decls[self.origin(*s)];
            if decl.variants.is_none() {
                let fields = decl.fields.iter().zip(&self.structs[*s].fields);
                items.extend(fields.map(|(f, (_, t))| Item {
                    name: f.name.clone(),
                    kind: Kind::Field,
                    shows: format!("{}: {}", f.name, self.name(t)),
                    to: f.span,
                }));
            }
            let own = self.methods.get(&Ty::Struct(self.origin(*s))).into_iter().flat_map(|m| m.values());
            let mut own: Vec<usize> = own.copied().collect();
            own.sort_unstable();
            for f in own {
                let f = &self.fns[f];
                items.push(Item {
                    name: f.name.clone(),
                    kind: Kind::Method,
                    shows: self.text(f.head).to_string(),
                    to: f.name_span,
                });
            }
        }
        let docs = builtins::of_type(t, self.is_enum(t).is_some());
        items.extend(docs.into_iter().map(|d| known(d, Kind::Known(d))));
        self.offer(items);
    }

    /// After the dot of a type.
    pub fn offer_made(&mut self, ty: &str, known_as: Option<usize>, name: &str) {
        if !self.wants(name) {
            return;
        }
        let items = match known_as {
            Some(s) => {
                let decl = &self.decls[self.origin(s)];
                match &decl.variants {
                    Some(_) if self.is_own(decl.span) => {
                        builtins::ANY_JSON.iter().map(|d| known(d, Kind::Known(d))).collect()
                    }
                    Some(list) => list
                        .iter()
                        .map(|v| Item {
                            name: v.name.clone(),
                            kind: Kind::Variant,
                            shows: self.variant_text(v),
                            to: v.name_span,
                        })
                        .collect(),
                    None => {
                        let fields: Vec<&str> = decl.fields.iter().map(|f| self.text(f.span.to(f.ty.span()))).collect();
                        let shows = format!("new({})", fields.join(", "));
                        vec![Item { name: "new".into(), kind: Kind::Method, shows, to: decl.name_span }]
                    }
                }
            }
            None => builtins::of_name(ty).iter().map(|d| known(d, Kind::Known(d))).collect(),
        };
        self.offer(items);
    }

    fn variant_text(&self, v: &crate::ast::VariantDecl) -> String {
        let fields: Vec<&str> = v.fields.iter().map(|f| self.text(f.span.to(f.ty.span()))).collect();
        if fields.is_empty() { v.name.clone() } else { format!("{}({})", v.name, fields.join(", ")) }
    }

    /// Where a type is wanted.
    pub fn offer_types(&mut self, name: &str, from: Span) {
        if self.wants(name) {
            let items = self.types_seen(from);
            self.offer(items);
        }
    }

    fn types_seen(&self, from: Span) -> Vec<Item> {
        let mut names: Vec<&String> = self.generics.keys().collect();
        names.sort();
        let named = |n: &String| Item { name: n.clone(), kind: Kind::Type, shows: n.clone(), to: Span::default() };
        let mut items: Vec<Item> = names.into_iter().map(named).collect();
        for d in self.decls.iter().filter(|d| self.sees(from, d.span, false) && !self.is_own(d.span)) {
            let (kind, word) = if d.variants.is_some() { (Kind::Enum, "enum") } else { (Kind::Struct, "struct") };
            items.push(Item { name: d.name.clone(), kind, shows: format!("{word} {}", d.name), to: d.name_span });
        }
        // A program can have a `Json` of its own.
        let own = self.decls.iter().any(|d| d.name == "Json" && !self.is_own(d.span));
        let there = |d: &&Doc| d.name() != "Json" || !own;
        items.extend(builtins::TYPES.iter().filter(there).map(|d| known(d, Kind::KnownType(d))));
        items
    }

    /// Where a value or a statement is wanted.
    pub fn offer_values(&mut self, name: &str, from: Span) {
        if !self.wants(name) {
            return;
        }
        let mut items = Vec::new();
        for scope in self.scopes.iter().rev() {
            let mut names: Vec<(&String, &usize)> = scope.iter().collect();
            names.sort();
            for (n, v) in names {
                let var = &self.vars[*v];
                if var.at.end > 0 || n == "self" {
                    let kind = if var.set_by == SetBy::Caller { Kind::Parameter } else { Kind::Variable };
                    let shows = format!("{n}: {}", self.name(&var.ty));
                    items.push(Item { name: n.clone(), kind, shows, to: var.at });
                }
            }
        }
        for (name, ty, to) in self.kept_names(from) {
            let shows = format!("{name}: {}", self.name(&ty));
            items.push(Item { name, kind: Kind::Variable, shows, to });
        }
        for (f, s) in self.fns.iter().zip(&self.sigs) {
            let private = f.name.starts_with('_');
            if f.owner.is_none() && !f.name.contains(['(', ' ']) && self.sees(from, s.name_span, private) {
                items.push(Item {
                    name: f.name.clone(),
                    kind: Kind::Function,
                    shows: self.text(f.head).to_string(),
                    to: f.name_span,
                });
            }
        }
        let mut consts: Vec<(&String, Span)> = self
            .consts
            .iter()
            .flat_map(|(n, all)| all.iter().map(move |(at, _)| (n, *at)))
            .filter(|(n, at)| self.sees(from, *at, n.starts_with('_')))
            .collect();
        consts.sort_by_key(|c| c.1.start);
        for (n, to) in consts {
            let shows = self.src.line(self.src.place(to.start).0).trim().to_string();
            items.push(Item { name: n.clone(), kind: Kind::Constant, shows, to });
        }
        items.extend(builtins::FUNCTIONS.iter().map(|d| known(d, Kind::Known(d))));
        items.extend(self.types_seen(from));
        items.extend(builtins::OWNERS.iter().map(|d| known(d, Kind::KnownType(d))));
        self.offer(items);
    }
}

fn known(d: &'static Doc, kind: Kind) -> Item {
    Item { name: d.name().to_string(), kind, shows: d.0.to_string(), to: Span::default() }
}
