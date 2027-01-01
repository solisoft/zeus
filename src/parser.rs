//! Tokens to tree. Recursive descent for statements, precedence climbing for
//! expressions. It stops at the first error, unless it is asked to `mend`: the
//! indentation then tells where the next statement starts, and where a block
//! that nothing ends should have ended.

use crate::ast::*;
use crate::diag::{Diag, Span};
use crate::lexer::{StrPart, Tok, Token, indent};

type Res<T> = Result<T, Diag>;

/// How many levels a program can have, one inside another. What reads the tree
/// calls itself for each of them, on the stack that `main` makes.
pub const DEEPEST: usize = 5000;

pub fn too_deep(at: Span) -> Diag {
    let d = Diag::new("E0101", at, format!("there are more than {DEEPEST} levels here, one inside another"));
    d.help("give a name to a part, or put it in a function")
}

pub fn parse(tokens: Vec<Token>) -> Res<Program> {
    Parser::new(tokens, None).program()
}

/// What can be read of a program with mistakes, and all of them.
pub fn mend(src: &str, tokens: Vec<Token>) -> (Program, Vec<Diag>) {
    let mut p = Parser::new(tokens, Some(src));
    let prog = p.program().unwrap_or_default();
    p.diags.truncate(p.last);
    (prog, p.diags)
}

struct Parser<'a> {
    t: Vec<Token>,
    i: usize,
    /// The blocks around that end with `}`.
    braces: usize,
    /// The text, to go on after a mistake.
    mend: Option<&'a str>,
    diags: Vec<Diag>,
    /// The indentation of the statement that is read.
    margin: usize,
    /// How many levels are around.
    depth: usize,
    /// The errors that count: nothing is read after a program is too deep.
    last: usize,
}

impl<'a> Parser<'a> {
    fn new(t: Vec<Token>, mend: Option<&'a str>) -> Self {
        Parser { t, i: 0, braces: 0, mend, diags: Vec::new(), margin: 0, depth: 0, last: usize::MAX }
    }

    fn program(&mut self) -> Res<Program> {
        let mut prog = Program::default();
        self.newlines();
        while self.peek() != &Tok::Eof {
            self.or_skip(|p| p.top(&mut prog))?;
            self.newlines();
        }
        Ok(prog)
    }

    /// Reads what is one level deeper.
    fn inside<T>(&mut self, read: impl FnOnce(&mut Self) -> Res<T>) -> Res<T> {
        self.room(1)?;
        self.depth += 1;
        let done = read(self);
        self.depth -= 1;
        done
    }
    /// Each operator of a chain, as in `a + b + c`, puts what is before it one
    /// level deeper.
    fn room(&mut self, levels: usize) -> Res<()> {
        if self.depth + levels <= DEEPEST {
            return Ok(());
        }
        let d = too_deep(self.span());
        self.last = self.last.min(self.diags.len() + 1);
        self.i = self.t.len() - 1;
        Err(d)
    }

    /// What stands at the top of a file.
    fn top(&mut self, prog: &mut Program) -> Res<()> {
        match self.peek() {
            Tok::Kw("def" | "export" | "extern") => prog.fns.push(self.function(None)?),
            Tok::Ident(n) if n == "pure" && matches!(self.after(), Tok::Kw("def" | "export" | "extern")) => {
                prog.fns.push(self.function(None)?)
            }
            Tok::Kw("struct") => {
                let s = self.structure(&mut prog.fns)?;
                prog.structs.push(s);
            }
            Tok::Kw("enum") => {
                let s = self.enumeration(&mut prog.fns)?;
                prog.structs.push(s);
            }
            Tok::Kw("import") => {
                self.i += 1;
                let span = self.span();
                let Tok::Str(parts) = self.peek() else {
                    return self.unexpected("a path, such as `\"./shapes.zs\"`");
                };
                let [StrPart::Lit(path)] = parts.as_slice() else {
                    return Err(Diag::new("E0101", span, "the path of an import is written in full"));
                };
                prog.imports.push((path.clone(), span));
                self.i += 1;
                self.end_of_stmt()?;
            }
            Tok::Kw("const") => {
                self.i += 1;
                let (name, name_span) = self.ident("a constant name")?;
                self.op("=")?;
                prog.consts.push(ConstDecl { name, name_span, value: self.expr()? });
                self.end_of_stmt()?;
            }
            // `keep` is a name like any other everywhere else.
            Tok::Ident(n) if n == "keep" && matches!(self.after(), Tok::Ident(_)) => prog.fns.push(self.kept()?),
            _ => prog.main.push(self.stmt()?),
        }
        Ok(())
    }

    /// `keep NAME = value`, or `keep NAME: Type = value`.
    fn kept(&mut self) -> Res<FnDecl> {
        let start = self.span();
        self.i += 1;
        let (name, name_span) = self.ident("a name")?;
        let ty = if self.eat_op(":") { Some(self.ty()?) } else { None };
        let head = start.to(self.prev());
        self.op("=")?;
        let value = self.expr()?;
        let span = start.to(self.prev());
        self.end_of_stmt()?;
        let line = Stmt { kind: StmtKind::Let { name: name.clone(), name_span, ty, value }, span };
        Ok(FnDecl {
            kind: FnKind::Keep,
            pure: false,
            name: maker(&name),
            name_span,
            owner: None,
            generics: Vec::new(),
            outer: 0,
            params: Vec::new(),
            ret: None,
            head,
            body: vec![line],
            span,
        })
    }

    // ---- mistakes -----------------------------------------------------------

    /// Reports a mistake after which the rest can be read as it is.
    fn report(&mut self, d: Diag) -> Res<()> {
        if self.mend.is_none() {
            return Err(d);
        }
        self.diags.push(d);
        Ok(())
    }

    /// Reads something. If it cannot, and has to go on, reports why and goes to
    /// the next thing.
    fn or_skip(&mut self, read: impl FnOnce(&mut Self) -> Res<()>) -> Res<()> {
        let Some(src) = self.mend else { return read(self) };
        let (start, braces, outer) = (self.i, self.braces, self.margin);
        let margin = indent(src, self.span().start).0;
        self.margin = margin;
        let done = read(self);
        self.margin = outer;
        let Err(d) = done else { return Ok(()) };
        self.diags.push(d);
        self.braces = braces;
        self.i = self.i.max(start + 1);
        // The next line that is not deeper than this one.
        while self.peek() != &Tok::Eof {
            let first = self.t[self.i - 1].tok == Tok::Newline;
            let at = if first { indent(src, self.span().start).0 } else { usize::MAX };
            if at <= margin {
                match self.peek() {
                    // The rest of what could not be read.
                    Tok::Kw("else" | "elsif" | "catch" | "finally" | "when") if at == margin => {}
                    Tok::Kw("end") if at == margin => {
                        while !matches!(self.peek(), Tok::Newline | Tok::Eof) {
                            self.i += 1;
                        }
                        break;
                    }
                    _ => break,
                }
            }
            self.i += 1;
        }
        Ok(())
    }

