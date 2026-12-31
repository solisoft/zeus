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

/// The colors of a terminal, by their number: it is the theme of the reader that
/// says which red it is.
const RED: &str = "1;31";
const BLUE: &str = "34";
const GREEN: &str = "32";
const STRONG: &str = "1";

/// A text in a color, or as it is when nobody would see the color.
fn paint(color: &str, text: &str, colors: bool) -> String {
    if colors { format!("\x1b[{color}m{text}\x1b[0m") } else { text.to_string() }
}

/// Whether what goes to `out` is read in colors: by a person, who did not ask
/// for none (<https://no-color.org>).
pub fn in_colors(out: &impl std::io::IsTerminal) -> bool {
    let set = |name: &str| std::env::var_os(name).filter(|v| !v.is_empty());
    let plain = set("NO_COLOR").is_some() || set("TERM").is_some_and(|t| t == "dumb");
    // The old console of Windows shows the codes, and sets neither of these.
    let knows = cfg!(not(windows)) || set("WT_SESSION").is_some() || set("TERM").is_some();
    out.is_terminal() && knows && !plain
}

/// All the errors of a program, or the first ones when nobody would read them.
pub fn render_all(src: &Sources, diags: &[Diag], colors: bool) -> String {
    const SHOWN: usize = 100;
    let mut out: Vec<String> = diags.iter().take(SHOWN).map(|d| render(src, d, colors)).collect();
    if diags.len() > SHOWN {
        out.push(format!("… and {} more\n", diags.len() - SHOWN));
    }
    out.join("\n")
}

fn render(src: &Sources, d: &Diag, colors: bool) -> String {
    let (file, line, col) = src.at(d.span.start);
    let (text, at) = part_of(src.line(file.line + line), col);
    let gutter = line.to_string();
    let pad = " ".repeat(gutter.len());
    let room = text.chars().count().saturating_sub(at - 1).max(1);
    let end = d.span.end.min(src.text.len()).max(d.span.start);
    let width = src.text[d.span.start.min(end)..end].chars().count().clamp(1, room);
    let ink = |color, text: &str| paint(color, text, colors);
    let bar = ink(BLUE, "|");
    let mut out = format!(
        "{}{}\n{pad}{} {}:{line}:{col}\n{pad} {bar}\n{} {bar} {text}\n{pad} {bar} {}{}\n",
        ink(RED, &format!("error[{}]", d.code)),
        ink(STRONG, &format!(": {}", d.message)),
        ink(BLUE, "-->"),
        file.path,
        ink(BLUE, &gutter),
        " ".repeat(at - 1),
        ink(RED, &"^".repeat(width)),
    );
    if let Some(h) = &d.help {
        out.push_str(&format!("{pad} {} {}: {h}\n", ink(BLUE, "="), ink(STRONG, "help")));
    }
    if let Some(f) = &d.fix {
        let how = if f.safe { "`zeus fix` can apply this" } else { "suggestion" };
        let new = ink(GREEN, &format!("`{}`", f.replacement));
        out.push_str(&format!("{pad} {} {how}: {new}\n", ink(BLUE, "=")));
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

#[cfg(test)]
mod tests {
    use super::*;

    /// Without its colors, an error is the text that goes to a file.
    #[test]
    fn colors_change_nothing_else() {
        let file = std::env::temp_dir().join(format!("zeus-colors-{}.zs", std::process::id()));
        std::fs::write(&file, "x = 1\n").unwrap();
        let (src, ..) = crate::source::load(file.to_str().unwrap(), &Default::default()).unwrap();
        std::fs::remove_file(&file).unwrap();
        let at = Span::new(4, 5);
        let d = [Diag::new("E0000", at, "no").help("so").fix(at, "2", true)];

        let plain = render_all(&src, &d, false);
        assert!(!plain.contains('\x1b'), "{plain}");
        let colored = render_all(&src, &d, true);
        assert!(
            colored.contains("\x1b[1;31merror[E0000]\x1b[0m") && colored.contains("\x1b[32m`2`\x1b[0m"),
            "{colored}"
        );
        let mut bare = String::new();
        for (i, part) in colored.split('\x1b').enumerate() {
            bare.push_str(if i == 0 { part } else { part.split_once('m').unwrap().1 });
        }
        assert_eq!(bare, plain);
    }
}
