//! `gpu for`: the turns of a loop as a program for the graphics card, in WGSL.
//!
//! A card computes with `Float32`, whole numbers of 32 bits and `Bool`. An `Int`
//! is one of those there. What does not fit, an index past the end or a `throw`
//! only raises a flag: the cores then run the loop again from the start, and
//! give the true answer or the true error. So the card never has to explain
//! anything.

use std::collections::HashMap;
use std::fmt::Write;

use crate::ast::BinOp;
use crate::diag::{Diag, Span};
use crate::ir::*;

/// An array that the turns use.
pub struct Shared {
    /// Its variable, in the function that has the loop.
    pub var: usize,
    pub item: Ty,
    pub reads: bool,
    pub writes: bool,
    /// Each turn writes its own element, whatever happens: what was in there
    /// does not matter, when there are as many turns as elements.
    pub whole: bool,
}

impl Shared {
    pub fn used(&self) -> bool {
        self.reads || self.writes
    }
}

/// A loop for the card. The code finds its numbers in `u`: where the turns
/// start, how many there are and how wide a row of them is, then the `scalars`,
/// then the length of each array.
pub struct Kernel {
    pub code: String,
    pub scalars: Vec<(usize, Ty)>,
    pub arrays: Vec<Shared>,
}

const NUMBERS: &str = "the graphics card has arrays of numbers only";

/// The smallest number of 32 bits, which WGSL has no literal for.
const LEAST: &str = "i32(-2147483648)";

impl Kernel {
    /// The arrays that the card receives: of the others, it only has the length.
    pub fn given(&self) -> impl Iterator<Item = &Shared> {
        self.arrays.iter().filter(|a| a.used())
    }
}

/// How many turns a group has. A card runs a group together.
pub const GROUP: usize = 64;

/// The errors of the loops that a card cannot run.
pub fn refused(m: &Module) -> Vec<Diag> {
    let mut out = Vec::new();
    for f in m.fns.iter().filter(|f| !f.generic) {
        walk(&f.body, &mut |n| {
            if let Node::Parallel(p) = n
                && p.card
            {
                out.extend(kernel(m, f, p).err().into_iter().flatten());
            }
        });
    }
    out
}

/// Where these loops are: the function and the variable that counts.
pub fn all(m: &Module) -> Vec<(usize, usize)> {
    let mut out = Vec::new();
    for (i, f) in m.fns.iter().enumerate().filter(|(_, f)| !f.generic) {
        walk(&f.body, &mut |n| {
            if let Node::Parallel(p) = n
                && p.card
            {
                out.push((i, p.var));
            }
        });
    }
    out
}

/// The loops for JavaScript: the code of each, how many numbers `u` has, and
/// which of its arrays it writes.
pub fn list(m: &Module) -> String {
    let mut out = String::from("[");
    for f in m.fns.iter().filter(|f| !f.generic) {
        walk(&f.body, &mut |n| {
            if let Node::Parallel(p) = n
                && p.card
                && let Ok(k) = kernel(m, f, p)
            {
                let writes: Vec<String> = k.given().map(|a| a.writes.to_string()).collect();
                let words = 3 + k.scalars.len() + k.arrays.len();
                let _ = write!(
                    out,
                    "\n  {{ words: {words}, writes: [{}], code: `\n{}` }},",
                    writes.join(", "),
                    k.code.replace('\\', "\\\\").replace('`', "\\`").replace("${", "\\${")
                );
            }
        });
    }
    out + "\n]"
}

