//! Values that hold others: whether two are the same, and their texts. What goes
//! through items is written in Zeus, in `prelude.zs`.

use super::Checker;
use crate::ast::BinOp;
use crate::diag::Span;
use crate::ir::*;
use crate::natives;

impl Checker<'_> {
    /// Calls a function of the compiler with these types.
    pub fn own(&mut self, name: &str, types: &[&Ty], args: Vec<TExpr>, ret: Ty, span: Span) -> TExpr {
        let unknown = TExpr { kind: TKind::Error, ty: ret.clone(), reg: Region::NONE, span };
        let Some(f) = self.fns.iter().rposition(|f| f.name == name) else { return unknown };
        let decl = &self.fns[f];
        let types = types.iter().copied().chain([&Ty::Void]);
        let types = decl.generics.iter().zip(types).map(|((n, _), t)| (n.clone(), Some(t.clone()))).collect();
        let Some(version) = self.version(f, decl, &types, span) else { return unknown };
        self.calls.push(version);
        self.mk(TKind::Call(version, args), ret, self.fresh(), span)
    }

    /// `==` on two arrays or on two hashes.
    pub fn same_items(&mut self, op: BinOp, l: TExpr, r: TExpr, span: Span) -> TExpr {
        let ty = l.ty.clone();
        let same = match &ty {
            Ty::Array(t) if t.is_whole() || **t == Ty::Bool => {
                let size = match **t {
                    Ty::Int => 8,
                    Ty::Int32 => 4,
                    Ty::Int16 => 2,
                    _ => 1,
                };
                let size = self.plain(TKind::Int(size), Ty::Int, span);
                self.native(&natives::SAME, vec![l, r, size], span)
            }
            Ty::Array(t) => self.own("(same_items)", &[t], vec![l, r], Ty::Bool, span),
            Ty::Hash(k, v) => self.own("(same_pairs)", &[k, v], vec![l, r], Ty::Bool, span),
            _ => self.bad(span),
        };
        if op == BinOp::Ne { self.plain(TKind::Not(Box::new(same)), Ty::Bool, span) } else { same }
    }

    /// What `print` writes, and `#{…}`.
    pub fn text_of(&mut self, e: TExpr) -> TExpr {
        // `T?` in an array: elsewhere, a program says what it wants for nil.
        let e = if self.is_own(e.span) { e } else { self.present(e) };
        let (ty, span) = (e.ty.clone(), e.span);
        match &ty {
            Ty::Str | Ty::Error => e,
            t if is_simple(t) => {
                let e = self.wide(e);
                self.effects.allocates = true;
                self.mk(TKind::Builtin(Builtin::ToStr, vec![e]), Ty::Str, self.fresh(), span)
            }
            t if t.lanes().is_some() => {
                let lanes = self.lanes_array(e, span);
                self.joined(lanes, span)
            }
            Ty::Array(t) if is_simple(t) || **t == Ty::Str => self.joined(e, span),
            Ty::Array(t) => {
                let by = self.literal(", ", span);
                let items = self.own("(join)", &[t], vec![e, by], Ty::Str, span);
                self.bracketed(items, span)
            }
            Ty::Hash(k, v) => self.own("(pairs)", &[k, v], vec![e], Ty::Str, span),
            Ty::Opt(t) => self.own("(perhaps)", &[t], vec![e], Ty::Str, span),
            Ty::Struct(_) => match self.says(&ty, "to_s") {
                Some(f) => self.call_function(f, "to_s", &[], Some(e), span),
                None => self.inspected(e),
            },
            _ => self.bad(span),
        }
    }

    /// The same, where a text has its quotes: `x.inspect`.
    pub fn inspected(&mut self, e: TExpr) -> TExpr {
        let (ty, span) = (e.ty.clone(), e.span);
        match &ty {
            Ty::Str => self.native(&natives::QUOTE, vec![e], span),
            Ty::Array(t) if is_simple(t) => self.joined(e, span),
            Ty::Array(t) => self.own("(items_inside)", &[t], vec![e], Ty::Str, span),
            Ty::Hash(k, v) => self.own("(pairs_inside)", &[k, v], vec![e], Ty::Str, span),
            Ty::Opt(t) => self.own("(perhaps_inside)", &[t], vec![e], Ty::Str, span),
            Ty::Struct(s) => match self.says(&ty, "inspect") {
                Some(f) => self.call_function(f, "inspect", &[], Some(e), span),
                None if self.is_own(span) => self.written_out(*s, e, span),
                None => self.own("(whole)", &[&ty], vec![e], Ty::Str, span),
            },
            _ => self.text_of(e),
        }
    }

    /// The method of a struct that gives its text better than its fields do.
    fn says(&mut self, ty: &Ty, method: &str) -> Option<usize> {
        let f = self.method_of(ty, method)?;
        let s = &self.sigs[f];
        (s.ret == Ty::Str && s.params.is_empty() && self.changes_of(f, Some(ty)).is_empty()).then_some(f)
    }

    /// Is it in one of the files that come with the compiler?
    pub fn is_own(&self, span: Span) -> bool {
        self.src.files[self.src.file(span.start)].own
    }

    pub fn literal(&self, s: &str, span: Span) -> TExpr {
        self.mk(TKind::Str(s.to_string()), Ty::Str, Region { lo: 0, hi: 0 }, span)
    }

    fn concat(&mut self, parts: Vec<TExpr>, span: Span) -> TExpr {
        self.effects.allocates = true;
        self.mk(TKind::Concat(parts), Ty::Str, self.fresh(), span)
    }

    /// An array of numbers or of texts.
    fn joined(&mut self, e: TExpr, span: Span) -> TExpr {
        let by = self.literal(", ", span);
        let items = self.join_with(e, by, span);
        self.bracketed(items, span)
    }

    fn bracketed(&mut self, items: TExpr, span: Span) -> TExpr {
        let parts = vec![self.literal("[", span), items, self.literal("]", span)];
        self.concat(parts, span)
    }

    /// `Point(x: 1, name: "a")` or `Shape.Circle(1.5)`
    fn written_out(&mut self, s: usize, e: TExpr, span: Span) -> TExpr {
        let mut out = Vec::new();
        let e = self.hold(e, &mut out);
        let decl = self.structs[s].clone();
        let name = self.structs[self.origin(s)].name.clone();
        let field =
            |c: &Self, i: usize| c.mk(TKind::Field(Box::new(e.clone()), i), decl.fields[i].1.clone(), e.reg, span);
        if decl.variants.is_empty() {
            let mut parts = vec![self.literal(&format!("{name}("), span)];
            for (i, (field_name, _)) in decl.fields.iter().enumerate() {
                let comma = if i > 0 { ", " } else { "" };
                parts.push(self.literal(&format!("{comma}{field_name}: "), span));
                let value = field(self, i);
                parts.push(self.inspected(value));
            }
            parts.push(self.literal(")", span));
            let whole = self.concat(parts, span);
            return self.after(out, whole);
        }
        let var = self.new_var("", Ty::Str, self.fresh(), SetBy::Program);
        let mut ways = Vec::new();
        for (k, v) in decl.variants.iter().enumerate().rev() {
            let mut parts = vec![self.literal(&format!("{name}.{}", v.name), span)];
            for (n, &i) in v.slots.iter().enumerate() {
                parts.push(self.literal(if n > 0 { ", " } else { "(" }, span));
                let value = field(self, i);
                parts.push(self.inspected(value));
            }
            if parts.len() > 1 {
                parts.push(self.literal(")", span));
            }
            let whole = self.concat(parts, span);
            let then = vec![self.set(var, whole)];
            let cond = self.is_variant(&e, k, span);
            ways = if ways.is_empty() { then } else { vec![TStmt::If { cond, then, els: ways }] };
        }
        out.extend(ways);
        let text = self.read(var, span);
        self.after(out, text)
    }
}

/// Has it one text only, with or without quotes?
fn is_simple(t: &Ty) -> bool {
    t.is_number() || *t == Ty::Bool
}
