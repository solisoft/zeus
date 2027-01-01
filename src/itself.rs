//! The compiler written in Zeus, in `compiler/`, against this one. Both write
//! what they read of a program as text, which has to be the same.

use std::fmt::Write;
use std::path::{Path, PathBuf};
use std::process::Command;

use crate::ast::*;
use crate::diag::{Diag, Span};
use crate::json::json_str;
use crate::{build, fmt, lexer, parser, source};

struct Shower(String);

impl Shower {
    fn program(&mut self, p: &Program) {
        for i in &p.imports {
            self.0 += "import";
            self.name(i);
            self.0 += "\n";
        }
        p.fns.iter().for_each(|f| self.function(f));
        for d in &p.structs {
            let _ = write!(self.0, "struct {} {}", d.span.start, d.span.end);
            self.word(&d.name, d.name_span);
            self.names(&d.generics);
            self.params(&d.fields);
            if let Some(all) = &d.variants {
                for v in all {
                    self.0 += "\n  variant";
                    self.word(&v.name, v.name_span);
                    self.params(&v.fields);
                }
                self.0 += "\n  enum";
            }
            self.0 += "\n";
        }
        for c in &p.consts {
            self.0 += "const";
            self.word(&c.name, c.name_span);
            self.expr(&c.value);
            self.0 += "\n";
        }
        self.0 += "main";
        self.body(&p.main);
        self.0 += "\n";
    }
    fn function(&mut self, f: &FnDecl) {
        let kind = match f.kind {
            FnKind::Normal => "def",
            FnKind::Export => "export",
            FnKind::Extern => "extern",
            FnKind::Keep => "keep",
        };
        assert_eq!(f.head.start, f.span.start);
        let _ = write!(self.0, "{kind} {} {} {} {} {}", f.span.start, f.head.end, f.span.end, f.pure, f.outer);
        self.word(&f.name, f.name_span);
        if let Some(o) = &f.owner {
            self.0 += " of";
            self.name(o);
        }
        self.names(&f.generics);
        self.params(&f.params);
        if let Some(t) = &f.ret {
            self.0 += " ->";
            self.ty(t);
        }
        self.body(&f.body);
        self.0 += "\n";
    }
    fn word(&mut self, text: &str, s: Span) {
        let _ = write!(self.0, " {}@{}-{}", json_str(text), s.start, s.end);
    }
    fn name(&mut self, (text, s): &(String, Span)) {
        self.word(text, *s);
    }
    fn names(&mut self, all: &[(String, Span)]) {
        self.0 += " [";
        all.iter().for_each(|n| self.name(n));
        self.0 += "]";
    }
    fn params(&mut self, all: &[Param]) {
        self.0 += " <";
        for p in all {
            self.word(&p.name, p.span);
            self.ty(&p.ty);
        }
        self.0 += ">";
    }
    fn ty(&mut self, t: &TypeExpr) {
        let _ = write!(self.0, " {{{}-{}", t.span().start, t.span().end);
        match t {
            TypeExpr::Name(n, _) => self.0 += &format!(" {n}"),
            TypeExpr::Array(of, _) => {
                self.0 += " array";
                self.ty(of);
            }
            TypeExpr::Opt(of, _) => {
                self.0 += " opt";
                self.ty(of);
            }
            TypeExpr::Hash(k, v, _) => {
                self.0 += " hash";
                self.ty(k);
                self.ty(v);
            }
            TypeExpr::Of(n, at, types, _) => {
                self.0 += " of";
                self.word(n, *at);
                types.iter().for_each(|t| self.ty(t));
            }
            TypeExpr::Fn(params, ret, _) => {
                self.0 += " fn";
                params.iter().for_each(|t| self.ty(t));
                self.0 += " ->";
                self.ty(ret);
            }
        }
        self.0 += "}";
    }
    fn body(&mut self, body: &[Stmt]) {
        self.0 += " (";
        body.iter().for_each(|s| self.stmt(s));
        self.0 += ")";
    }
    fn exprs<'a>(&mut self, what: &str, items: impl IntoIterator<Item = &'a Expr>) {
        self.0 += what;
        items.into_iter().for_each(|e| self.expr(e));
    }
    fn expr(&mut self, e: &Expr) {
        let _ = write!(self.0, " ({}-{} ", e.span.start, e.span.end);
        match &e.kind {
            ExprKind::Int(v) => self.0 += &format!("int {v}"),
            ExprKind::Float(v) => {
                self.0 += "float ";
                self.0 += &v.to_le_bytes().map(|b| b.to_string()).join(".");
            }
            ExprKind::Bool(v) => self.0 += &format!("bool {v}"),
            ExprKind::Nil => self.0 += "nil",
            ExprKind::Str(t) => self.0 += &format!("text {}", json_str(t)),
            ExprKind::Interp(items) => self.exprs("interp", items),
            ExprKind::Name(n) => self.0 += &format!("name {n}"),
            ExprKind::Type(n, types) => {
                self.0 += &format!("type {n}");
                types.iter().for_each(|t| self.ty(t));
            }
            ExprKind::Bin(op, l, r) => self.exprs(op.text(), [&**l, r]),
            ExprKind::And(l, r) => self.exprs("and", [&**l, r]),
            ExprKind::Or(l, r) => self.exprs("or", [&**l, r]),
            ExprKind::OrElse(l, r) => self.exprs("else", [&**l, r]),
            ExprKind::Not(of) => self.exprs("not", [&**of]),
            ExprKind::Neg(of) => self.exprs("neg", [&**of]),
            ExprKind::Call { name, name_span, args } => {
                self.0 += "call";
                self.word(name, *name_span);
                self.exprs("", args);
            }
            ExprKind::Method { recv, name, name_span, args } => {
                self.0 += "method";
                self.expr(recv);
                self.word(name, *name_span);
                for a in args {
                    if let Some(n) = &a.name {
                        self.0 += " :";
                        self.name(n);
                    }
                    self.expr(&a.value);
                }
            }
            ExprKind::Index(of, at) => self.exprs("index", [&**of, at]),
            ExprKind::Array(items) => self.exprs("array", items),
            ExprKind::Hash(pairs) => self.exprs("hash", pairs.iter().flat_map(|(k, v)| [k, v])),
            ExprKind::Block(vars, body) => {
                self.0 += "block";
                self.names(vars);
                self.body(body);
            }
            ExprKind::Choice(way) => {
                self.0 += "choice";
                self.stmt(way);
            }
        }
        self.0 += ")";
    }
    fn pat(&mut self, p: &Pat) {
        let _ = write!(self.0, " ({}-{} ", p.span.start, p.span.end);
        match &p.kind {
            PatKind::Any => self.0 += "any",
            PatKind::Bind(n) => self.0 += &format!("bind {n}"),
            PatKind::Nil => self.0 += "nil",
            PatKind::Value(v) => self.exprs("value", [v]),
            PatKind::Variant { owner, name, fields } => {
                self.0 += "variant";
                self.name(owner);
                self.name(name);
                if let Some(all) = fields {
                    self.0 += " fields";
                    all.iter().for_each(|p| self.pat(p));
                }
            }
        }
        self.0 += ")";
    }
    fn stmt(&mut self, s: &Stmt) {
        let _ = write!(self.0, "\n  ({}-{} ", s.span.start, s.span.end);
        match &s.kind {
            StmtKind::Let { name, name_span, ty, value } => {
                self.0 += "let";
                self.word(name, *name_span);
                ty.iter().for_each(|t| self.ty(t));
                self.expr(value);
            }
            StmtKind::Assign { target, op, value } => {
                self.0 += "set";
                op.iter().for_each(|op| self.0 += &format!(" {}", op.text()));
                self.exprs("", [target, value]);
            }
            StmtKind::Expr(value) => self.exprs("value", [value]),
            StmtKind::If { cond, then, els } => {
                self.exprs("if", [cond]);
                self.body(then);
                self.body(els);
            }
            StmtKind::Match { on, arms } => {
                self.exprs("match", [on]);
                for a in arms {
                    self.0 += " arm";
                    a.pats.iter().for_each(|p| self.pat(p));
                    if let Some(g) = &a.guard {
                        self.exprs(" guard", [g]);
                    }
                    self.body(&a.body);
                }
            }
            StmtKind::Group(body) => {
                self.0 += "group";
                self.body(body);
            }
            StmtKind::While { cond, body } => {
                self.exprs("while", [cond]);
                self.body(body);
            }
            StmtKind::ForRange { by, var, from, to, inclusive, body } => {
                let who = match by {
                    By::One => "one",
                    By::Cores => "cores",
                    By::Card => "card",
                };
                self.0 += &format!("for {who} {inclusive}");
                self.name(var);
                self.exprs("", [from, to]);
                self.body(body);
            }
            StmtKind::ForEach { var, iter, body } => {
                self.0 += "foreach";
                self.name(var);
                self.expr(iter);
                self.body(body);
            }
            StmtKind::Each { at, iter, indexed, vars, body } => {
                self.0 += &format!("each {indexed} {}-{}", at.start, at.end);
                self.expr(iter);
                self.names(vars);
                self.body(body);
            }
            StmtKind::Arena(body) => {
                self.0 += "arena";
                self.body(body);
            }
            StmtKind::Try { body, catch, finally } => {
                self.0 += "try";
                self.body(body);
                if let Some((name, body)) = catch {
                    self.0 += " catch";
                    name.iter().for_each(|n| self.name(n));
                    self.body(body);
                }
                if let Some(body) = finally {
                    self.0 += " finally";
                    self.body(body);
                }
            }
            StmtKind::Return(value) => {
                self.0 += "return";
                value.iter().for_each(|v| self.expr(v));
            }
            StmtKind::Give(value) => self.exprs("give", [value]),
            StmtKind::Break => self.0 += "break",
            StmtKind::Next => self.0 += "next",
        }
        self.0 += ")";
    }
}