pub fn kernel(m: &Module, f: &Func, p: &Parallel) -> Result<Kernel, Vec<Diag>> {
    let mut s =
        Shader { m, errors: Vec::new(), scalars: Vec::new(), arrays: Vec::new(), structs: Vec::new(), fns: Vec::new() };
    let mut main = Body::new(f, HashMap::new());
    main.outside = Some(&p.turns.own);
    let turn = p.part.unwrap_or(p.var);
    main.used.push(turn);
    main.total = p.part.is_some();
    if let Some(body) = turns_of(turn, &p.turns.body) {
        s.lines(&mut main, body);
        for line in body {
            match line {
                TStmt::Store { arr, idx, .. } => {
                    if let (TKind::Var(v), TKind::Var(i)) = (&arr.kind, &idx.kind)
                        && *i == turn
                        && let Some(a) = s.arrays.iter_mut().find(|a| a.var == *v)
                    {
                        a.whole = !a.reads;
                    }
                }
                _ if leaves(line) => break,
                _ => {}
            }
        }
    }
    if !s.errors.is_empty() {
        return Err(s.errors);
    }
    let mut code = String::from("struct U {\n  start: i32,\n  turns: u32,\n  wide: u32,\n");
    for (v, t) in &s.scalars {
        let _ = writeln!(code, "  v{v}: {},", if matches!(t, Ty::Float32 | Ty::Float16) { "f32" } else { "i32" });
    }
    for i in 0..s.arrays.len() {
        let _ = writeln!(code, "  len{i}: u32,");
    }
    code += "}\n@group(0) @binding(0) var<uniform> u: U;\n@group(0) @binding(1) var<storage, read_write> flag: atomic<u32>;\n";
    for (n, (i, a)) in s.arrays.iter().enumerate().filter(|(_, a)| a.used()).enumerate() {
        code += &access(i, a, n + 2);
    }
    code += HELP;
    for (_, text) in &s.structs {
        code += text;
    }
    for (_, text) in &s.fns {
        code += text;
    }
    let _ = write!(
        code,
        "@compute @workgroup_size({GROUP})\nfn main(@builtin(global_invocation_id) id: vec3u) {{\n  \
         let turn = id.y * u.wide + id.x;\n  if (turn >= u.turns) {{ return; }}\n{}  v{turn} = u.start + i32(turn);\n",
        main.vars(&s)
    );
    let _ = write!(code, "  loop {{\n{}    break;\n  }}\n  if (bad) {{ atomicStore(&flag, 1u); }}\n}}\n", main.text);
    Ok(Kernel { code, scalars: s.scalars, arrays: s.arrays })
}

/// Can this line end the turn?
fn leaves(line: &TStmt) -> bool {
    match line {
        TStmt::Next => true,
        TStmt::If { then, els, .. } => then.iter().chain(els).any(leaves),
        TStmt::Arena(body) => body.iter().any(leaves),
        // A `next` in there is for the loop inside.
        _ => false,
    }
}

/// What a turn does.
fn turns_of(turn: usize, lines: &[TStmt]) -> Option<&[TStmt]> {
    lines.iter().find_map(|s| match s {
        TStmt::ForRange { var, body, .. } if *var == turn => Some(&body[..]),
        TStmt::ForRange { body, .. } => turns_of(turn, body),
        _ => None,
    })
}

/// The arithmetic of whole numbers, where what does not fit is `bad`.
const HELP: &str = "var<private> bad: bool;
fn fail() { bad = true; }
fn add(a: i32, b: i32) -> i32 { let r = a + b; if (((a ^ r) & (b ^ r)) < 0) { fail(); } return r; }
fn sub(a: i32, b: i32) -> i32 { let r = a - b; if (((a ^ b) & (a ^ r)) < 0) { fail(); } return r; }
fn mul(a: i32, b: i32) -> i32 { if (abs(f32(a) * f32(b)) > 2147482600.0) { fail(); } return a * b; }
fn div(a: i32, b: i32) -> i32 { if (b == 0 || (b == -1 && a == i32(-2147483648))) { fail(); return 0; } return a / b; }
fn rem(a: i32, b: i32) -> i32 { if (b == 0 || (b == -1 && a == i32(-2147483648))) { fail(); return 0; } return a % b; }
fn shl(a: i32, b: i32) -> i32 { let n = u32(b & 63); if (n > 31) { if (a != 0) { fail(); } return 0; } let r = a << n; if ((r >> n) != a) { fail(); } return r; }
fn shr(a: i32, b: i32) -> i32 { return a >> min(u32(b & 63), 31u); }
fn size(a: i32) -> i32 { if (a == i32(-2147483648)) { fail(); } return abs(a); }
fn within(a: i32, low: i32, high: i32) -> i32 { if (a < low || a > high) { fail(); } return a; }
fn whole(x: f32) -> i32 { if (!(abs(x) < 2147483500.0)) { fail(); return 0; } return i32(x); }
fn nearest(x: f32) -> i32 { return whole(x + select(-0.49999997, 0.49999997, x >= 0.0)); }
fn power(x: f32, y: f32) -> f32 { if (x < 0.0) { fail(); return 0.0; } return pow(x, y); }
";

