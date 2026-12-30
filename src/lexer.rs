//! Source text to tokens. Newlines are tokens, except inside brackets and
//! before a line that starts with `.method`.

use crate::diag::{Diag, Span};
use crate::parser::{DEEPEST, too_deep};

#[derive(Debug, Clone, PartialEq)]
pub enum Tok {
    Int(i64),
    Float(f64),
    /// A string: literal text and the tokens of each `#{…}`.
    Str(Vec<StrPart>),
    Ident(String),
    Kw(&'static str),
    Op(&'static str),
    Newline,
    Eof,
}

#[derive(Debug, Clone, PartialEq)]
pub enum StrPart {
    Lit(String),
    Code(Vec<Token>),
}

#[derive(Debug, Clone, PartialEq)]
pub struct Token {
    pub tok: Tok,
    pub span: Span,
}

pub const KEYWORDS: &[&str] = &[
    "def", "end", "return", "if", "elsif", "else", "unless", "while", "for", "in", "break", "next", "let", "const",
    "struct", "arena", "import", "export", "extern", "true", "false", "nil", "and", "or", "not", "do", "self", "enum",
    "match", "case", "when", "try", "catch", "finally", "rescue", "throw",
];

// Longest first, so that `...` is not read as `..` and `.`.
const OPS: &[&str] = &[
    "??=", "...", "<<=", ">>=", "->", "=>", "..", "??", "==", "!=", "<=", ">=", "&&", "||", "+=", "-=", "*=", "/=",
    "%=", "&=", "|=", "^=", "<<", ">>", "+", "-", "*", "/", "%", "<", ">", "=", "!", "&", "|", "^", "(", ")", "[", "]",
    "{", "}", ",", ":", ".", "?",
];

/// Does this word start something that has its own `end`? `before` is what
/// comes before it on its line. An `if` after a value, or after `return`, is
/// the condition of what it follows.
pub fn opens(word: &str, before: Option<&Tok>) -> bool {
    match word {
        "while" | "for" | "arena" | "do" | "match" | "case" | "try" => true,
        "begin" => before == Some(&Tok::Op("=>")),
        "if" | "unless" => !matches!(
            before,
            Some(
                Tok::Ident(_)
                    | Tok::Int(_)
                    | Tok::Float(_)
                    | Tok::Str(_)
                    | Tok::Op(")" | "]" | "}")
                    | Tok::Kw("true" | "false" | "nil" | "self" | "return" | "break" | "next" | "end")
            )
        ),
        _ => false,
    }
}

/// What is said of a string without its last quote.
pub const OPEN: &str = "this string is never closed";

/// The tokens of a part of a text.
pub fn lex(src: &str, part: std::ops::Range<usize>) -> Result<Vec<Token>, Diag> {
    let mut l = Lexer::new(src, part, None);
    l.run()?;
    Ok(l.out)
}

/// The tokens of a part that has mistakes: they are reported, and what follows
/// is still read. The indentation tells where a bracket should have closed, and
/// with `short` a text ends with its line.
pub fn mend(src: &str, part: std::ops::Range<usize>, short: bool) -> (Vec<Token>, Vec<Diag>) {
    let mut l = Lexer::new(src, part, Some(Mend { short, ..Mend::default() }));
    // Every mistake goes to `diags`.
    let _ = l.run();
    (l.out, l.mend.map_or(Vec::new(), |m| m.diags))
}

/// How many spaces start the line of an offset, and whether it comes right
/// after them.
pub fn indent(src: &str, at: usize) -> (usize, bool) {
    let start = src[..at].rfind('\n').map_or(0, |i| i + 1);
    let line = &src[start..];
    let spaces = line.len() - line.trim_start_matches([' ', '\t']).len();
    (spaces, start + spaces >= at)
}

/// What reads a text with mistakes.
#[derive(Default)]
struct Mend {
    short: bool,
    diags: Vec<Diag>,
    /// The indentation of the line where the first open bracket is.
    open: usize,
}

struct Lexer<'a> {
    src: &'a str,
    b: &'a [u8],
    i: usize,
    end: usize,
    out: Vec<Token>,
    /// The brackets around, in the current block.
    depth: usize,
    /// The blocks inside brackets, where a new line counts again.
    outer: Vec<Outer>,
    mend: Option<Mend>,
}

/// Why a string has no end.
#[derive(PartialEq)]
enum Endless {
    Open,
    Deep,
}

/// What a block inside brackets goes back to.
struct Outer {
    depth: usize,
    /// It ends with `}`, or with an `end`.
    brace: bool,
    /// The statements inside it that have their own `end`.
    open: usize,
}

impl<'a> Lexer<'a> {
    fn new(src: &'a str, part: std::ops::Range<usize>, mend: Option<Mend>) -> Self {
        let (i, end) = (part.start, part.end);
        Lexer { src, b: src.as_bytes(), i, end, out: Vec::new(), depth: 0, outer: Vec::new(), mend }
    }

