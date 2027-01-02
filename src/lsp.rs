//! `zeus lsp`: the language server protocol, on the standard input and output.
//! `editor.rs` has the answers.

use std::collections::{BTreeMap, BTreeSet, HashSet};
use std::io::{BufRead, Write};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::sync::mpsc;
use std::time::Duration;

use crate::diag::{Diag, Span};
use crate::editor::{self, Color, Entry, Look, Spot};
use crate::json::Json;
use crate::source::{self, Edited};
use crate::tests;
use crate::uses::{Item, Kind};

/// The names of the colors, in the order of their numbers.
const COLORS: [&str; 14] = [
    "comment",
    "string",
    "number",
    "keyword",
    "variable",
    "parameter",
    "function",
    "method",
    "struct",
    "enum",
    "property",
    "enumMember",
    "typeParameter",
    "type",
];

/// A file that is open in the editor.
struct Doc {
    /// Its key in `edited`, which has its text.
    path: PathBuf,
    look: Option<Rc<Look>>,
}

#[derive(Default)]
struct Server {
    docs: BTreeMap<String, Doc>,
    edited: Edited,
    folders: Vec<PathBuf>,
    /// The files whose errors the editor shows.
    said: HashSet<String>,
    /// Something changed since they were computed.
    stale: bool,
    /// The editor can watch files for the server.
    watches: bool,
    stopped: bool,
}

pub fn serve() {
    let (send, messages) = mpsc::channel();
    std::thread::spawn(move || {
        let mut input = std::io::stdin().lock();
        while let Some(m) = read(&mut input) {
            if send.send(m).is_err() {
                return;
            }
        }
        // The editor is gone, without a word if it crashed. What it asked last
        // may take some time, and nothing after that.
        drop(send);
        std::thread::sleep(Duration::from_secs(10));
        std::process::exit(1);
    });
    let mut server = Server::default();
    loop {
        // All that was typed comes first, and then what is wrong with it.
        let m = match messages.try_recv() {
            Ok(m) => m,
            Err(mpsc::TryRecvError::Disconnected) => return,
            Err(mpsc::TryRecvError::Empty) => {
                server.errors().into_iter().for_each(write);
                let Ok(m) = messages.recv() else { return };
                m
            }
        };
        if m.get("method").text() == Some("exit") {
            std::process::exit(!server.stopped as i32);
        }
        server.receive(&m).into_iter().for_each(write);
    }
}

/// What the server writes when it reads these messages one by one.
#[cfg(all(test, unix))]
pub fn said(messages: &[Json]) -> Vec<Json> {
    let mut server = Server::default();
    let mut all = Vec::new();
    for m in messages {
        all.extend(server.receive(m));
        all.extend(server.errors());
    }
    all
}

fn read(input: &mut impl BufRead) -> Option<Json> {
    loop {
        let mut length = 0;
        loop {
            let mut line = String::new();
            if input.read_line(&mut line).ok()? == 0 {
                return None;
            }
            let line = line.trim();
            if line.is_empty() {
                break;
            }
            if let Some((name, n)) = line.split_once(':')
                && name.eq_ignore_ascii_case("content-length")
            {
                length = n.trim().parse().ok()?;
            }
        }
        let mut body = vec![0; length];
        input.read_exact(&mut body).ok()?;
        // What cannot be read has no number to answer to.
        if let Some(m) = std::str::from_utf8(&body).ok().and_then(Json::parse) {
            return Some(m);
        }
    }
}

fn write(m: Json) {
    let body = m.to_string();
    let mut out = std::io::stdout().lock();
    let _ = write!(out, "Content-Length: {}\r\n\r\n{body}", body.len());
    let _ = out.flush();
}

fn notice(method: &str, params: Json) -> Json {
    [("jsonrpc", "2.0".into()), ("method", method.into()), ("params", params)].into()
}

/// An answer, or a number and a text that say why there is none.
type Answer = Result<Json, (i32, String)>;

