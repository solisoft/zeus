//! Tokens to tree. Recursive descent for statements, precedence climbing for
//! expressions. It stops at the first error: what follows one is noise.

use crate::ast::*;
use crate::diag::{Diag, Span};
use crate::lexer::{StrPart, Tok, Token};

type Res<T> = Result<T, Diag>;

pub fn parse(tokens: Vec<Token>) -> Res<Program> {
    let mut p = Parser { t: tokens, i: 0, braces: 0 };
    let mut prog = Program::default();
    p.newlines();
    while p.peek() != &Tok::Eof {
        match p.peek() {
            Tok::Kw("def" | "export" | "extern") => prog.fns.push(p.function(None)?),
            Tok::Kw("struct") => {
                let s = p.structure(&mut prog.fns)?;
                prog.structs.push(s);
            }
            Tok::Kw("enum") => {
                let s = p.enumeration(&mut prog.fns)?;
                prog.structs.push(s);
            }
            Tok::Kw("import") => {
                p.i += 1;
                let span = p.span();
                let Tok::Str(parts) = p.peek() else { return p.unexpected("a path, such as `\"./shapes.zs\"`") };
                let [StrPart::Lit(path)] = parts.as_slice() else {
                    return Err(Diag::new("E0101", span, "the path of an import is written in full"));
                };
                prog.imports.push((path.clone(), span));
                p.i += 1;
                p.end_of_stmt()?;
            }
            Tok::Kw("const") => {
                p.i += 1;
                let (name, name_span) = p.ident("a constant name")?;
                p.op("=")?;
                prog.consts.push(ConstDecl { name, name_span, value: p.expr()? });
                p.end_of_stmt()?;
            }
            _ => prog.main.push(p.stmt()?),
        }
        p.newlines();
    }
    Ok(prog)
}

struct Parser {
    t: Vec<Token>,
    i: usize,
    /// The blocks around that end with `}`.
    braces: usize,
}

impl Parser {
    fn peek(&self) -> &Tok {
        &self.t[self.i].tok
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
            && matches!(self.t[self.i + 1].tok, Tok::Op("(" | "->" | "<") | Tok::Newline)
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
        if let (Tok::Kw(k), Tok::Op(":")) = (self.peek(), &self.t[self.i + 1].tok) {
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
        loop {
            if self.eat_op("[") {
                self.op("]")?;
                ty = TypeExpr::Array(Box::new(ty), span.to(self.prev()));
            } else if self.eat_op("?") {
                ty = TypeExpr::Opt(Box::new(ty), span.to(self.prev()));
            } else {
                return Ok(ty);
            }
        }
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
        let kind = match () {
            _ if self.eat_kw("export") => FnKind::Export,
            _ if self.eat_kw("extern") => FnKind::Extern,
            _ => FnKind::Normal,
        };
        if !self.eat_kw("def") {
            return self.unexpected("`def`");
        }
        let (name, name_span) = if owner.is_some() { self.method_name()? } else { self.ident("a function name")? };
        let generics = self.generics()?;
        let mut params = Vec::new();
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
        let ret = if self.eat_op("->") { Some(self.ty()?) } else { None };
        let head = start.to(self.prev());
        let mut span = head;
        self.end_of_stmt()?;
        let mut body = Vec::new();
        if kind != FnKind::Extern {
            body = self.block(&["end"], start)?;
            self.i += 1;
            span = start.to(self.prev());
        }
        Ok(FnDecl { kind, name, name_span, owner, generics, outer: 0, params, ret, head, body, span })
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
            let field = self.t[(self.i + 1).min(self.t.len() - 1)].tok == Tok::Op(":");
            match self.peek() {
                Tok::Kw("end") if !field => break,
                Tok::Kw("def") if !field => {
                    fns.push(self.method((name.clone(), name_span), &generics)?);
                    self.newlines();
                    continue;
                }
                Tok::Kw("export") if !field => {
                    return Err(Diag::new("E0101", self.span(), "a method cannot be exported")
                        .help("export a function outside the struct, and call the method in it"));
                }
                _ => {}
            }
            let (name, span) = self.field_name("a field, a method or `end`")?;
            self.op(":")?;
            fields.push(Param { name, ty: self.ty()?, span });
            self.end_of_stmt()?;
            self.newlines();
        }
        self.i += 1;
        Ok(StructDecl { name, name_span, generics, fields, variants: None, span: start.to(self.prev()) })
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
            match self.peek() {
                Tok::Kw("end") => break,
                Tok::Kw("def") => {
                    fns.push(self.method((name.clone(), name_span), &generics)?);
                    continue;
                }
                Tok::Kw("export") => {
                    return Err(Diag::new("E0101", self.span(), "a method cannot be exported")
                        .help("export a function outside the enum, and call the method in it"));
                }
                _ => {}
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
            variants.push(VariantDecl { name, name_span, fields });
            if !self.eat_op(",") {
                self.end_of_stmt()?;
            }
        }
        self.i += 1;
        let span = start.to(self.prev());
        Ok(StructDecl { name, name_span, generics, fields: Vec::new(), variants: Some(variants), span })
    }