    /// Reads something and the end of its line, where what follows can do
    /// without it.
    fn or_line<T>(&mut self, read: impl FnOnce(&mut Self) -> Res<T>, other: impl FnOnce(Span) -> T) -> Res<T> {
        let start = self.span();
        let done = read(self).and_then(|v| self.end_of_stmt().map(|()| v));
        match done {
            Err(d) if self.mend.is_some() => {
                self.diags.push(d);
                while !self.eat(&Tok::Newline) && self.peek() != &Tok::Eof {
                    self.i += 1;
                }
                Ok(other(start))
            }
            done => done,
        }
    }

    /// Ends the block that starts at `opened`, if what comes next is outside it.
    fn close(&mut self, opened: Span) {
        let Some(src) = self.mend else { return };
        let margin = indent(src, opened.start).0.min(self.margin);
        let at = self.span().start;
        let (here, first) = indent(src, at);
        let outside = match self.peek() {
            Tok::Eof => true,
            Tok::Kw("def" | "struct" | "enum" | "export" | "extern" | "const" | "import") => first && here <= margin,
            _ => first && here < margin,
        };
        if outside {
            self.diags.push(Diag::new("E0103", opened, "this block has no `end`"));
            let span = Span::new(at, at);
            let end = [Tok::Kw("end"), Tok::Newline].map(|tok| Token { tok, span });
            self.t.splice(self.i..self.i, end);
        }
    }
    fn peek(&self) -> &Tok {
        &self.t[self.i].tok
    }
    fn after(&self) -> &Tok {
        &self.t[(self.i + 1).min(self.t.len() - 1)].tok
    }
    fn span(&self) -> Span {
        self.t[self.i].span
    }
    fn prev(&self) -> Span {
        self.t[self.i.saturating_sub(1)].span
    }
    fn eat(&mut self, tok: &Tok) -> bool {
        let hit = self.peek() == tok;
        self.i += hit as usize;
        hit
    }
    fn eat_op(&mut self, op: &'static str) -> bool {
        self.eat(&Tok::Op(op))
    }
    fn eat_kw(&mut self, kw: &'static str) -> bool {
        self.eat(&Tok::Kw(kw))
    }
    fn newlines(&mut self) {
        while self.eat(&Tok::Newline) {}
    }

    fn unexpected<T>(&self, wanted: &str) -> Res<T> {
        let found = match self.peek() {
            Tok::Eof => "the end of the file".to_string(),
            Tok::Newline => "the end of the line".to_string(),
            Tok::Ident(s) => format!("`{s}`"),
            Tok::Kw(s) | Tok::Op(s) => format!("`{s}`"),
            Tok::Int(_) | Tok::Float(_) => "a number".to_string(),
            Tok::Str(_) => "a string".to_string(),
        };
        Err(Diag::new("E0101", self.span(), format!("expected {wanted}, found {found}")))
    }
    fn op(&mut self, op: &'static str) -> Res<()> {
        if self.eat_op(op) { Ok(()) } else { self.unexpected(&format!("`{op}`")) }
    }
    fn ident(&mut self, what: &str) -> Res<(String, Span)> {
        let span = self.span();
        if let Tok::Ident(s) = self.peek()
            && !s.starts_with('@')
        {
            let s = s.clone();
            self.i += 1;
            return Ok((s, span));
        }
        self.unexpected(what)
    }
    /// The name of a method. After a dot a keyword is a name, so `next` can be
    /// one.
    fn method_name(&mut self) -> Res<(String, Span)> {
        let span = self.span();
        if let Tok::Kw(k) = self.peek()
            && matches!(*self.after(), Tok::Op("(" | "->" | "<") | Tok::Newline)
        {
            let k = k.to_string();
            self.i += 1;
            return Ok((k, span));
        }
        self.ident("the name of a method")
    }
    /// A field name, which may be a keyword: `next` is a natural one, and after
    /// a dot or before a colon nothing else can be meant.
    fn field_name(&mut self, what: &str) -> Res<(String, Span)> {
        let span = self.span();
        if let (Tok::Kw(k), Tok::Op(":")) = (self.peek(), self.after()) {
            let k = k.to_string();
            self.i += 1;
            return Ok((k, span));
        }
        self.ident(what)
    }
    fn end_of_stmt(&mut self) -> Res<()> {
        let last = self.peek() == &Tok::Eof || self.braces > 0 && self.peek() == &Tok::Op("}");
        if self.eat(&Tok::Newline) || last {
            return Ok(());
        }
        // `each_line { |l| … }`
        let block = matches!(self.peek(), Tok::Op("{") | Tok::Kw("do"));
        if block && let Tok::Ident(name) = &self.t[self.i.saturating_sub(1)].tok {
            let msg = "a function keeps its parentheses before a block";
            let at = Span { start: self.prev().end, end: self.prev().end };
            return Err(Diag::new("E0101", self.prev(), msg)
                .help(format!("write `{name}() {{ … }}`"))
                .fix(at, "()", false));
        }
        self.unexpected("the end of the line")
    }

    fn ty(&mut self) -> Res<TypeExpr> {
        self.inside(Self::any_type)
    }
    fn any_type(&mut self) -> Res<TypeExpr> {
        let (name, span) = self.ident("a type")?;
        let mut ty = if name == "Fn" && self.eat_op("(") {
            let mut params = Vec::new();
            while !self.eat_op(")") {
                params.push(self.ty()?);
                if self.peek() != &Tok::Op(")") {
                    self.op(",")?;
                }
            }
            if self.peek() != &Tok::Op("->") {
                return Err(Diag::new("E0101", self.span(), "a block says what it gives")
                    .help("write `Fn(Int) -> Int`, or `Fn(Int) -> Void` when it gives nothing"));
            }
            self.i += 1;
            let ret = Box::new(self.ty()?);
            return Ok(TypeExpr::Fn(params, ret, span.to(self.prev())));
        } else if name == "Hash" && self.eat_op("<") {
            let key = Box::new(self.ty()?);
            self.op(",")?;
            let value = Box::new(self.ty()?);
            self.shut()?;
            TypeExpr::Hash(key, value, span.to(self.prev()))
        } else if self.peek() == &Tok::Op("<") {
            let types = self.types()?;
            TypeExpr::Of(name, span, types, span.to(self.prev()))
        } else {
            TypeExpr::Name(name, span)
        };
        for chain in 1.. {
            self.room(chain)?;
            if self.eat_op("[") {
                self.op("]")?;
                ty = TypeExpr::Array(Box::new(ty), span.to(self.prev()));
            } else if self.eat_op("?") {
                ty = TypeExpr::Opt(Box::new(ty), span.to(self.prev()));
            } else {
                break;
            }
        }
        Ok(ty)
    }