    /// Reports a mistake. What reads the rest does as if it was not there.
    fn fail(&mut self, d: Diag) -> Result<(), Diag> {
        match &mut self.mend {
            Some(m) => {
                m.diags.push(d);
                Ok(())
            }
            None => Err(d),
        }
    }

    /// Before a new line: do the open brackets end here, though nothing closes
    /// them?
    fn gives_up(&self) -> bool {
        let Some(m) = &self.mend else { return false };
        if self.depth == 0 && self.outer.is_empty() {
            return false;
        }
        let rest = &self.src[self.i..self.end];
        let lines = rest.lines().filter(|l| !l.trim().is_empty() && !l.trim_start().starts_with('#'));
        let Some(next) = { lines }.next() else { return false };
        let text = next.trim_start();
        // `end` is for a `do` between the brackets.
        let ends = text.starts_with("end") && self.outer.iter().any(|o| !o.brace);
        let closes = ends || text.starts_with([')', ']', '}', '.']);
        next.len() - text.len() <= m.open && !closes
    }

    fn at(&self, i: usize) -> u8 {
        if i < self.end { self.b[i] } else { 0 }
    }

    fn push(&mut self, tok: Tok, start: usize) {
        self.out.push(Token { tok, span: Span::new(start, self.i) });
    }

    fn run(&mut self) -> Result<(), Diag> {
        while self.i < self.end {
            let start = self.i;
            match self.at(self.i) {
                b' ' | b'\t' | b'\r' => self.i += 1,
                b'#' => {
                    while self.i < self.end && self.at(self.i) != b'\n' {
                        self.i += 1;
                    }
                }
                b'\n' => {
                    self.i += 1;
                    if self.gives_up() {
                        self.depth = 0;
                        self.outer.clear();
                    }
                    let fresh = !matches!(self.out.last(), None | Some(Token { tok: Tok::Newline, .. }));
                    if self.depth == 0 && fresh && !self.continues_with_dot() {
                        self.push(Tok::Newline, start);
                    }
                }
                b'0'..=b'9' => self.number()?,
                b'"' => self.string()?,
                // `@x` is a field of the value that a method runs on.
                c if name_start(c) || c == b'@' && name_start(self.at(self.i + 1)) => {
                    self.i += (c == b'@') as usize;
                    while self.at(self.i) == b'_' || self.at(self.i).is_ascii_alphanumeric() {
                        self.i += 1;
                    }
                    // `xs.any?`: a type starts with a capital, so `Int?` is not one name.
                    if self.at(self.i) == b'?' && self.at(self.i + 1) != b'?' && !c.is_ascii_uppercase() {
                        self.i += 1;
                    }
                    let word = &self.src[start..self.i];
                    let after_dot = matches!(self.out.last(), Some(Token { tok: Tok::Op("."), .. }));
                    if !after_dot && !self.names_a_value() {
                        self.ends(word);
                    }
                    match KEYWORDS.iter().find(|k| **k == word) {
                        Some(k) if !after_dot => self.push(Tok::Kw(k), start),
                        _ => self.push(Tok::Ident(word.to_string()), start),
                    }
                }
                _ => {
                    let rest = &self.b[start..self.end];
                    let Some(op) = OPS.iter().find(|o| rest.starts_with(o.as_bytes())) else {
                        let c = self.src[start..].chars().next().unwrap_or('?');
                        let span = Span::new(start, start + c.len_utf8());
                        self.fail(Diag::new("E0101", span, format!("unexpected character `{c}`")))?;
                        self.i = span.end;
                        continue;
                    };
                    if let (Some(m), true) = (&mut self.mend, self.depth == 0 && self.outer.is_empty()) {
                        m.open = indent(self.src, start).0;
                    }
                    match *op {
                        "{" if self.starts_block() => {
                            self.outer.push(Outer { depth: self.depth, brace: true, open: 0 });
                            self.depth = 0;
                        }
                        "}" if self.depth == 0 && self.outer.last().is_some_and(|o| o.brace) => {
                            self.depth = self.outer.pop().map_or(0, |o| o.depth);
                        }
                        "(" | "[" | "{" => self.depth += 1,
                        ")" | "]" | "}" => self.depth = self.depth.saturating_sub(1),
                        _ => {}
                    }
                    self.i += op.len();
                    self.push(Tok::Op(op), start);
                }
            }
        }
        let at = self.end;
        self.i = at;
        self.push(Tok::Newline, at);
        self.push(Tok::Eof, at);
        Ok(())
    }

