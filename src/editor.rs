//! What an editor asks about a program while someone writes it. The program is
//! often wrong at that moment: what can be read of it still answers.

use std::collections::BTreeSet;
use std::path::PathBuf;

use crate::ast::{FnDecl, FnKind, Param, Program, StructDecl};
use crate::diag::{Diag, Span};
use crate::ir::Module;
use crate::lexer::{self, KEYWORDS, StrPart, Tok, Token};
use crate::source::{self, Edited, Sources};
use crate::uses::{CURSOR, Item, Kind, Use, Uses};
use crate::{check, context, fmt, parser, tests};

/// A file with what it imports, once checked.
pub struct Look {
    pub src: Sources,
    pub prog: Program,
    pub uses: Uses,
    pub diags: Vec<Diag>,
    /// The program, if it has no error.
    module: Option<Module>,
}

/// Reads and checks the file `root`.
pub fn look(root: &str, edited: &Edited) -> Result<Look, String> {
    let (src, mut prog, mut diags) = source::load(root, edited)?;
    tests::keep(&mut prog);
    let (uses, module) = check::look(&src, &prog);
    let module = match module {
        // What is wrong with a program that is not whole says nothing.
        Err(more) if diags.is_empty() => {
            diags = more;
            None
        }
        Err(_) => None,
        Ok(m) if diags.is_empty() => Some(m),
        Ok(_) => None,
    };
    Ok(Look { src, prog, uses, diags, module })
}

/// A part of a file.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub struct Spot {
    pub file: PathBuf,
    /// Offsets in the file.
    pub start: usize,
    pub end: usize,
    /// The same as an editor counts.
    pub from: (usize, usize),
    pub to: (usize, usize),
}

/// A declaration, for the outline of a file.
pub struct Entry {
    pub name: String,
    pub kind: Kind,
    pub detail: String,
    pub whole: Span,
    pub at: Span,
    pub inside: Vec<Entry>,
}

/// A function around the cursor, with the argument that is being written.
pub struct Signature {
    pub label: String,
    pub text: String,
    pub params: Vec<String>,
    pub current: usize,
}

impl Look {
    pub fn spot(&self, s: Span) -> Spot {
        let file = &self.src.files[self.src.file(s.start)];
        Spot {
            file: file.real.clone(),
            start: s.start - file.start,
            end: s.end - file.start,
            from: self.src.position(s.start),
            to: self.src.position(s.end),
        }
    }

    // ---- one name -----------------------------------------------------------

    /// Where the name at `at` is declared, or the file that an `import` names.
    pub fn definition(&self, at: usize) -> Option<Spot> {
        if let Some((_, file)) = self.src.links.iter().find(|(s, _)| s.start <= at && at <= s.end) {
            let start = self.src.files[*file].start;
            return Some(self.spot(Span::new(start, start)));
        }
        let to = self.uses.at(at)?.to;
        (to.end > 0).then(|| self.spot(to))
    }

    /// What to show over a name, in Markdown.
    pub fn hover(&self, at: usize) -> Option<(Span, String)> {
        let u = self.uses.at(at)?;
        let (code, text) = self.about(u);
        Some((u.at, if text.is_empty() { fenced(&code) } else { format!("{}\n\n{text}", fenced(&code)) }))
    }