    /// The `>` after types.
    fn shut(&mut self) -> Res<()> {
        // Two that close at once were read as a shift.
        if self.peek() == &Tok::Op(">>") {
            self.t[self.i].tok = Tok::Op(">");
            self.t[self.i].span.start += 1;
            return Ok(());
        }
        self.op(">")
    }

    /// `<Int, String>`, where types are used.
    fn types(&mut self) -> Res<Vec<TypeExpr>> {
        self.op("<")?;
        let mut out = vec![self.ty()?];
        while self.eat_op(",") {
            out.push(self.ty()?);
        }
        self.shut()?;
        Ok(out)
    }

    /// `<T, U>`, where they get their names.
    fn generics(&mut self) -> Res<Vec<(String, Span)>> {
        let mut out = Vec::new();
        if self.eat_op("<") {
            loop {
                out.push(self.ident("the name of a type, such as `T`")?);
                if !self.eat_op(",") {
                    break;
                }
            }
            self.op(">")?;
        }
        Ok(out)
    }

    /// A function, or a method of the type `owner`.
    fn function(&mut self, owner: Option<(String, Span)>) -> Res<FnDecl> {
        let start = self.span();
        let pure = matches!(self.peek(), Tok::Ident(n) if n == "pure")
            && matches!(self.after(), Tok::Kw("def" | "export" | "extern"));
        if pure {
            self.i += 1;
        }
        let kind = match () {
            _ if self.eat_kw("export") => FnKind::Export,
            _ if self.eat_kw("extern") => FnKind::Extern,
            _ => FnKind::Normal,
        };
        if pure && kind == FnKind::Extern {
            return Err(Diag::new("E0101", start, "an `extern` function cannot be marked `pure`")
                .help("Zeus cannot check the side effects of C code"));
        }
        if kind == FnKind::Export && matches!(self.peek(), Tok::Ident(n) if n == "pure") {
            let span = start.to(self.span());
            return Err(Diag::new("E0101", span, "`pure` comes before `export`").help("write `pure export def`").fix(
                span,
                "pure export",
                true,
            ));
        }
        if !self.eat_kw("def") {
            return self.unexpected("`def`");
        }
        let (name, name_span) = if owner.is_some() { self.method_name()? } else { self.ident("a function name")? };
        let generics = self.generics()?;
        let mut params = Vec::new();
        let (ret, head) = self.or_line(
            |p| {
                p.params(&mut params)?;
                let ret = if p.eat_op("->") { Some(p.ty()?) } else { None };
                Ok((ret, start.to(p.prev())))
            },
            |_| (None, start.to(name_span)),
        )?;
        let mut span = head;
        let mut body = Vec::new();
        if kind != FnKind::Extern {
            body = self.block(&["end"], start)?;
            self.i += 1;
            span = start.to(self.prev());
            self.end_of_stmt()?;
        }
        Ok(FnDecl { kind, pure, name, name_span, owner, generics, outer: 0, params, ret, head, body, span })
    }

    /// The parameters of a function, between their parentheses.
    fn params(&mut self, params: &mut Vec<Param>) -> Res<()> {
        if self.eat_op("(") {
            while !self.eat_op(")") {
                let (name, span) = self.ident("a parameter name")?;
                if self.peek() != &Tok::Op(":") {
                    return Err(Diag::new("E0102", span, format!("the parameter `{name}` needs a type"))
                        .help(format!("write `{name}: Int`, or the type it has")));
                }
                self.i += 1;
                params.push(Param { name, ty: self.ty()?, span });
                if self.peek() != &Tok::Op(")") {
                    self.op(",")?;
                }
            }
        }
        Ok(())
    }

    /// A method can use the types of its struct.
    fn method(&mut self, owner: (String, Span), generics: &[(String, Span)]) -> Res<FnDecl> {
        let mut f = self.function(Some(owner))?;
        f.outer = generics.len();
        f.generics.splice(0..0, generics.iter().cloned());
        Ok(f)
    }

    /// Its methods go with the functions.
    fn structure(&mut self, fns: &mut Vec<FnDecl>) -> Res<StructDecl> {
        let start = self.span();
        self.i += 1;
        let (name, name_span) = self.ident("a struct name")?;
        let generics = self.generics()?;
        self.end_of_stmt()?;
        self.newlines();
        let mut fields = Vec::new();
        loop {
            self.close(start);
            let field = *self.after() == Tok::Op(":");
            match self.peek() {
                Tok::Kw("end") if !field => break,
                Tok::Eof => return Err(Diag::new("E0103", start, "this struct has no `end`")),
                Tok::Kw("def") if !field => {
                    self.or_skip(|p| {
                        fns.push(p.method((name.clone(), name_span), &generics)?);
                        Ok(())
                    })?;
                    self.newlines();
                    continue;
                }
                Tok::Ident(n) if n == "pure" && matches!(self.after(), Tok::Kw("def")) => {
                    self.or_skip(|p| {
                        fns.push(p.method((name.clone(), name_span), &generics)?);
                        Ok(())
                    })?;
                    self.newlines();
                    continue;
                }
                _ => {}
            }
            self.or_skip(|p| {
                if !field && p.peek() == &Tok::Kw("export") {
                    return Err(Diag::new("E0101", p.span(), "a method cannot be exported")
                        .help("export a function outside the struct, and call the method in it"));
                }
                let (name, span) = p.field_name("a field, a method or `end`")?;
                p.op(":")?;
                fields.push(Param { name, ty: p.ty()?, span });
                p.end_of_stmt()
            })?;
            self.newlines();
        }
        self.i += 1;
        let span = start.to(self.prev());
        self.end_of_stmt()?;
        Ok(StructDecl { name, name_span, generics, fields, variants: None, span })
    }

    fn enumeration(&mut self, fns: &mut Vec<FnDecl>) -> Res<StructDecl> {
        let start = self.span();
        self.i += 1;
        let (name, name_span) = self.ident("the name of an enum")?;
        let generics = self.generics()?;
        self.end_of_stmt()?;
        let mut variants = Vec::new();
        loop {
            self.newlines();
            self.close(start);
            match self.peek() {
                Tok::Kw("end") => break,
                Tok::Eof => return Err(Diag::new("E0103", start, "this enum has no `end`")),
                Tok::Kw("def") => self.or_skip(|p| {
                    fns.push(p.method((name.clone(), name_span), &generics)?);
                    Ok(())
                })?,
                Tok::Ident(n) if n == "pure" && matches!(self.after(), Tok::Kw("def")) => self.or_skip(|p| {
                    fns.push(p.method((name.clone(), name_span), &generics)?);
                    Ok(())
                })?,
                _ => self.or_skip(|p| {
                    variants.push(p.variant()?);
                    if p.eat_op(",") { Ok(()) } else { p.end_of_stmt() }
                })?,
            }
        }
        self.i += 1;
        let span = start.to(self.prev());
        self.end_of_stmt()?;
        Ok(StructDecl { name, name_span, generics, fields: Vec::new(), variants: Some(variants), span })
    }