    /// Is this `{` the start of a block? No key starts with `|`, and no hash
    /// follows a call.
    fn starts_block(&self) -> bool {
        let next = self.b[self.i + 1..self.end].iter().find(|c| !c.is_ascii_whitespace());
        next == Some(&b'|') || matches!(self.out.last(), Some(Token { tok: Tok::Op(")"), .. }))
    }

    /// `end: 5` gives a value to the field `end`.
    fn names_a_value(&self) -> bool {
        self.b[self.i..self.end].iter().find(|c| **c != b' ') == Some(&b':')
    }

    /// Follows what ends with `end` inside brackets.
    fn ends(&mut self, word: &str) {
        let inside = self.depth == 0 && self.outer.last().is_some_and(|o| !o.brace);
        match word {
            _ if (self.depth > 0 || inside) && opens(word, self.out.last().map(|t| &t.tok)) => {
                if self.depth > 0 {
                    self.outer.push(Outer { depth: self.depth, brace: false, open: 0 });
                    self.depth = 0;
                } else if let Some(o) = self.outer.last_mut() {
                    o.open += 1;
                }
            }
            "end" if inside => match self.outer.last_mut() {
                Some(o) if o.open > 0 => o.open -= 1,
                _ => self.depth = self.outer.pop().map_or(0, |o| o.depth),
            },
            _ => {}
        }
    }

    fn continues_with_dot(&self) -> bool {
        let mut j = self.i;
        while matches!(self.at(j), b' ' | b'\t' | b'\r' | b'\n') {
            j += 1;
        }
        self.at(j) == b'.' && self.at(j + 1).is_ascii_alphabetic()
    }

    fn number(&mut self) -> Result<(), Diag> {
        let start = self.i;
        let digits = |s: &mut Self| {
            while s.at(s.i) == b'_' || s.at(s.i).is_ascii_digit() {
                s.i += 1;
            }
        };
        if self.at(self.i) == b'0' && matches!(self.at(self.i + 1), b'x' | b'b') {
            let radix = if self.at(self.i + 1) == b'x' { 16 } else { 2 };
            self.i += 2;
            while self.at(self.i) == b'_' || self.at(self.i).is_ascii_alphanumeric() {
                self.i += 1;
            }
            let text = self.src[start + 2..self.i].replace('_', "");
            let span = Span::new(start, self.i);
            // Bit patterns: 0xffffffffffffffff is -1, as the 64 bits say.
            let v = u64::from_str_radix(&text, radix);
            if v.is_err() {
                self.fail(Diag::new("E0101", span, "this is not a 64-bit integer literal"))?;
            }
            self.push(Tok::Int(v.unwrap_or(0) as i64), start);
            return Ok(());
        }
        digits(self);
        let mut float = false;
        if self.at(self.i) == b'.' && self.at(self.i + 1).is_ascii_digit() {
            float = true;
            self.i += 1;
            digits(self);
        }
        if matches!(self.at(self.i), b'e' | b'E') {
            let sign = matches!(self.at(self.i + 1), b'+' | b'-') as usize;
            if self.at(self.i + 1 + sign).is_ascii_digit() {
                float = true;
                self.i += 1 + sign;
                digits(self);
            }
        }
        let text = self.src[start..self.i].replace('_', "");
        let span = Span::new(start, self.i);
        let whole = text.parse();
        if !float && whole.is_err() {
            self.fail(Diag::new("E0101", span, "this number does not fit in an Int (64 bits)"))?;
        }
        let tok = if float { Tok::Float(text.parse().unwrap_or(0.0)) } else { Tok::Int(whole.unwrap_or(0)) };
        self.push(tok, start);
        Ok(())
    }

    /// The character of `\u{e9}`, from its `u`.
    fn character(&mut self) -> Result<char, Diag> {
        let digits = &self.src[self.i + 1..self.end];
        let digits = digits.strip_prefix('{').and_then(|t| t.split_once('}')).map_or("", |(d, _)| d);
        let hex = !digits.is_empty() && digits.bytes().all(|b| b.is_ascii_hexdigit());
        let c = if hex { u32::from_str_radix(digits, 16).ok().and_then(char::from_u32) } else { None };
        let end = if hex { self.i + digits.len() + 3 } else { self.i + 1 };
        let span = Span::new(self.i - 1, end);
        self.i = end;
        if c.is_none() {
            let d = Diag::new("E0101", span, "this is not a character");
            self.fail(d.help("write its number in hexadecimal: \\u{e9} is é"))?;
        }
        Ok(c.unwrap_or(' '))
    }