fn diag(d: &Diag) -> String {
    let mut o = format!("{} {} {} {}", d.code, d.span.start, d.span.end, json_str(&d.message));
    if let Some(h) = &d.help {
        o += &format!(" help {}", json_str(h));
    }
    if let Some(f) = &d.fix {
        o += &format!(" fix {} {} {} {}", f.span.start, f.span.end, json_str(&f.replacement), f.safe);
    }
    o + "\n"
}

/// What `main.zs` writes for `tree`: the program with its layout, or its first
/// mistake, then what can be read of it and all the mistakes, in the two ways to
/// mend a text.
fn tree(text: &str) -> String {
    let all = 0..text.len();
    let mut s = Shower("strict\n".into());
    let tokens = lexer::lex(text, all.clone());
    match tokens.and_then(|t| parser::parse(t.clone()).map(|p| (t, p))) {
        Ok((tokens, p)) => {
            s.program(&p);
            s.0 += &fmt::format(text, &tokens).unwrap_or("no layout\n".into());
        }
        Err(d) => s.0 += &diag(&d),
    }
    for short in [false, true] {
        let _ = writeln!(s.0, "mend {short}");
        let (tokens, diags) = lexer::mend(text, all.clone(), short);
        let (p, more) = parser::mend(text, tokens);
        s.program(&p);
        diags.iter().chain(&more).for_each(|d| s.0 += &diag(d));
    }
    s.0
}

