//! Diagnostics: one structure, rendered for people or as JSON for tools.

use crate::json::json_str;
use crate::source::Sources;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Span {
    pub start: usize,
    pub end: usize,
}

impl Span {
    pub fn new(start: usize, end: usize) -> Self {
        Span { start, end }
    }
    pub fn to(self, other: Span) -> Span {
        Span::new(self.start, other.end.max(self.start))
    }
}

/// An edit that answers a diagnostic. `safe` means the program keeps its
/// meaning, so `zeus fix` may apply it without asking; otherwise it is a guess
/// for the reader (or the agent) to judge.
#[derive(Debug, Clone)]
pub struct Fix {
    pub span: Span,
    pub replacement: String,
    pub safe: bool,
}

#[derive(Debug, Clone)]
pub struct Diag {
    pub code: &'static str,
    pub message: String,
    pub span: Span,
    pub help: Option<String>,
    pub fix: Option<Box<Fix>>,
}

impl Diag {
    pub fn new(code: &'static str, span: Span, message: impl Into<String>) -> Self {
        Diag { code, message: message.into(), span, help: None, fix: None }
    }
    pub fn help(mut self, help: impl Into<String>) -> Self {
        self.help = Some(help.into());
        self
    }
    pub fn fix(mut self, span: Span, replacement: impl Into<String>, safe: bool) -> Self {
        self.fix = Some(Box::new(Fix { span, replacement: replacement.into(), safe }));
        self
    }
}

/// What is shown of a line that is too long to be read, around the column `col`,
/// and where this column is then.
fn part_of(line: &str, col: usize) -> (std::borrow::Cow<'_, str>, usize) {
    const WIDTH: usize = 160;
    if line.len() <= WIDTH || line.chars().count() <= WIDTH {
        return (line.into(), col);
    }
    let from = col.saturating_sub(WIDTH / 2);
    let part: String = line.chars().skip(from).take(WIDTH).collect();
    let (before, after) = (from > 0, line.chars().nth(from + WIDTH).is_some());
    let (left, right) = (if before { "…" } else { "" }, if after { "…" } else { "" });
    (format!("{left}{part}{right}").into(), col - from + before as usize)
}

/// All the errors of a program, or the first ones when nobody would read them.
pub fn render_all(src: &Sources, diags: &[Diag]) -> String {
    const SHOWN: usize = 100;
    let mut out: Vec<String> = diags.iter().take(SHOWN).map(|d| render(src, d)).collect();
    if diags.len() > SHOWN {
        out.push(format!("… and {} more\n", diags.len() - SHOWN));
    }
    out.join("\n")
}

fn render(src: &Sources, d: &Diag) -> String {
    let (file, line, col) = src.at(d.span.start);
    let (text, at) = part_of(src.line(file.line + line), col);
    let gutter = line.to_string();
    let pad = " ".repeat(gutter.len());
    let room = text.chars().count().saturating_sub(at - 1).max(1);
    let end = d.span.end.min(src.text.len()).max(d.span.start);
    let width = src.text[d.span.start.min(end)..end].chars().count().clamp(1, room);
    let mut out = format!(
        "error[{}]: {}\n{pad}--> {}:{line}:{col}\n{pad} |\n{gutter} | {text}\n{pad} | {}{}\n",
        d.code,
        d.message,
        file.path,
        " ".repeat(at - 1),
        "^".repeat(width),
    );
    if let Some(h) = &d.help {
        out.push_str(&format!("{pad} = help: {h}\n"));
    }
    if let Some(f) = &d.fix {
        let how = if f.safe { "`zeus fix` can apply this" } else { "suggestion" };
        out.push_str(&format!("{pad} = {how}: `{}`\n", f.replacement));
    }
    out
}

fn json_span(src: &Sources, s: Span) -> String {
    let (file, line, col) = src.at(s.start);
    let (start, end) = (s.start - file.start, s.end - file.start);
    format!("{{\"start\":{start},\"end\":{end},\"line\":{line},\"column\":{col}}}")
}

pub fn to_json(src: &Sources, diags: &[Diag]) -> String {
    let items: Vec<String> = diags
        .iter()
        .map(|d| {
            let mut o = format!(
                "{{\"code\":{},\"message\":{},\"file\":{},\"span\":{}",
                json_str(d.code),
                json_str(&d.message),
                json_str(&src.at(d.span.start).0.path),
                json_span(src, d.span)
            );
            if let Some(h) = &d.help {
                o.push_str(&format!(",\"help\":{}", json_str(h)));
            }
            if let Some(f) = &d.fix {
                o.push_str(&format!(
                    ",\"fix\":{{\"span\":{},\"replacement\":{},\"safe\":{}}}",
                    json_span(src, f.span),
                    json_str(&f.replacement),
                    f.safe
                ));
            }
            o.push('}');
            o
        })
        .collect();
    let file = json_str(&src.files[0].path);
    format!("{{\"file\":{file},\"ok\":{},\"diagnostics\":[{}]}}", diags.is_empty(), items.join(","))
}