    fn variant(&mut self) -> Res<VariantDecl> {
        if self.peek() == &Tok::Kw("export") {
            return Err(Diag::new("E0101", self.span(), "a method cannot be exported")
                .help("export a function outside the enum, and call the method in it"));
        }
        let (name, name_span) = self.ident("a variant, a method or `end`")?;
        let mut fields = Vec::new();
        if self.eat_op("(") {
            while !self.eat_op(")") {
                let (name, span) = self.field_name("the name of a value")?;
                if self.peek() != &Tok::Op(":") {
                    return Err(Diag::new("E0102", span, format!("the value `{name}` needs a type"))
                        .help(format!("write `{name}: Int`, or the type it has")));
                }
                self.i += 1;
                fields.push(Param { name, ty: self.ty()?, span });
                if self.peek() != &Tok::Op(")") {
                    self.op(",")?;
                }
            }
        }
        Ok(VariantDecl { name, name_span, fields })
    }

    /// Statements up to one of `stops`, which is left for the caller.
    fn block(&mut self, stops: &[&'static str], opened: Span) -> Res<Vec<Stmt>> {
        let mut out = Vec::new();
        loop {
            self.newlines();
            self.close(opened);
            match self.peek() {
                Tok::Kw(k) if stops.contains(k) => return Ok(out),
                Tok::Eof => {
                    return Err(Diag::new("E0103", opened, "this block has no `end`"));
                }
                _ => self.or_skip(|p| {
                    out.push(p.stmt()?);
                    Ok(())
                })?,
            }
        }
    }

    fn body(&mut self, opened: Span) -> Res<Vec<Stmt>> {
        self.end_of_stmt()?;
        let b = self.block(&["end"], opened)?;
        self.i += 1;
        Ok(b)
    }

    fn stmt(&mut self) -> Res<Stmt> {
        let s = self.inside(Self::open_stmt)?;
        self.end_of_stmt()?;
        Ok(s)
    }

    /// A statement, before what ends its line.
    fn open_stmt(&mut self) -> Res<Stmt> {
        let start = self.span();
        let kind = match self.peek().clone() {
            Tok::Kw(k @ ("if" | "unless")) => {
                self.i += 1;
                let kind = self.if_rest(k == "unless", start)?;
                return self.finish(kind, start);
            }
            Tok::Kw("match") => {
                self.i += 1;
                let on = self.expr()?;
                self.end_of_stmt()?;
                let arms = self.arms(start)?;
                return self.finish(StmtKind::Match { on, arms }, start);
            }
            Tok::Kw("case") => {
                self.i += 1;
                let kind = self.case(start)?;
                return self.finish(kind, start);
            }
            Tok::Kw("while") => {
                self.i += 1;
                let cond = self.or_line(Self::expr, anything)?;
                let body = self.block(&["end"], start)?;
                self.i += 1;
                return self.finish(StmtKind::While { cond, body }, start);
            }
            Tok::Kw("arena") => {
                self.i += 1;
                let body = self.body(start)?;
                return self.finish(StmtKind::Arena(body), start);
            }
            Tok::Kw("try") => {
                self.i += 1;
                let kind = self.attempt(start)?;
                return self.finish(kind, start);
            }
            Tok::Ident(n) if matches!(n.as_str(), "parallel" | "gpu") && *self.after() == Tok::Kw("for") => {
                let (word, who) = if n == "gpu" { ("gpu", By::Card) } else { ("parallel", By::Cores) };
                self.i += 1;
                let mut s = self.open_stmt()?;
                match &mut s.kind {
                    StmtKind::ForRange { by, .. } => *by = who,
                    StmtKind::ForEach { iter, .. } => {
                        return Err(Diag::new("E0101", iter.span, "a parallel loop counts from one number to another")
                            .help(format!("write `{word} for i in 0...xs.length`, and read `xs[i]`")));
                    }
                    _ => {}
                }
                s.span = start.to(s.span);
                return Ok(s);
            }
            Tok::Kw("for") => {
                self.i += 1;
                let var = self.ident("a variable name")?;
                if !self.eat_kw("in") {
                    return self.unexpected("`in`");
                }
                let from = self.expr()?;
                let inclusive = self.peek() == &Tok::Op("..");
                let kind = if self.eat_op("..") || self.eat_op("...") {
                    let to = self.expr()?;
                    StmtKind::ForRange { by: By::One, var, from, to, inclusive, body: self.body(start)? }
                } else {
                    StmtKind::ForEach { var, iter: from, body: self.body(start)? }
                };
                return self.finish(kind, start);
            }
            Tok::Kw("def" | "struct" | "enum" | "export" | "extern" | "const") => {
                return Err(Diag::new("E0101", start, "this can only be declared at the top of a file")
                    .help("is an `end` missing above?"));
            }
            Tok::Kw("let") => {
                self.i += 1;
                let (name, name_span) = self.ident("a variable name")?;
                let ty = if self.eat_op(":") { Some(self.ty()?) } else { None };
                self.op("=")?;
                StmtKind::Let { name, name_span, ty, value: self.expr()? }
            }
            Tok::Kw("return") => {
                self.i += 1;
                let bare = matches!(
                    self.peek(),
                    Tok::Newline | Tok::Eof | Tok::Op("}" | ",") | Tok::Kw("if" | "unless" | "end")
                );
                StmtKind::Return(if bare { None } else { Some(self.expr()?) })
            }
            Tok::Kw("throw") => self.throw(Self::expr)?,
            Tok::Kw("break") => {
                self.i += 1;
                StmtKind::Break
            }
            Tok::Kw("next") => {
                self.i += 1;
                StmtKind::Next
            }
            Tok::Ident(n) if n == "keep" && matches!(self.after(), Tok::Ident(_)) => {
                return Err(Diag::new("E0101", start, "this can only be declared at the top of a file"));
            }
            Tok::Ident(n) if n == "raise" && matches!(*self.after(), Tok::Str(_) | Tok::Ident(_)) => {
                let d = Diag::new("E0101", start, "an error is thrown: there is no `raise`");
                return Err(d.help("write `throw \"…\"`, with the text of the error").fix(start, "throw", true));
            }
            _ => self.simple()?,
        };
        let span = start.to(self.prev());
        let kind = match self.peek() {
            Tok::Kw(k @ ("if" | "unless")) => {
                let negate = *k == "unless";
                self.i += 1;
                let cond = negated(self.expr()?, negate);
                StmtKind::If { cond, then: vec![Stmt { kind, span }], els: Vec::new() }
            }
            _ => kind,
        };
        self.finish(kind, start)
    }

    fn throw(&mut self, text: fn(&mut Self) -> Res<Expr>) -> Res<StmtKind> {
        self.i += 1;
        let name_span = self.prev();
        let args = vec![text(self)?];
        let call = ExprKind::Call { name: "throw".into(), name_span, args };
        Ok(StmtKind::Expr(Expr { kind: call, span: name_span.to(self.prev()) }))
    }

    fn finish(&mut self, kind: StmtKind, start: Span) -> Res<Stmt> {
        Ok(Stmt { kind, span: start.to(self.prev()) })
    }

    fn if_rest(&mut self, negate: bool, start: Span) -> Res<StmtKind> {
        let cond = negated(self.or_line(Self::expr, anything)?, negate);
        let then = self.block(&["elsif", "else", "end"], start)?;
        let here = self.span();
        if negate && self.peek() == &Tok::Kw("elsif") {
            let d = Diag::new("E0101", here, "an `unless` has no `elsif`");
            return Err(d.help("write `if`, with the opposite condition"));
        }
        let els = if self.eat_kw("elsif") {
            let kind = self.inside(|p| p.if_rest(false, here))?;
            return Ok(StmtKind::If { cond, then, els: vec![Stmt { kind, span: here.to(self.prev()) }] });
        } else if self.eat_kw("else") {
            self.end_of_stmt()?;
            self.block(&["end"], start)?
        } else {
            Vec::new()
        };
        self.i += 1;
        Ok(StmtKind::If { cond, then, els })
    }

    /// The rest of a `try`.
    fn attempt(&mut self, start: Span) -> Res<StmtKind> {
        self.end_of_stmt()?;
        let body = self.block(&["catch", "finally", "end", "rescue"], start)?;
        if self.peek() == &Tok::Kw("rescue") {
            let msg = "what runs after an error starts with `catch`";
            let d = Diag::new("E0101", self.span(), msg).fix(self.span(), "catch", true);
            return Err(d.help("`rescue` is for one line: `x = f() rescue 0`"));
        }
        let mut catch = None;
        if self.eat_kw("catch") {
            let brackets = self.eat_op("(");
            let name = match self.peek() {
                Tok::Newline => None,
                _ => Some(self.ident("a variable name, for the message of the error")?),
            };
            if brackets {
                self.op(")")?;
            }
            self.end_of_stmt()?;
            catch = Some((name, self.block(&["finally", "end"], start)?));
        }
        let mut finally = None;
        if self.eat_kw("finally") {
            self.end_of_stmt()?;
            finally = Some(self.block(&["end"], start)?);
        }
        if catch.is_none() && finally.is_none() {
            return Err(Diag::new("E0101", start, "this `try` has no `catch`, and no `finally`")
                .help("say what to do after an error: `catch e`"));
        }
        self.i += 1;
        Ok(StmtKind::Try { body, catch, finally })
    }

    // ---- match and case -----------------------------------------------------

    /// The arms of a `match`, up to its `end`.
    fn arms(&mut self, opened: Span) -> Res<Vec<Arm>> {
        const LINES: &str = "several lines go between `begin` and `end`: `Shape.Circle(r) => begin`";
        let mut arms = Vec::new();
        loop {
            self.newlines();
            self.close(opened);
            if self.eat_kw("end") {
                return Ok(arms);
            }
            if self.peek() == &Tok::Eof {
                return Err(Diag::new("E0103", opened, "this `match` has no `end`"));
            }
            self.or_skip(|p| {
                // What is not a pattern may be the second line of the arm above.
                let lines = |d: Diag| if arms.is_empty() || d.help.is_some() { d } else { d.help(LINES) };
                let mut pats = vec![p.pattern().map_err(lines)?];
                while p.eat_op("|") {
                    p.newlines();
                    pats.push(p.pattern()?);
                }
                let guard = if p.eat_kw("if") { Some(p.expr()?) } else { None };
                p.op("=>").map_err(lines)?;
                p.newlines();
                let start = p.span();
                let first = p.peek().clone();
                let body = if first == Tok::Ident("begin".into()) && *p.after() == Tok::Newline {
                    p.i += 1;
                    let body = p.block(&["end"], start)?;
                    p.i += 1;
                    body
                } else {
                    let braces = |d: Diag| if first == Tok::Op("{") { d.help(LINES) } else { d };
                    vec![p.open_stmt().map_err(braces)?]
                };
                arms.push(Arm { pats, guard, body });
                if !p.eat_op(",") && !matches!(p.peek(), Tok::Newline | Tok::Kw("end")) {
                    return p.unexpected("`,` or the end of the line");
                }
                Ok(())
            })?;
        }
    }

    fn pattern(&mut self) -> Res<Pat> {
        self.inside(Self::any_pattern)
    }
    fn any_pattern(&mut self) -> Res<Pat> {
        let start = self.span();
        let dot = *self.after() == Tok::Op(".");
        let kind = match self.peek().clone() {
            Tok::Ident(owner) if dot => {
                self.i += 2;
                let name = self.ident("the name of a variant")?;
                let mut fields = None;
                if self.eat_op("(") {
                    let mut list = Vec::new();
                    while !self.eat_op(")") {
                        list.push(self.pattern()?);
                        if self.peek() == &Tok::Op("|") {
                            let d = Diag::new("E0101", self.span(), "`|` goes between two whole patterns");
                            return Err(d.help("write `Shape.Circle(1) | Shape.Circle(2)`"));
                        }
                        if self.peek() != &Tok::Op(")") {
                            self.op(",")?;
                        }
                    }
                    fields = Some(list);
                }
                PatKind::Variant { owner: (owner, start), name, fields }
            }
            Tok::Ident(n) if n.starts_with(|c: char| c.is_ascii_uppercase()) => {
                return Err(Diag::new("E0101", start, "a variant is written with its enum")
                    .help(format!("write `Shape.{n}`, where `Shape` is the enum")));
            }
            Tok::Ident(n) if !n.starts_with('@') => {
                self.i += 1;
                if n == "_" { PatKind::Any } else { PatKind::Bind(n) }
            }
            Tok::Kw("nil") => {
                self.i += 1;
                PatKind::Nil
            }
            Tok::Int(_) | Tok::Float(_) | Tok::Str(_) | Tok::Kw("true" | "false") => PatKind::Value(self.primary()?),
            Tok::Op("-") => PatKind::Value(self.unary()?),
            _ => return self.unexpected("a pattern, such as `Shape.Circle(r)`, `3`, `\"text\"`, `nil` or `_`"),
        };
        Ok(Pat { kind, span: start.to(self.prev()) })
    }

    /// `case x`, with its `when` and its `else`, is an `if` with its `elsif`.
    fn case(&mut self, start: Span) -> Res<StmtKind> {
        let on = if self.peek() == &Tok::Newline { None } else { Some(self.expr()?) };
        self.end_of_stmt()?;
        self.newlines();
        // The value is computed once. No name in a program has a space.
        let hidden = format!("case {}", start.start);
        let me = on.as_ref().map(|on| match &on.kind {
            ExprKind::Name(_) => on.clone(),
            _ => Expr { kind: ExprKind::Name(hidden.clone()), span: on.span },
        });
        let mut ways = Vec::new();
        while self.peek() == &Tok::Kw("when") {
            let here = self.span();
            self.i += 1;
            let mut cond = None;
            for chain in 1.. {
                self.room(chain)?;
                let test = self.test(me.as_ref())?;
                let span = test.span;
                cond = Some(match cond {
                    None => test,
                    Some(c) => Expr { kind: ExprKind::Or(Box::new(c), Box::new(test)), span },
                });
                if !self.eat_op(",") {
                    break;
                }
                self.newlines();
            }
            let body = self.way(&["when", "else", "end"], start, self.peek() == &Tok::Ident("then".into()))?;
            // Each one is in the `else` of the one before.
            self.room(ways.len() + 1)?;
            ways.push((cond, body, here.to(self.prev())));
        }
        if ways.is_empty() {
            return self.unexpected("`when`");
        }
        let mut els = Vec::new();
        if self.peek() == &Tok::Kw("else") {
            self.i += 1;
            let short = self.peek() != &Tok::Newline;
            self.i -= short as usize;
            els = self.way(&["end"], start, short)?;
        }
        if !self.eat_kw("end") {
            return self.unexpected("`end`");
        }
        for (cond, then, span) in ways.into_iter().rev() {
            let Some(cond) = cond else { continue };
            els = vec![Stmt { kind: StmtKind::If { cond, then, els }, span }];
        }
        if let Some(on) = on
            && !matches!(on.kind, ExprKind::Name(_))
        {
            let (span, name_span) = (on.span, on.span);
            els.insert(0, Stmt { kind: StmtKind::Let { name: hidden, name_span, ty: None, value: on }, span });
        }
        Ok(StmtKind::Group(els))
    }

    /// One of the values of a `when`, compared with the one of the `case`.
    fn test(&mut self, me: Option<&Expr>) -> Res<Expr> {
        let value = self.expr()?;
        let Some(me) = me else { return Ok(value) };
        let inclusive = self.peek() == &Tok::Op("..");
        let compare = |op, value: Expr| {
            let span = value.span;
            Expr { kind: ExprKind::Bin(op, Box::new(me.clone()), Box::new(value)), span }
        };
        if !self.eat_op("..") && !self.eat_op("...") {
            return Ok(compare(BinOp::Eq, value));
        }
        let to = self.expr()?;
        let span = value.span.to(to.span);
        let (from, to) = (compare(BinOp::Ge, value), compare(if inclusive { BinOp::Le } else { BinOp::Lt }, to));
        Ok(Expr { kind: ExprKind::And(Box::new(from), Box::new(to)), span })
    }

    /// What a `when` or an `else` runs: lines, or with `short` one statement on
    /// the same line.
    fn way(&mut self, stops: &[&'static str], opened: Span, short: bool) -> Res<Vec<Stmt>> {
        if !short {
            self.end_of_stmt()?;
            return self.block(stops, opened);
        }
        self.i += 1;
        let s = self.stmt()?;
        self.newlines();
        Ok(vec![s])
    }

    fn simple(&mut self) -> Res<StmtKind> {
        let target = self.expr()?;
        let op = match self.peek() {
            Tok::Op("=") => None,
            Tok::Op("+=") => Some(BinOp::Add),
            Tok::Op("-=") => Some(BinOp::Sub),
            Tok::Op("*=") => Some(BinOp::Mul),
            Tok::Op("/=") => Some(BinOp::Div),
            Tok::Op("%=") => Some(BinOp::Rem),
            Tok::Op("&=") => Some(BinOp::BitAnd),
            Tok::Op("|=") => Some(BinOp::BitOr),
            Tok::Op("^=") => Some(BinOp::BitXor),
            Tok::Op("<<=") => Some(BinOp::Shl),
            Tok::Op(">>=") => Some(BinOp::Shr),
            Tok::Op("??=") => {
                self.i += 1;
                self.newlines();
                let value = self.expr()?;
                if !is_path(&target) {
                    let d = Diag::new("E0207", target.span, "`??=` is for a variable, or a field of one");
                    self.report(d.help("write the test with `if … == nil`"))?;
                    return Ok(StmtKind::Expr(target));
                }
                let span = target.span;
                let nil = Expr { kind: ExprKind::Nil, span };
                let cond = ExprKind::Bin(BinOp::Eq, Box::new(target.clone()), Box::new(nil));
                let whole = span.to(value.span);
                let set = Stmt { kind: StmtKind::Assign { target, op: None, value }, span: whole };
                return Ok(StmtKind::If { cond: Expr { kind: cond, span }, then: vec![set], els: Vec::new() });
            }
            _ => return Ok(each(target)),
        };
        self.i += 1;
        self.newlines();
        Ok(StmtKind::Assign { target, op, value: self.expr()? })
    }

    // ---- blocks -------------------------------------------------------------

    /// The block after a call: `{ |x| … }` or `do |x| … end`. One without
    /// variables needs the parentheses of the call, or it could be a hash.
    fn trailing_block(&mut self, parens: bool) -> Res<Option<Expr>> {
        let start = self.span();
        let bars = matches!(*self.after(), Tok::Op("|" | "||"));
        if self.peek() == &Tok::Op("{") && (bars || parens) {
            self.i += 1;
            let params = self.bars()?;
            return Ok(Some(self.braces(params, start)?));
        }
        if !self.eat_kw("do") {
            return Ok(None);
        }
        let params = self.bars()?;
        let body = self.body(start)?;
        Ok(Some(Expr { kind: ExprKind::Block(params, body), span: start.to(self.prev()) }))
    }

    /// The variables of a block, between bars.
    fn bars(&mut self) -> Res<Vec<(String, Span)>> {
        let mut params = Vec::new();
        if self.eat_op("||") || !self.eat_op("|") {
            return Ok(params);
        }
        while !self.eat_op("|") {
            params.push(self.ident("a variable name")?);
            if self.peek() != &Tok::Op("|") {
                self.op(",")?;
            }
        }
        Ok(params)
    }

    /// The statements of a block, up to its `}`.
    fn braces(&mut self, params: Vec<(String, Span)>, start: Span) -> Res<Expr> {
        self.braces += 1;
        let mut body = Vec::new();
        loop {
            self.newlines();
            if self.eat_op("}") {
                break;
            }
            if self.peek() == &Tok::Eof {
                return Err(Diag::new("E0103", start, "this block has no `}`"));
            }
            body.push(self.stmt()?);
        }
        self.braces -= 1;
        Ok(Expr { kind: ExprKind::Block(params, body), span: start.to(self.prev()) })
    }

    /// The rest of `fn(x) x * 2` or `fn(x) { … }`.
    fn fn_block(&mut self, start: Span) -> Res<Expr> {
        let mut params = Vec::new();
        while !self.eat_op(")") {
            params.push(self.ident("a variable name")?);
            if self.peek() != &Tok::Op(")") {
                self.op(",")?;
            }
        }
        if self.eat_op("{") {
            return self.braces(params, start);
        }
        let value = self.expr()?;
        let span = value.span;
        let body = vec![Stmt { kind: StmtKind::Expr(value), span }];
        Ok(Expr { kind: ExprKind::Block(params, body), span: start.to(span) })
    }

    fn expr(&mut self) -> Res<Expr> {
        let mut e = self.binary(0)?;
        let mut chain = 0;
        // The loosest of all, as in Soli: `a ?? b == c` is `a ?? (b == c)`.
        while self.eat_op("??") {
            chain += 1;
            self.room(chain)?;
            self.newlines();
            let other = if self.peek() == &Tok::Kw("throw") {
                let start = self.span();
                // A `rescue` after it is for the whole expression.
                let kind = self.throw(|p| p.binary(0))?;
                let s = self.finish(kind, start)?;
                Expr { span: s.span, kind: ExprKind::Choice(Box::new(s)) }
            } else {
                self.binary(0)?
            };
            let span = e.span.to(other.span);
            e = Expr { kind: ExprKind::OrElse(Box::new(e), Box::new(other)), span };
        }
        if self.eat_kw("rescue") {
            self.newlines();
            let other = self.inside(Self::expr)?;
            let span = e.span.to(other.span);
            let [body, other] = [e, other].map(|e| vec![Stmt { span: e.span, kind: StmtKind::Expr(e) }]);
            let kind = StmtKind::Try { body, catch: Some((None, other)), finally: None };
            e = Expr { kind: ExprKind::Choice(Box::new(Stmt { kind, span })), span };
        }
        Ok(e)
    }

    fn binary(&mut self, min: u8) -> Res<Expr> {
        let mut left = self.unary()?;
        let mut chain = 0;
        loop {
            let (prec, op) = match self.peek() {
                Tok::Op("||") | Tok::Kw("or") => (1, None),
                Tok::Op("&&") | Tok::Kw("and") => (2, None),
                Tok::Op("==") => (3, Some(BinOp::Eq)),
                Tok::Op("!=") => (3, Some(BinOp::Ne)),
                Tok::Op("<") => (4, Some(BinOp::Lt)),
                Tok::Op("<=") => (4, Some(BinOp::Le)),
                Tok::Op(">") => (4, Some(BinOp::Gt)),
                Tok::Op(">=") => (4, Some(BinOp::Ge)),
                Tok::Op("|") => (5, Some(BinOp::BitOr)),
                Tok::Op("^") => (5, Some(BinOp::BitXor)),
                Tok::Op("&") => (6, Some(BinOp::BitAnd)),
                Tok::Op("<<") => (7, Some(BinOp::Shl)),
                Tok::Op(">>") => (7, Some(BinOp::Shr)),
                Tok::Op("+") => (8, Some(BinOp::Add)),
                Tok::Op("-") => (8, Some(BinOp::Sub)),
                Tok::Op("*") => (9, Some(BinOp::Mul)),
                Tok::Op("/") => (9, Some(BinOp::Div)),
                Tok::Op("%") => (9, Some(BinOp::Rem)),
                _ => return Ok(left),
            };
            if prec <= min {
                return Ok(left);
            }
            chain += 1;
            self.room(chain)?;
            self.i += 1;
            if op == Some(BinOp::Mul) && matches!(self.peek(), Tok::Op("*")) {
                let at = self.t[self.i - 1].span.to(self.span());
                let help = "write `x.pow(n)`: a whole number to a whole power is an Int, and the others are floats";
                return Err(Diag::new("E0101", at, "there is no operator `**`").help(help));
            }
            self.newlines();
            let right = self.binary(prec)?;
            let span = left.span.to(right.span);
            let (l, r) = (Box::new(left), Box::new(right));
            let kind = match op {
                Some(op) => ExprKind::Bin(op, l, r),
                None if prec == 1 => ExprKind::Or(l, r),
                None => ExprKind::And(l, r),
            };
            left = Expr { kind, span };
        }
    }

    fn unary(&mut self) -> Res<Expr> {
        self.inside(Self::operand)
    }
    fn operand(&mut self) -> Res<Expr> {
        let start = self.span();
        if self.eat_op("-") {
            let e = self.unary()?;
            let span = start.to(e.span);
            return Ok(Expr { kind: ExprKind::Neg(Box::new(e)), span });
        }
        if self.eat_op("!") {
            let e = self.unary()?;
            let span = start.to(e.span);
            return Ok(Expr { kind: ExprKind::Not(Box::new(e)), span });
        }
        if self.eat_kw("not") {
            // Looser than a comparison, as in Ruby: `not a == b` is `not (a == b)`.
            let e = self.binary(2)?;
            let span = start.to(e.span);
            return Ok(Expr { kind: ExprKind::Not(Box::new(e)), span });
        }
        self.postfix()
    }

    fn postfix(&mut self) -> Res<Expr> {
        let mut e = self.primary()?;
        for chain in 1.. {
            self.room(chain)?;
            if self.eat_op(".") {
                let (name, name_span) = self.ident("a field or method name")?;
                e = self.member(e, name, name_span)?;
            } else if self.eat_op("[") {
                let idx = self.expr()?;
                self.op("]")?;
                let span = e.span.to(self.prev());
                e = Expr { kind: ExprKind::Index(Box::new(e), Box::new(idx)), span };
            } else {
                break;
            }
        }
        Ok(e)
    }

    /// The rest of `recv.name`, or of `@name`.
    fn member(&mut self, recv: Expr, name: String, name_span: Span) -> Res<Expr> {
        let parens = self.eat_op("(");
        let mut args = if parens { self.args()? } else { Vec::new() };
        if let Some(value) = self.trailing_block(parens)? {
            args.push(Arg { name: None, value });
        }
        let span = recv.span.to(self.prev());
        Ok(Expr { kind: ExprKind::Method { recv: Box::new(recv), name, name_span, args }, span })
    }

    fn args(&mut self) -> Res<Vec<Arg>> {
        let mut args = Vec::new();
        while !self.eat_op(")") {
            let named = matches!(self.peek(), Tok::Ident(_) | Tok::Kw(_)) && *self.after() == Tok::Op(":");
            let name = if named {
                let n = self.field_name("a name")?;
                self.i += 1;
                Some(n)
            } else {
                None
            };
            args.push(Arg { name, value: self.expr()? });
            if self.peek() != &Tok::Op(")") {
                self.op(",")?;
            }
        }
        Ok(args)
    }

    fn primary(&mut self) -> Res<Expr> {
        let start = self.span();
        let tok = self.peek().clone();
        let kind = match tok {
            Tok::Int(v) => ExprKind::Int(v),
            Tok::Float(v) => ExprKind::Float(v),
            Tok::Kw("true") => ExprKind::Bool(true),
            Tok::Kw("false") => ExprKind::Bool(false),
            Tok::Kw("nil") => ExprKind::Nil,
            Tok::Str(parts) => {
                self.i += 1;
                return Ok(Expr { kind: string(parts, start, self.depth)?, span: start });
            }
            Tok::Kw("self") => ExprKind::Name("self".into()),
            Tok::Kw("if" | "unless" | "match" | "case" | "try") => {
                let s = self.open_stmt()?;
                let span = s.span;
                return Ok(Expr { kind: ExprKind::Choice(Box::new(s)), span });
            }
            Tok::Ident(name) if name.starts_with('@') => {
                self.i += 1;
                let me = Expr { kind: ExprKind::Name("self".into()), span: Span::new(start.start, start.start + 1) };
                return self.member(me, name[1..].to_string(), Span::new(start.start + 1, start.end));
            }
            Tok::Ident(name) => {
                self.i += 1;
                if name.starts_with(|c: char| c.is_ascii_uppercase())
                    && angles(&self.t[self.i..], |t| *t == Tok::Op("."))
                {
                    let types = self.types()?;
                    return Ok(Expr { kind: ExprKind::Type(name, types), span: start.to(self.prev()) });
                }
                if !self.eat_op("(") {
                    return Ok(Expr { kind: ExprKind::Name(name), span: start });
                }
                if name == "fn" {
                    return self.fn_block(start);
                }
                let mut args = Vec::new();
                for a in self.args()? {
                    if let Some((_, span)) = a.name {
                        self.report(Diag::new("E0101", span, "only `Struct.new` and `with` take named arguments"))?;
                    }
                    args.push(a.value);
                }
                args.extend(self.trailing_block(true)?);
                let kind = ExprKind::Call { name, name_span: start, args };
                return Ok(Expr { kind, span: start.to(self.prev()) });
            }
            Tok::Op("(") => {
                self.i += 1;
                let mut e = self.expr()?;
                self.op(")")?;
                e.span = start.to(self.prev());
                return Ok(e);
            }
            Tok::Op("[") => {
                self.i += 1;
                let mut items = Vec::new();
                while !self.eat_op("]") {
                    items.push(self.expr()?);
                    if self.peek() != &Tok::Op("]") {
                        self.op(",")?;
                    }
                }
                return Ok(Expr { kind: ExprKind::Array(items), span: start.to(self.prev()) });
            }
            Tok::Op("{") => {
                self.i += 1;
                let mut items = Vec::new();
                while !self.eat_op("}") {
                    let key = self.expr()?;
                    if let (ExprKind::Name(n), Tok::Op(":")) = (&key.kind, self.peek()) {
                        let d = Diag::new("E0101", key.span, "is this key a text or a variable?");
                        let help = format!("write `\"{n}\": …` for the text, or `{n} => …` for the variable");
                        self.report(d.help(help))?;
                    }
                    if !self.eat_op("=>") && !self.eat_op(":") {
                        return self.unexpected("`:` or `=>`");
                    }
                    items.push((key, self.expr()?));
                    if self.peek() != &Tok::Op("}") {
                        self.op(",")?;
                    }
                }
                return Ok(Expr { kind: ExprKind::Hash(items), span: start.to(self.prev()) });
            }
            _ => return self.unexpected("an expression"),
        };
        self.i += 1;
        Ok(Expr { kind, span: start })
    }
}

/// `x`, or `x.a.b`.
fn is_path(e: &Expr) -> bool {
    match &e.kind {
        ExprKind::Name(_) => true,
        ExprKind::Method { recv, args, .. } => args.is_empty() && is_path(recv),
        _ => false,
    }
}

/// Stands for a condition that could not be read.
fn anything(span: Span) -> Expr {
    Expr { kind: ExprKind::Bool(true), span }
}

fn negated(cond: Expr, negate: bool) -> Expr {
    let span = cond.span;
    if negate { Expr { kind: ExprKind::Not(Box::new(cond)), span } } else { cond }
}

fn string(parts: Vec<StrPart>, span: Span, depth: usize) -> Res<ExprKind> {
    if let [StrPart::Lit(s)] = parts.as_slice() {
        return Ok(ExprKind::Str(s.clone()));
    }
    let mut out = Vec::new();
    for part in parts {
        out.push(match part {
            StrPart::Lit(s) => Expr { kind: ExprKind::Str(s), span },
            StrPart::Code(tokens) => {
                let mut p = Parser { depth, ..Parser::new(tokens, None) };
                let e = p.expr()?;
                p.newlines();
                if p.peek() != &Tok::Eof {
                    return p.unexpected("`}`");
                }
                e
            }
        });
    }
    Ok(ExprKind::Interp(out))
}

/// `each` with its block is a loop, `save(x) rescue nil` a `try`, and any other
/// expression a statement.
fn each(e: Expr) -> StmtKind {
    let looks = |name: &str, args: &[Arg]| {
        matches!(name, "each" | "each_with_index")
            && matches!(args, [Arg { value, .. }] if matches!(value.kind, ExprKind::Block(..)))
    };
    match e.kind {
        ExprKind::Method { recv, name, name_span: at, mut args } if looks(&name, &args) => {
            match args.pop().map(|a| a.value.kind) {
                Some(ExprKind::Block(vars, body)) => {
                    StmtKind::Each { at, iter: *recv, indexed: name == "each_with_index", vars, body }
                }
                _ => unreachable!("`looks` found a block"),
            }
        }
        ExprKind::Choice(s) if matches!(s.kind, StmtKind::Try { .. }) => s.kind,
        kind => StmtKind::Expr(Expr { kind, span: e.span }),
    }
}

/// Do these tokens start with types between `<` and `>`, and not with a
/// comparison? What comes after them tells: see `after`.
pub fn angles(tokens: &[Token], after: impl Fn(&Tok) -> bool) -> bool {
    let mut open = 0;
    for (i, t) in tokens.iter().enumerate() {
        match &t.tok {
            Tok::Op("<") => open += 1,
            Tok::Op(">") => open -= 1,
            Tok::Op(">>") => open -= 2,
            Tok::Ident(_) | Tok::Op("," | "[" | "]" | "?") if open > 0 => {}
            _ => return false,
        }
        if open <= 0 {
            return open == 0 && tokens.get(i + 1).is_some_and(|t| after(&t.tok));
        }
    }
    false
}
