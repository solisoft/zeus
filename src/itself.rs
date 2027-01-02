//! The compiler written in Zeus, in `compiler/`, against this one. Both write
//! what they read of a program as text, which has to be the same.

use std::fmt::Write;
use std::path::{Path, PathBuf};
use std::process::Command;

use crate::ast::*;
use crate::diag::{Diag, Span};
#[cfg(unix)]
use crate::json::Json;
use crate::json::json_str;
use crate::{build, codegen, fmt, lexer, parser, source, wasm, writes};

pub mod typed;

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

/// The compiler in Zeus, compiled by this one, in a folder that goes away with it.
struct Made {
    folder: PathBuf,
    exe: PathBuf,
}

impl Drop for Made {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.folder);
    }
}

fn made(what: &str) -> Made {
    let folder = std::env::temp_dir().join(format!("zeus-itself-{what}-{}", std::process::id()));
    std::fs::create_dir_all(&folder).unwrap();
    let main = root("compiler/main.zs");
    let (src, prog, diags) = source::load(main.to_str().unwrap(), &Default::default()).unwrap();
    assert!(diags.is_empty(), "{}", crate::diag::render_all(&src, &diags, false));
    let module =
        crate::check::check(&src, &prog).unwrap_or_else(|d| panic!("{}", crate::diag::render_all(&src, &d, false)));
    let exe = folder.join("zeus-in-zeus").with_extension(std::env::consts::EXE_EXTENSION);
    let opts = build::Options { overflow: true, native: false, lib: false, debug: false, fast: true };
    build::compile_to(&module, &src, &main, &exe, &opts).unwrap();
    Made { folder, exe }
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

/// The same program with other names, types, values or lines. Most of them can be
/// read, and are wrong.
fn altered(text: &str, seed: u64) -> String {
    let mut pick = numbers(seed ^ 0xa17e ^ text.len() as u64);
    let mut out = text.to_string();
    for _ in 0..1 + pick(2) {
        let mut lines: Vec<&str> = out.split('\n').collect();
        let (a, b) = (pick(lines.len()), pick(lines.len()));
        let moved = match pick(10) {
            0 => Some(lines.remove(a)),
            1 => {
                lines.insert(b, lines[a]);
                None
            }
            2 => {
                lines.swap(a, b);
                None
            }
            _ => Some(""),
        };
        if moved != Some("") {
            out = lines.join("\n");
            continue;
        }
        // The words, the numbers and the texts of the program, and what else
        // could be there.
        let mut all: Vec<(usize, &str)> = Vec::new();
        let mut from = 0;
        while from < out.len() {
            let rest = &out[from..];
            let word = |c: char| c.is_alphanumeric() || c == '_';
            let size = match rest.chars().next().unwrap() {
                '"' => rest[1..].find(['"', '\n']).map_or(rest.len(), |n| n + 2),
                '#' => rest.find('\n').unwrap_or(rest.len()),
                c if word(c) => rest.find(|c| !word(c)).unwrap_or(rest.len()),
                c => c.len_utf8(),
            };
            if size > 1 || rest.starts_with(word) {
                all.push((from, &rest[..size]));
            }
            from += size;
        }
        all.retain(|(_, w)| !w.starts_with('#') && !w.contains('\n'));
        if all.is_empty() {
            continue;
        }
        let kind = |w: &str| match w.chars().next() {
            Some('"' | '0'..='9') => 0,
            Some(c) if c.is_uppercase() => 1,
            _ => 2,
        };
        let (at, old) = all[pick(all.len())];
        let others = match kind(old) {
            0 => &["0", "-1", "300", "1.5", "\"a\"", "nil", "true", "[]", "{}", "[1, 2]", "2.5.to_f32"][..],
            1 => &["Int", "Float", "Bool", "String", "Byte", "Int32", "Float32", "Float16", "Int[]", "Float?", "Void"],
            _ => &["and", "or", "not", "return", "x", "self", "length", "nil", "throw", "push", "map"],
        };
        let same: Vec<&str> = all.iter().map(|w| w.1).filter(|w| kind(w) == kind(old)).collect();
        let new = if pick(3) == 0 { others[pick(others.len())] } else { same[pick(same.len())] }.to_string();
        out.replace_range(at..at + old.len(), &new);
    }
    out
}

/// The same program with other operators and other numbers. Most of them are right,
/// and loops do not check the same things before their first turn.
fn turned(text: &str, seed: u64) -> String {
    const KINDS: [&[&str]; 7] = [
        &["+", "-", "*"],
        &["<", "<=", ">", ">="],
        &["==", "!="],
        &["&", "|", "^"],
        &["<<", ">>"],
        &["and", "or"],
        &["+=", "-=", "*="],
    ];
    const NUMBERS: [&str; 16] = [
        "0",
        "1",
        "2",
        "3",
        "7",
        "8",
        "16",
        "63",
        "255",
        "1000",
        "65536",
        "2147483647",
        "4294967295",
        "4294967296",
        "4611686018427387904",
        "9223372036854775807",
    ];
    let mut pick = numbers(seed ^ 0x7a9e ^ text.len() as u64);
    let mut words: Vec<String> = text.split(' ').map(String::from).collect();
    let number = |w: &str| w.len() < 19 && w.trim_end_matches(['\n', ')', ']', ',']).parse::<u32>().is_ok();
    let at: Vec<usize> = (0..words.len())
        .filter(|i| {
            number(&words[*i]) || KINDS.iter().any(|k| k.contains(&words[*i].as_str())) || words[*i].contains("..")
        })
        .collect();
    for _ in 0..if at.is_empty() { 0 } else { 1 + pick(6) } {
        let w = &mut words[at[pick(at.len())]];
        if let Some(kind) = KINDS.iter().find(|k| k.contains(&w.as_str())) {
            *w = kind[pick(kind.len())].into();
        } else if w.contains("...") {
            *w = w.replace("...", "..");
        } else if w.contains("..") {
            *w = w.replace("..", "...");
        } else {
            let digits = w.bytes().take_while(u8::is_ascii_digit).count();
            w.replace_range(..digits, NUMBERS[pick(NUMBERS.len())]);
        }
    }
    words.join(" ")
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

/// A program of the repository, or this one in its place.
struct Sample {
    name: String,
    text: Option<String>,
}

impl Sample {
    fn has(&self, what: &str) -> bool {
        match &self.text {
            Some(text) => text.contains(what),
            None => std::fs::read_to_string(root(&self.name)).unwrap().contains(what),
        }
    }
}

/// Every program here, each with what `more` makes of its text. The second number
/// it is given is how many of them are wanted.
fn samples(more: impl Fn(&str, u64) -> Vec<(String, String)>) -> Vec<Sample> {
    let mut files = Vec::new();
    for f in ["bench", "compiler", "examples", "ruby", "src", "tests"] {
        programs(&root(f), &mut files);
    }
    // `ZEUS_MORE=FOLDER` adds the programs that `tests/random` left there.
    if let Ok(folder) = std::env::var("ZEUS_MORE") {
        programs(Path::new(&folder), &mut files);
    }
    let mut all = Vec::new();
    // `ZEUS_DAMAGED=100` makes more of them. A compiler that is not optimised is slow.
    let count = std::env::var("ZEUS_DAMAGED").ok().and_then(|n| n.parse().ok()).unwrap_or(if cfg!(debug_assertions) {
        1
    } else {
        4
    });
    for f in &files {
        let text = std::fs::read_to_string(f).unwrap();
        // The programs of the past are like those of today.
        let count = if f.to_str().unwrap().contains("past") { count.min(1) } else { count };
        let name = f.strip_prefix(root("")).unwrap_or(f).display().to_string();
        let made = more(&text, count).into_iter();
        all.extend(made.map(|(what, text)| Sample { name: format!("{name}, {what}"), text: Some(text) }));
        all.push(Sample { name, text: None });
    }
    all
}

/// What the compiler in Zeus writes for these programs. One that stops it stops it
/// alone.
fn said(exe: &Path, args: &[&str], files: &[PathBuf]) -> Vec<String> {
    let here = std::env::current_dir().unwrap();
    let out = Command::new(exe).args(args).args(files).env("PWD", here).output().unwrap();
    let text = String::from_utf8_lossy(&out.stdout);
    let all: Vec<&str> = text.split("== next\n").collect();
    if all.len() == files.len() + 1 {
        return all[..files.len()].iter().map(|s| s.to_string()).collect();
    }
    if files.len() == 1 {
        return vec![format!("it stops: {}", String::from_utf8_lossy(&out.stderr))];
    }
    files.iter().flat_map(|f| said(exe, args, std::slice::from_ref(f))).collect()
}

/// The compiler in Zeus has to write with `args` what `want` gives for the same
/// file.
fn compare(made: &Made, args: &[&str], samples: &[Sample], want: impl Fn(&Path) -> String + Sync) {
    let keep = std::env::temp_dir().join(format!("zeus-itself-{}.zs", args[0]));
    // The files of the compiler are the longest ones, and come one after the other.
    let next = std::sync::atomic::AtomicUsize::new(0);
    let code = std::sync::atomic::AtomicUsize::new(0);
    let some: Vec<&[Sample]> = samples.chunks(25).collect();
    let work = |n: usize| {
        // Always the same files: thousands of them would fill a small disk.
        let folder = made.folder.join(n.to_string());
        std::fs::create_dir_all(&folder).unwrap();
        let mut wrong = Vec::new();
        while let Some(some) = some.get(next.fetch_add(1, std::sync::atomic::Ordering::Relaxed)) {
            let place = |(i, s): (usize, &Sample)| match &s.text {
                None => root(&s.name),
                Some(text) => {
                    let file = folder.join(format!("{i}.zs"));
                    std::fs::write(&file, text).unwrap();
                    file
                }
            };
            let files: Vec<PathBuf> = some.iter().enumerate().map(place).collect();
            for ((s, file), got) in some.iter().zip(&files).zip(said(&made.exe, args, &files)) {
                // Windows has words of its own for it, and this compiler repeats them.
                let want = want(file)
                    .replace("The system cannot find the file specified.", "No such file or directory")
                    .replace(
                        "The system cannot find the path specified. (os error 3)",
                        "No such file or directory (os error 2)",
                    )
                    // A folder in place of a file.
                    .replace("Access is denied. (os error 5)", "Is a directory (os error 21)");
                code.fetch_add(
                    (want.contains("\ndefine ") || want.contains("\n== loop ")) as usize,
                    std::sync::atomic::Ordering::Relaxed,
                );
                if got != want {
                    let at = got.lines().zip(want.lines()).find(|(a, b)| a != b);
                    let _ = std::fs::copy(file, &keep);
                    wrong.push(format!("{}:\n{at:?}\n(the text is in {})", s.name, keep.display()));
                }
            }
        }
        wrong
    };
    let wrong: Vec<String> = std::thread::scope(|s| {
        let work = &work;
        let start =
            move |n: usize| std::thread::Builder::new().stack_size(64 << 20).spawn_scoped(s, move || work(n)).unwrap();
        let all: Vec<_> = (0..8).map(start).collect();
        all.into_iter().flat_map(|t| t.join().unwrap()).collect()
    });
    let (all, code) = (samples.len(), code.into_inner());
    println!("{}: {all} texts, {code} with code", args.join(" "));
    assert!(args[0] != "ir" || code > all / 4, "{code} of {all} have code");
    assert!(wrong.is_empty(), "{} of {all} are not the same\n{:.9000}", wrong.len(), wrong.join("\n\n"));
}

/// The lexer, the parser and the formatter in Zeus do with every program here
/// what these do, and with those that are untidy or damaged too.
#[test]
fn reads_like_the_one_in_zeus() {
    let all = samples(|text, count| {
        let mut out: Vec<_> = (0..count).map(|seed| (format!("damaged {seed}"), damaged(text, seed))).collect();
        out.push(("untidy".into(), untidy(text, text.len() as u64)));
        out
    });
    compare(&made("tree"), &["tree"], &all, |file| tree(&std::fs::read_to_string(file).unwrap()));
}

/// The checker in Zeus gives the same types, or the same mistakes, to every program
/// here, and to those that are altered too.
#[test]
fn checks_like_the_one_in_zeus() {
    let all = samples(|text, count| {
        // Alone in a folder, it would not find the files that it needs.
        let count = if text.contains("import \"") { 0 } else { count };
        (0..count).map(|seed| (format!("altered {seed}"), altered(text, seed))).collect()
    });
    let own = root("src");
    let args = ["typed", own.to_str().unwrap()];
    compare(&made("typed"), &args, &all, |file| typed_text(file.to_str().unwrap()));
}

/// What `main.zs` writes for `typed`: the program once checked, or its mistakes.
fn typed_text(path: &str) -> String {
    let (src, mut prog, mut diags) = source::load(path, &Default::default()).unwrap();
    if diags.is_empty() {
        crate::tests::keep(&mut prog);
        match crate::check::check_types(&src, &prog) {
            Ok(m) => return typed::module(&m),
            Err(all) => diags = all,
        }
    }
    diags.iter().map(diag).collect()
}

/// The generator in Zeus writes the same LLVM IR for every program here, and for
/// those that are altered too.
#[test]
fn compiles_like_the_one_in_zeus() {
    let wanted = std::env::var("ZEUS_HOW");
    let ways = ["fast", "", "fast,wasm", "debug", "fast,wrap", "fast,wasm,threads", "fast,units"];
    let made = made("ir");
    // The first way has the most to get wrong.
    for how in ways.iter().filter(|w| wanted.as_ref().is_ok_and(|x| x == **w) || wanted.is_err()) {
        let all = samples(|text, count| {
            let count = if text.contains("import \"") { 0 } else { count };
            let count = if *how == "fast" { count } else { count.div_ceil(4) };
            let more = (0..count).map(|seed| (format!("turned {seed}"), turned(text, seed)));
            let wrong = (0..if *how == "fast" { count } else { 0 }).map(|s| (format!("altered {s}"), altered(text, s)));
            more.chain(wrong).collect()
        });
        let (own, turned_on) = (root("src"), format!("{how},{}", std::env::consts::ARCH));
        let args = ["ir", own.to_str().unwrap(), &turned_on];
        compare(&made, &args, &all, |file| ir_text(file.to_str().unwrap(), how));
    }
}

/// What `main.zs` writes for `ir`: the program for LLVM, or its mistakes.
fn ir_text(path: &str, how: &str) -> String {
    let (src, mut prog, mut diags) = source::load(path, &Default::default()).unwrap();
    if diags.is_empty() {
        crate::tests::keep(&mut prog);
        match crate::check::check_types(&src, &prog) {
            Ok(m) => {
                let on = |name: &str| how.split(',').any(|h| h == name);
                let (wasm, threads) = (on("wasm"), on("threads"));
                let opts =
                    codegen::Options { overflow: !on("wrap"), debug: on("debug"), fast: on("fast"), wasm, threads };
                if on("units") {
                    return codegen::units(&m, &src, &opts).join("== unit\n");
                }
                return codegen::generate(&m, &src, &opts);
            }
            Err(all) => diags = all,
        }
    }
    diags.iter().map(diag).collect()
}

/// The C and the JavaScript around a library are the same too.
#[test]
fn wraps_like_the_one_in_zeus() {
    let all = samples(|text, count| {
        // Without a function for others, there is little to write.
        let count = if text.contains("import \"") || !text.contains("export def") { 0 } else { count };
        (0..count).map(|seed| (format!("turned {seed}"), turned(text, seed))).collect()
    });
    let own = root("src");
    compare(&made("around"), &["around", own.to_str().unwrap()], &all, around_text);
}

/// What `main.zs` writes for `around`: what goes with a library, or its mistakes.
fn around_text(path: &Path) -> String {
    let (src, mut prog, mut diags) = source::load(path.to_str().unwrap(), &Default::default()).unwrap();
    if diags.is_empty() {
        crate::tests::keep(&mut prog);
        match crate::check::check_types(&src, &prog) {
            Ok(m) => {
                let name = build::module_name(path);
                let mut all = vec![build::header(&m, &name), build::manifest(&m, &src, &name)];
                all.extend(build::wrappers(&m, &src, &name));
                all.push(wasm::bridge(&m, writes::uses_threads(&m)));
                all.push(format!("system {}\n", writes::uses_system(&m).map_or(-1, |at| at.start as i64)));
                return all.join("== part\n");
            }
            Err(all) => diags = all,
        }
    }
    diags.iter().map(diag).collect()
}

/// The loops for the graphics card are the same, or refused for the same reasons.
#[test]
fn draws_like_the_one_in_zeus() {
    let all = samples(|text, count| {
        let count = if text.contains("import \"") || !text.contains("gpu for") { 0 } else { count };
        let more = (0..4 * count).map(|seed| (format!("turned {seed}"), turned(text, seed)));
        more.chain((0..4 * count).map(|seed| (format!("altered {seed}"), altered(text, seed)))).collect()
    });
    let all: Vec<Sample> = all.into_iter().filter(|s| s.has("gpu for")).collect();
    let own = root("src");
    compare(&made("card"), &["card", own.to_str().unwrap()], &all, card_text);
}

/// What `main.zs` writes for `card`: the loops for the graphics card, or why it has
/// none.
fn card_text(path: &Path) -> String {
    let (src, mut prog, mut diags) = source::load(path.to_str().unwrap(), &Default::default()).unwrap();
    if diags.is_empty() {
        crate::tests::keep(&mut prog);
        match crate::check::check_types(&src, &prog) {
            Ok(m) => {
                diags = crate::card::refused(&m);
                if diags.is_empty() {
                    return crate::card::text(&m);
                }
            }
            Err(all) => diags = all,
        }
    }
    diags.iter().map(diag).collect()
}

/// `zeus context` says the same of every function.
#[test]
fn explains_like_the_one_in_zeus() {
    let own = root("src");
    compare(&made("contexts"), &["contexts", own.to_str().unwrap()], &samples(|_, _| Vec::new()), contexts_text);
}

/// What `main.zs` writes for `contexts`: that of every function, or the mistakes.
fn contexts_text(path: &Path) -> String {
    let (src, mut prog, diags) = source::load(path.to_str().unwrap(), &Default::default()).unwrap();
    crate::tests::keep(&mut prog);
    let checked = if diags.is_empty() { crate::check::check_types(&src, &prog) } else { Err(diags) };
    let m = match checked {
        Ok(m) => m,
        Err(all) => return all.iter().map(diag).collect(),
    };
    let here = m.fns.iter().filter(|f| !src.files[src.file(f.span.start)].own);
    let one = |f: &crate::ir::Func| {
        [false, true]
            .map(|json| crate::context::context(&m, &src, &f.name, json).unwrap_or(format!("no function {}\n", f.name)))
    };
    here.flat_map(one).collect::<Vec<_>>().join("== function\n")
}

/// `zeus fix` corrects the same, in the programs with mistakes.
#[test]
fn corrects_like_the_one_in_zeus() {
    let all = samples(|text, count| {
        let count = if text.contains("import \"") { 0 } else { count.div_ceil(2) };
        (0..count).map(|seed| (format!("altered {seed}"), altered(text, seed))).collect()
    });
    let own = root("src");
    compare(&made("fixed"), &["fixed", own.to_str().unwrap()], &all, fixed_text);
}

/// What `main.zs` writes for `fixed`: the files that change, and the mistakes left.
fn fixed_text(path: &Path) -> String {
    let mut edited = source::Edited::new();
    let ((_, left), _) = crate::fix(path.to_str().unwrap(), &mut edited).unwrap();
    let mut texts: Vec<String> = edited.into_values().collect();
    texts.sort();
    let left: String = left.err().iter().flatten().map(diag).collect();
    texts.join("== file\n") + "== left\n" + &left
}

/// `zeus lsp` answers the same to an editor, about programs that are often wrong.
#[test]
#[cfg(unix)]
fn answers_like_the_one_in_zeus() {
    let all = samples(|text, count| {
        // The start of a program is what someone has written so far.
        let cut = |seed: u64| {
            let at = numbers(seed ^ text.len() as u64)(text.len());
            text[..(0..=at).rev().find(|i| text.is_char_boundary(*i)).unwrap()].to_string()
        };
        let one = |seed: u64| [(format!("altered {seed}"), altered(text, seed)), (format!("cut {seed}"), cut(seed))];
        (0..count.div_ceil(2)).flat_map(one).collect()
    });
    let made = made("lsp");
    let next = std::sync::atomic::AtomicUsize::new(0);
    let some: Vec<&[Sample]> = all.chunks(25).collect();
    let work = |n: usize| {
        let folder = made.folder.join(n.to_string());
        std::fs::create_dir_all(&folder).unwrap();
        let folder = folder.canonicalize().unwrap();
        let mut wrong = Vec::new();
        while let Some(some) = some.get(next.fetch_add(1, std::sync::atomic::Ordering::Relaxed)) {
            let mut messages = vec![message(Some(0), "initialize", [("rootUri", Json::Null)].into())];
            let mut from = Vec::new();
            for (i, s) in some.iter().enumerate() {
                from.push(messages.len());
                let (path, text) = match &s.text {
                    None => (root(&s.name).canonicalize().unwrap(), std::fs::read_to_string(root(&s.name)).unwrap()),
                    Some(text) => (folder.join(format!("{i}.zs")), text.clone()),
                };
                talk(&path, &text, &mut messages);
            }
            let name = |i: usize| &some[from.iter().filter(|f| **f <= i).count().saturating_sub(1)].name;
            let (got, want) = (written(&made.exe, &messages), crate::lsp::said(&messages));
            let asked =
                |m: &Json| messages.iter().position(|a| m.get("id") != &Json::Null && a.get("id") == m.get("id"));
            let mut last = 0;
            for (i, want) in want.iter().enumerate() {
                last = asked(want).unwrap_or(last);
                if got.get(i) != Some(want) {
                    let got = got.get(i).map_or("nothing".into(), |m| m.to_string());
                    wrong.push(format!("{}: {}\n  in Zeus: {got}\n  here:    {want}", name(last), messages[last]));
                    break;
                }
            }
        }
        wrong
    };
    let wrong: Vec<String> = std::thread::scope(|s| {
        let work = &work;
        let start =
            move |n: usize| std::thread::Builder::new().stack_size(64 << 20).spawn_scoped(s, move || work(n)).unwrap();
        let all: Vec<_> = (0..8).map(start).collect();
        all.into_iter().flat_map(|t| t.join().unwrap()).collect()
    });
    assert!(
        wrong.is_empty(),
        "{} of {} talks differ\n{}",
        wrong.len(),
        some.len(),
        wrong[..wrong.len().min(8)].join("\n")
    );
}

#[cfg(unix)]
fn message(id: Option<usize>, method: &str, params: Json) -> Json {
    let head = [("jsonrpc".to_string(), "2.0".into())].into_iter();
    let id = id.map(|n| ("id".to_string(), n.into()));
    Json::Map(head.chain(id).chain([("method".to_string(), method.into()), ("params".to_string(), params)]).collect())
}

#[cfg(unix)]
/// An editor opens a file, asks about it in some places, and closes it.
fn talk(path: &Path, text: &str, to: &mut Vec<Json>) {
    let path = path.display().to_string().replace('\\', "/").replace(' ', "%20");
    let path = path.strip_prefix("//?/").unwrap_or(&path);
    let uri = format!("file://{}{path}", if path.starts_with('/') { "" } else { "/" });
    let doc = || -> Json { [("uri", uri.clone().into())].into() };
    let open = [("uri", uri.clone().into()), ("text", text.into())].into();
    to.push(message(None, "textDocument/didOpen", [("textDocument", open)].into()));
    let mut ask = |method: &str, more: Vec<(&str, Json)>| {
        let all = [("textDocument", doc())].into_iter().chain(more);
        let params = Json::Map(all.map(|(k, v)| (k.to_string(), v)).collect());
        to.push(message(Some(to.len()), &format!("textDocument/{method}"), params));
    };
    for method in ["documentSymbol", "semanticTokens/full", "formatting"] {
        ask(method, Vec::new());
    }
    let point = |line: usize, column: usize| -> Json { [("line", line.into()), ("character", column.into())].into() };
    let whole = [("start", point(0, 0)), ("end", point(1 << 20, 0))].into();
    ask("codeAction", vec![("range", whole)]);
    let lines: Vec<&str> = text.lines().collect();
    let mut pick = numbers(text.len() as u64);
    // A compiler that is not optimised is slow.
    let slow = cfg!(debug_assertions);
    for n in 0..if slow { 8 } else { 24 } {
        let line = pick(lines.len() + 1);
        let here = lines.get(line).copied().unwrap_or("");
        // Most of what someone asks is after a dot or a bracket, or on a word.
        let marks: Vec<usize> = here
            .char_indices()
            .filter(|(_, c)| if n % 2 == 0 { ".@(,:".contains(*c) } else { *c == ' ' })
            .map(|(i, _)| i + 1)
            .collect();
        let at = if marks.is_empty() { pick(here.len() + 2) } else { marks[pick(marks.len())] };
        let at = || vec![("position", point(line, at))];
        ask("hover", at());
        ask("definition", at());
        ask("documentHighlight", at());
        ask("prepareRename", at());
        // Each of these checks the program again, with all that it imports.
        if n < if text.contains("import \"") { 2 - slow as usize } else { 6 } {
            ask("completion", at());
            ask("signatureHelp", at());
        }
    }
    to.push(message(None, "textDocument/didClose", [("textDocument", doc())].into()));
}

#[cfg(unix)]
/// What the server in Zeus writes when it reads these messages.
fn written(exe: &Path, messages: &[Json]) -> Vec<Json> {
    use std::io::Write;
    let mut server = Command::new(exe)
        .arg("lsp")
        .env("ZEUS_OWN", root("src"))
        .stdin(std::process::Stdio::piped())
        .stdout(std::process::Stdio::piped())
        .spawn()
        .unwrap();
    let mut input = server.stdin.take().unwrap();
    let text: String =
        messages.iter().map(|m| m.to_string()).map(|m| format!("Content-Length: {}\r\n\r\n{m}", m.len())).collect();
    let write = std::thread::spawn(move || input.write_all(text.as_bytes()));
    let out = server.wait_with_output().unwrap().stdout;
    let _ = write.join();
    let out = String::from_utf8(out).unwrap();
    let (mut left, mut all) = (&out[..], Vec::new());
    while let Some((head, rest)) = left.split_once("\r\n\r\n") {
        let size: usize = head.strip_prefix("Content-Length: ").unwrap().parse().unwrap();
        if rest.len() < size {
            break;
        }
        all.push(Json::parse(&rest[..size]).unwrap());
        left = &rest[size..];
    }
    all
}

/// The compiler in Zeus makes the files that this one makes, byte by byte. The first
/// of them is itself.
#[test]
#[cfg(unix)]
fn builds_like_the_one_in_zeus() {
    let made = made("build");
    // With a cache of its own, it has all to make.
    let build_with = |file: &str, out: &Path, words: &[&str]| {
        let done = Command::new(&made.exe)
            .args(["build", file, "-o"])
            .arg(out)
            .args(words)
            .env("PWD", std::env::current_dir().unwrap())
            .env("ZEUS_OWN", root("src"))
            .env("XDG_CACHE_HOME", made.folder.join("cache"))
            .output()
            .unwrap();
        assert!(done.status.success(), "{file}: {}", String::from_utf8_lossy(&done.stderr));
    };
    // What it makes, and what this one makes.
    let same = |file: &str, out: &str, words: &[&str]| {
        let file = root(file).display().to_string();
        let folders = ["zeus", "rust"].map(|who| made.folder.join(who).join(out).with_extension("files"));
        folders.iter().for_each(|f| std::fs::create_dir_all(f).unwrap());
        build_with(&file, &folders[0].join(out), words);

        let (src, prog, _) = source::load(&file, &Default::default()).unwrap();
        let module = crate::check::check(&src, &prog).unwrap_or_else(|_| panic!("{file} has mistakes"));
        let on = |word| words.contains(&word);
        let opts =
            build::Options { overflow: true, native: false, lib: on("--lib"), debug: on("-g"), fast: !on("-O0") };
        let to = folders[1].join(out);
        match on("--wasm") {
            true => build::compile_wasm(&module, &src, &to, &opts).unwrap(),
            false => build::compile_to(&module, &src, Path::new(&file), &to, &opts).unwrap(),
        }
        let files = |folder: &Path| -> Vec<(std::ffi::OsString, Vec<u8>)> {
            let all = std::fs::read_dir(folder).unwrap().map(|e| e.unwrap());
            // On a Mac, what a debugger needs is in a folder. The linker writes there,
            // and in the program, where the objects were and when.
            let same = |p: &Path| p.is_dir() || cfg!(target_os = "macos") && on("-g") && !on("--wasm");
            let read = |p: PathBuf| if same(&p) { Vec::new() } else { std::fs::read(p).unwrap() };
            let mut all: Vec<_> = all.map(|e| (e.file_name(), read(e.path()))).collect();
            all.sort();
            all
        };
        let [zeus, rust] = [files(&folders[0]), files(&folders[1])];
        let names = |all: &[(std::ffi::OsString, Vec<u8>)]| all.iter().map(|f| f.0.clone()).collect::<Vec<_>>();
        assert_eq!(names(&zeus), names(&rust), "{file}");
        for (z, r) in zeus.iter().zip(&rust) {
            assert!(z.1 == r.1, "{file} {words:?}: {:?} is not the same", z.0);
        }
    };
    let programs: [(&str, &str, &[&str]); 13] = [
        // With the name that `made` gave it: a Mac signs it with that, and this
        // compiler takes the one it has kept.
        ("compiler/main.zs", "zeus-in-zeus", &[]),
        ("tests/run/hashes.zs", "fast", &[]),
        ("tests/run/hashes.zs", "debug", &["-g", "-O0"]),
        ("tests/lib/compact.zs", "libcompact.so", &["--lib"]),
        ("tests/lib/kept.zs", "libkept.so", &["--lib"]),
        ("tests/lib/names.zs", "libnames.so", &["--lib"]),
        ("tests/lib/compact.zs", "compact.js", &["--wasm"]),
        ("tests/lib/cores.zs", "cores.js", &["--wasm"]),
        ("tests/lib/errors.zs", "errors.js", &["--wasm", "-g"]),
        ("tests/lib/writes.zs", "writes.js", &["--wasm"]),
        ("tests/run/pieces.zs", "pieces", &[]),
        ("examples/temple.zs", "libtemple.so", &["--lib"]),
        ("examples/temple.zs", "temple.js", &["--wasm"]),
    ];
    // The clang of a Mac has no WebAssembly.
    let targets = Command::new("clang").arg("--print-targets").output().unwrap().stdout;
    let wasm = String::from_utf8_lossy(&targets).contains("wasm32");
    std::thread::scope(|s| {
        for (file, out, words) in programs.into_iter().filter(|p| wasm || !p.2.contains(&"--wasm")) {
            let same = &same;
            s.spawn(move || same(file, out, words));
        }
    });
    // A file can import the first one, whatever way that one is written.
    std::fs::write(made.folder.join("a.zs"), "import \"./b.zs\"\n\ndef one -> Int\n  1\nend\n\nprint(two())\n")
        .unwrap();
    std::fs::write(made.folder.join("b.zs"), "import \"./a.zs\"\n\ndef two -> Int\n  one() + 1\nend\n").unwrap();
    for file in ["a.zs", "./a.zs", "zeus/../a.zs"] {
        let mut run = Command::new(&made.exe);
        let done = run.current_dir(&made.folder).args(["check", file]).env("ZEUS_OWN", root("src")).output().unwrap();
        assert!(done.status.success(), "{file}: {}", String::from_utf8_lossy(&done.stderr));
    }
    // Windows gives paths as it writes them, and a message shows them so. Here it
    // is a file with that name.
    std::fs::create_dir_all(made.folder.join("deep")).unwrap();
    std::fs::write(made.folder.join("deep/d.zs"), "def two -> Int\n  2\nend\n").unwrap();
    let text = "import \"./d.zs\"\n\ndef one -> Int\n  two()\nend\n";
    for (twice, said) in [("", ""), ("def one -> Int\n  1\nend\n", "the other one is at deep\\c.zs:3")] {
        std::fs::write(made.folder.join("deep\\c.zs"), format!("{text}{twice}")).unwrap();
        let mut run = Command::new(&made.exe);
        run.current_dir(&made.folder).args(["check", "deep\\c.zs"]);
        let done = run.env("ZEUS_OWN", root("src")).env("OS", "Windows_NT").output().unwrap();
        let text = String::from_utf8_lossy(&done.stderr);
        assert!(done.status.success() == said.is_empty() && text.contains(said), "{text}");
    }
}