/// The declaration of an array, and how to read and write an element. The card
/// has words of 32 bits: the small numbers share them.
fn access(i: usize, a: &Shared, binding: usize) -> String {
    let small = |bits: u32| (32 / bits, bits, if bits == 8 { "0xffu" } else { "0xffffu" });
    let (kind, value, per) = match a.item {
        Ty::Float32 => ("f32", "f32", None),
        Ty::Int32 => ("i32", "i32", None),
        Ty::Int => ("vec2u", "i32", None),
        Ty::Int16 => ("u32", "i32", Some(small(16))),
        Ty::Float16 => ("u32", "f32", Some(small(16))),
        Ty::Bool => ("u32", "bool", Some(small(8))),
        _ => ("u32", "i32", Some(small(8))),
    };
    let shared = per.is_some() && a.writes;
    let kind = if shared { "atomic<u32>".into() } else { kind.to_string() };
    let how = if a.writes { "read_write" } else { "read" };
    let mut out = format!("@group(0) @binding({binding}) var<storage, {how}> a{i}: array<{kind}>;\n");
    let past = |back: &str| format!("if (u32(i) >= u.len{i}) {{ fail(); return{back}; }}");
    if a.reads {
        let zero = match value {
            "bool" => " false",
            "f32" => " 0.0",
            _ => " 0",
        };
        let get = match per {
            Some((count, bits, _)) => {
                let word = format!("a{i}[u32(i) / {count}u]");
                let word = if shared { format!("atomicLoad(&{word})") } else { word };
                let at = format!("(u32(i) % {count}u) * {bits}u");
                match a.item {
                    Ty::Bool => format!("return extractBits({word}, {at}, 8u) != 0u;"),
                    Ty::Byte => format!("return i32(extractBits({word}, {at}, 8u));"),
                    Ty::Float16 => format!("return unpack2x16float(extractBits({word}, {at}, 16u)).x;"),
                    _ => format!("return extractBits(bitcast<i32>({word}), {at}, {bits}u);"),
                }
            }
            None if a.item == Ty::Int => format!(
                "let w = a{i}[i]; let n = bitcast<i32>(w.x); if (bitcast<i32>(w.y) != (n >> 31u)) {{ fail(); }} return n;"
            ),
            None => format!("return a{i}[i];"),
        };
        let _ = writeln!(out, "fn get{i}(i: i32) -> {value} {{ {} {get} }}", past(zero));
    }
    if a.writes {
        let set = match per {
            Some((count, bits, mask)) => {
                let bitsof = match a.item {
                    Ty::Bool => "select(0u, 1u, x)".to_string(),
                    Ty::Float16 => "(pack2x16float(vec2f(x, 0.0)) & 0xffffu)".into(),
                    _ => format!("(bitcast<u32>(x) & {mask})"),
                };
                format!(
                    "let s = (u32(i) % {count}u) * {bits}u; let w = u32(i) / {count}u; \
                     atomicAnd(&a{i}[w], ~({mask} << s)); atomicOr(&a{i}[w], {bitsof} << s);"
                )
            }
            None if a.item == Ty::Int => format!("a{i}[i] = vec2u(bitcast<u32>(x), bitcast<u32>(x >> 31u));"),
            None => format!("a{i}[i] = x;"),
        };
        let _ = writeln!(out, "fn set{i}(i: i32, x: {value}) {{ {} {set} }}", past(""));
    }
    out
}

/// A function as it is written: which it is, and the arrays that it is given.
type Made = (usize, Vec<Option<usize>>);

struct Shader<'a> {
    m: &'a Module,
    errors: Vec<Diag>,
    scalars: Vec<(usize, Ty)>,
    arrays: Vec<Shared>,
    structs: Vec<(usize, String)>,
    fns: Vec<(Made, String)>,
}

/// The code of the loop, or of a function that it calls.
struct Body<'a> {
    f: &'a Func,
    text: String,
    depth: usize,
    count: usize,
    /// The arrays among its variables, by their number on the card.
    arrays: HashMap<usize, usize>,
    /// The variables of the loop: the others come from outside.
    outside: Option<&'a std::ops::Range<usize>>,
    used: Vec<usize>,
    /// How many loops are around, inside the turn.
    loops: usize,
    /// It is a part of a total, and these are the totals of a smallest or a
    /// largest number.
    total: bool,
    firsts: Vec<usize>,
}