    /// The declaration of a name in a few lines of code, and what is said of it.
    fn about(&self, u: &Use) -> (String, String) {
        let name = self.src.slice(u.at);
        let kept = u.kind == Kind::Variable && self.line_of(u.to).starts_with("keep ");
        let code = match u.kind {
            Kind::Known(d) | Kind::KnownType(d) => return (d.0.to_string(), d.1.to_string()),
            Kind::Keyword => name.to_string(),
            Kind::Type => return (name.to_string(), "A type that each call decides.".into()),
            Kind::Variable | Kind::Parameter => {
                let ty = self.uses.types.get(&u.to.start).map_or("?", String::as_str);
                format!("{}{name}: {ty}", if kept { "keep " } else { "" })
            }
            Kind::Function | Kind::Method => match self.function(u.to) {
                Some(f) => one_line(self.src.slice(f.head)),
                None => name.to_string(),
            },
            Kind::Struct | Kind::Enum => match self.structure(u.to) {
                Some(d) => self.outline(d),
                None => name.to_string(),
            },
            Kind::Constant => self.line_of(u.to).trim().to_string(),
            Kind::Field | Kind::Variant => self.member(u.to).unwrap_or_else(|| name.to_string()),
        };
        let alone = matches!(u.kind, Kind::Variable | Kind::Parameter) && !kept;
        let mut text = if alone { String::new() } else { self.comment(u.to) };
        if matches!(u.kind, Kind::Function | Kind::Method)
            && let Some(m) = &self.module
            && let Some(f) = m.fns.iter().find(|f| f.span.start <= u.to.start && u.to.end <= f.span.end)
        {
            let words = context::words(f.effects);
            if !words.is_empty() {
                let sep = if text.is_empty() { "" } else { "\n\n" };
                text.push_str(&format!("{sep}*{}*", words.join(", ")));
            }
        }
        (code, text)
    }

    fn function(&self, name: Span) -> Option<&FnDecl> {
        self.prog.fns.iter().find(|f| f.name_span == name)
    }
    fn structure(&self, name: Span) -> Option<&StructDecl> {
        self.prog.structs.iter().find(|d| d.name_span == name)
    }

    fn line_of(&self, at: Span) -> &str {
        self.src.line(self.src.place(at.start).0)
    }

    /// The lines of comments just above a declaration.
    fn comment(&self, at: Span) -> String {
        let (line, _) = self.src.place(at.start);
        let first = self.src.files[self.src.file(at.start)].line + 1;
        let above = (first..line).rev().map(|n| self.src.line(n).trim());
        let mut lines: Vec<&str> = above.take_while(|l| l.starts_with('#')).map(|l| l[1..].trim()).collect();
        lines.reverse();
        lines.join("\n")
    }

    /// A struct without its methods.
    fn outline(&self, d: &StructDecl) -> String {
        let generics = self.generics(d);
        let mut out = format!("{} {}{generics}\n", if d.variants.is_some() { "enum" } else { "struct" }, d.name);
        for f in &d.fields {
            out.push_str(&format!("  {}\n", self.param(f)));
        }
        for v in d.variants.iter().flatten() {
            out.push_str(&format!("  {}\n", self.variant(&v.name, &v.fields)));
        }
        out + "end"
    }
    fn generics(&self, d: &StructDecl) -> String {
        let names: Vec<&str> = d.generics.iter().map(|(n, _)| n.as_str()).collect();
        if names.is_empty() { String::new() } else { format!("<{}>", names.join(", ")) }
    }
    fn param(&self, p: &Param) -> String {
        format!("{}: {}", p.name, self.src.slice(p.ty.span()))
    }
    fn variant(&self, name: &str, fields: &[Param]) -> String {
        let fields: Vec<String> = fields.iter().map(|f| self.param(f)).collect();
        if fields.is_empty() { name.to_string() } else { format!("{name}({})", fields.join(", ")) }
    }

    /// A field or a variant, with the type it belongs to.
    fn member(&self, at: Span) -> Option<String> {
        self.prog.structs.iter().find_map(|d| {
            let of = |p: &Param, owner: &str| format!("{}  # in {owner}", self.param(p));
            if let Some(f) = d.fields.iter().find(|f| f.span == at) {
                return Some(of(f, &d.name));
            }
            d.variants.iter().flatten().find_map(|v| {
                let whole = format!("{}.{}", d.name, self.variant(&v.name, &v.fields));
                let field = v.fields.iter().find(|f| f.span == at).map(|f| of(f, &format!("{}.{}", d.name, v.name)));
                if v.name_span == at { Some(whole) } else { field }
            })
        })
    }

    // ---- every use of a name ------------------------------------------------