fn root(path: &str) -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join(path)
}

/// Every program of these folders, and of those inside.
fn programs(folder: &Path, to: &mut Vec<PathBuf>) {
    let mut all: Vec<_> = std::fs::read_dir(folder).unwrap().map(|e| e.unwrap().path()).collect();
    all.sort();
    for p in all {
        if p.is_dir() {
            programs(&p, to);
        } else if p.extension().is_some_and(|e| e == "zs") {
            to.push(p);
        }
    }
}

/// The compiler in Zeus, compiled by this one.
fn made(folder: &Path) -> PathBuf {
    let main = root("compiler/main.zs");
    let (src, prog, diags) = source::load(main.to_str().unwrap(), &Default::default()).unwrap();
    assert!(diags.is_empty(), "{}", crate::diag::render_all(&src, &diags, false));
    let module =
        crate::check::check(&src, &prog).unwrap_or_else(|d| panic!("{}", crate::diag::render_all(&src, &d, false)));
    let out = folder.join("zeus-in-zeus").with_extension(std::env::consts::EXE_EXTENSION);
    let opts = build::Options { overflow: true, native: false, lib: false, debug: false, fast: true };
    build::compile_to(&module, &src, &main, &out, &opts).unwrap();
    out
}

/// Numbers below the one it is given, always the same ones for a seed.
fn numbers(seed: u64) -> impl FnMut(usize) -> usize {
    let mut state = seed.wrapping_mul(0x9e37_79b9_7f4a_7c15) ^ 0x5bd1_e995;
    move |n: usize| {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        (state >> 16) as usize % n.max(1)
    }
}

/// The same program with its spaces in disorder, for `zeus fmt`.
fn untidy(text: &str, seed: u64) -> String {
    let mut pick = numbers(seed);
    let mut out = String::new();
    for line in text.split_inclusive('\n') {
        if line.contains('"') {
            out += line;
            continue;
        }
        out += &" ".repeat(pick(9));
        let between = [",", " ,", ",   "][pick(3)];
        out += &if line.contains('#') { line.trim_start().into() } else { line.trim_start().replace(", ", between) };
        out += ["", "", "", "", "\n", "\n\n"][pick(6)];
    }
    out
}

