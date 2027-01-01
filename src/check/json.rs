//! `JSON.parse` and `JSON.stringify`. Each type has a reader and a writer of its
//! own, so no value goes through another form. Those of a struct and of an enum
//! are made here. The rest is written in Zeus, in `json.zs`.

use super::Checker;
use super::library::meant;
use crate::ast::*;
use crate::diag::{Diag, Span};
use crate::ir::*;

const HAS: [&str; 2] = ["parse", "stringify"];

/// The text that is read, and the array that says where: see `json.zs`.
struct Reader {
    text: TExpr,
    state: TExpr,
}

impl Checker<'_> {
    pub fn json(&mut self, (name, at): (&str, Span), args: &[Arg], want: Option<&Ty>, span: Span) -> TExpr {
        if self.is_own(at) {
            return self.json_step(name, args, want, span);
        }
        if let Some(Arg { name: Some((_, s)), .. }) = args.iter().find(|a| a.name.is_some()) {
            self.err(Diag::new("E0101", *s, "only `Struct.new` and `with` take named arguments"));
        }
        if !HAS.contains(&name) {
            args.iter().for_each(|a| drop(self.expr(&a.value, None)));
            let mut d = Diag::new("E0204", at, format!("`JSON` has no method `{name}`"));
            d = d.help(format!("it has {}", HAS.join(" and ")));
            if let Some(n) = meant(name, &HAS) {
                d = d.fix(at, n, false);
            }
            self.err(d);
            return self.bad(span);
        }
        if !self.count(&format!("`JSON.{name}`"), 1, args.len(), span) {
            args.iter().for_each(|a| drop(self.expr(&a.value, None)));
            return self.bad(span);
        }
        if name == "parse" { self.parse(&args[0].value, want, span) } else { self.stringify(&args[0].value, span) }
    }

    /// Is it `JSON`, and not something that the program gives this name to?
    pub fn is_json(&self, e: &Expr) -> bool {
        matches!(&e.kind, ExprKind::Name(n) if n == "JSON")
            && !self.consts.contains_key("JSON")
            && self.struct_names.of("JSON").is_empty()
    }

    /// The type `Json`, unless the program has one of its own.
    pub fn any_json(&self) -> Option<Ty> {
        self.struct_names.of("Json").iter().copied().find(|s| self.is_own(self.structs[*s].span)).map(Ty::Struct)
    }

    /// What to do with a `Json` where another type is needed.
    pub fn say_json(&self, d: Diag, t: &Ty) -> Diag {
        if self.any_json().as_ref() != Some(t) {
            return d;
        }
        d.help("say what the text has, `let x: User = JSON.parse(text)`, or go through the `Json` with `match`")
    }

    /// The type that is needed here says what to read.
    fn parse(&mut self, text: &Expr, want: Option<&Ty>, span: Span) -> TExpr {
        let text = self.typed(text, &Ty::Str);
        let Some(t) = want.cloned().or_else(|| self.any_json()) else {
            let help = self.as_declared("write it as `let x: Point = JSON.parse(text)`, with the type to read");
            self.err(Diag::new("E0212", span, "nothing says here what to read").help(help));
            return self.bad(span);
        };
        if text.ty == Ty::Error || !self.has_json(&t, span) {
            return TExpr { ty: t, ..self.bad(span) };
        }
        let mut out = Vec::new();
        let text = self.hold(text, &mut out);
        let at = self.plain(TKind::Builtin(Builtin::Here, Vec::new()), Ty::Int, span);
        let state = self.own("(reader)", &[], vec![at], Ty::Array(Box::new(Ty::Int)), span);
        let r = Reader { state: self.hold(state, &mut out), text };
        let value = self.read_json(&t, &r, span);
        let value = self.hold(value, &mut out);
        out.push(TStmt::Expr(self.step("(at_end)", &r, Vec::new(), Ty::Void, span)));
        self.after(out, value)
    }

    fn stringify(&mut self, value: &Expr, span: Span) -> TExpr {
        let value = self.value(value, None);
        if !self.has_json(&value.ty, value.span) {
            return TExpr { ty: Ty::Str, ..self.bad(span) };
        }
        let mut out = Vec::new();
        let value = self.hold(value, &mut out);
        let w = self.own("(writer)", &[], Vec::new(), Ty::Array(Box::new(Ty::Byte)), span);
        let w = self.hold(w, &mut out);
        self.write_json(value, &w, &mut out, span);
        let text = self.as_text(w, span);
        self.after(out, text)
    }

    fn as_text(&mut self, w: TExpr, span: Span) -> TExpr {
        let reg = w.reg;
        self.mk(TKind::Builtin(Builtin::AsText, vec![w]), Ty::Str, reg, span)
    }

    /// Can JSON hold this type? Reports it if not. One that is not known is no
    /// error here, and has no code either.
    fn has_json(&mut self, t: &Ty, span: Span) -> bool {
        let mut left = vec![t.clone()];
        let mut seen = Vec::new();
        while let Some(t) = left.pop() {
            match t {
                Ty::Error => return false,
                Ty::Array(t) | Ty::Opt(t) => left.push(*t),
                Ty::Hash(_, t) => left.push(*t),
                Ty::Struct(s) if !seen.contains(&s) => {
                    seen.push(s);
                    let s = &self.structs[s];
                    left.extend(s.fields.iter().chain(s.variants.iter().flat_map(|v| &v.fields)).map(|f| f.1.clone()));
                }
                t if t.lanes().is_some() => {
                    let msg = format!("JSON has nothing for {}", self.name(&t));
                    self.err(Diag::new("E0202", span, msg).help("`.to_a` gives an array of its lanes"));
                    return false;
                }
                _ => {}
            }
        }
        true
    }

    // ---- in the functions of the compiler -----------------------------------

    /// `JSON.read(t, r)`, or `JSON.peek(t, r)`: what a type needs, or another
    /// function. The first lines of `json.zs` say what each one is.
    fn json_step(&mut self, name: &str, args: &[Arg], want: Option<&Ty>, span: Span) -> TExpr {
        let given: Vec<&Expr> = args.iter().map(|a| &a.value).collect();
        if let Some(f) =
            self.fns.iter().rposition(|f| f.name.strip_prefix('(').is_some_and(|n| n[..n.len() - 1] == *name))
        {
            return self.call_function(f, name, &given, None, span);
        }
        let mut values: Vec<TExpr> = given.iter().map(|a| self.value(a, None)).collect();
        let Some(last) = values.pop() else { return self.bad(span) };
        let builtin = |c: &mut Self, b, all, t| c.plain(TKind::Builtin(b, all), t, span);
        let mut out = Vec::new();
        match (name, &values[..]) {
            ("as_text", []) => return self.as_text(last, span),
            ("plain", [t]) => return builtin(self, Builtin::Plain, vec![t.clone(), last], Ty::Int),
            ("fail", [message]) => return builtin(self, Builtin::FailAt, vec![message.clone(), last], Ty::Void),
            ("append", [w]) => {
                self.effects.allocates = true;
                return builtin(self, Builtin::Append, vec![w.clone(), last], Ty::Void);
            }
            ("read" | "fields", [text]) => {
                let r = Reader { text: text.clone(), state: last };
                return match want {
                    Some(Ty::Struct(s)) if name == "fields" => self.read_struct(*s, &r, span),
                    Some(t) if name == "read" => self.read_json(t, &r, span),
                    _ => self.bad(span),
                };
            }
            // The name of a key is a text, which is read already.
            ("key", [text, state]) => {
                let r = Reader { text: text.clone(), state: state.clone() };
                return match want {
                    Some(Ty::Int) => self.step("(key_number)", &r, vec![last], Ty::Int, span),
                    _ => last,
                };
            }
            ("write", [w]) => self.write_json(last, w, &mut out, span),
            ("write_key", [w]) => {
                let quote = if last.ty == Ty::Int { "\"" } else { "" };
                self.put(quote, w, &mut out, span);
                self.write_json(last, w, &mut out, span);
                self.put(&format!("{quote}:"), w, &mut out, span);
            }
            ("write_fields", [w]) => {
                let Ty::Struct(s) = last.ty else { return self.bad(span) };
                self.write_struct(s, last, w, &mut out, span);
            }
            _ => return self.bad(span),
        }
        let nothing = self.plain(TKind::Nothing, Ty::Void, span);
        self.after(out, nothing)
    }

    // ---- reading ------------------------------------------------------------

    /// Calls a function of `json.zs` that goes on in the text.
    fn step(&mut self, name: &str, r: &Reader, more: Vec<TExpr>, t: Ty, span: Span) -> TExpr {
        self.step_for(name, &[], r, more, t, span)
    }
    /// What it gives can have parts of the text.
    fn step_for(&mut self, name: &str, types: &[&Ty], r: &Reader, more: Vec<TExpr>, t: Ty, span: Span) -> TExpr {
        let args = [r.text.clone(), r.state.clone()].into_iter().chain(more).collect();
        let e = self.own(name, types, args, t, span);
        self.mk(e.kind, e.ty, self.fresh().join(r.text.reg), span)
    }

    fn read_json(&mut self, t: &Ty, r: &Reader, span: Span) -> TExpr {
        let one = |c: &mut Self, name: &str, t: Ty| c.step(name, r, Vec::new(), t, span);
        match t {
            Ty::Bool => one(self, "(read_bool)", Ty::Bool),
            Ty::Str => one(self, "(read_text)", Ty::Str),
            Ty::Float => one(self, "(read_float)", Ty::Float),
            Ty::Float32 | Ty::Float16 => {
                let x = one(self, "(read_float)", Ty::Float);
                self.plain(TKind::Builtin(Builtin::ToFloat, vec![x]), t.clone(), span)
            }
            t if t.is_whole() => {
                let (low, high) = t.ends().unwrap_or((i64::MIN, i64::MAX));
                let ends = [low, high].map(|n| self.plain(TKind::Int(n), Ty::Int, span));
                let x = self.step("(read_int)", r, ends.into(), Ty::Int, span);
                if *t == Ty::Int { x } else { self.plain(TKind::Builtin(Builtin::Narrow, vec![x]), t.clone(), span) }
            }
            Ty::Opt(inside) => {
                let var = self.new_var("", t.clone(), self.fresh().join(r.text.reg), SetBy::Program);
                let nil = one(self, "(is_null)", Ty::Bool);
                let cond = self.plain(TKind::Not(Box::new(nil)), Ty::Bool, span);
                let there = self.read_json(inside, r, span);
                let then = vec![self.set(var, self.some(there))];
                let out = vec![self.set(var, self.nil(inside, span)), TStmt::If { cond, then, els: Vec::new() }];
                self.after(out, self.read(var, span))
            }
            Ty::Array(of) => self.step_for("(read_items)", &[of], r, Vec::new(), t.clone(), span),
            Ty::Hash(k, v) => self.step_for("(read_pairs)", &[k, v], r, Vec::new(), t.clone(), span),
            Ty::Struct(_) if self.any_json().as_ref() == Some(t) => one(self, "(read_any)", t.clone()),
            Ty::Struct(_) => self.step_for("(read_whole)", &[t], r, Vec::new(), t.clone(), span),
            _ => self.bad(span),
        }
    }

    fn read_struct(&mut self, s: usize, r: &Reader, span: Span) -> TExpr {
        let decl = self.structs[s].clone();
        let mut out = Vec::new();
        if decl.variants.is_empty() {
            let given = self.read_fields(&decl.fields, r, &mut out, span);
            let value = self.build(s, "new", given, span);
            return self.after(out, value);
        }
        // Those with values start with a `{`: see `read_variant`.
        let (mut names, mut places) = (String::new(), Vec::new());
        for v in &decl.variants {
            places.push(names.len() as i64);
            names.push_str(if v.fields.is_empty() { "" } else { "{" });
            names.push_str(&v.name);
            names.push('"');
        }
        let names = self.literal(&names, span);
        let which = self.step("(read_variant)", r, vec![names], Ty::Int, span);
        let which = self.hold(which, &mut out);
        let var = self.new_var("", Ty::Struct(s), self.fresh().join(r.text.reg), SetBy::Program);
        let mut ways = Vec::new();
        for (v, place) in decl.variants.iter().zip(places).rev() {
            let (mut then, mut given) = (Vec::new(), Vec::new());
            let mut cond = self.is_number(&which, place, span);
            let end = TStmt::Expr(self.step("(variant_end)", r, Vec::new(), Ty::Void, span));
            if v.fields.is_empty() {
                // `"Empty"`, or `{"Empty": …}` with anything.
                let skip = TStmt::Expr(self.step("(skip)", r, Vec::new(), Ty::Void, span));
                then.push(TStmt::If { cond: cond.clone(), then: vec![skip, end], els: Vec::new() });
                let alone = self.is_number(&which, -1 - place, span);
                cond = self.plain(TKind::Or(Box::new(alone), Box::new(cond)), Ty::Bool, span);
            } else {
                given = self.read_fields(&v.fields, r, &mut then, span);
                then.push(end);
            }
            let value = self.build(s, &v.name, given, span);
            then.push(self.set(var, value));
            ways = if ways.is_empty() { then } else { vec![TStmt::If { cond, then, els: ways }] };
        }
        out.extend(ways);
        let value = self.read(var, span);
        self.after(out, value)
    }

    fn is_number(&self, x: &TExpr, n: i64, span: Span) -> TExpr {
        let n = self.plain(TKind::Int(n), Ty::Int, span);
        self.plain(TKind::Bin(BinOp::Eq, Box::new(x.clone()), Box::new(n)), Ty::Bool, span)
    }

    /// Reads an object, and gives the values of these fields.
    fn read_fields(
        &mut self,
        fields: &[(String, Ty)],
        r: &Reader,
        out: &mut Vec<TStmt>,
        span: Span,
    ) -> Vec<(usize, TExpr)> {
        let int = |c: &Self, n| c.plain(TKind::Int(n), Ty::Int, span);
        let (mut all, mut places) = (String::new(), Vec::new());
        for (name, _) in fields {
            places.push(all.len() as i64);
            all.push_str(&format!("{name}\""));
        }
        let names = self.literal(&all, span);
        out.push(TStmt::Expr(self.step("(open_map)", r, Vec::new(), Ty::Void, span)));
        let key = self.new_var("", Ty::Int, Region::NONE, SetBy::Program);
        out.push(self.set(key, int(self, -1)));
        let mut vars = Vec::new();
        for (_, t) in fields {
            let of = if let Ty::Opt(of) = t { of } else { t };
            let var = self.new_var("", Ty::opt(t.clone()), self.fresh().join(r.text.reg), SetBy::Program);
            out.push(self.set(var, self.nil(of, span)));
            vars.push(var);
        }
        let more = self.new_var("", Ty::Bool, Region::NONE, SetBy::Program);
        let next = self.step("(next_key)", r, Vec::new(), Ty::Bool, span);
        out.push(self.set(more, next.clone()));
        // Most texts have the fields in their order.
        for ((name, t), var) in fields.iter().zip(&vars) {
            // LLVM compares a short literal in one go when it sees it.
            let count = int(self, name.len() as i64 + 1);
            let here = self.plain(TKind::Index(Box::new(r.state.clone()), Box::new(int(self, 0))), Ty::Int, span);
            let part = TKind::Builtin(Builtin::StrByteSlice, vec![r.text.clone(), here, count.clone()]);
            let part = self.mk(part, Ty::Str, r.text.reg, span);
            let name = self.literal(&format!("{name}\""), span);
            let is = self.plain(TKind::Bin(BinOp::Eq, Box::new(part), Box::new(name)), Ty::Bool, span);
            let cond = self.plain(TKind::And(Box::new(self.read(more, span)), Box::new(is)), Ty::Bool, span);
            let after = TStmt::Expr(self.step("(after_key)", r, vec![count], Ty::Void, span));
            let value = self.read_json(t, r, span);
            let then = vec![after, self.set(*var, self.some(value)), self.set(more, next.clone())];
            out.push(TStmt::If { cond, then, els: Vec::new() });
        }
        // The others, and what is not a field.
        let mut ways = vec![TStmt::Expr(self.step("(skip)", r, Vec::new(), Ty::Void, span))];
        for ((_, t), (var, place)) in fields.iter().zip(vars.iter().zip(&places)).rev() {
            let cond = self.is_number(&self.read(key, span), *place, span);
            let value = self.read_json(t, r, span);
            let then = vec![self.set(*var, self.some(value))];
            ways = vec![TStmt::If { cond, then, els: ways }];
        }
        let which = vec![names.clone(), self.read(key, span)];
        let which = self.step("(other_key)", r, which, Ty::Int, span);
        ways.insert(0, self.set(key, which));
        ways.push(self.set(more, next));
        out.push(TStmt::While { cond: self.read(more, span), body: ways, breaks: false });
        let mut given = Vec::new();
        for (i, ((_, t), (var, place))) in fields.iter().zip(vars.iter().zip(&places)).enumerate() {
            let value = self.read(*var, span);
            if matches!(t, Ty::Opt(_)) {
                given.push((i, value));
                continue;
            }
            let cond = self.plain(TKind::Not(Box::new(self.is_there(&value, span))), Ty::Bool, span);
            let missing = vec![names.clone(), int(self, *place)];
            let then = vec![TStmt::Expr(self.step("(missing)", r, missing, Ty::Void, span))];
            out.push(TStmt::If { cond, then, els: Vec::new() });
            given.push((i, self.inner(value)));
        }
        given
    }

    // ---- writing ------------------------------------------------------------

    fn put(&mut self, text: &str, w: &TExpr, out: &mut Vec<TStmt>, span: Span) {
        if !text.is_empty() {
            self.effects.allocates = true;
            let text = self.literal(text, span);
            let put = TKind::Builtin(Builtin::Append, vec![w.clone(), text]);
            out.push(TStmt::Expr(self.plain(put, Ty::Void, span)));
        }
    }

    fn write_json(&mut self, e: TExpr, w: &TExpr, out: &mut Vec<TStmt>, span: Span) {
        let t = e.ty.clone();
        let (name, types): (_, &[&Ty]) = match &t {
            Ty::Str => ("(put_text)", &[]),
            t if t.is_whole() => ("(put_int)", &[]),
            t if t.is_float() => ("(put_float)", &[t]),
            Ty::Bool => {
                let (mut then, mut els) = (Vec::new(), Vec::new());
                self.put("true", w, &mut then, span);
                self.put("false", w, &mut els, span);
                return out.push(TStmt::If { cond: e, then, els });
            }
            Ty::Opt(_) => {
                let e = self.hold(e, out);
                let cond = self.is_there(&e, span);
                let (mut then, mut els) = (Vec::new(), Vec::new());
                self.write_json(self.inner(e), w, &mut then, span);
                self.put("null", w, &mut els, span);
                return out.push(TStmt::If { cond, then, els });
            }
            Ty::Array(of) => ("(put_items)", &[of]),
            Ty::Hash(k, v) => ("(put_pairs)", &[k, v]),
            t if self.any_json().as_ref() == Some(t) => ("(put_any)", &[]),
            Ty::Struct(_) => ("(put_whole)", &[&t]),
            _ => return,
        };
        let e = if t.is_whole() { self.coerce(e, &Ty::Int) } else { e };
        let call = self.own(name, types, vec![w.clone(), e], Ty::Void, span);
        out.push(TStmt::Expr(call));
    }

    /// `{"x":1,"y":2}`. An enum is `"Empty"`, or `{"Circle":{"radius":2.0}}`.
    fn write_struct(&mut self, s: usize, e: TExpr, w: &TExpr, out: &mut Vec<TStmt>, span: Span) {
        let decl = self.structs[s].clone();
        let e = self.hold(e, out);
        let field = |c: &Self, i: usize| {
            let kind = TKind::Field(Box::new(e.clone()), i);
            c.mk(kind, decl.fields[i].1.clone(), e.reg, span)
        };
        if decl.variants.is_empty() {
            let values = (0..decl.fields.len()).map(|i| field(self, i)).collect();
            return self.write_fields(("{", "}"), &decl.fields, values, w, out, span);
        }
        let mut ways = Vec::new();
        for (k, v) in decl.variants.iter().enumerate().rev() {
            let mut then = Vec::new();
            if v.fields.is_empty() {
                self.put(&format!("\"{}\"", v.name), w, &mut then, span);
            } else {
                let values = v.slots.iter().map(|i| field(self, *i)).collect();
                let open = format!("{{\"{}\":{{", v.name);
                self.write_fields((&open, "}}"), &v.fields, values, w, &mut then, span);
            }
            let cond = self.is_variant(&e, k, span);
            ways = if ways.is_empty() { then } else { vec![TStmt::If { cond, then, els: ways }] };
        }
        out.extend(ways);
    }

    fn write_fields(
        &mut self,
        (open, close): (&str, &str),
        fields: &[(String, Ty)],
        values: Vec<TExpr>,
        w: &TExpr,
        out: &mut Vec<TStmt>,
        span: Span,
    ) {
        let mut before = open.to_string();
        for ((name, _), value) in fields.iter().zip(values) {
            self.put(&format!("{before}\"{name}\":"), w, out, span);
            self.write_json(value, w, out, span);
            before = ",".into();
        }
        // A struct can have no field.
        let end = if fields.is_empty() { format!("{open}{close}") } else { close.to_string() };
        self.put(&end, w, out, span);
    }
}
