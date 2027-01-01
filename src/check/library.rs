//! The methods of texts, and those of arrays and numbers that take no block.

use super::{Checker, nearest, numbers};
use crate::ast::*;
use crate::diag::{Diag, Span};
use crate::ir::*;
use crate::natives::{self, Kind, Method, Native, System};

/// The methods of an array found here.
const ARRAY: &[&str] = &[
    "empty?",
    "first",
    "last",
    "min",
    "max",
    "includes?",
    "include?",
    "contains?",
    "contains",
    "index_of",
    "count",
    "reverse",
    "take",
    "drop",
    "slice",
    "join",
    "clear",
];
const NUMBER: &[&str] = &["clamp", "round", "to_s", "chr"];

/// What other languages call what Zeus has.
const ELSEWHERE: &[(&str, &str)] = &[
    ("size", "length"),
    ("len", "length"),
    ("count", "length"),
    ("append", "push"),
    ("add", "push"),
    ("upper", "upcase"),
    ("to_upper", "upcase"),
    ("toUpperCase", "upcase"),
    ("to_uppercase", "upcase"),
    ("lower", "downcase"),
    ("to_lower", "downcase"),
    ("toLowerCase", "downcase"),
    ("to_lowercase", "downcase"),
    ("startswith", "starts_with?"),
    ("startsWith", "starts_with?"),
    ("start_with?", "starts_with?"),
    ("endswith", "ends_with?"),
    ("endsWith", "ends_with?"),
    ("end_with?", "ends_with?"),
    ("substr", "substring"),
    ("indexOf", "index_of"),
    ("index", "index_of"),
    ("find", "index_of"),
    ("includes", "includes?"),
    ("has", "includes?"),
    ("replace_all", "replace"),
    ("replaceAll", "replace"),
    ("gsub", "replace"),
    ("trim_start", "lstrip"),
    ("trimStart", "lstrip"),
    ("trim_end", "rstrip"),
    ("trimEnd", "rstrip"),
    ("pad_start", "lpad"),
    ("padStart", "lpad"),
    ("rjust", "lpad"),
    ("pad_end", "rpad"),
    ("padEnd", "rpad"),
    ("ljust", "rpad"),
    ("concat", "+"),
    ("each_char", "chars"),
    ("is_empty", "empty?"),
    ("isEmpty", "empty?"),
    ("isEven", "even?"),
    ("is_even", "even?"),
    ("isOdd", "odd?"),
    ("is_odd", "odd?"),
    ("isNaN", "nan?"),
    ("is_nan", "nan?"),
    ("isFinite", "finite?"),
    ("is_finite", "finite?"),
    ("power", "pow"),
    ("powi", "pow"),
    ("powf", "pow"),
    ("to_int", "to_i"),
    ("to_float", "to_f"),
    ("to_string", "to_s"),
    ("to_str", "to_s"),
    ("toString", "to_s"),
    ("str", "to_s"),
    ("contains_key", "has_key"),
    ("has_key?", "has_key"),
    ("key?", "has_key"),
    ("remove", "delete"),
    ("reversed", "reverse"),
    ("sorted", "sort"),
    ("select", "filter"),
    ("inject", "reduce"),
    ("fold", "reduce"),
];

/// The same for `File`.
const FILES: &[(&str, &str)] = &[
    ("exists?", "exists"),
    ("exist?", "exists"),
    ("file?", "is_file"),
    ("directory?", "is_dir"),
    ("readlines", "lines"),
    ("read_lines", "lines"),
    ("read_text", "read"),
    ("write_text", "write"),
    ("open", "read"),
    ("remove", "delete"),
    ("unlink", "delete"),
    ("move", "rename"),
    ("list", "glob"),
];

/// The same for `JSON`.
const JSON: &[(&str, &str)] = &[
    ("load", "parse"),
    ("loads", "parse"),
    ("decode", "parse"),
    ("deserialize", "parse"),
    ("dump", "stringify"),
    ("dumps", "stringify"),
    ("encode", "stringify"),
    ("generate", "stringify"),
    ("serialize", "stringify"),
];