impl Server {
    /// Gives what there is to write for it.
    fn receive(&mut self, m: &Json) -> Option<Json> {
        let (id, method, params) = (m.get("id"), m.get("method").text()?, m.get("params"));
        if *id == Json::Null {
            return self.hear(method, params);
        }
        // An error of the compiler must not end the server.
        let done = catch_unwind(AssertUnwindSafe(|| self.answer(method, params)));
        let answer = done.unwrap_or_else(|_| Err((-32603, format!("`{method}` failed. This is a bug in Zeus."))));
        let (name, value) = match answer {
            Ok(v) => ("result", v),
            Err((code, text)) => ("error", [("code", Json::Number(code.into())), ("message", text.into())].into()),
        };
        Some([("jsonrpc", "2.0".into()), ("id", id.clone()), (name, value)].into())
    }

    // ---- what the editor says -----------------------------------------------

    fn hear(&mut self, method: &str, p: &Json) -> Option<Json> {
        let uri = p.get("textDocument.uri").text().unwrap_or("");
        match method {
            "initialized" if self.watches => {
                let every = [("globPattern", "**/*.zs".into())].into();
                let options = [("watchers", vec![every].into())].into();
                let one = [
                    ("id", "files".into()),
                    ("method", "workspace/didChangeWatchedFiles".into()),
                    ("registerOptions", options),
                ];
                return Some(
                    [
                        ("jsonrpc", "2.0".into()),
                        ("id", "watch".into()),
                        ("method", "client/registerCapability".into()),
                        ("params", [("registrations", vec![one.into()].into())].into()),
                    ]
                    .into(),
                );
            }
            "textDocument/didOpen" => {
                let text = p.get("textDocument.text").text().unwrap_or("").to_string();
                let path = self.key(uri);
                self.edited.insert(path.clone(), text);
                self.docs.insert(uri.to_string(), Doc { path, look: None });
                self.changed();
            }
            "textDocument/didChange" => {
                // The server asks for whole texts.
                let text = p.get("contentChanges").list().last().and_then(|c| c.get("text").text());
                if let (Some(d), Some(text)) = (self.docs.get(uri), text) {
                    self.edited.insert(d.path.clone(), text.to_string());
                    self.changed();
                }
            }
            "textDocument/didClose" => {
                if let Some(d) = self.docs.remove(uri) {
                    self.edited.remove(&d.path);
                    self.changed();
                }
            }
            "textDocument/didSave" | "workspace/didChangeWatchedFiles" => self.changed(),
            _ => {}
        }
        None
    }

    fn changed(&mut self) {
        self.stale = true;
        self.docs.values_mut().for_each(|d| d.look = None);
    }

    /// The path of a file that the editor names, as `source::load` finds it.
    fn key(&self, uri: &str) -> PathBuf {
        let Some(path) = path_of(uri) else { return PathBuf::from(uri) };
        let mut edited = Edited::new();
        if let (Some(folder), Some(name)) = (path.parent().and_then(|p| p.canonicalize().ok()), path.file_name()) {
            edited.insert(folder.join(name), String::new());
        }
        source::real(&path, &edited).unwrap_or(path)
    }

    fn look(&mut self, uri: &str) -> Option<Rc<Look>> {
        let d = self.docs.get_mut(uri)?;
        if d.look.is_none() {
            let root = d.path.to_str()?;
            d.look = catch_unwind(AssertUnwindSafe(|| editor::look(root, &self.edited))).ok()?.ok().map(Rc::new);
        }
        d.look.clone()
    }