    /// The uses in this file, and in all it imports, of what is declared there.
    fn uses_of(&self, decl: &Spot) -> BTreeSet<Spot> {
        let Some(file) = self.src.files.iter().find(|f| f.real == decl.file && !f.own) else { return BTreeSet::new() };
        let to = Span::new(file.start + decl.start, file.start + decl.end);
        self.uses.of(to).map(|u| self.spot(u.at)).collect()
    }

    /// The name at `at`, if a program declares it: where, and what it is.
    pub fn named(&self, at: usize) -> Option<(Spot, &str, Kind)> {
        let u = self.uses.at(at).filter(|u| u.to.end > 0)?;
        Some((self.spot(u.to), self.src.slice(u.at), u.kind))
    }

    // ---- the whole file -----------------------------------------------------

    pub fn entries(&self) -> Vec<Entry> {
        let part = self.src.range(0);
        let here = |s: Span| part.start <= s.start && s.end <= part.end;
        let entry = |name: &str, kind, detail: String, whole, at| Entry {
            name: name.to_string(),
            kind,
            detail,
            whole,
            at,
            inside: Vec::new(),
        };
        let method = |f: &FnDecl| {
            let detail = one_line(self.src.slice(Span::new(f.name_span.end, f.head.end)));
            let kind = match f.kind {
                FnKind::Keep => Kind::Variable,
                _ if f.owner.is_some() => Kind::Method,
                _ => Kind::Function,
            };
            entry(self.src.slice(f.name_span), kind, detail, f.span, f.name_span)
        };
        let mut out: Vec<Entry> =
            self.prog.fns.iter().filter(|f| here(f.span) && f.owner.is_none()).map(method).collect();
        for d in self.prog.structs.iter().filter(|d| here(d.span)) {
            let kind = if d.variants.is_some() { Kind::Enum } else { Kind::Struct };
            let mut e = entry(&d.name, kind, self.generics(d), d.span, d.name_span);
            let field = |f: &Param| {
                entry(&f.name, Kind::Field, self.src.slice(f.ty.span()).into(), f.span.to(f.ty.span()), f.span)
            };
            e.inside.extend(d.fields.iter().map(field));
            for v in d.variants.iter().flatten() {
                let detail = self.variant("", &v.fields);
                e.inside.push(entry(&v.name, Kind::Variant, detail, v.name_span, v.name_span));
            }
            let own = |f: &&FnDecl| f.owner.as_ref().is_some_and(|(_, at)| *at == d.name_span);
            e.inside.extend(self.prog.fns.iter().filter(own).map(method));
            out.push(e);
        }
        for c in self.prog.consts.iter().filter(|c| here(c.name_span)) {
            let whole = c.name_span.to(c.value.span);
            out.push(entry(&c.name, Kind::Constant, self.src.slice(c.value.span).into(), whole, c.name_span));
        }
        out.sort_by_key(|e| e.whole.start);
        out
    }

    /// Every word of the file with what it is, for the colors.
    pub fn colors(&self) -> Vec<(Span, Color)> {
        let mut out = Vec::new();
        let part = self.src.range(0);
        let (tokens, _) = lexer::mend(&self.src.text, part.clone(), false);
        let mut at = part.start;
        for t in &tokens {
            // Between two tokens there are only spaces and comments.
            let mut from = at;
            for line in self.src.text[at..t.span.start.max(at)].split_inclusive('\n') {
                if let Some(i) = line.find('#') {
                    out.push((Span::new(from + i, from + line.trim_end().len()), Color::Comment));
                }
                from += line.len();
            }
            at = at.max(t.span.end);
            self.color(t, &mut out);
        }
        out.retain(|(s, _)| s.end > s.start);
        out
    }