impl<'a> Body<'a> {
    fn new(f: &'a Func, arrays: HashMap<usize, usize>) -> Body<'a> {
        Body {
            f,
            text: String::new(),
            depth: 2,
            count: 0,
            arrays,
            outside: None,
            used: Vec::new(),
            loops: 0,
            total: false,
            firsts: Vec::new(),
        }
    }
    fn line(&mut self, s: &str) {
        let _ = writeln!(self.text, "{}{s}", "  ".repeat(self.depth));
    }
    /// Keeps a value, for what comes after.
    fn keep(&mut self, value: &str) -> String {
        self.count += 1;
        let name = format!("t{}", self.count);
        self.line(&format!("let {name} = {value};"));
        name
    }
    /// Its variables: each has the same place wherever it is set.
    fn vars(&self, s: &Shader) -> String {
        let mut used = self.used.clone();
        used.sort_unstable();
        used.dedup();
        used.iter().map(|v| format!("  var v{v}: {};\n", s.name(&self.f.vars[*v].ty))).collect()
    }
}

impl<'a> Shader<'a> {
    fn no(&mut self, at: Span, msg: impl Into<String>, help: impl Into<String>) -> String {
        // One mistake is often in several expressions, one inside the other.
        if self.errors.len() < 10 && !self.errors.iter().any(|d| d.span.start <= at.end && at.start <= d.span.end) {
            self.errors.push(Diag::new("E0217", at, msg).help(help));
        }
        "0".into()
    }

    /// The type of a value there.
    fn name(&self, t: &Ty) -> String {
        match t {
            Ty::Float32 | Ty::Float16 => "f32".into(),
            Ty::Bool => "bool".into(),
            Ty::Struct(i) => format!("S{i}"),
            _ => "i32".into(),
        }
    }

    /// Says no to what a card does not have, and writes the structs that it needs.
    fn has(&mut self, t: &Ty, at: Span) -> bool {
        let help = match t {
            Ty::Float32 | Ty::Float16 | Ty::Bool | Ty::Int | Ty::Byte | Ty::Int8 | Ty::Int16 | Ty::Int32 => {
                return true;
            }
            Ty::Void | Ty::Error => return true,
            Ty::Float => "it computes on 32 bits: make each number a `Float32` first, as in `i.to_f32 * 0.5`",
            Ty::Struct(i) => {
                if self.structs.iter().any(|(n, _)| n == i) {
                    return true;
                }
                let fields = self.m.structs[*i].fields.clone();
                if fields.iter().all(|(_, t)| !matches!(t, Ty::Array(_)) && self.has(t, at)) {
                    let list: String =
                        fields.iter().enumerate().map(|(n, (_, t))| format!(" f{n}: {},", self.name(t))).collect();
                    self.structs.push((*i, format!("struct S{i} {{{list} }}\n")));
                    return true;
                }
                "a struct there has numbers and `Bool` only"
            }
            Ty::Float32x8 | Ty::Floatx4 => "write the loop with single numbers: the card runs many turns at once",
            Ty::Array(_) => "a turn uses arrays from outside, and makes none",
            _ => "a turn works on numbers: do the rest after the loop",
        };
        let what = self.m.ty_name(t);
        self.no(at, format!("the graphics card has no `{what}`"), help);
        false
    }

    /// The number of an array on the card.
    fn array(&mut self, b: &Body, e: &TExpr) -> Option<usize> {
        let TKind::Var(v) = e.kind else {
            self.no(
                e.span,
                "a loop on the graphics card uses its arrays by their names",
                "give the array a name before the loop",
            );
            return None;
        };
        let Ty::Array(item) = &e.ty else { return None };
        Some(match b.arrays.get(&v) {
            Some(i) => *i,
            None if b.outside.is_some_and(|own| !own.contains(&v)) => {
                match self.arrays.iter().position(|a| a.var == v) {
                    Some(i) => i,
                    None => {
                        if let Ty::Struct(_) = **item {
                            self.no(e.span, NUMBERS, "use one array for each field");
                            return None;
                        }
                        if !self.has(item, e.span) {
                            return None;
                        }
                        self.arrays.push(Shared {
                            var: v,
                            item: (**item).clone(),
                            reads: false,
                            writes: false,
                            whole: false,
                        });
                        self.arrays.len() - 1
                    }
                }
            }
            None => {
                self.has(&e.ty, e.span);
                return None;
            }
        })
    }

    /// `xs[i]`
    fn element(&mut self, b: &Body, arr: &TExpr, i: &str) -> String {
        let Some(a) = self.array(b, arr) else { return "0".into() };
        self.arrays[a].reads = true;
        format!("get{a}({i})")
    }