/// All the methods of a type that has no fields, for a message.
pub fn known(t: &Ty) -> Vec<&'static str> {
    let own: &[&str] = match t {
        Ty::Array(t) => {
            let mut all: Vec<_> = ["length", "push", "pop"].to_vec();
            if t.is_number() {
                all.extend(["sum", "dot"]);
            }
            if t.is_number() {
                all.push(if **t == Ty::Byte { "to_s" } else { "to_bytes" });
            }
            if t.vector().is_some() {
                all.extend(["load", "store"]);
            }
            all.extend(["sort", "sort_by", "each", "each_with_index", "map", "filter", "reduce", "find"]);
            all.extend(["any?", "all?"]);
            all.extend(ARRAY.iter().filter(|n| !n.starts_with("contain") && **n != "include?"));
            return all;
        }
        Ty::Hash(..) => &["length", "empty?", "get", "has_key", "delete", "keys", "values"],
        Ty::Str => {
            let mut all: Vec<_> = ["length", "empty?", "bytesize", "byte", "byteslice", "bytes"].to_vec();
            natives::TEXT.iter().for_each(|m| all.push(m.0[0]));
            all.dedup();
            return all;
        }
        Ty::Float | Ty::Float32 => {
            let to = if *t == Ty::Float { "to_f32" } else { "to_f" };
            let mut all = vec!["to_i", "to_s", to, "to_f16", "floor", "ceil", "round", "clamp", "abs", "sqrt"];
            all.extend(numbers::OF_FLOAT);
            return all;
        }
        Ty::Int => {
            let mut all = vec![
                "to_f", "to_f32", "to_f16", "to_s", "to_byte", "to_i8", "to_i16", "to_i32", "chr", "clamp", "abs",
                "sqrt",
            ];
            all.extend(numbers::OF_INT);
            return all;
        }
        t if t.lanes().is_some() => super::lanes::METHODS,
        _ => &["to_s"],
    };
    own.to_vec()
}

/// The numbers that a file can hold side by side.
pub fn packed(name: &str) -> Option<Ty> {
    Some(match name {
        "Int" => Ty::Int,
        "Int8" => Ty::Int8,
        "Int16" => Ty::Int16,
        "Int32" => Ty::Int32,
        "Float" => Ty::Float,
        "Float16" => Ty::Float16,
        "Float32" => Ty::Float32,
        _ => return None,
    })
}