    fn color(&self, t: &Token, out: &mut Vec<(Span, Color)>) {
        let color = match &t.tok {
            Tok::Int(_) | Tok::Float(_) => Color::Number,
            Tok::Kw(_) => Color::Keyword,
            Tok::Ident(name) => match self.uses.all.binary_search_by_key(&(t.span.start), |u| u.at.start) {
                Ok(i) => Color::Name(self.uses.all[i].kind),
                // `@x` has two parts: the field starts after the `@`.
                Err(i) => match self.uses.all.get(i) {
                    Some(u) if name.starts_with('@') && u.at.start == t.span.start + 1 => Color::Name(u.kind),
                    _ if matches!(name.as_str(), "keep" | "parallel" | "gpu" | "pure" | "begin" | "then" | "fn") => {
                        Color::Keyword
                    }
                    _ if matches!(name.as_str(), "test" | "it" | "describe" | "context") => Color::Name(Kind::Function),
                    _ => return,
                },
            },
            Tok::Str(parts) => {
                let mut from = t.span.start;
                for p in parts {
                    let StrPart::Code(tokens) = p else { continue };
                    let (Some(first), Some(last)) = (tokens.first(), tokens.last()) else { continue };
                    out.push((Span::new(from, first.span.start), Color::Text));
                    tokens.iter().for_each(|t| self.color(t, out));
                    from = last.span.start;
                }
                out.push((Span::new(from, t.span.end), Color::Text));
                return;
            }
            _ => return,
        };
        out.push((t.span, color));
    }
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Color {
    Comment,
    Text,
    Number,
    Keyword,
    Name(Kind),
}

fn fenced(code: &str) -> String {
    format!("```zeus\n{code}\n```")
}

fn one_line(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ").replace("( ", "(").replace(" )", ")")
}

// ---- what could be written here ---------------------------------------------

/// What is open at the end of a part of a line, as what closes each. `None` in
/// a text or in a comment.
fn open(line: &str) -> Option<Vec<char>> {
    let mut stack = Vec::new();
    let mut chars = line.chars().peekable();
    while let Some(c) = chars.next() {
        if stack.last() == Some(&'"') {
            match c {
                '\\' => drop(chars.next()),
                '"' => drop(stack.pop()),
                '#' if chars.peek() == Some(&'{') => {
                    chars.next();
                    stack.push('}');
                }
                _ => {}
            }
            continue;
        }
        match c {
            '"' => stack.push('"'),
            '(' => stack.push(')'),
            '[' => stack.push(']'),
            '{' => stack.push('}'),
            ')' | ']' | '}' if stack.last() == Some(&c) => drop(stack.pop()),
            '#' => return None,
            _ => {}
        }
    }
    Some(stack).filter(|s| s.last() != Some(&'"'))
}

/// The text with `word` in place of what is between `from` and `to`, and of the
/// end of the line. What was open is closed, so that the line can be read.
fn patched(text: &str, from: usize, to: usize, word: &str) -> Option<String> {
    let start = text[..from].rfind('\n').map_or(0, |i| i + 1);
    let end = to + text[to..].find('\n').unwrap_or(text.len() - to);
    let mut stack = open(&text[start..from])?;
    // What the rest of the line closes for the lines above, and the block that
    // it opens for those below.
    let (mut extra, mut own) = (String::new(), Vec::new());
    let mut block = "";
    let rest = &text[to..end];
    for (i, c) in rest.char_indices() {
        match c {
            '(' | '[' | '{' => own.push((c, i)),
            ')' | ']' | '}' if own.pop().is_none() && stack.last().is_none_or(|s| *s == c) => {
                stack.pop();
                extra.push(c);
            }
            '"' | '#' => break,
            _ => {}
        }
    }
    if let Some((_, i)) = own.iter().find(|(c, _)| *c == '{') {
        block = &rest[*i..];
    } else if let Some(i) =
        rest.rfind(" do").filter(|i| matches!(rest[i + 3..].trim_start().chars().next(), None | Some('|')))
    {
        block = &rest[i..];
    }
    let closed: String = stack.iter().rev().collect();
    Some(format!("{}{word}{extra}{closed} {block}{}", &text[..from], &text[end..]))
}

fn part_of_name(c: char) -> bool {
    c == '_' || c.is_ascii_alphanumeric()
}

/// What could be written at `at` in the file `root`, and where the word that is
/// being written starts. Each item comes with what is said of it.
pub fn complete(root: &str, edited: &Edited, file: &PathBuf, at: usize) -> Option<(usize, Vec<(Item, String)>)> {
    let text = edited.get(file)?;
    let before = text[..at].trim_end_matches(part_of_name);
    let start = before.len();
    let end = at + text[at..].chars().take_while(|c| part_of_name(*c)).count();
    if text[start..].starts_with(|c: char| c.is_ascii_digit()) {
        return None;
    }
    let items = ["", " => 0", " = 0"].iter().find_map(|more| {
        let new = patched(text, start, end, &format!("{CURSOR}{more}"))?;
        let mut edited = edited.clone();
        edited.insert(file.clone(), new);
        let mut look = look(root, &edited).ok()?;
        let items = look.uses.items.take()?;
        let said = |i: &Item| match i.kind {
            Kind::Known(d) | Kind::KnownType(d) => d.1.to_string(),
            Kind::Variable | Kind::Parameter | Kind::Type | Kind::Keyword => String::new(),
            _ => look.comment(i.to),
        };
        Some(items.into_iter().map(|i| (said(&i), i)).map(|(said, i)| (i, said)).collect::<Vec<_>>())
    });
    let mut items = items.unwrap_or_default();
    let alone = !before.ends_with(['.', '@']) && !before.trim_end().ends_with([':', '>']);
    if alone && open(&before[before.rfind('\n').map_or(0, |i| i + 1)..]).is_some() {
        let word =
            |k: &&str| Item { name: k.to_string(), kind: Kind::Keyword, shows: k.to_string(), to: Span::default() };
        let more = KEYWORDS.iter().filter(|k| items.iter().all(|(i, _)| i.name != **k)).map(word);
        items.extend(more.map(|i| (i, String::new())).collect::<Vec<_>>());
    }
    Some((start, items))
}

/// The function whose arguments are being written at `at`.
pub fn signature(root: &str, edited: &Edited, file: &PathBuf, at: usize) -> Option<Signature> {
    let text = edited.get(file)?;
    let (tokens, _) = lexer::mend(text, 0..at, true);
    let mut stack: Vec<(usize, usize)> = Vec::new();
    for (i, t) in tokens.iter().enumerate() {
        match &t.tok {
            Tok::Op("(" | "[" | "{") => stack.push((i, 0)),
            Tok::Op(")" | "]" | "}") => drop(stack.pop()),
            Tok::Op(",") => stack.iter_mut().last().into_iter().for_each(|s| s.1 += 1),
            // Brackets hide the ends of lines: this one is outside, or in a block.
            Tok::Newline if t.span.start < at => stack.iter_mut().for_each(|s| s.0 = usize::MAX),
            _ => {}
        }
    }
    let (open, current) = stack.pop().filter(|(i, _)| *i > 0 && *i < usize::MAX)?;
    let name = &tokens[open - 1];
    if tokens[open].tok != Tok::Op("(")
        || !matches!(name.tok, Tok::Ident(_))
        || name.span.end != tokens[open].span.start
    {
        return None;
    }
    let mut edited = edited.clone();
    let new = patched(text, tokens[open].span.end, at, "")?;
    edited.insert(file.clone(), new);
    let look = look(root, &edited).ok()?;
    let made = |k: usize| (open >= k).then(|| look.uses.at(tokens[open - k].span.start)).flatten();
    let (u, maker) = match &name.tok {
        // The fields of the struct are what `new` takes.
        Tok::Ident(n) if n == "new" => match made(3) {
            Some(u) if u.kind == Kind::Struct => (u, true),
            _ => (made(1)?, false),
        },
        // A field starts after its `@`.
        Tok::Ident(n) if n.starts_with('@') => (look.uses.at(name.span.start + 1)?, false),
        _ => (made(1)?, false),
    };
    let (code, said) = look.about(u);
    let (label, params) = match u.kind {
        Kind::Struct if maker => {
            let d = look.structure(u.to)?;
            let fields: Vec<String> = d.fields.iter().map(|f| look.param(f)).collect();
            (format!("{}.new({})", d.name, fields.join(", ")), fields)
        }
        Kind::Function | Kind::Method => (code, look.function(u.to)?.params.iter().map(|p| look.param(p)).collect()),
        Kind::Variant | Kind::Known(_) => {
            let fields = takes(&code);
            (code, fields)
        }
        Kind::Parameter => (code, Vec::new()),
        _ => return None,
    };
    let last = params.len().saturating_sub(1);
    Some(Signature { label, text: said, params, current: current.min(last) })
}

/// What is between the brackets of `f(a, b)`. A part can have brackets of its own.
fn takes(code: &str) -> Vec<String> {
    let (mut out, mut part, mut depth, mut last) = (Vec::new(), String::new(), 0, ' ');
    for c in code[code.find('(').map_or(code.len(), |i| i + 1)..].chars() {
        match c {
            '(' | '[' | '{' | '<' => depth += 1,
            '>' if last == '-' => {}
            ')' if depth == 0 => break,
            ')' | ']' | '}' | '>' => depth -= 1,
            ',' if depth == 0 => {
                out.push(std::mem::take(&mut part).trim().to_string());
                last = c;
                continue;
            }
            _ => {}
        }
        part.push(c);
        last = c;
    }
    out.push(part.trim().to_string());
    out.retain(|p| !p.is_empty());
    out
}

// ---- several files ----------------------------------------------------------

/// Every use of what is declared at `decl`, in the files of `roots` and in what
/// they import. Only the files that import something and have the name in them
/// are looked at: a folder can have thousands of others.
pub fn everywhere(decl: &Spot, name: &str, roots: &BTreeSet<PathBuf>, edited: &Edited) -> Vec<(PathBuf, Look)> {
    let may = |t: &str| t.contains(name) && t.contains("import");
    let has = |p: &PathBuf| match edited.get(p) {
        Some(t) => may(t),
        None => std::fs::read_to_string(p).is_ok_and(|t| may(&t)),
    };
    let read = |p: &PathBuf| Some((p.clone(), look(p.to_str()?, edited).ok()?));
    let mut all: Vec<(PathBuf, Look)> = roots.iter().filter(|p| **p == decl.file || has(p)).filter_map(read).collect();
    all.retain(|(_, l)| l.src.files.iter().any(|f| f.real == decl.file));
    all
}

pub fn spots(all: &[(PathBuf, Look)], decl: &Spot) -> BTreeSet<Spot> {
    all.iter().flat_map(|(_, l)| l.uses_of(decl)).collect()
}

/// What to change to give another name to what is declared at `decl`, or why it
/// cannot have it. Nothing is changed unless all still mean the same.
pub fn rename(
    decl: &Spot,
    (name, new): (&str, &str),
    roots: &BTreeSet<PathBuf>,
    edited: &Edited,
) -> Result<BTreeSet<Spot>, String> {
    let fine = lexer::lex(new, 0..new.len()).ok().is_some_and(
        |t| matches!(&t[..], [Token { tok: Tok::Ident(n), .. }, ..] if n == new && !n.starts_with('@') && t.len() == 3),
    );
    if !fine || new == CURSOR {
        return Err(format!("`{new}` is not a name"));
    }
    let all = everywhere(decl, name, roots, edited);
    let wrong = |l: &Look| {
        let d = l.diags.first()?;
        let (file, line, _) = l.src.at(d.span.start);
        let file = file.real.file_name().map_or(file.path.clone(), |n| n.to_string_lossy().into_owned());
        Some(format!("{file}:{line}: {}", d.message))
    };
    if let Some(why) = all.iter().find_map(|(_, l)| wrong(l)) {
        return Err(format!("correct the errors first, or a use could be missed. {why}"));
    }
    let old = spots(&all, decl);
    // The same programs with the new name.
    let mut edited = edited.clone();
    let files: BTreeSet<&PathBuf> = old.iter().map(|s| &s.file).collect();
    for f in files {
        let text = match edited.get(f) {
            Some(t) => t.clone(),
            None => std::fs::read_to_string(f).map_err(|e| format!("cannot read {}: {e}", f.display()))?,
        };
        let (mut out, mut at) = (String::new(), 0);
        for s in old.iter().filter(|s| s.file == *f) {
            out.push_str(&text[at..s.start]);
            out.push_str(new);
            at = s.end;
        }
        edited.insert(f.clone(), out + &text[at..]);
    }
    let moved = |s: &Spot| {
        let before = old.iter().filter(|o| o.file == s.file && o.start < s.start).count();
        s.start + before * new.len() - before * name.len()
    };
    let wanted: BTreeSet<(PathBuf, usize)> = old.iter().map(|s| (s.file.clone(), moved(s))).collect();
    let mut found = BTreeSet::new();
    let decl = Spot { start: moved(decl), end: moved(decl) + new.len(), ..decl.clone() };
    for (root, _) in &all {
        let l = look(root.to_str().unwrap_or(""), &edited)?;
        if let Some(why) = wrong(&l) {
            return Err(format!("`{new}` cannot replace `{name}`. {why}"));
        }
        found.extend(l.uses_of(&decl).into_iter().map(|s| (s.file, s.start)));
    }
    if found != wanted {
        return Err(format!("`{new}` cannot replace `{name}`: it already means something where `{name}` is used"));
    }
    Ok(old)
}

/// The layout of `zeus fmt`, as the lines that change: from, to, and the text
/// that replaces them. `None` when the file cannot be read.
pub fn layout(text: &str) -> Option<Option<(usize, usize, String)>> {
    let tokens = lexer::lex(text, 0..text.len()).ok()?;
    parser::parse(tokens.clone()).ok()?;
    let new = fmt::format(text, &tokens)?;
    if new == text {
        return Some(None);
    }
    let (a, b): (Vec<&str>, Vec<&str>) = (text.split_inclusive('\n').collect(), new.split_inclusive('\n').collect());
    let first = a.iter().zip(&b).take_while(|(x, y)| x == y).count();
    let room = a.len().min(b.len()) - first;
    let last = a.iter().rev().zip(b.iter().rev()).take(room).take_while(|(x, y)| x == y).count();
    Some(Some((first, a.len() - last, b[first..b.len() - last].concat())))
}

#[cfg(test)]
mod check_builtins {
    use crate::builtins;
    use crate::check::known;
    use crate::ir::Ty;

    /// Everything that a type has is in the table, and nothing else is.
    #[test]
    fn says_what_each_type_has() {
        let of = |t: Ty| Ty::Array(Box::new(t));
        let types = [
            Ty::Int,
            Ty::Float,
            Ty::Float32,
            Ty::Str,
            Ty::Bool,
            Ty::Float32x8,
            of(Ty::Int),
            of(Ty::Str),
            of(Ty::Byte),
            of(Ty::Float32),
            of(Ty::Bool),
            Ty::Hash(Box::new(Ty::Str), Box::new(Ty::Int)),
        ];
        for t in types {
            let named: Vec<&str> = builtins::of_type(&t, false).iter().map(|d| d.name()).collect();
            let has = known(&t);
            let missing: Vec<&&str> = has.iter().filter(|n| !named.contains(n)).collect();
            assert!(missing.is_empty(), "{t:?}: the table forgets {missing:?}");
            // These work on every value, or as statements.
            let common = ["to_s", "inspect", "each", "each_with_index", "push_copy"];
            let more: Vec<&&str> = named.iter().filter(|n| !has.contains(n) && !common.contains(n)).collect();
            assert!(more.is_empty(), "{t:?}: the messages forget {more:?}");
        }
    }
}