    /// The messages that show the errors of the open files, and of what they import,
    /// if something changed.
    fn errors(&mut self) -> Vec<Json> {
        if !std::mem::take(&mut self.stale) {
            return Vec::new();
        }
        let mut all: BTreeMap<String, Vec<Json>> = BTreeMap::new();
        for uri in self.docs.keys().cloned().collect::<Vec<_>>() {
            all.entry(uri.clone()).or_default();
            let Some(look) = self.look(&uri) else { continue };
            let mut found = Vec::new();
            for d in &look.diags {
                let spot = look.spot(d.span);
                found.push((spot.file.clone(), error(d, &spot)));
            }
            for (file, d) in found {
                let open = self.docs.iter().find(|(_, d)| d.path == file).map(|(uri, _)| uri.clone());
                // Two files can import the one that has the error.
                let list = all.entry(open.unwrap_or_else(|| uri_of(&file))).or_default();
                if !list.contains(&d) {
                    list.push(d);
                }
            }
        }
        for uri in std::mem::take(&mut self.said) {
            all.entry(uri).or_default();
        }
        let mut out = Vec::new();
        for (uri, list) in all {
            if !list.is_empty() {
                self.said.insert(uri.clone());
            }
            let params = [("uri", uri.into()), ("diagnostics", list.into())].into();
            out.push(notice("textDocument/publishDiagnostics", params));
        }
        out
    }

    // ---- what the editor asks -----------------------------------------------