    /// The values of some expressions, computed in this order.
    fn list(&mut self, b: &mut Body<'a>, all: &[&'a TExpr]) -> Vec<String> {
        let mut out: Vec<String> = Vec::new();
        for e in all {
            let before = b.text.len();
            let value = self.expr(b, e);
            if b.text.len() > before {
                // It has statements: what comes before them is computed before.
                let after = b.text.split_off(before);
                for x in &mut out {
                    *x = b.keep(x);
                }
                b.text += &after;
            }
            out.push(value);
        }
        out
    }

    fn turns(&mut self, b: &mut Body<'a>, body: &'a [TStmt]) {
        b.loops += 1;
        self.lines(b, body);
        b.loops -= 1;
    }

    fn block(&mut self, b: &mut Body<'a>, body: &'a [TStmt]) {
        b.depth += 1;
        self.lines(b, body);
        b.depth -= 1;
    }

    fn lines(&mut self, b: &mut Body<'a>, body: &'a [TStmt]) {
        for s in body {
            self.line(b, s);
        }
    }

    fn line(&mut self, b: &mut Body<'a>, s: &'a TStmt) {
        match s {
            // The largest total starts from the smallest number. One that is still
            // there at the end has seen no turn: the cores know what to do.
            TStmt::Set { var, value: TExpr { kind: TKind::Int(n @ (i64::MIN | i64::MAX)), .. }, .. } if b.total => {
                b.used.push(*var);
                b.firsts.push(*var);
                b.line(&format!("v{var} = {};", if *n < 0 { LEAST } else { "2147483647" }));
            }
            TStmt::Set { var, path, value } => {
                let x = self.expr(b, value);
                if self.has(&b.f.vars[*var].ty.clone(), value.span) {
                    b.used.push(*var);
                    b.line(&format!("v{var}{} = {x};", fields(path)));
                }
            }
            TStmt::Store { arr, idx, path, value, .. } => {
                if !path.is_empty() {
                    self.no(arr.span, NUMBERS, "use one array for each field");
                    return;
                }
                let Some(i) = self.array(b, arr) else { return };
                self.arrays[i].writes = true;
                let v = self.list(b, &[idx, value]);
                if let TKind::Var(from) = value.kind
                    && b.firsts.contains(&from)
                {
                    b.line(&format!("if (v{from} == {LEAST} || v{from} == 2147483647) {{ fail(); }}"));
                }
                b.line(&format!("set{i}({}, {});", v[0], v[1]));
            }
            TStmt::Expr(e) => {
                if let TKind::Nothing = e.kind {
                    return;
                }
                let x = self.expr(b, e);
                if e.ty == Ty::Void {
                    if !x.is_empty() {
                        b.line(&format!("{x};"));
                    }
                } else {
                    b.line(&format!("_ = {x};"));
                }
            }
            TStmt::If { cond, then, els } => {
                let x = self.expr(b, cond);
                b.line(&format!("if ({x}) {{"));
                self.block(b, then);
                if !els.is_empty() {
                    b.line("} else {");
                    self.block(b, els);
                }
                b.line("}");
            }
            TStmt::While { cond, body, .. } => {
                b.line("loop {");
                b.depth += 1;
                b.line("if (bad) { break; }");
                let x = self.expr(b, cond);
                b.line(&format!("if (!{x}) {{ break; }}"));
                self.turns(b, body);
                b.depth -= 1;
                b.line("}");
            }
            TStmt::ForRange { var, from, to, inclusive, body } => {
                let v = self.list(b, &[from, to]);
                let last = b.keep(&v[1]);
                b.used.push(*var);
                let test = if *inclusive { "<=" } else { "<" };
                b.count += 1;
                let i = format!("i{}", b.count);
                b.line(&format!("for (var {i} = {}; {i} {test} {last}; {i}++) {{", v[0]));
                b.depth += 1;
                b.line(&format!("v{var} = {i};"));
                if *inclusive {
                    // The one after the last may not exist.
                    b.line(&format!("if ({i} == 2147483647) {{ fail(); break; }}"));
                }
                self.turns(b, body);
                b.depth -= 1;
                b.line("}");
            }
            TStmt::ForEach { var, index, arr, body } if matches!(arr.ty, Ty::Array(_)) => {
                let Some(a) = self.array(b, arr) else { return };
                let own = b.f.vars[*var].ty.clone();
                if !self.has(&own, arr.span) {
                    return;
                }
                b.used.push(*var);
                b.count += 1;
                let i = format!("i{}", b.count);
                if let Some(n) = index {
                    b.used.push(*n);
                    b.line(&format!("v{n} = 0;"));
                }
                b.line(&format!("for (var {i} = 0; {i} < i32(u.len{a}); {i}++) {{"));
                b.depth += 1;
                let x = self.element(b, arr, &i);
                b.line(&format!("v{var} = {x};"));
                self.turns(b, body);
                if let Some(n) = index {
                    b.line("continuing {");
                    b.line(&format!("  v{n} = {i} + 1;"));
                    b.line("}");
                }
                b.depth -= 1;
                b.line("}");
            }
            TStmt::Arena(body) => self.lines(b, body),
            TStmt::Return(Some(e)) => {
                let x = self.expr(b, e);
                b.line(&format!("return {x};"));
            }
            TStmt::Return(None) => b.line("return;"),
            TStmt::Break => b.line("break;"),
            // A turn is a loop that runs once.
            TStmt::Next => b.line(if b.loops == 0 { "break;" } else { "continue;" }),
            TStmt::ForEach { arr, .. } | TStmt::ForHash { hash: arr, .. } => {
                self.has(&arr.ty.clone(), arr.span);
            }
            TStmt::Parallel(p) => {
                self.no(p.span, "a turn on the graphics card runs in order", "use `for` for the loop inside");
            }
            TStmt::Try(t) => {
                self.no(t.span, "a turn on the graphics card cannot catch an error", "put the `try` around the loop");
            }
        }
    }