/// The method that is meant by a name that none has.
pub fn meant(name: &str, all: &[&'static str]) -> Option<String> {
    let there = |n: &&str| all.contains(n);
    let usual =
        ELSEWHERE.iter().chain(FILES).chain(JSON).filter(|(_, m)| there(m)).find(|(n, _)| *n == name).map(|(_, m)| *m);
    usual.map(str::to_string).or_else(|| nearest(name, all.iter().map(|s| s.to_string())))
}

impl Checker<'_> {
    /// Calls a function of the runtime. The checker gives its arguments in full,
    /// except for a text at the end.
    pub fn native(&mut self, n: &'static Native, args: Vec<TExpr>, span: Span) -> TExpr {
        self.effects.allocates |= n.makes;
        self.effects.reads_system |= matches!(n.system, System::Reads | System::Varies);
        self.effects.changes_system |= n.system == System::Changes;
        let ty = match n.ret {
            Kind::Int => Ty::Int,
            Kind::Float => Ty::Float,
            Kind::Bool => Ty::Bool,
            Kind::Str => Ty::Str,
            Kind::Array => Ty::Array(Box::new(Ty::Str)),
            Kind::Items => args[0].ty.clone(),
            Kind::Perhaps => Ty::opt(Ty::Str),
            Kind::Nothing => Ty::Void,
        };
        let mut reg = if n.makes { self.fresh() } else { Region::NONE };
        if n.shares {
            let from = if n.ret == Kind::Items { &args[..] } else { &args[..1] };
            reg = from.iter().fold(reg, |r, a| r.join(a.reg));
        }
        self.mk(TKind::Builtin(Builtin::Native(n), args), ty, reg, span)
    }

    /// The method `name` of a text, of an array or of a number, if it is one of
    /// those above.
    pub fn library(
        &mut self,
        r: TExpr,
        (name, name_span): (&str, Span),
        args: &[Arg],
        span: Span,
    ) -> Result<TExpr, TExpr> {
        let given: Vec<&Expr> = args.iter().map(|a| &a.value).collect();
        match r.ty.clone() {
            Ty::Str => {
                let same: Vec<&'static Method> = natives::TEXT.iter().filter(|m| m.0.contains(&name)).collect();
                if same.is_empty() && name != "empty?" {
                    return Err(r);
                }
                Ok(self.of_text(r, name, &same, &given, span))
            }
            Ty::Array(t) if ARRAY.contains(&name) => Ok(self.of_array(r, *t, (name, name_span), &given, span)),
            Ty::Hash(..) if name == "empty?" => {
                self.count("`empty?`", 0, given.len(), span);
                Ok(self.empty(r, span))
            }
            Ty::Int | Ty::Float | Ty::Float32 if NUMBER.contains(&name) => self.of_number(r, name, &given, span),
            Ty::Int | Ty::Float | Ty::Float32 => self.of_maths(r, name, &given, span),
            _ => Err(r),
        }
    }

    fn of_text(&mut self, r: TExpr, name: &str, same: &[&'static Method], args: &[&Expr], span: Span) -> TExpr {
        if same.is_empty() {
            self.count("`empty?`", 0, args.len(), span);
            return self.empty(r, span);
        }
        let most = |m: &Method| m.2.params.len() - 1;
        let Some(m) = same.iter().find(|m| m.1 <= args.len() && args.len() <= most(m)) else {
            let least = same.iter().map(|m| m.1).min().unwrap_or(0);
            let most = same.iter().map(|m| most(m)).max().unwrap_or(0);
            for a in args {
                self.expr(a, None);
            }
            return self.wrong_count(name, least, most, args.len(), span);
        };
        let mut all = vec![r];
        for (a, k) in args.iter().zip(&m.2.params[1..]) {
            let v = self.typed(a, if *k == Kind::Int { &Ty::Int } else { &Ty::Str });
            all.push(v);
        }
        self.native(&m.2, all, span)
    }

    fn wrong_count(&mut self, name: &str, least: usize, most: usize, got: usize, span: Span) -> TExpr {
        if least == most {
            self.count(&format!("`{name}`"), most, got, span);
        } else {
            let msg = format!("`{name}` takes {least} to {most} arguments, and got {got}");
            let msg = if most - least == 1 { msg.replacen(" to ", " or ", 1) } else { msg };
            let msg = if most == 1 { msg.replacen("arguments", "argument", 1) } else { msg };
            self.err(Diag::new("E0203", span, msg));
        }
        self.bad(span)
    }

    fn empty(&mut self, r: TExpr, span: Span) -> TExpr {
        let len = match r.ty {
            Ty::Str => self.plain(TKind::Builtin(Builtin::StrByteSize, vec![r]), Ty::Int, span),
            _ => self.length(r, span),
        };
        let zero = self.plain(TKind::Int(0), Ty::Int, span);
        self.plain(TKind::Bin(BinOp::Eq, Box::new(len), Box::new(zero)), Ty::Bool, span)
    }

    fn of_array(&mut self, r: TExpr, t: Ty, (name, at): (&str, Span), args: &[&Expr], span: Span) -> TExpr {
        let (least, most) = match name {
            "includes?" | "include?" | "contains?" | "contains" | "index_of" | "take" | "drop" => (1, 1),
            "slice" => (1, 2),
            "join" | "count" => (0, 1),
            _ => (0, 0),
        };
        if args.len() < least || args.len() > most {
            args.iter().for_each(|a| drop(self.expr(a, None)));
            return self.wrong_count(name, least, most, args.len(), span);
        }
        match name {
            "empty?" => self.empty(r, span),
            "count" if args.is_empty() => self.length(r, span),
            "reverse" => self.native(&natives::REVERSE, vec![r], span),
            "take" | "drop" => {
                let n = self.typed(args[0], &Ty::Int);
                self.native(if name == "take" { &natives::TAKE } else { &natives::DROP }, vec![r, n], span)
            }
            "slice" => {
                let from = self.typed(args[0], &Ty::Int);
                let to = match args.get(1) {
                    Some(to) => self.typed(to, &Ty::Int),
                    None => self.plain(TKind::Int(i64::MAX), Ty::Int, span),
                };
                self.native(&natives::SLICE, vec![r, from, to], span)
            }
            "join" => {
                let by = match args.first() {
                    Some(by) => self.typed(by, &Ty::Str),
                    None => self.plain(TKind::Str(String::new()), Ty::Str, span),
                };
                self.join_with(r, by, span)
            }
            "clear" => {
                self.effects.shortens = true;
                let zero = self.plain(TKind::Int(0), Ty::Int, span);
                self.plain(TKind::Builtin(Builtin::SetLen, vec![r, zero]), Ty::Void, span)
            }
            "first" | "last" => self.end_item(r, &t, name == "first", span),
            "min" | "max" => self.extreme(r, &t, name, at, span),
            _ => self.look_for(r, &t, name, args[0], span),
        }
    }

    /// The texts of the items, with `by` between them.
    pub fn join_with(&mut self, r: TExpr, by: TExpr, span: Span) -> TExpr {
        let Ty::Array(t) = r.ty.clone() else { return self.bad(span) };
        if *t == Ty::Error {
            return self.bad(span);
        }
        if t.kind() < 0 {
            return self.own("(join)", &[&t], vec![r, by], Ty::Str, span);
        }
        let kind = self.plain(TKind::Int(t.kind()), Ty::Int, span);
        self.native(&natives::JOIN, vec![r, by, kind], span)
    }

    pub fn set(&self, var: usize, value: TExpr) -> TStmt {
        TStmt::Set { var, path: Vec::new(), value }
    }
    pub fn after(&self, first: Vec<TStmt>, value: TExpr) -> TExpr {
        let (ty, reg, span) = (value.ty.clone(), value.reg, value.span);
        self.mk(TKind::Do(first, Box::new(value)), ty, reg, span)
    }
    fn item(&self, arr: &TExpr, t: &Ty, index: TExpr) -> TExpr {
        let (reg, span) = (arr.reg, arr.span);
        self.mk(TKind::Index(Box::new(arr.clone()), Box::new(index)), t.clone(), reg, span)
    }

    /// The first item or the last one, and nil when there is none.
    fn end_item(&mut self, r: TExpr, t: &Ty, first: bool, span: Span) -> TExpr {
        let mut out = Vec::new();
        let r = self.hold(r, &mut out);
        let len = self.length(r.clone(), span);
        let len = self.hold(len, &mut out);
        let nothing = self.nil(t, span);
        let var = self.new_var("", nothing.ty.clone(), r.reg, SetBy::Loop);
        out.push(self.set(var, nothing));
        let int = |c: &Self, n| c.plain(TKind::Int(n), Ty::Int, span);
        let some = TKind::Bin(BinOp::Gt, Box::new(len.clone()), Box::new(int(self, 0)));
        let at = if first {
            int(self, 0)
        } else {
            self.plain(TKind::Bin(BinOp::Sub, Box::new(len), Box::new(int(self, 1))), Ty::Int, span)
        };
        let item = self.some(self.item(&r, t, at));
        let cond = self.plain(some, Ty::Bool, span);
        out.push(TStmt::If { cond, then: vec![self.set(var, item)], els: Vec::new() });
        self.after(out, self.read(var, span))
    }

    /// `Float32.from_bytes(bytes)`: the numbers that these bytes are.
    pub fn numbers_in(&mut self, t: Ty, (method, at): (&str, Span), args: &[Arg], span: Span) -> TExpr {
        let name = self.name(&t);
        if method != "from_bytes" {
            args.iter().for_each(|a| drop(self.value(&a.value, None)));
            let msg = format!("{name} has no function `{method}`");
            let help = format!("`{name}.from_bytes(bytes)` gives the numbers of a `Byte[]`");
            self.err(Diag::new("E0204", at, msg).help(help));
            return self.bad(span);
        }
        if !self.count(&format!("`{name}.from_bytes`"), 1, args.len(), span) {
            return self.bad(span);
        }
        let before = self.effects.allocates;
        let bytes = self.typed(&args[0].value, &Ty::Array(Box::new(Ty::Byte)));
        self.recast(bytes, t, before, span)
    }

    /// The same bytes, in a new array of `t`.
    pub fn recast(&mut self, r: TExpr, t: Ty, before: bool, span: Span) -> TExpr {
        let from = self.in_place(vec![r], before);
        self.effects.allocates = true;
        self.mk(TKind::Builtin(Builtin::Recast, from), Ty::Array(Box::new(t)), self.fresh(), span)
    }

    /// The arrays that a builtin reads now. A slice among them is not copied, if
    /// nothing can change its elements before they are read. `before` is whether
    /// the function allocates without these arrays.
    pub fn in_place(&mut self, mut arrays: Vec<TExpr>, before: bool) -> Vec<TExpr> {
        let mut all = true;
        for a in &mut arrays {
            if let TKind::Builtin(b, args) = &mut a.kind
                && matches!(b, Builtin::Native(n) if std::ptr::eq(*n, &natives::SLICE))
                && args.iter().all(only_reads)
            {
                *b = Builtin::View;
            }
            all &= only_reads(a);
        }
        if all {
            self.effects.allocates = before;
            return arrays;
        }
        for a in &mut arrays {
            if let TKind::Builtin(b @ Builtin::View, _) = &mut a.kind {
                *b = Builtin::Native(&natives::SLICE);
            }
        }
        arrays
    }

    fn no_order(&mut self, t: &Ty, name: &str, at: Span) -> bool {
        let ordered = t.is_number() || matches!(t, Ty::Str | Ty::Error);
        if !ordered {
            let msg = format!("{} has no order", self.name(t));
            let help = format!("compare what matters: `xs.map {{ |x| … }}.{name}`, or `xs.sort_by {{ |x| … }}.first`");
            self.err(Diag::new("E0202", at, msg).help(help));
        }
        !ordered
    }

    /// `if x < best` or `if x > best`, then x is the best one.
    pub fn better(&mut self, best: usize, x: TExpr, name: &str, span: Span) -> TStmt {
        let op = if name == "min" { BinOp::Lt } else { BinOp::Gt };
        let cond = self.bin(op, x.clone(), self.read(best, span), span);
        TStmt::If { cond, then: vec![self.set(best, x)], els: Vec::new() }
    }

    /// `[a, b].min`: no array is made, and there is always an answer.
    pub fn extreme_of(&mut self, items: &[Expr], (name, at): (&str, Span), args: &[Arg], span: Span) -> TExpr {
        let values: Vec<TExpr> = items.iter().map(|e| self.value(e, None)).collect();
        if let Some(t) = values.iter().map(|v| &v.ty).find(|t| t.lanes().is_some()).cloned() {
            self.count(&format!("`{name}`"), 0, args.len(), span);
            return self.lanes_extreme(values, &t, name, span);
        }
        let Some((t, values)) = self.alike(None, values) else { return self.bad(span) };
        if t == Ty::Error || !self.count(&format!("`{name}`"), 0, args.len(), span) || self.no_order(&t, name, at) {
            return self.bad(span);
        }
        let mut out = Vec::new();
        let reg = values.iter().fold(Region::NONE, |r, v| r.join(v.reg));
        let values: Vec<TExpr> = values.into_iter().map(|v| self.hold(v, &mut out)).collect();
        let mut values = values.into_iter();
        let best = self.new_var("", t, reg, SetBy::Program);
        if let Some(first) = values.next() {
            out.push(self.set(best, first));
        }
        for v in values {
            let next = self.better(best, v, name, span);
            out.push(next);
        }
        self.after(out, self.read(best, span))
    }

    fn extreme(&mut self, r: TExpr, t: &Ty, name: &str, at: Span, span: Span) -> TExpr {
        if *t == Ty::Error || self.no_order(t, name, at) {
            return self.bad(span);
        }
        let mut out = Vec::new();
        let r = self.hold(r, &mut out);
        let nothing = self.nil(t, span);
        let var = self.new_var("", nothing.ty.clone(), r.reg, SetBy::Loop);
        out.push(self.set(var, nothing));
        let empty = self.empty(r.clone(), span);
        let cond = self.plain(TKind::Not(Box::new(empty)), Ty::Bool, span);
        if matches!(t, Ty::Int | Ty::Float | Ty::Float32) {
            let b = if name == "min" { Builtin::Min } else { Builtin::Max };
            let found = self.plain(TKind::Builtin(b, vec![r]), t.clone(), span);
            let found = self.some(found);
            out.push(TStmt::If { cond, then: vec![self.set(var, found)], els: Vec::new() });
            return self.after(out, self.read(var, span));
        }
        let first = self.item(&r, t, self.plain(TKind::Int(0), Ty::Int, span));
        let best = self.new_var("", t.clone(), r.reg, SetBy::Program);
        let x = self.new_var("", t.clone(), r.reg, SetBy::Loop);
        let next = self.better(best, self.read(x, span), name, span);
        let found = self.some(self.read(best, span));
        let then = vec![
            self.set(best, first),
            TStmt::ForEach { var: x, index: None, arr: r, body: vec![next] },
            self.set(var, found),
        ];
        out.push(TStmt::If { cond, then, els: Vec::new() });
        self.after(out, self.read(var, span))
    }

    /// `includes?`, `index_of` and `count`: a loop that compares.
    fn look_for(&mut self, r: TExpr, t: &Ty, name: &str, what: &Expr, span: Span) -> TExpr {
        let mut out = Vec::new();
        let r = self.hold(r, &mut out);
        let what = self.typed(what, &t.wide().unwrap_or(t.clone()));
        if what.ty == Ty::Error {
            return what;
        }
        let what = self.hold(what, &mut out);
        let x = self.new_var("", t.clone(), r.reg, SetBy::Loop);
        let cond = self.equal(self.read(x, span), what, span);
        let (index, start) = (
            self.new_var("", Ty::Int, Region::NONE, SetBy::Loop),
            match name {
                "count" => self.plain(TKind::Int(0), Ty::Int, span),
                "index_of" => self.plain(TKind::Int(-1), Ty::Int, span),
                _ => self.plain(TKind::Bool(false), Ty::Bool, span),
            },
        );
        let answer = self.new_var("", start.ty.clone(), Region::NONE, SetBy::Program);
        out.push(self.set(answer, start));
        let then = match name {
            "count" => {
                let (n, one) = (self.read(answer, span), self.plain(TKind::Int(1), Ty::Int, span));
                vec![self.set(answer, self.plain(TKind::Bin(BinOp::Add, Box::new(n), Box::new(one)), Ty::Int, span))]
            }
            "index_of" => vec![self.set(answer, self.read(index, span)), TStmt::Break],
            _ => vec![self.set(answer, self.plain(TKind::Bool(true), Ty::Bool, span)), TStmt::Break],
        };
        let body = vec![TStmt::If { cond, then, els: Vec::new() }];
        out.push(TStmt::ForEach { var: x, index: Some(index), arr: r, body });
        self.after(out, self.read(answer, span))
    }

    fn of_number(&mut self, r: TExpr, name: &str, args: &[&Expr], span: Span) -> Result<TExpr, TExpr> {
        let whole = r.ty == Ty::Int;
        match name {
            "clamp" => {
                let t = if whole { Ty::Int } else { r.ty.clone() };
                if args.len() != 2 {
                    args.iter().for_each(|a| drop(self.expr(a, None)));
                    return Ok(self.wrong_count(name, 2, 2, args.len(), span));
                }
                let mut out = Vec::new();
                let r = self.coerce(r, &t);
                let x = self.hold(r, &mut out);
                let ends = [self.typed(args[0], &t), self.typed(args[1], &t)];
                if ends.iter().any(|e| e.ty == Ty::Error) {
                    return Ok(self.bad(span));
                }
                let ends = ends.map(|e| self.hold(e, &mut out));
                let best = self.new_var("", t, Region::NONE, SetBy::Program);
                out.push(self.set(best, x));
                // What is not a number becomes the lowest one, as in Soli.
                for (end, op) in ends.into_iter().zip([BinOp::Gt, BinOp::Lt]) {
                    let inside = self.bin(op, self.read(best, span), end.clone(), span);
                    let cond = self.plain(TKind::Not(Box::new(inside)), Ty::Bool, span);
                    out.push(TStmt::If { cond, then: vec![self.set(best, end)], els: Vec::new() });
                }
                Ok(self.after(out, self.read(best, span)))
            }
            "round" | "to_s" if args.len() > 1 && whole == (name == "to_s") => {
                args.iter().for_each(|a| drop(self.expr(a, None)));
                Ok(self.wrong_count(name, 0, 1, args.len(), span))
            }
            "round" if !whole && args.len() == 1 => {
                let short = r.ty == Ty::Float32;
                let (x, places) = (self.coerce(r, &Ty::Float), self.typed(args[0], &Ty::Int));
                let kind = self.plain(TKind::Bool(short), Ty::Bool, span);
                let v = self.native(&natives::ROUND_TO, vec![x, places, kind], span);
                Ok(if short { self.plain(TKind::Builtin(Builtin::ToFloat, vec![v]), Ty::Float32, span) } else { v })
            }
            "to_s" if whole && args.len() == 1 => {
                let (x, base) = (self.coerce(r, &Ty::Int), self.typed(args[0], &Ty::Int));
                Ok(self.native(&natives::TO_BASE, vec![x, base], span))
            }
            "chr" if whole => {
                self.count("`chr`", 0, args.len(), span);
                let x = self.coerce(r, &Ty::Int);
                Ok(self.native(&natives::CHR, vec![x], span))
            }
            _ => Err(r),
        }
    }

    /// `File.read(path)`, `System.argv`, `GPU.ready?`.
    pub fn system(&mut self, of: &str, (name, at): (&str, Span), args: &[Arg], span: Span) -> TExpr {
        let table = match of {
            "File" => natives::FILE,
            "GPU" => natives::GPU,
            _ => natives::SYSTEM,
        };
        let Some(m) = table.iter().find(|m| m.0.contains(&name)) else {
            args.iter().for_each(|a| drop(self.expr(&a.value, None)));
            let all: Vec<&'static str> = table.iter().map(|m| m.0[0]).collect();
            let mut d = Diag::new("E0204", at, format!("`{of}` has no method `{name}`"));
            d = d.help(format!("it has {}", all.join(", ")));
            if let Some(n) = meant(name, &all) {
                d = d.fix(at, n, false);
            }
            self.err(d);
            return self.bad(span);
        };
        if let Some(Arg { name: Some((_, s)), .. }) = args.iter().find(|a| a.name.is_some()) {
            self.err(Diag::new("E0101", *s, "only `Struct.new` and `with` take named arguments"));
        }
        let values = args.iter().map(|a| self.value(&a.value, None)).collect();
        let done = self.system_native(m, name, values, span);
        if name == "lines" && done.ty == Ty::Str {
            let lines = natives::TEXT.iter().find(|m| m.0 == ["lines"]);
            return lines.map_or(done.clone(), |m| self.native(&m.2, vec![done], span));
        }
        done
    }

    pub fn system_call(&mut self, name: &str, args: Vec<TExpr>, span: Span) -> TExpr {
        match natives::CALLS.iter().find(|m| m.0.contains(&name)) {
            Some(m) => self.system_native(m, name, args, span),
            None => self.bad(span),
        }
    }

    fn system_native(&mut self, m: &'static Method, name: &str, args: Vec<TExpr>, span: Span) -> TExpr {
        let most = m.2.params.len();
        if args.len() < m.1 || args.len() > most {
            return self.wrong_count(name, m.1, most, args.len(), span);
        }
        let bytes = Ty::Array(Box::new(Ty::Byte));
        let native = match (name, args.get(1)) {
            ("write", Some(v)) if v.ty == bytes => &natives::WRITE_BYTES,
            ("append", Some(v)) if v.ty == bytes => &natives::APPEND_BYTES,
            _ => &m.2,
        };
        let texts = Ty::Array(Box::new(Ty::Str));
        let kinds = native.params.iter();
        let args = args.into_iter().zip(kinds).map(|(a, k)| match k {
            Kind::Str => self.coerce(a, &Ty::Str),
            // The command of `System.status`. The bytes of a file are `Byte[]` already.
            Kind::Array if name == "status" => self.coerce(a, &texts),
            _ => a,
        });
        let args = args.collect();
        self.native(native, args, span)
    }

    /// `text * 3` and `xs + ys`.
    pub fn library_bin(&mut self, op: BinOp, l: &TExpr, r: &TExpr, span: Span) -> Option<TExpr> {
        match (op, &l.ty, &r.ty) {
            (BinOp::Mul, Ty::Str, t) if t.is_whole() => {
                let n = self.coerce(r.clone(), &Ty::Int);
                Some(self.native(&natives::REPEAT, vec![l.clone(), n], span))
            }
            (BinOp::Add, Ty::Array(a), Ty::Array(b)) if a == b => {
                Some(self.native(&natives::ADD, vec![l.clone(), r.clone()], span))
            }
            _ => None,
        }
    }

    /// `int(x)` and `float(x)`: a text has to be a number and nothing else.
    pub fn number_of(&mut self, name: &str, x: TExpr, span: Span) -> TExpr {
        let to = if name == "int" { Ty::Int } else { Ty::Float };
        match x.ty {
            Ty::Error => x,
            Ty::Str if name == "int" => self.native(&natives::READ_INT, vec![x], span),
            Ty::Str => self.native(&natives::READ_FLOAT, vec![x], span),
            Ty::Float | Ty::Float32 if name == "int" => {
                self.plain(TKind::Builtin(Builtin::FloatToInt, vec![x]), Ty::Int, span)
            }
            ref t if t.is_number() => TExpr { span, ..self.coerce(x, &to) },
            _ => {
                let msg = format!("`{name}` takes a String or a number, and this is {}", self.name(&x.ty));
                self.err(Diag::new("E0202", x.span, msg));
                self.bad(span)
            }
        }
    }
}