    fn answer(&mut self, method: &str, p: &Json) -> Answer {
        let uri = p.get("textDocument.uri").text().unwrap_or("").to_string();
        match method {
            "initialize" => return Ok(self.start(p)),
            "shutdown" => {
                self.stopped = true;
                return Ok(Json::Null);
            }
            _ => {}
        }
        let Some(look) = self.look(&uri) else {
            let known = method.starts_with("textDocument/");
            return if known { Ok(Json::Null) } else { Err((-32601, format!("there is no `{method}`"))) };
        };
        let place = |p: &Json| {
            let (line, column) = (p.get("line").number(), p.get("character").number());
            look.src.offset(0, line.unwrap_or(0), column.unwrap_or(0))
        };
        let at = place(p.get("position"));
        let or_null = |v: Option<Json>| Ok(v.unwrap_or(Json::Null));
        match method {
            "textDocument/hover" => or_null(look.hover(at).map(|(s, text)| {
                let contents = [("kind", "markdown".into()), ("value", text.into())].into();
                [("contents", contents), ("range", range(&look.spot(s)))].into()
            })),
            "textDocument/definition" => or_null(look.definition(at).map(|s| self.location(&s))),
            "textDocument/documentSymbol" => {
                Ok(look.entries().iter().map(|e| symbol(&look, e)).collect::<Vec<_>>().into())
            }
            "textDocument/semanticTokens/full" => Ok([("data", colors(&look).into())].into()),
            "textDocument/formatting" => {
                let text = &look.src.text[look.src.range(0)];
                or_null(editor::layout(text).map(|change| {
                    let edit = change.map(|(first, last, new)| {
                        let line = |n: usize| [("line", n.into()), ("character", 0.into())].into();
                        [("range", [("start", line(first)), ("end", line(last))].into()), ("newText", new.into())]
                            .into()
                    });
                    edit.into_iter().collect::<Vec<Json>>().into()
                }))
            }
            "textDocument/codeAction" => {
                let (from, to) = (place(p.get("range.start")), place(p.get("range.end")));
                Ok(self.corrections(&look, from, to))
            }
            "textDocument/documentHighlight" => {
                let Some(to) = look.uses.at(at).map(|u| u.to).filter(|t| t.end > 0) else { return Ok(Json::Null) };
                let here = look.uses.of(to).map(|u| u.at).filter(|s| look.src.file(s.start) == 0);
                Ok(here.map(|s| [("range", range(&look.spot(s)))].into()).collect::<Vec<Json>>().into())
            }
            "textDocument/prepareRename" => {
                let u = look.uses.at(at).filter(|u| u.to.end > 0);
                or_null(u.map(|u| range(&look.spot(u.at))))
            }
            "textDocument/references" | "textDocument/rename" => {
                let Some((decl, name, _)) = look.named(at) else { return Ok(Json::Null) };
                let (name, roots) = (name.to_string(), self.every_file());
                if method == "textDocument/references" {
                    let all = editor::everywhere(&decl, &name, &roots, &self.edited);
                    let with = *p.get("context.includeDeclaration") != Json::Bool(false);
                    let found = editor::spots(&all, &decl).into_iter().filter(|s| with || *s != decl);
                    return Ok(found.map(|s| self.location(&s)).collect::<Vec<_>>().into());
                }
                let new = p.get("newName").text().unwrap_or("");
                let done = editor::rename(&decl, (&name, new), &roots, &self.edited);
                let mut changes: Vec<(String, Vec<Json>)> = Vec::new();
                for s in done.map_err(|why| (-32803, why))? {
                    let uri = self.uri(&s.file);
                    if changes.last().is_none_or(|(u, _)| *u != uri) {
                        changes.push((uri, Vec::new()));
                    }
                    let edit = [("range", range(&s)), ("newText", new.into())].into();
                    changes.last_mut().into_iter().for_each(|(_, l)| l.push(Json::clone(&edit)));
                }
                let changes = Json::Map(changes.into_iter().map(|(u, l)| (u, l.into())).collect());
                Ok([("changes", changes)].into())
            }
            "textDocument/completion" => {
                let path = look.src.files[0].real.clone();
                let done = editor::complete(path.to_str().unwrap_or(""), &self.edited, &path, at);
                let Some((start, items)) = done else { return Ok(Json::Null) };
                let from = look.src.position(start);
                let (from, to) = (point(from), point(look.src.position(at)));
                let range: Json = [("start", from), ("end", to)].into();
                let item = |(i, (it, text)): (usize, &(Item, String))| {
                    let edit = [("range", range.clone()), ("newText", it.name.clone().into())].into();
                    let mut all = vec![
                        ("label".to_string(), it.name.clone().into()),
                        ("kind".to_string(), completion(it.kind).into()),
                        // The closest names first, and not in the order of the alphabet.
                        ("sortText".to_string(), format!("{i:05}").into()),
                        ("textEdit".to_string(), edit),
                    ];
                    if it.shows != it.name {
                        all.push(("detail".to_string(), it.shows.clone().into()));
                    }
                    if !text.is_empty() {
                        let text = [("kind", "markdown".into()), ("value", text.clone().into())].into();
                        all.push(("documentation".to_string(), text));
                    }
                    Json::Map(all)
                };
                Ok(items.iter().enumerate().map(item).collect::<Vec<_>>().into())
            }
            "textDocument/signatureHelp" => {
                let path = look.src.files[0].real.clone();
                let s = editor::signature(path.to_str().unwrap_or(""), &self.edited, &path, at);
                or_null(s.map(|s| {
                    let params: Vec<Json> = s.params.into_iter().map(|p| [("label", p.into())].into()).collect();
                    let text = [("kind", "markdown".into()), ("value", s.text.into())].into();
                    let one =
                        [("label", s.label.into()), ("documentation", text), ("parameters", params.into())].into();
                    [
                        ("signatures", vec![one].into()),
                        ("activeSignature", 0.into()),
                        ("activeParameter", s.current.into()),
                    ]
                    .into()
                }))
            }
            _ => Err((-32601, format!("there is no `{method}`"))),
        }
    }