    fn expr(&mut self, b: &mut Body<'a>, e: &'a TExpr) -> String {
        if !matches!(e.ty, Ty::Array(_)) && !self.has(&e.ty, e.span) {
            return "0".into();
        }
        match &e.kind {
            TKind::Int(n) => match i32::try_from(*n) {
                Ok(i32::MIN) => LEAST.into(),
                Ok(n) => format!("{n}"),
                Err(_) => {
                    self.no(e.span, "this number does not fit in 32 bits", "the graphics card has no larger `Int`")
                }
            },
            TKind::Float(x) => {
                let x = *x as f32;
                if x.is_finite() { format!("{x:?}f") } else { format!("bitcast<f32>({}u + u.turns * 0u)", x.to_bits()) }
            }
            TKind::Bool(x) => x.to_string(),
            TKind::Var(v) => match b.outside {
                Some(own) if !own.contains(v) => {
                    if !self.scalars.iter().any(|(s, _)| s == v) {
                        if let Ty::Struct(_) = e.ty {
                            return self.no(
                                e.span,
                                "the graphics card cannot see a struct from outside",
                                "give the loop each number in a variable of its own",
                            );
                        }
                        self.scalars.push((*v, e.ty.clone()));
                    }
                    if e.ty == Ty::Bool { format!("(u.v{v} != 0)") } else { format!("u.v{v}") }
                }
                _ => {
                    b.used.push(*v);
                    format!("v{v}")
                }
            },
            TKind::Bin(op, l, r) => {
                let v = self.list(b, &[l, r]);
                self.bin(*op, &l.ty, &v[0], &v[1])
            }
            TKind::And(l, r) | TKind::Or(l, r) => {
                let and = matches!(e.kind, TKind::And(..));
                let first = self.expr(b, l);
                let before = b.text.len();
                b.depth += 1;
                let second = self.expr(b, r);
                b.depth -= 1;
                if b.text.len() == before {
                    return format!("({first} {} {second})", if and { "&&" } else { "||" });
                }
                // The second one has statements, for when it counts.
                let inside = b.text.split_off(before);
                b.count += 1;
                let name = format!("t{}", b.count);
                b.line(&format!("var {name} = {first};"));
                b.line(&format!("if ({}{name}) {{", if and { "" } else { "!" }));
                b.text += &inside;
                b.line(&format!("  {name} = {second};"));
                b.line("}");
                name
            }
            TKind::Not(x) => format!("(!{})", self.expr(b, x)),
            TKind::Neg(x) => {
                let v = self.expr(b, x);
                if x.ty == Ty::Int { format!("sub(0, {v})") } else { format!("(-{v})") }
            }
            TKind::Index(arr, idx) if matches!(arr.ty, Ty::Array(_)) => {
                let i = self.expr(b, idx);
                self.element(b, arr, &i)
            }
            TKind::Field(x, n) => format!("{}.f{n}", self.expr(b, x)),
            TKind::Struct(given) => {
                let v = self.list(b, &given.iter().map(|(_, e)| e).collect::<Vec<_>>());
                let mut v: Vec<(usize, String)> = given.iter().map(|(n, _)| *n).zip(v).collect();
                v.sort_by_key(|(n, _)| *n);
                let list = v.into_iter().map(|(_, x)| x).collect::<Vec<_>>().join(", ");
                format!("{}({list})", self.name(&e.ty))
            }
            TKind::With(x, given) => {
                let all: Vec<&TExpr> = std::iter::once(&**x).chain(given.iter().map(|(_, e)| e)).collect();
                let v = self.list(b, &all);
                b.count += 1;
                let name = format!("t{}", b.count);
                b.line(&format!("var {name} = {};", v[0]));
                for ((n, _), x) in given.iter().zip(&v[1..]) {
                    b.line(&format!("{name}.f{n} = {x};"));
                }
                name
            }
            TKind::Do(first, value) => {
                self.lines(b, first);
                if let TKind::Nothing = value.kind { String::new() } else { self.expr(b, value) }
            }
            TKind::Call(g, args) => self.call(b, *g, args, e.span),
            TKind::Builtin(what, args) => self.builtin(b, *what, args, e),
            TKind::Nothing | TKind::Error => String::new(),
            TKind::Array(_) | TKind::ArrayFill(..) | TKind::ArrayRoom(_) => {
                self.has(&e.ty, e.span);
                "0".into()
            }
            _ => self.no(
                e.span,
                "the graphics card cannot do this",
                "a turn works on numbers: do the rest after the loop",
            ),
        }
    }

