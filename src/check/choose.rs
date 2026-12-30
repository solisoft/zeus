//! Enums, `match`, and an `if` that gives a value.
//!
//! An enum is a struct: the number of its variant, then slots for the values.
//! Two variants share a slot when it has the same type in both, so nothing is
//! ever read as something else. Once checked, a `match` is an `if` with its
//! `elsif`, whose last way needs no test.

use std::collections::{BTreeSet, HashMap};

use super::blocks::Give;
use super::{Checker, always, end_with, nearest};
use crate::ast::*;
use crate::diag::{Diag, Span};
use crate::ir::*;

/// What a pattern takes.
#[derive(Clone)]
enum Shape {
    Any,
    Is(Case, Vec<Shape>),
}

#[derive(Clone, PartialEq)]
enum Case {
    Variant(usize, usize),
    Nil,
    Some,
    Bool(bool),
    Text(String),
}

/// What an arm tests and names, in this order.
#[derive(Default)]
struct Found {
    tests: Vec<TExpr>,
    names: Vec<(String, Span, TExpr)>,
}

/// More would not help to understand the mistake.
const SHOWN: usize = 3;

impl Checker<'_> {
    // ---- enums --------------------------------------------------------------

    pub fn is_enum(&self, t: &Ty) -> Option<usize> {
        if let Ty::Struct(s) = t { Some(*s).filter(|s| !self.structs[*s].variants.is_empty()) } else { None }
    }

    /// Gives its fields to the enum `i`.
    pub fn variants(&mut self, i: usize, decl: &StructDecl, list: &[VariantDecl]) {
        let mut out: Vec<Variant> = Vec::new();
        for v in list {
            if !v.name.starts_with(|c: char| c.is_ascii_uppercase()) {
                self.err(Diag::new("E0207", v.name_span, "the name of a variant starts with a capital letter"));
            }
            if out.iter().any(|o| o.name == v.name) {
                self.err(Diag::new("E0207", v.name_span, format!("the variant `{}` is declared twice", v.name)));
            }
            let mut fields: Vec<(String, Ty)> = Vec::new();
            for f in &v.fields {
                if fields.iter().any(|(n, _)| *n == f.name) {
                    self.err(Diag::new("E0207", f.span, format!("the value `{}` is declared twice", f.name)));
                }
                fields.push((f.name.clone(), self.ty(&f.ty)));
            }
            out.push(Variant { name: v.name.clone(), fields, slots: Vec::new() });
        }
        if !(1..=256).contains(&out.len()) {
            let msg =
                if out.is_empty() { "an enum has at least one variant" } else { "an enum has at most 256 variants" };
            self.err(Diag::new("E0207", decl.name_span, msg));
        }
        let mut slots: Vec<(String, Ty)> = Vec::new();
        for v in &mut out {
            for (name, t) in &v.fields {
                let free = (0..slots.len()).find(|k| slots[*k].1 == *t && !v.slots.contains(k));
                let k = free.unwrap_or(slots.len());
                if k == slots.len() {
                    slots.push((name.clone(), t.clone()));
                } else if !slots[k].0.split('/').any(|n| n == name) {
                    slots[k].0.push_str(&format!("/{name}"));
                }
                v.slots.push(k);
            }
        }
        // The small ones first, next to the number of the variant.
        let size = |t: &Ty| match t {
            Ty::Bool | Ty::Byte | Ty::Int8 => 0,
            Ty::Int16 | Ty::Float16 => 1,
            Ty::Int32 | Ty::Float32 => 2,
            _ => 3,
        };
        let mut order: Vec<usize> = (0..slots.len()).collect();
        order.sort_by_key(|k| size(&slots[*k].1));
        for v in &mut out {
            v.slots.iter_mut().for_each(|k| *k = 1 + order.iter().position(|o| o == k).unwrap_or(0));
        }
        let own = &mut self.structs[i];
        own.fields = vec![("variant".into(), Ty::Byte)];
        own.fields.extend(order.into_iter().map(|k| slots[k].clone()));
        own.variants = out;
    }

    /// `Shape.Circle(2.0)`
    pub fn variant(&mut self, s: usize, (name, at): (&str, Span), args: &[Arg], span: Span) -> TExpr {
        let decl = &self.structs[s];
        let Some(k) = decl.variants.iter().position(|v| v.name == name) else {
            self.no_variant(s, name, at);
            return self.bad(span);
        };
        let (what, v) = (format!("`{}.{name}`", decl.name), decl.variants[k].clone());
        self.note_variant(s, k, at);
        self.note_arguments(s, name, args);
        let given = self.given(&v.fields, &what, args, false, span);
        self.build(s, name, given, span)
    }

    pub fn no_variant(&mut self, s: usize, name: &str, at: Span) {
        self.offer_made("", Some(s), name);
        let decl = &self.structs[s];
        let msg = format!("`{}` has no variant `{name}`", decl.name);
        if self.method_of(&Ty::Struct(s), name).is_some() {
            let d = Diag::new("E0204", at, msg).help(format!("`{name}` is a method: call it on a value, `x.{name}`"));
            return self.err(d);
        }
        let names: Vec<String> = decl.variants.iter().map(|v| v.name.clone()).collect();
        match nearest(name, names.iter().cloned()) {
            Some(near) => self.unknown("E0204", at, msg, Some(near)),
            None => self.err(Diag::new("E0204", at, msg).help(format!("it has {}", names.join(", ")))),
        }
    }

    /// A field of an enum, which only a `match` can read.
    pub fn no_enum_field(&mut self, s: usize, name: &str, at: Span) {
        let decl = &self.structs[s];
        let near =
            nearest(name, self.methods.get(&Ty::Struct(self.origin(s))).into_iter().flat_map(|m| m.keys().cloned()));
        let of = decl.variants.iter().find(|v| v.fields.iter().any(|(n, _)| n == name));
        let Some(v) = of else {
            let msg = format!("{} has no method `{name}`", decl.name);
            if near.is_none() {
                let d = self.say_json(Diag::new("E0204", at, msg), &Ty::Struct(s));
                return self.err(d);
            }
            return self.unknown("E0204", at, msg, near);
        };
        let names: Vec<&str> = v.fields.iter().map(|(n, _)| n.as_str()).collect();
        let help = format!("`{}.{}({}) => …`", decl.name, v.name, names.join(", "));
        let msg = format!("only some values of {} have a `{name}`", decl.name);
        self.err(Diag::new("E0204", at, msg).help(format!("read it in a `match`, in the arm {help}")));
    }

    /// The name of the variant of a value.
    pub fn variant_name(&mut self, s: usize, e: TExpr, span: Span) -> TExpr {
        let mut out = Vec::new();
        let e = self.hold(e, &mut out);
        let var = self.new_var("", Ty::Str, Region { lo: usize::MAX, hi: 0 }, SetBy::Program);
        let names: Vec<String> = self.structs[s].variants.iter().map(|v| v.name.clone()).collect();
        let mut ways = Vec::new();
        for (k, name) in names.into_iter().enumerate().rev() {
            let value = self.plain(TKind::Str(name), Ty::Str, span);
            let set = vec![TStmt::Set { var, path: Vec::new(), value }];
            let cond = self.is_variant(&e, k, span);
            ways = if ways.is_empty() { set } else { vec![TStmt::If { cond, then: set, els: ways }] };
        }
        out.extend(ways);
        let name = self.read(var, span);
        self.mk(TKind::Do(out, Box::new(name)), Ty::Str, Region { lo: 0, hi: 0 }, span)
    }

    pub fn is_variant(&self, e: &TExpr, k: usize, span: Span) -> TExpr {
        let number = self.plain(TKind::Field(Box::new(e.clone()), 0), Ty::Byte, span);
        let number = self.plain(TKind::Builtin(Builtin::Widen, vec![number]), Ty::Int, span);
        let k = self.plain(TKind::Int(k as i64), Ty::Int, span);
        self.plain(TKind::Bin(BinOp::Eq, Box::new(number), Box::new(k)), Ty::Bool, span)
    }

    fn logic(&self, both: bool, l: Option<TExpr>, r: TExpr) -> TExpr {
        let Some(l) = l else { return r };
        let span = l.span.to(r.span);
        let (l, r) = (Box::new(l), Box::new(r));
        self.plain(if both { TKind::And(l, r) } else { TKind::Or(l, r) }, Ty::Bool, span)
    }

    // ---- == on structs and enums --------------------------------------------

    /// Are two values of a struct, or of an enum, the same in every field?
    pub fn same_fields(&mut self, s: usize, op: BinOp, l: TExpr, r: TExpr, span: Span) -> TExpr {
        let mut out = Vec::new();
        let (l, r) = (self.hold(l, &mut out), self.hold(r, &mut out));
        let decl = self.structs[s].clone();
        let field = |c: &Self, e: &TExpr, i: usize| {
            c.mk(TKind::Field(Box::new(e.clone()), i), decl.fields[i].1.clone(), e.reg, span)
        };
        let mut all = None;
        if decl.variants.is_empty() {
            for i in 0..decl.fields.len() {
                let one = self.equal(field(self, &l, i), field(self, &r, i), span);
                all = Some(self.logic(true, all, one));
            }
        } else {
            all = Some(self.equal(field(self, &l, 0), field(self, &r, 0), span));
            for (k, v) in decl.variants.iter().enumerate().filter(|(_, v)| !v.slots.is_empty()) {
                let mut same = None;
                for &i in &v.slots {
                    let one = self.equal(field(self, &l, i), field(self, &r, i), span);
                    same = Some(self.logic(true, same, one));
                }
                let other = self.plain(TKind::Not(Box::new(self.is_variant(&l, k, span))), Ty::Bool, span);
                let fine = same.map(|same| self.logic(false, Some(other), same));
                all = fine.map(|fine| self.logic(true, all, fine));
            }
        }
        let all = all.unwrap_or_else(|| self.plain(TKind::Bool(true), Ty::Bool, span));
        let answer = if op == BinOp::Ne { self.plain(TKind::Not(Box::new(all)), Ty::Bool, span) } else { all };
        self.plain(TKind::Do(out, Box::new(answer)), Ty::Bool, span)
    }

    pub fn equal(&mut self, l: TExpr, r: TExpr, span: Span) -> TExpr {
        if matches!(l.ty, Ty::Opt(_)) {
            self.same_or_nil(BinOp::Eq, l, r, span)
        } else {
            self.bin(BinOp::Eq, l, r, span)
        }
    }

    // ---- match --------------------------------------------------------------

    pub fn matching(&mut self, on: &Expr, arms: &[Arm], span: Span, out: &mut Vec<TStmt>) {
        let value = self.value(on, None);
        let ty = value.ty.clone();
        // A guard could change the variable that the arms look at.
        let value = self.hold(value, out);
        let mut sound = ty != Ty::Error;
        let (mut above, mut no_nil) = (Vec::new(), false);
        let (mut made, mut after) = (Vec::new(), None::<BTreeSet<usize>>);
        for arm in arms {
            let mut found = Found::default();
            let value = if no_nil { self.inner(value.clone()) } else { value.clone() };
            let mut shapes = Vec::new();
            for pat in &arm.pats {
                let mut one = Found::default();
                let shape = self.pattern(pat, value.clone(), &mut one);
                shapes.push((pat, shape.map(|s| if no_nil { Shape::Is(Case::Some, vec![s]) } else { s })));
                if arm.pats.len() == 1 {
                    found = one;
                    break;
                }
                if let Some((name, at, _)) = one.names.first() {
                    let msg = format!("`{name}` would have no value when it is another pattern of this arm");
                    self.err(Diag::new("E0216", *at, msg).help("write `_`, or an arm for each pattern"));
                    sound = false;
                }
                // Nothing to test: this one takes all.
                let test = one.tests.into_iter().fold(None, |all, t| Some(self.logic(true, all, t)));
                let test = test.unwrap_or_else(|| self.plain(TKind::Bool(true), Ty::Bool, pat.span));
                found.tests = vec![self.logic(false, found.tests.pop(), test)];
            }
            let nil = arm.pats.iter().any(|p| matches!(p.kind, PatKind::Nil));
            no_nil |= arm.guard.is_none() && nil && matches!(ty, Ty::Opt(_));
            let own = above.len();
            for (pat, shape) in shapes {
                match shape {
                    None => sound = false,
                    Some(shape) if sound => {
                        if self.left(&above, std::slice::from_ref(&shape), std::slice::from_ref(&ty)).is_none() {
                            let msg = if arm.pats.len() == 1 {
                                "this arm never runs: the ones above take all its values"
                            } else {
                                "this pattern takes nothing: the ones before take all its values"
                            };
                            self.err(Diag::new("E0216", pat.span, msg).help("remove it, or put it first"));
                        } else {
                            above.push(vec![shape]);
                        }
                    }
                    Some(_) => {}
                }
            }
            if arm.guard.is_some() {
                above.truncate(own);
            }

            self.scopes.push(HashMap::new());
            let mut first = Vec::new();
            for (name, at, value) in found.names {
                let var = self.bind(&name, at, value.ty.clone(), value.reg, SetBy::Pattern);
                first.push(TStmt::Set { var, path: Vec::new(), value });
            }
            let mut test = found.tests.into_iter().fold(None, |all, t| Some(self.logic(true, all, t)));
            let mut more = BTreeSet::new();
            if let Some(guard) = &arm.guard {
                let guard = self.cond(guard);
                more = self.facts(&guard).0;
                let at = guard.span;
                let guard = self.plain(TKind::Do(std::mem::take(&mut first), Box::new(guard)), Ty::Bool, at);
                test = Some(self.logic(true, test, guard));
            }
            let before = self.known.clone();
            self.known.extend(more);
            first.extend(self.block(&arm.body));
            self.scopes.pop();
            let known = std::mem::replace(&mut self.known, before);
            if !leaves(&first) {
                after = Some(after.map_or(known.clone(), |a| &a & &known));
            }
            made.push((test, first));
        }
        if let Some(after) = after {
            self.known = after;
        }
        if sound {
            self.forgotten(above, &ty, on, span);
        }
        // Every value goes somewhere, so what the last arm would test is true.
        let mut ways: Option<Vec<TStmt>> = None;
        for (test, body) in made.into_iter().rev() {
            ways = Some(match (test, ways) {
                (Some(cond), Some(els)) => vec![TStmt::If { cond, then: body, els }],
                (_, _) => body,
            });
        }
        out.extend(ways.unwrap_or_default());
    }

    fn forgotten(&mut self, mut above: Vec<Vec<Shape>>, ty: &Ty, on: &Expr, span: Span) {
        let mut missing = Vec::new();
        while let Some(row) = self.left(&above, &[Shape::Any], std::slice::from_ref(ty)) {
            missing.push(self.show(&row[0]));
            above.push(row);
            if missing.len() > SHOWN {
                break;
            }
        }
        let Some(first) = missing.first().cloned() else { return };
        let at = Span::new(span.start, on.span.end);
        let d = if first == "_" {
            let msg = format!("this `match` does not say what to do with every {}", self.name(ty));
            Diag::new("E0216", at, msg).help("end it with `_ => …`, for all the others")
        } else {
            let more = missing.len() > SHOWN;
            missing.truncate(SHOWN);
            let names: Vec<String> = missing.iter().map(|m| format!("`{m}`")).collect();
            let and = if more { " and others" } else { "" };
            Diag::new("E0216", at, format!("this `match` forgets {}{and}", names.join(", ")))
                .help(format!("add an arm, `{first} => …`, or `_ => …` for all the others"))
        };
        self.err(d);
    }

    /// What `value` must be for a pattern. `None` after an error.
    fn pattern(&mut self, p: &Pat, value: TExpr, found: &mut Found) -> Option<Shape> {
        let ty = value.ty.clone();
        match &p.kind {
            PatKind::Any => return Some(Shape::Any),
            PatKind::Bind(name) => {
                if found.names.iter().any(|(n, ..)| n == name) {
                    self.err(Diag::new("E0207", p.span, format!("`{name}` is twice in this pattern")));
                    return None;
                }
                if self.lookup(name).is_some() {
                    let msg = format!("`{name}` already exists here, and a name in a pattern is a new variable");
                    let new = if name == "x" { "y" } else { "x" };
                    let help = format!("choose another name, or compare: `{new} if {new} == {name}`");
                    self.err(Diag::new("E0207", p.span, msg).help(help));
                    // The body can use it.
                    found.names.push((name.clone(), p.span, value));
                    return None;
                }
                found.names.push((name.clone(), p.span, value));
                return Some(Shape::Any);
            }
            _ => {}
        }
        if let Ty::Opt(_) = ty {
            let there = self.is_there(&value, p.span);
            if matches!(p.kind, PatKind::Nil) {
                found.tests.push(self.plain(TKind::Not(Box::new(there)), Ty::Bool, p.span));
                return Some(Shape::Is(Case::Nil, Vec::new()));
            }
            found.tests.push(there);
            let inside = self.pattern(p, self.inner(value), found)?;
            return Some(Shape::Is(Case::Some, vec![inside]));
        }
        match &p.kind {
            PatKind::Nil => {
                if ty != Ty::Error {
                    let msg = format!("this arm never runs: {} is never nil", self.name(&ty));
                    self.err(Diag::new("E0215", p.span, msg).help("remove it"));
                }
                None
            }
            PatKind::Value(e) => {
                let e = self.value(e, Some(&ty));
                let case = match super::fold(&e) {
                    Some(TKind::Bool(b)) => Case::Bool(b),
                    Some(kind) => Case::Text(format!("{kind:?}")),
                    None => {
                        self.err(Diag::new("E0202", p.span, "a text in a pattern is written in full"));
                        return None;
                    }
                };
                let msg = format!("{} is needed here, and this is {}", self.name(&ty), self.name(&e.ty));
                let before = self.diags.len();
                let test = self.bin(BinOp::Eq, value, e, p.span);
                if test.ty == Ty::Error {
                    if self.diags.len() > before {
                        self.diags.truncate(before);
                        self.err(Diag::new("E0202", p.span, msg));
                    }
                    return None;
                }
                found.tests.push(test);
                Some(Shape::Is(case, Vec::new()))
            }
            PatKind::Variant { owner, name, fields } => {
                let named = self.struct_named(&owner.0, owner.1);
                let Some(s) = named else {
                    self.no_type(&owner.0, &[], owner.1);
                    return self.anyway(fields, found);
                };
                // `Result.Ok(x)` is a value of `Result<Int>` too.
                let s = match ty {
                    Ty::Struct(t) if self.origin(t) == s => t,
                    _ => s,
                };
                if self.structs[s].variants.is_empty() || ty != Ty::Struct(s) {
                    if ty != Ty::Error {
                        let msg = format!("{} is needed here, and this is {}", self.name(&ty), owner.0);
                        self.err(Diag::new("E0202", owner.1, msg));
                    }
                    return self.anyway(fields, found);
                }
                let Some(k) = self.structs[s].variants.iter().position(|v| v.name == name.0) else {
                    self.no_variant(s, &name.0, name.1);
                    return self.anyway(fields, found);
                };
                let v = self.structs[s].variants[k].clone();
                self.note_variant(s, k, name.1);
                found.tests.push(self.is_variant(&value, k, p.span));
                let Some(fields) = fields else {
                    return Some(Shape::Is(Case::Variant(s, k), vec![Shape::Any; v.fields.len()]));
                };
                if fields.len() != v.fields.len() {
                    let (n, all) = (v.fields.len(), vec!["_"; v.fields.len()].join(", "));
                    let msg = format!(
                        "`{}.{}` holds {n} value{}, and this pattern has {}",
                        owner.0,
                        name.0,
                        if n == 1 { "" } else { "s" },
                        fields.len()
                    );
                    let help = match n {
                        0 => format!("write `{}.{}`", owner.0, name.0),
                        _ => format!("write `_` for the ones you do not need: `{}.{}({all})`", owner.0, name.0),
                    };
                    self.err(Diag::new("E0203", p.span, msg).help(help));
                    return self.anyway(&Some(fields.clone()), found);
                }
                let mut inside = Vec::new();
                for ((p, (_, t)), slot) in fields.iter().zip(&v.fields).zip(&v.slots) {
                    let part = self.mk(TKind::Field(Box::new(value.clone()), *slot), t.clone(), value.reg, p.span);
                    inside.push(self.pattern(p, part, found));
                }
                Some(Shape::Is(Case::Variant(s, k), inside.into_iter().collect::<Option<_>>()?))
            }
            PatKind::Any | PatKind::Bind(_) => Some(Shape::Any),
        }
    }

    /// The names of a pattern that is wrong exist all the same for its arm.
    fn anyway(&mut self, fields: &Option<Vec<Pat>>, found: &mut Found) -> Option<Shape> {
        for p in fields.iter().flatten() {
            self.pattern(p, self.bad(p.span), found);
        }
        None
    }

    // ---- what the arms forget -----------------------------------------------

    /// Values that `row` takes and that no row above does. A row has one shape
    /// for each type.
    fn left(&self, above: &[Vec<Shape>], row: &[Shape], types: &[Ty]) -> Option<Vec<Shape>> {
        let (Some(first), Some(ty)) = (row.first(), types.first()) else { return above.is_empty().then(Vec::new) };
        let one = |case: &Case, inside: &[Shape]| {
            let mut types: Vec<Ty> = types[1..].to_vec();
            types.splice(0..0, self.inside(case, ty));
            let n = inside.len();
            let open = |r: &[Shape]| match &r[0] {
                Shape::Any => Some([&vec![Shape::Any; n], &r[1..]].concat()),
                Shape::Is(c, s) => (c == case).then(|| [s, &r[1..]].concat()),
            };
            let above: Vec<Vec<Shape>> = above.iter().filter_map(|r| open(r)).collect();
            let mut found = self.left(&above, &[inside, &row[1..]].concat(), &types)?;
            let rest = found.split_off(n);
            Some([vec![Shape::Is(case.clone(), found)], rest].concat())
        };
        if let Shape::Is(case, inside) = first {
            return one(case, inside);
        }
        let told = above.iter().any(|r| matches!(r[0], Shape::Is(..)));
        let all = match ty {
            Ty::Struct(s) => (0..self.structs[*s].variants.len()).map(|k| Case::Variant(*s, k)).collect(),
            Ty::Opt(_) => vec![Case::Nil, Case::Some],
            Ty::Bool => vec![Case::Bool(true), Case::Bool(false)],
            _ => Vec::new(),
        };
        if told && !all.is_empty() {
            return all.iter().find_map(|c| one(c, &vec![Shape::Any; self.inside(c, ty).len()]));
        }
        let others = above.iter().filter(|r| matches!(r[0], Shape::Any)).map(|r| r[1..].to_vec()).collect::<Vec<_>>();
        let rest = self.left(&others, &row[1..], &types[1..])?;
        Some([vec![Shape::Any], rest].concat())
    }

    /// The types of what a value holds.
    fn inside(&self, case: &Case, ty: &Ty) -> Vec<Ty> {
        match (case, ty) {
            (Case::Variant(s, k), _) => self.structs[*s].variants[*k].fields.iter().map(|(_, t)| t.clone()).collect(),
            (Case::Some, Ty::Opt(t)) => vec![(**t).clone()],
            _ => Vec::new(),
        }
    }

    fn show(&self, s: &Shape) -> String {
        match s {
            Shape::Any => "_".into(),
            Shape::Is(Case::Nil, _) => "nil".into(),
            Shape::Is(Case::Some, inside) => self.show(&inside[0]),
            Shape::Is(Case::Bool(b), _) => b.to_string(),
            Shape::Is(Case::Text(t), _) => t.clone(),
            Shape::Is(Case::Variant(s, k), inside) => {
                let (decl, inside) = (&self.structs[*s], inside.iter().map(|s| self.show(s)).collect::<Vec<_>>());
                let values = if inside.is_empty() { String::new() } else { format!("({})", inside.join(", ")) };
                format!("{}.{}{values}", decl.name, decl.variants[*k].name)
            }
        }
    }

    // ---- values -------------------------------------------------------------

    /// `x = if …` or `x = match …`: a statement whose ways all give a value, or
    /// leave.
    pub fn choice(&mut self, s: &Stmt, want: Option<&Ty>, span: Span) -> TExpr {
        let mut body = vec![s.clone()];
        end_with(&mut body, &StmtKind::Give);
        let outer = self.give.replace(Give::Choice { var: None, want: want.cloned() });
        let before = self.diags.len();
        let out = self.block(&body);
        let gave = std::mem::replace(&mut self.give, outer);
        let var = if let Some(Give::Choice { var, .. }) = gave { var } else { None };
        let whole = |v: usize| {
            always(&out, &|s| match s {
                TStmt::Set { var, .. } => *var == v,
                s => matches!(s, TStmt::Return(_) | TStmt::Break | TStmt::Next),
            })
        };
        if let Some(v) = var.filter(|v| whole(*v)) {
            let value = self.read(v, span);
            let (ty, reg) = (value.ty.clone(), value.reg);
            return self.mk(TKind::Do(out, Box::new(value)), ty, reg, span);
        }
        if self.diags.len() == before {
            let word = match s.kind {
                StmtKind::Match { .. } => "match",
                StmtKind::Group(_) => "case",
                StmtKind::Try { .. } => "try",
                _ => "if",
            };
            let help = match word {
                "try" => "its lines end with one, and so do those of its `catch`: a `finally` gives none",
                _ => "every way must end with one: an `if` or a `case` needs an `else`",
            };
            self.err(Diag::new("E0205", span, format!("this `{word}` can end without a value")).help(help));
        }
        self.bad(span)
    }
}

/// Do these statements always go somewhere else than to the next one?
pub fn leaves(b: &[TStmt]) -> bool {
    always(b, &|s| matches!(s, TStmt::Return(_) | TStmt::Break | TStmt::Next))
}