    fn start(&mut self, p: &Json) -> Json {
        let named = p.get("workspaceFolders").list().iter().filter_map(|f| f.get("uri").text());
        let root = p.get("rootUri").text();
        let mut folders: Vec<PathBuf> = named.chain(root).filter_map(path_of).collect();
        folders.dedup();
        self.folders = folders;
        let files = p.get("capabilities.workspace.didChangeWatchedFiles.dynamicRegistration");
        self.watches = *files == Json::Bool(true);
        let marks = |l: &[&str]| Json::List(l.iter().map(|s| (*s).into()).collect());
        let legend = [("tokenTypes", marks(&COLORS)), ("tokenModifiers", marks(&[]))].into();
        let can: Json = [
            ("textDocumentSync", [("openClose", true.into()), ("change", 1.into()), ("save", true.into())].into()),
            ("hoverProvider", true.into()),
            ("definitionProvider", true.into()),
            ("referencesProvider", true.into()),
            ("documentHighlightProvider", true.into()),
            ("documentSymbolProvider", true.into()),
            ("documentFormattingProvider", true.into()),
            ("codeActionProvider", [("codeActionKinds", marks(&["quickfix"]))].into()),
            ("renameProvider", [("prepareProvider", true.into())].into()),
            ("completionProvider", [("triggerCharacters", marks(&[".", "@"]))].into()),
            ("signatureHelpProvider", [("triggerCharacters", marks(&["(", ","]))].into()),
            ("semanticTokensProvider", [("legend", legend), ("full", true.into())].into()),
        ]
        .into();
        let me = [("name", "zeus".into()), ("version", env!("CARGO_PKG_VERSION").into())].into();
        [("capabilities", can), ("serverInfo", me)].into()
    }

    /// The files that may use a name: those of the folders, and the open ones.
    fn every_file(&self) -> BTreeSet<PathBuf> {
        let mut all = Vec::new();
        self.folders.iter().for_each(|f| tests::files_in(f, &mut all));
        let all = all.into_iter().filter_map(|p| p.canonicalize().ok());
        all.chain(self.docs.values().map(|d| d.path.clone())).collect()
    }

    fn uri(&self, file: &Path) -> String {
        let open = self.docs.iter().find(|(_, d)| d.path == file);
        open.map_or_else(|| uri_of(file), |(uri, _)| uri.clone())
    }
    fn location(&self, s: &Spot) -> Json {
        [("uri", self.uri(&s.file).into()), ("range", range(s))].into()
    }

    /// The corrections of the errors between two places.
    fn corrections(&self, look: &Look, from: usize, to: usize) -> Json {
        let near = look.diags.iter().filter(|d| d.span.start <= to && from <= d.span.end);
        let mut out = Vec::new();
        for d in near {
            let Some(f) = &d.fix else { continue };
            let spot = look.spot(f.span);
            let new = f.replacement.lines().next().unwrap_or("");
            let title = match (new.is_empty(), f.span.start == f.span.end) {
                (true, _) => "Remove this".to_string(),
                (_, true) => format!("Add `{new}`"),
                _ => format!("Write `{new}`"),
            };
            let edit = [("range", range(&spot)), ("newText", f.replacement.clone().into())].into();
            let changes = Json::Map(vec![(self.uri(&spot.file), vec![edit].into())]);
            out.push(
                [
                    ("title", title.into()),
                    ("kind", "quickfix".into()),
                    ("diagnostics", vec![error(d, &look.spot(d.span))].into()),
                    ("isPreferred", f.safe.into()),
                    ("edit", [("changes", changes)].into()),
                ]
                .into(),
            );
        }
        out.into()
    }
}

// ---- in the words of the protocol -------------------------------------------

fn point((line, column): (usize, usize)) -> Json {
    [("line", line.into()), ("character", column.into())].into()
}
fn range(s: &Spot) -> Json {
    [("start", point(s.from)), ("end", point(s.to))].into()
}

fn error(d: &Diag, spot: &Spot) -> Json {
    let text = d.help.as_ref().map_or(d.message.clone(), |h| format!("{}\n{h}", d.message));
    let page = format!("https://zeus.solisoft.net/docs/errors#{}", d.code.to_lowercase());
    [
        ("range", range(spot)),
        ("severity", 1.into()),
        ("code", d.code.into()),
        ("codeDescription", [("href", page.into())].into()),
        ("source", "zeus".into()),
        ("message", text.into()),
    ]
    .into()
}