    fn string(&mut self) -> Result<(), Diag> {
        let start = self.i;
        let open = Diag::new("E0101", Span::new(start, start + 1), OPEN);
        self.i += 1;
        let mut parts = Vec::new();
        let mut lit = Vec::new();
        let short = self.mend.as_ref().is_some_and(|m| m.short);
        loop {
            if self.i >= self.end || short && self.at(self.i) == b'\n' {
                self.fail(open)?;
                // There is no quote to go past.
                self.i -= 1;
                break;
            }
            match self.at(self.i) {
                b'"' => break,
                b'\\' => {
                    self.i += 1;
                    if self.at(self.i) == b'u' {
                        lit.extend(self.character()?.to_string().as_bytes());
                        continue;
                    }
                    lit.push(match self.at(self.i) {
                        b'n' => b'\n',
                        b't' => b'\t',
                        b'r' => b'\r',
                        b'0' => 0,
                        c @ (b'"' | b'\\' | b'#') => c,
                        _ => {
                            let span = Span::new(self.i - 1, self.i);
                            let d = Diag::new("E0101", span, "unknown escape in a string");
                            self.fail(d.help("the escapes are \\n \\t \\r \\0 \\\" \\\\ \\# \\u{e9}"))?;
                            continue;
                        }
                    });
                    self.i += 1;
                }
                b'#' if self.at(self.i + 1) == b'{' => {
                    let from = self.i + 2;
                    let to = match self.interpolation_end(from, short, DEEPEST) {
                        Ok(to) => to,
                        Err(why) => {
                            self.fail(if why == Endless::Deep { too_deep(open.span) } else { open })?;
                            let rest = &self.src[from..self.end];
                            self.i = from + rest.find('\n').unwrap_or(rest.len()) - 1;
                            break;
                        }
                    };
                    if !lit.is_empty() {
                        parts.push(StrPart::Lit(utf8(&mut lit)));
                    }
                    let mend = self.mend.as_ref().map(|m| Mend { open: 0, diags: Vec::new(), short: m.short });
                    let mut inner = Lexer { depth: 1, ..Lexer::new(self.src, from..to, mend) };
                    inner.run()?;
                    parts.push(StrPart::Code(inner.out));
                    inner.mend.into_iter().flat_map(|m| m.diags).try_for_each(|d| self.fail(d))?;
                    self.i = to + 1;
                }
                c => {
                    lit.push(c);
                    self.i += 1;
                }
            }
        }
        self.i += 1;
        if !lit.is_empty() || parts.is_empty() {
            parts.push(StrPart::Lit(utf8(&mut lit)));
        }
        self.push(Tok::Str(parts), start);
        Ok(())
    }

    /// The offset of the `}` that closes an interpolation, past nested strings,
    /// which can have so many `levels`.
    fn interpolation_end(&self, from: usize, short: bool, levels: usize) -> Result<usize, Endless> {
        let (mut j, mut depth) = (from, 0usize);
        while j < self.end {
            match self.at(j) {
                b'}' if depth == 0 => return Ok(j),
                b'}' => depth -= 1,
                b'{' => depth += 1,
                b'\n' if short => return Err(Endless::Open),
                b'"' => j = self.string_end(j + 1, short, levels)?,
                _ => {}
            }
            j += 1;
        }
        Err(Endless::Open)
    }

    /// The offset of the quote that closes a string, which can have others in
    /// its `#{…}`.
    fn string_end(&self, from: usize, short: bool, levels: usize) -> Result<usize, Endless> {
        let mut j = from;
        while j < self.end {
            match self.at(j) {
                b'"' => return Ok(j),
                b'\\' => j += 1,
                b'#' if self.at(j + 1) == b'{' => {
                    j = self.interpolation_end(j + 2, short, levels.checked_sub(1).ok_or(Endless::Deep)?)?;
                }
                _ => {}
            }
            j += 1;
        }
        Err(Endless::Open)
    }
}

fn name_start(c: u8) -> bool {
    c == b'_' || c.is_ascii_alphabetic()
}

fn utf8(bytes: &mut Vec<u8>) -> String {
    // The source is UTF-8 and escapes only add ASCII, so nothing is lost here.
    String::from_utf8_lossy(&std::mem::take(bytes)).into_owned()
}
