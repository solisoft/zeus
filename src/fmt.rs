//! `zeus fmt`: one layout for every program. It works on the tokens and keeps
//! the comments and the line breaks, so only spaces and empty lines change.

use crate::diag::Span;
use crate::lexer::{self, Tok, Token};
use crate::parser::angles;

#[derive(Default)]
struct Line {
    indent: usize,
    code: String,
    comment: String,
    /// Where the comment after the code was.
    column: usize,
    /// An empty line comes before.
    blank: bool,
    /// Its first word goes with what is above: `end`, `else`, `when`…
    closes: bool,
    opens: bool,
    /// It starts, or it ends, a function, a method or a struct.
    first: bool,
    last: bool,
}

#[derive(Clone, Copy, PartialEq)]
enum Kind {
    /// A function or a struct, up to its `end`.
    Def,
    /// Anything else up to an `end`.
    Body,
    Bracket,
    /// The variables of `fn(x)`.
    Vars,
    /// The `{` of a block.
    Brace,
}

struct Layout<'a> {
    src: &'a str,
    lines: Vec<Line>,
    /// What is open around the current token, and the line that opened it.
    open: Vec<(Kind, usize)>,
    /// The open `<` of `Hash<K, V>`, or of `def f<T>`.
    angles: usize,
    /// Between the bars of `do |x|`.
    bars: bool,
    /// Just after the variables of `fn(x)`.
    vars: bool,
    /// Just after the name of a function.
    named: bool,
    /// The token before, unless it was a line break.
    before: Option<Tok>,
    /// Nothing goes between it and the next one.
    glued: bool,
}

/// The program with its spaces in order. `None` would be a bug: the result does
/// not say the same thing.
pub fn format(src: &str, tokens: &[Token]) -> Option<String> {
    let mut l = Layout {
        src,
        lines: Vec::new(),
        open: Vec::new(),
        angles: 0,
        bars: false,
        vars: false,
        named: false,
        before: None,
        glued: true,
    };
    let (mut end, mut starts) = (0, true);
    for (i, t) in tokens.iter().enumerate() {
        match t.tok {
            Tok::Newline => {
                starts = true;
                l.before = None;
                continue;
            }
            Tok::Eof => {
                l.gap(end, src.len(), true);
                break;
            }
            _ => {}
        }
        l.gap(end, t.span.start, false);
        starts = l.token(&tokens[i..], starts);
        end = t.span.end;
    }
    let out = l.finish();
    let again = lexer::lex(&out, 0..out.len()).ok()?;
    (words(src, tokens) == words(&out, &again) && comments(src, tokens) == comments(&out, &again)).then_some(out)
}

fn words<'a>(src: &'a str, tokens: &[Token]) -> Vec<&'a str> {
    let text = |t: &Token| if t.tok == Tok::Newline { "\n" } else { &src[t.span.start..t.span.end] };
    // `Hash<Int, Int[] >` in another type: the two `>` are one word once close.
    let one = |s: &'a str| if s == ">>" { [">", ">"].to_vec() } else { [s].to_vec() };
    tokens.iter().map(text).flat_map(one).collect()
}
fn comments<'a>(src: &'a str, tokens: &[Token]) -> Vec<&'a str> {
    let mut end = 0;
    let mut all = Vec::new();
    for t in tokens.iter().filter(|t| t.tok != Tok::Newline) {
        all.extend(src[end..t.span.start].lines().filter_map(comment));
        end = t.span.end;
    }
    all
}
fn comment(line: &str) -> Option<&str> {
    line.find('#').map(|i| line[i..].trim_end())
}

