//! The files of a program: the one that is compiled, and what it imports. Their
//! texts are kept one after the other in one string, so an offset or a line
//! number stands for a place in one of them.

use std::collections::HashMap;
use std::path::{Component, Path, PathBuf};

use crate::ast::{FnDecl, Program};
use crate::diag::{Diag, Span};
use crate::{lexer, parser, tests};

pub struct File {
    /// As messages show it.
    pub path: String,
    /// What sets this file apart, however an `import` spells it.
    pub real: PathBuf,
    /// Where its text starts, and how many lines come before.
    pub start: usize,
    pub line: usize,
    pub imports: Vec<usize>,
    /// It is `prelude.zs`, which comes with the compiler.
    pub own: bool,
}

const PRELUDE: &str = include_str!("prelude.zs");

#[derive(Default)]
pub struct Sources {
    /// Every text, with a line break after each.
    pub text: String,
    /// The first one is the file that is compiled.
    pub files: Vec<File>,
    lines: Vec<usize>,
}

/// Texts that replace those on the disk, by real path.
pub type Edited = HashMap<PathBuf, String>;

/// The program that starts at `root`, or what stops it from being read. The
/// result is an error when `root` itself cannot be opened.
pub fn load(root: &str, edited: &Edited) -> Result<(Sources, Result<Program, Vec<Diag>>), String> {
    let mut s = Sources::default();
    s.open(root.to_string(), Path::new(root), edited).map_err(|e| format!("cannot read {root}: {e}"))?;
    let (mut parsed, mut diags) = (Vec::new(), Vec::new());
    while parsed.len() < s.files.len() {
        let mut prog = lexer::lex(&s.text, s.range(parsed.len())).and_then(parser::parse).unwrap_or_else(|d| {
            diags.push(d);
            Program::default()
        });
        tests::take(&mut prog, &mut diags);
        let here = parsed.len();
        for (name, span) in &prog.imports {
            let folder = |p: &Path| p.parent().map_or_else(PathBuf::new, Path::to_path_buf);
            let shown = tidy(&folder(Path::new(&s.files[here].path)).join(name));
            match s.open(shown, &folder(&s.files[here].real).join(name), edited) {
                Ok(i) => s.files[here].imports.push(i),
                Err(e) => diags.push(
                    Diag::new("E0104", *span, format!("cannot read `{name}`: {e}"))
                        .help("the path starts from the folder of the file that imports it"),
                ),
            }
        }
        if let (true, Some(first)) = (here > 0, prog.main.first()) {
            diags.push(
                Diag::new("E0105", first.span, "an imported file only declares, and this would have to run")
                    .help("move it to a function, or to the file that you run"),
            );
        }
        if here > 0 {
            // They are run with their own file.
            prog.tests.clear();
        }
        parsed.push(prog);
    }
    if !diags.is_empty() {
        return Ok((s, Err(diags)));
    }
    // What a file imports comes before it: a constant is made of earlier ones.
    let mut all = Program::default();
    let mut parsed: Vec<Option<Program>> = parsed.into_iter().map(Some).collect();
    s.gather(0, &mut parsed, &mut all);
    let file = s.add("zeus".into(), PathBuf::new(), PRELUDE, true);
    let own = lexer::lex(&s.text, s.range(file)).and_then(parser::parse).map_err(|d| d.message)?;
    all.fns.extend(own.fns.into_iter().map(|f| FnDecl { name: format!("({})", f.name), ..f }));
    Ok((s, Ok(all)))
}

/// One file, without what it imports.
pub fn one(path: &str) -> Result<Sources, String> {
    let mut s = Sources::default();
    s.open(path.to_string(), Path::new(path), &Edited::new()).map_err(|e| format!("cannot read {path}: {e}"))?;
    Ok(s)
}

/// A path without its `.` and the `..` that can be undone.
fn tidy(p: &Path) -> String {
    let mut out = PathBuf::new();
    for c in p.components() {
        match c {
            Component::CurDir => {}
            Component::ParentDir if matches!(out.components().next_back(), Some(Component::Normal(_))) => {
                out.pop();
            }
            c => out.push(c),
        }
    }
    out.display().to_string()
}

impl Sources {
    /// The number of a file, which is read the first time only.
    fn open(&mut self, path: String, at: &Path, edited: &Edited) -> std::io::Result<usize> {
        let real = at.canonicalize()?;
        if let Some(i) = self.files.iter().position(|f| f.real == real) {
            return Ok(i);
        }
        let text = match edited.get(&real) {
            Some(t) => t.clone(),
            None => std::fs::read_to_string(&real)?,
        };
        Ok(self.add(path, real, &text, false))
    }

    fn add(&mut self, path: String, real: PathBuf, text: &str, own: bool) -> usize {
        let start = self.text.len();
        self.files.push(File { path, real, start, line: self.lines.len(), imports: Vec::new(), own });
        self.lines.push(start);
        self.lines.extend(text.match_indices('\n').map(|(i, _)| start + i + 1));
        self.text.push_str(text);
        self.text.push('\n');
        self.files.len() - 1
    }

    fn gather(&self, i: usize, parsed: &mut [Option<Program>], all: &mut Program) {
        let Some(prog) = parsed[i].take() else { return };
        for &j in &self.files[i].imports {
            self.gather(j, parsed, all);
        }
        all.fns.extend(prog.fns);
        all.structs.extend(prog.structs);
        all.consts.extend(prog.consts);
        all.main.extend(prog.main);
        all.tests.extend(prog.tests);
    }

    /// Where the text of a file is, without the line break added after it.
    pub fn range(&self, file: usize) -> std::ops::Range<usize> {
        let next = self.files.get(file + 1).map_or(self.text.len(), |f| f.start);
        self.files[file].start..next - 1
    }
    /// The file an offset belongs to.
    pub fn file(&self, offset: usize) -> usize {
        self.files.partition_point(|f| f.start <= offset).saturating_sub(1)
    }
    /// The line, counted from the first one of the first file, and the column
    /// in characters. Both start at 1.
    pub fn place(&self, offset: usize) -> (usize, usize) {
        let offset = offset.min(self.text.len());
        let line = self.lines.partition_point(|s| *s <= offset);
        (line, self.text[self.lines[line - 1]..offset].chars().count() + 1)
    }
    /// The file, the line in it, and the column.
    pub fn at(&self, offset: usize) -> (&File, usize, usize) {
        let (line, col) = self.place(offset);
        let file = &self.files[self.file(offset)];
        (file, line - file.line, col)
    }
    /// The text of a line, from its number in all the files.
    pub fn line(&self, n: usize) -> &str {
        self.text[self.lines[n - 1]..].lines().next().unwrap_or("")
    }
    pub fn slice(&self, s: Span) -> &str {
        &self.text[s.start..s.end]
    }

    /// How the file `from` would import the file `to`.
    pub fn route(&self, from: usize, to: usize) -> String {
        let folder = self.files[from].real.parent().unwrap_or(Path::new(""));
        let to = &self.files[to].real;
        let up = folder.ancestors().take_while(|a| !to.starts_with(a)).count();
        let shared = folder.ancestors().nth(up).unwrap_or(Path::new(""));
        let rest = to.strip_prefix(shared).unwrap_or(to).display();
        if up == 0 { format!("./{rest}") } else { format!("{}{rest}", "../".repeat(up)) }
    }
}