    /// Statements up to one of `stops`, which is left for the caller.
    fn block(&mut self, stops: &[&'static str], opened: Span) -> Res<Vec<Stmt>> {
        let mut out = Vec::new();
        loop {
            self.newlines();
            match self.peek() {
                Tok::Kw(k) if stops.contains(k) => return Ok(out),
                Tok::Eof => {
                    return Err(Diag::new("E0103", opened, "this block has no `end`"));
                }
                _ => out.push(self.stmt()?),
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
        let s = self.open_stmt()?;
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
                let cond = self.expr()?;
                let body = self.body(start)?;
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
            Tok::Ident(n) if n == "parallel" && self.t[self.i + 1].tok == Tok::Kw("for") => {
                self.i += 1;
                let mut s = self.open_stmt()?;
                match &mut s.kind {
                    StmtKind::ForRange { parallel, .. } => *parallel = true,
                    StmtKind::ForEach { iter, .. } => {
                        return Err(Diag::new("E0101", iter.span, "a parallel loop counts from one number to another")
                            .help("write `parallel for i in 0...xs.length`, and read `xs[i]`"));
                    }
                    _ => {}
                }
                s.span = start.to(s.span);
                return Ok(s);
            }
            Tok::Kw("for") => {
                self.i += 1;
                let (var, _) = self.ident("a variable name")?;
                if !self.eat_kw("in") {
                    return self.unexpected("`in`");
                }
                let from = self.expr()?;
                let inclusive = self.peek() == &Tok::Op("..");
                let kind = if self.eat_op("..") || self.eat_op("...") {
                    let to = self.expr()?;
                    StmtKind::ForRange { parallel: false, var, from, to, inclusive, body: self.body(start)? }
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
                let bare = matches!(self.peek(), Tok::Newline | Tok::Eof | Tok::Kw("if" | "unless"));
                StmtKind::Return(if bare { None } else { Some(self.expr()?) })
            }
            Tok::Kw("throw") => {
                self.i += 1;
                let name_span = self.prev();
                let args = vec![self.expr()?];
                let call = ExprKind::Call { name: "panic".into(), name_span, args };
                StmtKind::Expr(Expr { kind: call, span: start.to(self.prev()) })
            }
            Tok::Kw("break") => {
                self.i += 1;
                StmtKind::Break
            }
            Tok::Kw("next") => {
                self.i += 1;
                StmtKind::Next
            }
            Tok::Ident(n) if n == "raise" && matches!(self.t[self.i + 1].tok, Tok::Str(_) | Tok::Ident(_)) => {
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

    fn finish(&mut self, kind: StmtKind, start: Span) -> Res<Stmt> {
        Ok(Stmt { kind, span: start.to(self.prev()) })
    }

    fn if_rest(&mut self, negate: bool, start: Span) -> Res<StmtKind> {
        let cond = negated(self.expr()?, negate);
        self.end_of_stmt()?;
        let then = self.block(&["elsif", "else", "end"], start)?;
        let here = self.span();
        let els = if self.eat_kw("elsif") {
            let kind = self.if_rest(false, here)?;
            return Ok(StmtKind::If { cond, then, els: vec![Stmt { kind, span: here.to(self.prev()) }] });
        } else if self.eat_kw("else") {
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
                _ => Some(self.ident("a variable name, for the message of the error")?.0),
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
            if self.eat_kw("end") {
                return Ok(arms);
            }
            if self.peek() == &Tok::Eof {
                return Err(Diag::new("E0103", opened, "this `match` has no `end`"));
            }
            // What is not a pattern may be the second line of the arm above.
            let lines = |d: Diag| if arms.is_empty() || d.help.is_some() { d } else { d.help(LINES) };
            let pat = self.pattern().map_err(lines)?;
            let guard = if self.eat_kw("if") { Some(self.expr()?) } else { None };
            self.op("=>").map_err(lines)?;
            self.newlines();
            let start = self.span();
            let first = self.peek().clone();
            let body = if first == Tok::Ident("begin".into()) && self.t[self.i + 1].tok == Tok::Newline {
                self.i += 1;
                let body = self.block(&["end"], start)?;
                self.i += 1;
                body
            } else {
                let braces = |d: Diag| if first == Tok::Op("{") { d.help(LINES) } else { d };
                vec![self.open_stmt().map_err(braces)?]
            };
            arms.push(Arm { pat, guard, body });
            if !self.eat_op(",") && !matches!(self.peek(), Tok::Newline | Tok::Kw("end")) {
                return self.unexpected("`,` or the end of the line");
            }
        }
    }

    fn pattern(&mut self) -> Res<Pat> {
        let start = self.span();
        let dot = self.t[(self.i + 1).min(self.t.len() - 1)].tok == Tok::Op(".");
        let kind = match self.peek().clone() {
            Tok::Ident(owner) if dot => {
                self.i += 2;
                let name = self.ident("the name of a variant")?;
                let mut fields = None;
                if self.eat_op("(") {
                    let mut list = Vec::new();
                    while !self.eat_op(")") {
                        list.push(self.pattern()?);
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
            loop {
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
            Tok::Op("<<=") => Some(BinOp::Shl),
            Tok::Op(">>=") => Some(BinOp::Shr),
            Tok::Op("??=") => {
                self.i += 1;
                self.newlines();
                if !is_path(&target) {
                    return Err(Diag::new("E0101", target.span, "`??=` is for a variable, or a field of one")
                        .help("write the test with `if … == nil`"));
                }
                let value = self.expr()?;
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
        let bars = matches!(self.t[(self.i + 1).min(self.t.len() - 1)].tok, Tok::Op("|" | "||"));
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
        // The loosest of all, as in Soli: `a ?? b == c` is `a ?? (b == c)`.
        while self.eat_op("??") {
            self.newlines();
            let other = self.binary(0)?;
            let span = e.span.to(other.span);
            e = Expr { kind: ExprKind::OrElse(Box::new(e), Box::new(other)), span };
        }
        if self.eat_kw("rescue") {
            self.newlines();
            let other = self.expr()?;
            let span = e.span.to(other.span);
            let [body, other] = [e, other].map(|e| vec![Stmt { span: e.span, kind: StmtKind::Expr(e) }]);
            let kind = StmtKind::Try { body, catch: Some((None, other)), finally: None };
            e = Expr { kind: ExprKind::Choice(Box::new(Stmt { kind, span })), span };
        }
        Ok(e)
    }

    fn binary(&mut self, min: u8) -> Res<Expr> {
        let mut left = self.unary()?;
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
        loop {
            if self.eat_op(".") {
                let (name, name_span) = self.ident("a field or method name")?;
                e = self.member(e, name, name_span)?;
            } else if self.eat_op("[") {
                let idx = self.expr()?;
                self.op("]")?;
                let span = e.span.to(self.prev());
                e = Expr { kind: ExprKind::Index(Box::new(e), Box::new(idx)), span };
            } else {
                return Ok(e);
            }
        }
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
            let named = matches!(self.peek(), Tok::Ident(_) | Tok::Kw(_)) && self.t[self.i + 1].tok == Tok::Op(":");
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
                return Ok(Expr { kind: string(parts, start)?, span: start });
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
                        return Err(Diag::new("E0101", span, "only `Struct.new` and `with` take named arguments"));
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
                        return Err(Diag::new("E0101", key.span, "is this key a text or a variable?")
                            .help(format!("write `\"{n}\": …` for the text, or `{n} => …` for the variable")));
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

fn negated(cond: Expr, negate: bool) -> Expr {
    let span = cond.span;
    if negate { Expr { kind: ExprKind::Not(Box::new(cond)), span } } else { cond }
}

fn string(parts: Vec<StrPart>, span: Span) -> Res<ExprKind> {
    if let [StrPart::Lit(s)] = parts.as_slice() {
        return Ok(ExprKind::Str(s.clone()));
    }
    let mut out = Vec::new();
    for part in parts {
        out.push(match part {
            StrPart::Lit(s) => Expr { kind: ExprKind::Str(s), span },
            StrPart::Code(tokens) => {
                let mut p = Parser { t: tokens, i: 0, braces: 0 };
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
        ExprKind::Method { recv, name, mut args, .. } if looks(&name, &args) => {
            match args.pop().map(|a| a.value.kind) {
                Some(ExprKind::Block(vars, body)) => {
                    StmtKind::Each { iter: *recv, indexed: name == "each_with_index", vars, body }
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