/// The same text with a piece missing, twice, or with something else in it.
fn damaged(text: &str, seed: u64) -> String {
    let mut pick = numbers(seed ^ text.len() as u64);
    let mut out = text.to_string();
    for _ in 0..1 + pick(3) {
        let mut ends = [pick(out.len() + 1), 0];
        ends[1] = (ends[0] + pick(12)).min(out.len());
        for e in &mut ends {
            while !out.is_char_boundary(*e) {
                *e -= 1;
            }
        }
        let new = [
            "",
            "",
            "\"",
            "#{",
            "}",
            "end",
            "\n",
            "(",
            ")",
            "do |x|",
            "if",
            " ?? ",
            "<",
            ">>",
            "é",
            "\\u{d800}",
            "case",
            "@",
            "0x",
            ".",
            "99999999999999999999",
            "match",
            " => ",
            "{",
            "let",
            "elsif",
            "rescue",
            "pure ",
            "export ",
            "struct A\n",
            "enum B\n",
            "\t",
            "\u{a0}",
            "$",
            "parallel for",
            "catch",
            "begin\n",
        ][pick(37)];
        out.replace_range(ends[0]..ends[1], new);
    }
    out
}

/// The lexer, the parser and the formatter in Zeus do with every program here
/// what these do, and with those that are untidy or damaged too.
#[test]
fn reads_like_the_one_in_zeus() {
    let folder = std::env::temp_dir().join(format!("zeus-itself-{}", std::process::id()));
    std::fs::create_dir_all(&folder).unwrap();
    let exe = made(&folder);
    let mut files = Vec::new();
    for f in ["bench", "compiler", "examples", "ruby", "src", "tests"] {
        programs(&root(f), &mut files);
    }
    let mut texts: Vec<(String, String)> = Vec::new();
    // `ZEUS_DAMAGED=100` makes more of them.
    let count = std::env::var("ZEUS_DAMAGED").ok().and_then(|n| n.parse().ok()).unwrap_or(4);
    for f in &files {
        let text = std::fs::read_to_string(f).unwrap();
        // The programs of the past are like those of today.
        let more = if f.to_str().unwrap().contains("past") { count.min(1) } else { count };
        let name = f.strip_prefix(root("")).unwrap().display().to_string();
        texts.extend((0..more).map(|seed| (format!("{name}, damaged {seed}"), damaged(&text, seed))));
        texts.push((format!("{name}, untidy"), untidy(&text, text.len() as u64)));
        texts.push((name, text));
    }
    let threads = 8;
    let parts: Vec<&[(String, String)]> = texts.chunks(texts.len().div_ceil(threads)).collect();
    let wrong: Vec<String> = std::thread::scope(|s| {
        let work = |(n, part): (usize, &[(String, String)])| {
            let folder = folder.join(n.to_string());
            std::fs::create_dir_all(&folder).unwrap();
            let mut wrong = Vec::new();
            for some in part.chunks(100) {
                // Always the same files: thousands of them would fill a small disk.
                let names: Vec<_> = (0..some.len()).map(|i| folder.join(format!("{i}.zs"))).collect();
                names.iter().zip(some).for_each(|(n, (_, t))| std::fs::write(n, t).unwrap());
                let out = Command::new(&exe).arg("tree").args(&names).output().unwrap();
                let said = String::from_utf8_lossy(&out.stdout).into_owned();
                let said: Vec<&str> = said.split("== next\n").collect();
                for (i, (name, text)) in some.iter().enumerate() {
                    let want = tree(text);
                    let got = said.get(i).copied().unwrap_or("");
                    if got != want {
                        let at = got.lines().zip(want.lines()).find(|(a, b)| a != b);
                        let err = String::from_utf8_lossy(&out.stderr);
                        let keep = std::env::temp_dir().join("zeus-itself-wrong.zs");
                        let _ = std::fs::write(&keep, text);
                        wrong.push(format!("{name}:\n{at:?}\n{err}(the text is in {})", keep.display()));
                    }
                }
            }
            wrong
        };
        let all: Vec<_> = parts
            .into_iter()
            .enumerate()
            .map(|p| std::thread::Builder::new().stack_size(64 << 20).spawn_scoped(s, move || work(p)).unwrap())
            .collect();
        all.into_iter().flat_map(|t| t.join().unwrap()).collect()
    });
    std::fs::remove_dir_all(&folder).unwrap();
    println!("{} texts", texts.len());
    assert!(wrong.is_empty(), "{} of {} are read otherwise\n{:.9000}", wrong.len(), texts.len(), wrong.join("\n\n"));
}