fn symbol(look: &Look, e: &Entry) -> Json {
    let kind = match e.kind {
        Kind::Method => 6,
        Kind::Field => 8,
        Kind::Enum => 10,
        Kind::Constant => 14,
        Kind::Variant => 22,
        Kind::Struct => 23,
        _ => 12,
    };
    let at = |s: Span| range(&look.spot(s));
    let whole = Span::new(e.whole.start.min(e.at.start), e.whole.end.max(e.at.end));
    [
        ("name", e.name.clone().into()),
        ("detail", e.detail.clone().into()),
        ("kind", kind.into()),
        ("range", at(whole)),
        ("selectionRange", at(e.at)),
        ("children", e.inside.iter().map(|e| symbol(look, e)).collect::<Vec<_>>().into()),
    ]
    .into()
}

fn completion(k: Kind) -> usize {
    match k {
        Kind::Method => 2,
        Kind::Function | Kind::Known(_) => 3,
        Kind::Field => 5,
        Kind::Variable | Kind::Parameter => 6,
        Kind::KnownType(_) => 7,
        Kind::Enum => 13,
        Kind::Keyword => 14,
        Kind::Variant => 20,
        Kind::Constant => 21,
        Kind::Struct => 22,
        Kind::Type => 25,
    }
}

/// Five numbers for each word: its place after the one before, its length, its
/// color, and nothing more.
fn colors(look: &Look) -> Vec<Json> {
    let mut out = Vec::new();
    let (mut line, mut column) = (0, 0);
    for (span, color) in look.colors() {
        let name = match color {
            Color::Comment => "comment",
            Color::Text => "string",
            Color::Number => "number",
            Color::Keyword | Color::Name(Kind::Keyword) => "keyword",
            Color::Name(k) => match k {
                Kind::Variable => "variable",
                Kind::Constant => "variable",
                Kind::Parameter => "parameter",
                Kind::Function => "function",
                Kind::Method | Kind::Known(_) => "method",
                Kind::Struct => "struct",
                Kind::Enum => "enum",
                Kind::Field => "property",
                Kind::Variant => "enumMember",
                Kind::Type => "typeParameter",
                Kind::KnownType(_) => "type",
                Kind::Keyword => "keyword",
            },
        };
        let number = COLORS.iter().position(|c| *c == name).unwrap_or(0);
        // A word cannot go over the end of a line.
        let mut start = span.start;
        for part in look.src.slice(span).split_inclusive('\n') {
            let text = part.trim_end_matches(['\n', '\r']);
            let (l, c) = look.src.position(start);
            start += part.len();
            if !text.is_empty() {
                let before = if l == line { column } else { 0 };
                out.extend([l - line, c - before, text.encode_utf16().count(), number, 0].map(Json::from));
                (line, column) = (l, c);
            }
        }
    }
    out
}

// ---- paths ------------------------------------------------------------------

fn path_of(uri: &str) -> Option<PathBuf> {
    let rest = uri.strip_prefix("file://")?;
    let path = &rest[rest.find('/')?..];
    let mut out = Vec::new();
    let mut bytes = path.bytes();
    while let Some(b) = bytes.next() {
        if b != b'%' {
            out.push(b);
            continue;
        }
        let digits = [bytes.next()?, bytes.next()?];
        out.push(u8::from_str_radix(std::str::from_utf8(&digits).ok()?, 16).ok()?);
    }
    let path = String::from_utf8(out).ok()?;
    // `/C:/folder`
    let drive = cfg!(windows) && path.as_bytes().get(2) == Some(&b':');
    Some(PathBuf::from(if drive { &path[1..] } else { &path }))
}

fn uri_of(path: &Path) -> String {
    let path = path.to_string_lossy().replace('\\', "/");
    // What Windows writes before a path that it has made whole.
    let path = path.strip_prefix("//?/").unwrap_or(&path);
    let mut out = String::from(if path.starts_with('/') { "file://" } else { "file:///" });
    for b in path.bytes() {
        if b.is_ascii_alphanumeric() || b"/-_.~:".contains(&b) {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}