impl Layout<'_> {
    /// What is between two tokens: the end of a line, comments, empty lines.
    fn gap(&mut self, from: usize, to: usize, last: bool) {
        let text = &self.src[from..to];
        let breaks = text.matches('\n').count();
        let mut blank = false;
        for (i, part) in text.split('\n').enumerate() {
            if i == 0 && from > 0 {
                if let (Some(c), Some(line)) = (comment(part), self.lines.last_mut()) {
                    let start = self.src[..from].rfind('\n').map_or(0, |i| i + 1);
                    let hash = from + part.find('#').unwrap_or(0);
                    line.column = self.src[start..hash].chars().count();
                    line.comment = c.to_string();
                }
            } else if let Some(c) = comment(part) {
                let indent = self.inside();
                self.lines.push(Line { indent, comment: c.to_string(), blank, ..Line::default() });
                blank = false;
            } else if i < breaks {
                blank = true;
            }
        }
        if (breaks > 0 || from == 0) && !last {
            self.lines.push(Line { blank, ..Line::default() });
            self.glued = true;
        }
    }

    /// The indentation of what is in the current block or bracket.
    fn inside(&self) -> usize {
        self.open.last().map_or(0, |&(_, l)| self.lines[l].indent + 1)
    }

    /// Adds a token to the line. `starts` says that it begins a statement, and
    /// the answer says so for the next one.
    fn token(&mut self, tokens: &[Token], starts: bool) -> bool {
        let Token { tok, span: Span { start, end } } = &tokens[0];
        let next = &tokens[1].tok;
        // A field can have the name of a keyword, `end: 5`, and a method too.
        let word = match tok {
            Tok::Kw(k) if *next != Tok::Op(":") && self.before != Some(Tok::Kw("def")) => *k,
            Tok::Ident(n) if n == "begin" && *next == Tok::Newline => "begin",
            _ => "",
        };
        let op = if let Tok::Op(o) = tok { *o } else { "" };
        let fresh = self.lines.last().is_none_or(|l| l.code.is_empty());
        if fresh {
            let closing = |t: &&Token| matches!(t.tok, Tok::Op(")" | "]" | "}"));
            let ends = matches!(word, "end" | "else" | "elsif" | "when" | "catch" | "finally");
            let closed = if ends { 1 } else { tokens.iter().take_while(closing).count() };
            let brace = op == "}" && matches!(self.open.last(), Some((Kind::Brace, _)));
            let indent = match self.open.len().checked_sub(closed).and_then(|i| self.open.get(i)) {
                // What closes goes under the line that opened it.
                Some(&(_, opened)) => self.lines[opened].indent,
                None => self.inside() + (op == ".") as usize,
            };
            if let Some(l) = self.lines.last_mut() {
                (l.indent, l.closes) = (indent, ends || brace);
            }
        }
        // The same rule as in the lexer.
        let block = op == "{" && (matches!(next, Tok::Op("|" | "||")) || self.before == Some(Tok::Op(")")));
        let in_block = matches!(self.open.last(), Some((Kind::Brace, _)));

        let value = match &self.before {
            Some(Tok::Ident(_) | Tok::Int(_) | Tok::Float(_) | Tok::Str(_) | Tok::Kw("true" | "false" | "nil")) => true,
            Some(Tok::Op(o)) => matches!(*o, ")" | "]" | "}" | "?") && !self.vars,
            _ => false,
        };
        let called = matches!(self.before, Some(Tok::Ident(_)));
        let named = matches!(&self.before, Some(Tok::Ident(n)) if n.starts_with(|c: char| c.is_ascii_uppercase()));
        let ends = |t: &Tok| {
            matches!(t, Tok::Newline | Tok::Eof | Tok::Op("," | ")" | "=" | "[" | "?" | "." | ">" | ">>" | "->"))
        };
        let angle = op == "<" && (self.named || self.angles > 0 || named && angles(tokens, ends));
        let shut = self.angles > 0 && matches!(op, ">" | ">>");
        let tight = match op {
            "}" => !in_block,
            "," | ")" | "]" | "." | ".." | "..." | ":" | "?" => true,
            "(" => called,
            "[" => value,
            "|" => self.bars,
            _ => angle || shut,
        };
        let text = &self.src[*start..*end];
        let here = self.lines.len() - 1;
        let line = &mut self.lines[here];
        if !fresh && !tight && !self.glued {
            line.code.push(' ');
        }
        line.code.push_str(text);

        let bars = self.bars;
        self.bars = match (op, &self.before) {
            ("|", Some(Tok::Kw("do"))) => true,
            ("|", Some(Tok::Op("{"))) => in_block,
            _ => bars && op != "|",
        };
        self.glued = match op {
            "{" => !block,
            "(" | "[" | "." | ".." | "..." | "!" => true,
            "-" => !value,
            "|" => self.bars,
            _ => angle,
        };
        self.vars = op == ")" && matches!(self.open.last(), Some((Kind::Vars, _)));
        match op {
            "(" if self.before == Some(Tok::Ident("fn".into())) => self.open.push((Kind::Vars, here)),
            "{" if block => self.open.push((Kind::Brace, here)),
            "(" | "[" | "{" => self.open.push((Kind::Bracket, here)),
            ")" | "]" | "}" => {
                self.open.pop();
            }
            _ => {}
        }
        // The lines of a block between braces start here.
        let body =
            op == "|" && bars && !self.bars || op == "||" && in_block || block && !matches!(next, Tok::Op("|" | "||"));
        self.angles += angle as usize;
        if shut {
            self.angles = self.angles.saturating_sub(op.len());
            // `Hash<Int, Int>[]` is one type, and `def f<T>(` starts a list.
            self.glued = matches!(next, Tok::Op("[" | "("));
        }

        let outer = matches!(self.open.last(), None | Some((Kind::Def, _)));
        let line = &mut self.lines[here];
        line.opens |= body && *next == Tok::Newline;
        match word {
            "def" | "struct" | "enum" if starts => {
                line.first = outer;
                line.opens = true;
                self.open.push((Kind::Def, here));
            }
            _ if lexer::opens(word, self.before.as_ref()) => {
                line.opens = true;
                self.open.push((Kind::Body, here));
            }
            "else" | "elsif" | "when" | "catch" | "finally" => line.opens = true,
            "end" => {
                let def = matches!(self.open.pop(), Some((Kind::Def, _)));
                line.last = def && matches!(self.open.last(), None | Some((Kind::Def, _)));
            }
            _ => {}
        }
        self.named = self.before == Some(Tok::Kw("def"));
        self.before =
            Some(if word.is_empty() && matches!(tok, Tok::Kw(_)) { Tok::Ident(text.into()) } else { tok.clone() });
        starts
            && (word == "export"
                || text == "pure" && matches!(*next, Tok::Kw("def" | "export"))
                || matches!(text, "parallel" | "gpu") && *next == Tok::Kw("for"))
            || body
    }

    fn finish(mut self) -> String {
        for i in 0..self.lines.len() {
            // A function stands apart, with the comments above it.
            if self.lines[i].first {
                let on_its_own = |l: &Line| l.code.is_empty();
                let mut top = i;
                while top > 0 && !self.lines[top].blank && on_its_own(&self.lines[top - 1]) {
                    top -= 1;
                }
                self.lines[top].blank = true;
            }
            let after = i > 0 && self.lines[i - 1].last;
            let inside = i == 0 || self.lines[i - 1].opens || self.lines[i].closes;
            let line = &mut self.lines[i];
            line.blank = (line.blank || after) && !inside;
        }
        self.lines.iter_mut().take(1).for_each(|l| l.blank = false);
        // Comments that were in a column stay in one.
        let mut widths = vec![0; self.lines.len()];
        let mut i = 0;
        while i < self.lines.len() {
            let beside = |l: &Line| !l.code.is_empty() && !l.comment.is_empty();
            let n = self.lines[i..]
                .iter()
                .enumerate()
                .take_while(|(k, l)| beside(l) && l.column == self.lines[i].column && (*k == 0 || !l.blank))
                .count();
            let width = |l: &Line| 2 * l.indent + l.code.lines().last().unwrap_or("").chars().count();
            let widest = self.lines[i..i + n].iter().map(width).max().unwrap_or(0);
            for (space, line) in widths[i..].iter_mut().zip(&self.lines[i..i + n]) {
                *space = widest - width(line) + 2;
            }
            i += n.max(1);
        }
        let mut out = String::new();
        for (l, space) in self.lines.iter().zip(widths) {
            if l.blank {
                out.push('\n');
            }
            out.push_str(&"  ".repeat(l.indent));
            out.push_str(&l.code);
            if !l.code.is_empty() && !l.comment.is_empty() {
                out.push_str(&" ".repeat(space));
            }
            out.push_str(&l.comment);
            out.push('\n');
        }
        out
    }
}
