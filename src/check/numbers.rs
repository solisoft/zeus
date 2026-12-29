//! Mathematics: `Math.sin(x)`, `x.pow(y)`, `n.even?`.

use super::Checker;
use super::library::meant;
use crate::ast::*;
use crate::diag::{Diag, Span};
use crate::ir::*;
use crate::maths;
use crate::natives;

/// The functions of `Math` that take one number.
const ONE: &[&str] =
    &["sin", "cos", "tan", "asin", "acos", "atan", "sinh", "cosh", "tanh", "exp", "log", "log2", "log10", "cbrt"];
const TWO: &[&str] = &["atan2", "hypot"];
/// What a number does by itself.
const METHODS: &[&str] = &["sqrt", "abs", "floor", "ceil", "round", "pow", "min", "max"];

/// The methods of a number that are here.
pub const OF_INT: &[&str] = &["pow", "gcd", "lcm", "even?", "odd?", "zero?", "positive?", "negative?", "between?"];
pub const OF_FLOAT: &[&str] = &["pow", "zero?", "positive?", "negative?", "between?", "nan?", "finite?", "infinite?"];

impl Checker<'_> {
    /// `Math.pi`, `Math.atan2(y, x)`.
    pub fn maths(&mut self, (name, at): (&str, Span), args: &[Arg], span: Span) -> TExpr {
        if let Some(Arg { name: Some((_, s)), .. }) = args.iter().find(|a| a.name.is_some()) {
            self.err(Diag::new("E0101", *s, "only `Struct.new` and `with` take named arguments"));
        }
        let number = match name {
            "pi" => Some(std::f64::consts::PI),
            "e" => Some(std::f64::consts::E),
            _ => None,
        };
        let known = ONE.iter().chain(TWO).find(|n| **n == name);
        if known.is_none() && number.is_none() && name != "random" {
            return self.no_maths((name, at), args, span);
        }
        let values: Vec<TExpr> = args.iter().map(|a| self.value(&a.value, None)).collect();
        let values: Vec<TExpr> = values.into_iter().map(|v| self.wide(v)).collect();
        let wanted = if TWO.contains(&name) { 2 } else { known.is_some() as usize };
        if !self.count(&format!("`Math.{name}`"), wanted, values.len(), span) {
            return self.bad(span);
        }
        match (number, known) {
            (Some(x), _) => self.plain(TKind::Float(x), Ty::Float, span),
            (_, Some(f)) => self.floats(f, values, span),
            _ => self.native(&natives::RANDOM, Vec::new(), span),
        }
    }

    /// Calls a function on floats, all of the same type.
    fn floats(&mut self, f: &'static &'static str, args: Vec<TExpr>, span: Span) -> TExpr {
        if args.len() == 1 && args[0].ty == Ty::Float32x8 && maths::HERE.contains(f) {
            return self.plain(TKind::Builtin(Builtin::Math(f), args), Ty::Float32x8, span);
        }
        if let Some(a) = args.iter().find(|a| !a.ty.is_number()) {
            if a.ty.lanes().is_some() {
                let msg = format!("`{f}` does not take {}", self.name(&a.ty));
                let here = maths::HERE.map(|f| format!("`Math.{f}`")).join(", ");
                self.err(Diag::new("E0202", a.span, msg).help(format!("{here} take a `Float32x8`")));
            } else if a.ty != Ty::Error {
                let what = if *f == "pow" { "`pow`".to_string() } else { format!("`Math.{f}`") };
                let msg = format!("{what} takes numbers, and got {}", self.name(&a.ty));
                self.err(Diag::new("E0202", a.span, msg));
            }
            return self.bad(span);
        }
        let short = |t: &Ty| args.iter().any(|a| a.ty == *t && (*t == Ty::Float32 || !super::literal_float(a)));
        let t = if short(&Ty::Float32) && !short(&Ty::Float) { Ty::Float32 } else { Ty::Float };
        if *f == "cbrt" {
            let args = args.into_iter().map(|a| self.coerce(a, &Ty::Float)).collect();
            let v = self.native(&natives::CBRT, args, span);
            return if t == Ty::Float { v } else { self.plain(TKind::Builtin(Builtin::ToFloat, vec![v]), t, span) };
        }
        let args = args.into_iter().map(|a| self.coerce(a, &t)).collect();
        self.plain(TKind::Builtin(Builtin::Math(f), args), t, span)
    }

    /// `x.exp`, which is `Math.exp(x)`.
    pub fn in_maths(&self, t: &Ty, x: Span, name: &str, alone: bool) -> Option<String> {
        let there = t.is_number() && alone && ONE.contains(&name);
        there.then(|| format!("Math.{name}({})", &self.src.text[x.start..x.end]))
    }

    fn no_maths(&mut self, (name, at): (&str, Span), args: &[Arg], span: Span) -> TExpr {
        let of_number = METHODS.contains(&name) && !args.is_empty();
        let text = |a: &Arg| self.src.text[a.value.span.start..a.value.span.end].to_string();
        let texts: Vec<String> = args.iter().map(text).collect();
        args.iter().for_each(|a| drop(self.expr(&a.value, None)));
        let mut d = Diag::new("E0204", at, format!("`Math` has no `{name}`"));
        if of_number {
            let new = if matches!(name, "min" | "max") {
                format!("[{}].{name}", texts.join(", "))
            } else {
                let simple = matches!(
                    args[0].value.kind,
                    ExprKind::Name(_)
                        | ExprKind::Float(_)
                        | ExprKind::Int(_)
                        | ExprKind::Call { .. }
                        | ExprKind::Method { .. }
                );
                let x = if simple { texts[0].clone() } else { format!("({})", texts[0]) };
                let rest = if args.len() > 1 { format!("({})", texts[1..].join(", ")) } else { String::new() };
                format!("{x}.{name}{rest}")
            };
            d = d.help("a number does it by itself").fix(span, new, true);
        } else {
            let mut all = [ONE, TWO].concat();
            all.extend(["pi", "e", "random"]);
            d = d.help(format!("it has {}", all.join(", ")));
            if let Some(n) = meant(name, &all) {
                d = d.fix(at, n, false);
            }
        }
        self.err(d);
        self.bad(span)
    }

    /// The methods of numbers that are listed above.
    pub fn of_maths(&mut self, r: TExpr, name: &str, args: &[&Expr], span: Span) -> Result<TExpr, TExpr> {
        let whole = r.ty == Ty::Int;
        let all = if whole { OF_INT } else { OF_FLOAT };
        let Some(name) = all.iter().find(|n| **n == name) else { return Err(r) };
        let wanted = match *name {
            "pow" | "gcd" | "lcm" => 1,
            "between?" => 2,
            _ => 0,
        };
        if args.len() != wanted {
            args.iter().for_each(|a| drop(self.expr(a, None)));
            self.count(&format!("`{name}`"), wanted, args.len(), span);
            return Ok(self.bad(span));
        }
        let int = |c: &Self, n| c.plain(TKind::Int(n), Ty::Int, span);
        Ok(match *name {
            "pow" => {
                let by = self.value(args[0], None);
                let by = self.wide(by);
                if whole && by.ty.is_whole() {
                    let by = self.coerce(by, &Ty::Int);
                    return Ok(self.plain(TKind::Builtin(Builtin::Power, vec![r, by]), Ty::Int, span));
                }
                self.floats(&"pow", vec![r, by], span)
            }
            "gcd" | "lcm" => {
                let other = self.typed(args[0], &Ty::Int);
                self.native(if *name == "gcd" { &natives::GCD } else { &natives::LCM }, vec![r, other], span)
            }
            "even?" | "odd?" => {
                let last = self.bin(BinOp::BitAnd, r, int(self, 1), span);
                self.bin(BinOp::Eq, last, int(self, (*name == "odd?") as i64), span)
            }
            "zero?" => self.bin(BinOp::Eq, r, int(self, 0), span),
            "positive?" => self.bin(BinOp::Gt, r, int(self, 0), span),
            "negative?" => self.bin(BinOp::Lt, r, int(self, 0), span),
            "between?" => {
                let mut out = Vec::new();
                let r = self.hold(r, &mut out);
                let ends = [args[0], args[1]].map(|a| {
                    let end = self.value(a, None);
                    self.hold(end, &mut out)
                });
                let [low, high] = ends;
                let (above, below) = (self.bin(BinOp::Ge, r.clone(), low, span), self.bin(BinOp::Le, r, high, span));
                if above.ty == Ty::Error || below.ty == Ty::Error {
                    return Ok(self.bad(span));
                }
                let both = self.plain(TKind::And(Box::new(above), Box::new(below)), Ty::Bool, span);
                self.after(out, both)
            }
            // `nan` is the only number that is not itself, and those that end
            // give zero when they are taken from themselves.
            _ => {
                let mut out = Vec::new();
                let r = self.hold(r, &mut out);
                let itself = self.bin(BinOp::Eq, r.clone(), r.clone(), span);
                let v = if *name == "nan?" {
                    self.plain(TKind::Not(Box::new(itself)), Ty::Bool, span)
                } else {
                    let left = self.bin(BinOp::Sub, r.clone(), r, span);
                    let ends = self.bin(BinOp::Eq, left, int(self, 0), span);
                    if *name == "finite?" {
                        ends
                    } else {
                        let not = self.plain(TKind::Not(Box::new(ends)), Ty::Bool, span);
                        self.plain(TKind::And(Box::new(itself), Box::new(not)), Ty::Bool, span)
                    }
                };
                self.after(out, v)
            }
        })
    }
}
