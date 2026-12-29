//! Diagnostics: one structure, rendered for people or as JSON for tools.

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

/// Where each line of a text starts, to find a position without counting again
/// from the top.
pub struct Lines<'a> {
    src: &'a str,
    starts: Vec<usize>,
}

impl<'a> Lines<'a> {
    pub fn new(src: &'a str) -> Self {
        let starts = std::iter::once(0).chain(src.match_indices('\n').map(|(i, _)| i + 1)).collect();
        Lines { src, starts }
    }
    /// 1-based line and column (in characters) of a byte offset.
    pub fn at(&self, offset: usize) -> (usize, usize) {
        let line = self.starts.partition_point(|s| *s <= offset);
        (line, self.src[self.starts[line - 1]..offset].chars().count() + 1)
    }
}

/// 1-based line and column (in characters) of a byte offset.
pub fn line_col(src: &str, offset: usize) -> (usize, usize) {
    let before = &src[..offset.min(src.len())];
    let line_start = before.rfind('\n').map_or(0, |i| i + 1);
    (before.matches('\n').count() + 1, before[line_start..].chars().count() + 1)
}

pub fn render(path: &str, src: &str, d: &Diag) -> String {
    let (line, col) = line_col(src, d.span.start);
    let text = src.lines().nth(line - 1).unwrap_or("");
    let gutter = line.to_string();
    let pad = " ".repeat(gutter.len());
    let room = text.chars().count().saturating_sub(col - 1).max(1);
    let end = d.span.end.min(src.len()).max(d.span.start);
    let width = src[d.span.start.min(end)..end].chars().count().clamp(1, room);
    let mut out = format!(
        "error[{}]: {}\n{pad}--> {path}:{line}:{col}\n{pad} |\n{gutter} | {text}\n{pad} | {}{}\n",
        d.code,
        d.message,
        " ".repeat(col - 1),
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

pub fn json_str(s: &str) -> String {
    let mut out = String::from("\"");
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

fn json_span(src: &str, s: Span) -> String {
    let (line, col) = line_col(src, s.start);
    format!("{{\"start\":{},\"end\":{},\"line\":{line},\"column\":{col}}}", s.start, s.end)
}

pub fn to_json(path: &str, src: &str, diags: &[Diag]) -> String {
    let items: Vec<String> = diags
        .iter()
        .map(|d| {
            let mut o = format!(
                "{{\"code\":{},\"message\":{},\"span\":{}",
                json_str(d.code),
                json_str(&d.message),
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
    format!("{{\"file\":{},\"ok\":{},\"diagnostics\":[{}]}}", json_str(path), diags.is_empty(), items.join(","))
}