    fn bin(&mut self, op: BinOp, t: &Ty, a: &str, b: &str) -> String {
        let float = matches!(t, Ty::Float32);
        let (sign, call) = match op {
            BinOp::Add => ("+", "add"),
            BinOp::Sub => ("-", "sub"),
            BinOp::Mul => ("*", "mul"),
            BinOp::Div => ("/", "div"),
            BinOp::Rem => ("%", "rem"),
            BinOp::Shl => ("", "shl"),
            BinOp::Shr => ("", "shr"),
            BinOp::BitAnd => ("&", ""),
            BinOp::BitOr => ("|", ""),
            BinOp::BitXor => ("^", ""),
            BinOp::Eq => ("==", ""),
            BinOp::Ne => ("!=", ""),
            BinOp::Lt => ("<", ""),
            BinOp::Le => ("<=", ""),
            BinOp::Gt => (">", ""),
            BinOp::Ge => (">=", ""),
        };
        if float || call.is_empty() { format!("({a} {sign} {b})") } else { format!("{call}({a}, {b})") }
    }

    fn call(&mut self, b: &mut Body<'a>, g: usize, args: &'a [TExpr], at: Span) -> String {
        let f = &self.m.fns[g];
        if f.recursive {
            let msg = format!("the graphics card cannot run `{}`, which calls itself", f.name);
            return self.no(at, msg, "write it with a loop");
        }
        let mut shares = false;
        walk(&f.body, &mut |n| shares |= matches!(n, Node::Parallel(_)));
        if shares {
            let msg =
                format!("`{}` shares a loop between cores, and a turn on the graphics card runs in order", f.name);
            return self.no(at, msg, "give it a plain `for`");
        }
        let mut arrays = Vec::new();
        let mut plain = Vec::new();
        for a in args {
            if let Ty::Array(_) = a.ty {
                let Some(n) = self.array(b, a) else { return "0".into() };
                arrays.push(Some(n));
            } else {
                arrays.push(None);
                plain.push(a);
            }
        }
        let v = self.list(b, &plain);
        let key = (g, arrays);
        let n = match self.fns.iter().position(|(k, _)| *k == key) {
            Some(n) => n,
            None => {
                let mut inner = Body::new(f, HashMap::new());
                inner.arrays = key.1.iter().enumerate().filter_map(|(i, a)| Some((i, (*a)?))).collect();
                inner.depth = 1;
                let mut head = Vec::new();
                for (i, (_, t)) in f.params.iter().enumerate().filter(|(_, (_, t))| !matches!(t, Ty::Array(_))) {
                    if !self.has(t, at) {
                        return "0".into();
                    }
                    head.push(format!("p{i}: {}", self.name(t)));
                    inner.line(&format!("v{i} = p{i};"));
                    inner.used.push(i);
                }
                let before = self.errors.len();
                self.lines(&mut inner, &f.body);
                if self.errors.len() > before {
                    // The error is far from the loop.
                    for d in &mut self.errors[before..] {
                        d.message += &format!(", and a `gpu for` calls `{}`", f.name);
                    }
                    return "0".into();
                }
                let back = if f.ret == Ty::Void { String::new() } else { format!(" -> {}", self.name(&f.ret)) };
                if f.ret != Ty::Void && !matches!(f.body.last(), Some(TStmt::Return(_))) {
                    inner.line(&format!("return {}();", self.name(&f.ret)));
                }
                // Those that it calls came before it.
                let text = format!(
                    "fn f{}({}){back} {{\n{}{}}}\n",
                    self.fns.len(),
                    head.join(", "),
                    inner.vars(self),
                    inner.text
                );
                self.fns.push((key, text));
                self.fns.len() - 1
            }
        };
        format!("f{n}({})", v.join(", "))
    }

    fn builtin(&mut self, b: &mut Body<'a>, what: Builtin, args: &'a [TExpr], e: &'a TExpr) -> String {
        use Builtin as B;
        match what {
            B::ArrayLen => return self.array(b, &args[0]).map_or("0".into(), |a| format!("i32(u.len{a})")),
            // `[a, b].min` makes no array there.
            B::Min | B::Max => {
                if let TKind::Array(items) = &args[0].kind {
                    let v = self.list(b, &items.iter().collect::<Vec<_>>());
                    let is = if what == B::Min { "<" } else { ">" };
                    let mut best = v[0].clone();
                    for x in &v[1..] {
                        let (a, x) = (b.keep(&best), b.keep(x));
                        best = format!("select({a}, {x}, {x} {is} {a})");
                    }
                    return best;
                }
            }
            B::Panic => return "fail()".into(),
            B::Assert => {
                let x = self.expr(b, &args[0]);
                b.line(&format!("if (!{x}) {{ fail(); }}"));
                return String::new();
            }
            _ => {}
        }
        let known = matches!(
            what,
            B::Sqrt
                | B::Abs
                | B::Floor
                | B::Ceil
                | B::Round
                | B::IntToFloat
                | B::FloatToInt
                | B::ToFloat
                | B::Widen
                | B::Narrow
                | B::Math(_)
                | B::Power
        );
        if !known {
            return self.no(
                e.span,
                "the graphics card cannot do this",
                "a turn works on numbers: do the rest after the loop",
            );
        }
        let v = self.list(b, &args.iter().collect::<Vec<_>>());
        let of = &args[0].ty;
        match what {
            B::Sqrt => format!("sqrt({})", v[0]),
            B::Abs if of.is_whole() => format!("size({})", v[0]),
            B::Abs => format!("abs({})", v[0]),
            B::Floor => format!("whole(floor({}))", v[0]),
            B::Ceil => format!("whole(ceil({}))", v[0]),
            B::Round => format!("nearest({})", v[0]),
            B::FloatToInt => format!("whole({})", v[0]),
            B::IntToFloat => format!("f32({})", v[0]),
            B::ToFloat if e.ty == Ty::Float16 => format!("quantizeToF16({})", v[0]),
            B::ToFloat | B::Widen => v[0].clone(),
            B::Narrow => match e.ty.ends() {
                Some((0, _)) => format!("({} & 255)", v[0]),
                Some((low, high)) if e.ty != Ty::Int32 => format!("within({}, {low}, {high})", v[0]),
                _ => v[0].clone(),
            },
            B::Power => match args[1].kind {
                TKind::Int(n @ 1..=31) => {
                    let x = b.keep(&v[0]);
                    (1..n).fold(x.clone(), |all, _| format!("mul({all}, {x})"))
                }
                _ => self.no(e.span, "the graphics card cannot do this", "multiply in a loop"),
            },
            B::Math(f) => match *f {
                "sin" | "cos" | "tan" | "asin" | "acos" | "atan" | "sinh" | "cosh" | "tanh" | "exp" | "log"
                | "log2" => {
                    format!("{f}({})", v[0])
                }
                "log10" => format!("(log({}) * 0.4342945)", v[0]),
                "atan2" => format!("atan2({}, {})", v[0], v[1]),
                "hypot" => format!("length(vec2f({}, {}))", v[0], v[1]),
                "pow" => format!("power({}, {})", v[0], v[1]),
                _ => self.no(e.span, format!("the graphics card has no `{f}`"), "compute it from `exp` and `log`"),
            },
            _ => "0".into(),
        }
    }
}

fn fields(path: &[usize]) -> String {
    path.iter().map(|n| format!(".f{n}")).collect()
}
