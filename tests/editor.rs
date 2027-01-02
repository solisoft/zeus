//! Talks to `zeus lsp` as an editor does.

use std::collections::HashMap;
use std::io::{BufRead, BufReader, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};

#[allow(dead_code)]
#[path = "../src/json.rs"]
mod json;
use json::Json;

struct Editor {
    server: Child,
    input: ChildStdin,
    out: BufReader<ChildStdout>,
    folder: PathBuf,
    /// The folder was made for the test, and goes away with it.
    made: bool,
    asked: usize,
    /// The errors that the server shows, as `line:column message`.
    errors: HashMap<String, Vec<String>>,
    /// The file that is written in, and its text.
    file: String,
    text: String,
}

fn map<const N: usize>(all: [(&str, Json); N]) -> Json {
    all.into()
}

/// `line:column`, both from 0.
fn place(p: &Json) -> String {
    let n = |k| p.get(k).number().unwrap_or(9999);
    format!("{}:{}", n("line"), n("character"))
}
fn range(r: &Json) -> String {
    format!("{}-{}", place(r.get("start")), place(r.get("end")))
}

impl Editor {
    /// An editor open on a new folder with these files.
    fn new(name: &str, files: &[(&str, &str)]) -> Editor {
        let folder = std::env::temp_dir().join(format!("zeus editor-{name}-{}", std::process::id()));
        std::fs::create_dir_all(&folder).unwrap();
        for (file, text) in files {
            std::fs::write(folder.join(file), text).unwrap();
        }
        let mut e = Editor::on(folder.canonicalize().unwrap());
        e.made = true;
        e
    }

    /// An editor open on a folder that is there, and stays.
    fn on(folder: PathBuf) -> Editor {
        // The compiler in Zeus has to answer the same: see `src/itself.rs`.
        let program = std::env::var("ZEUS_SERVER").unwrap_or(env!("CARGO_BIN_EXE_zeus").into());
        let mut server = Command::new(program)
            .arg("lsp")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .expect("zeus starts");
        let (input, out) = (server.stdin.take().unwrap(), BufReader::new(server.stdout.take().unwrap()));
        let (file, text) = (String::new(), String::new());
        let mut e = Editor { server, input, out, folder, made: false, asked: 0, errors: HashMap::new(), file, text };
        let folder = map([("uri", e.uri("").into()), ("name", "test".into())]);
        let can = e.ask("initialize", map([("workspaceFolders", vec![folder].into()), ("capabilities", map([]))]));
        assert_eq!(can.get("serverInfo.name").text(), Some("zeus"));
        e.tell("initialized", map([]));
        e
    }

    fn uri(&self, file: &str) -> String {
        let path = self.folder.join(file).display().to_string().replace('\\', "/").replace(' ', "%20");
        // What Windows writes before a path that it has made whole.
        let path = path.strip_prefix("//?/").unwrap_or(&path);
        format!("file://{}{path}", if path.starts_with('/') { "" } else { "/" })
    }

    fn send(&mut self, m: Json) {
        let m = m.to_string();
        write!(self.input, "Content-Length: {}\r\n\r\n{m}", m.len()).unwrap();
        self.input.flush().unwrap();
    }
    fn tell(&mut self, method: &str, params: Json) {
        self.send(map([("jsonrpc", "2.0".into()), ("method", method.into()), ("params", params)]));
    }
    fn hear(&mut self) -> Json {
        let mut length = 0;
        loop {
            let mut line = String::new();
            assert_ne!(self.out.read_line(&mut line).unwrap(), 0, "the server ended");
            match line.trim().strip_prefix("Content-Length: ") {
                Some(n) => length = n.parse().unwrap(),
                None if line.trim().is_empty() => break,
                None => {}
            }
        }
        let mut body = vec![0; length];
        self.out.read_exact(&mut body).unwrap();
        let m = Json::parse(&String::from_utf8(body).unwrap()).expect("JSON");
        if m.get("method").text() == Some("textDocument/publishDiagnostics") {
            let uri = m.get("params.uri").text().unwrap();
            let folder = self.uri("");
            let file = uri.strip_prefix(&folder).unwrap_or(uri).to_string();
            let show = |d: &Json| {
                format!("{} {}", place(d.get("range.start")), d.get("message").text().unwrap().replace('\n', " / "))
            };
            self.errors.insert(file, m.get("params.diagnostics").list().iter().map(show).collect());
        }
        m
    }

    /// The answer to a question, with `Err` for one that is refused.
    fn try_ask(&mut self, method: &str, params: Json) -> Result<Json, String> {
        self.asked += 1;
        let id = self.asked;
        self.send(map([("jsonrpc", "2.0".into()), ("id", id.into()), ("method", method.into()), ("params", params)]));
        loop {
            let m = self.hear();
            if m.get("id").number() == Some(id) {
                let refused = m.get("error.message").text();
                return refused.map_or_else(|| Ok(m.get("result").clone()), |why| Err(why.to_string()));
            }
        }
    }
    fn ask(&mut self, method: &str, params: Json) -> Json {
        self.try_ask(method, params).unwrap_or_else(|why| panic!("{method}: {why}"))
    }

    /// Waits for the errors of what was written last.
    fn settle(&mut self, file: &str) -> Vec<String> {
        self.errors.remove(file);
        while !self.errors.contains_key(file) {
            self.hear();
        }
        self.errors[file].clone()
    }

    fn open(&mut self, file: &str, text: &str) {
        (self.file, self.text) = (file.to_string(), text.to_string());
        let doc = [
            ("uri", self.uri(file).into()),
            ("languageId", "zeus".into()),
            ("version", 1.into()),
            ("text", text.into()),
        ];
        self.tell("textDocument/didOpen", map([("textDocument", map(doc))]));
    }
    fn write(&mut self, text: &str) {
        self.text = text.to_string();
        let (doc, new) = (self.document(), map([("text", text.into())]));
        self.tell("textDocument/didChange", map([("textDocument", doc), ("contentChanges", vec![new].into())]));
    }
    fn close(&mut self) {
        let doc = self.document();
        self.tell("textDocument/didClose", map([("textDocument", doc)]));
    }

    fn document(&self) -> Json {
        map([("uri", self.uri(&self.file).into())])
    }
    fn point(&self, at: usize) -> Json {
        let before = &self.text[..at];
        let line = &before[before.rfind('\n').map_or(0, |i| i + 1)..];
        map([("line", before.matches('\n').count().into()), ("character", line.encode_utf16().count().into())])
    }
    /// The question `method` about a byte of the open file.
    fn about(&self, at: usize) -> [(&'static str, Json); 2] {
        [("textDocument", self.document()), ("position", self.point(at))]
    }
    /// The first place of `mark` in the open file.
    fn find(&self, mark: &str) -> usize {
        self.text.find(mark).unwrap_or_else(|| panic!("`{mark}` is not in the text"))
    }

    /// Writes a text where `¦` is the cursor, and asks something there.
    fn typed(&mut self, method: &str, text: &str) -> Json {
        let at = text.find('¦').expect("a cursor");
        self.write(&text.replace('¦', ""));
        let there = self.about(at);
        self.ask(method, map(there))
    }

    fn hover(&mut self, mark: &str) -> String {
        let there = self.about(self.find(mark));
        self.ask("textDocument/hover", map(there)).get("contents.value").text().unwrap_or("nothing").to_string()
    }
    /// `file line:column` of a location.
    fn location(&self, l: &Json) -> String {
        let (uri, folder) = (l.get("uri").text().unwrap_or("nowhere"), self.uri(""));
        format!("{} {}", uri.strip_prefix(&folder).unwrap_or(uri), place(l.get("range.start")))
    }
    fn definition(&mut self, mark: &str) -> String {
        let there = self.about(self.find(mark));
        let l = self.ask("textDocument/definition", map(there));
        self.location(&l)
    }
    fn rename(&mut self, mark: &str, new: &str) -> Result<Vec<String>, String> {
        let [doc, at] = self.about(self.find(mark));
        let done = self.try_ask("textDocument/rename", map([doc, at, ("newName", new.into())]))?;
        let Json::Map(files) = done.get("changes") else { panic!("no changes: {done}") };
        let folder = self.uri("");
        let mut all = Vec::new();
        for (uri, edits) in files {
            let ranges: Vec<String> = edits.list().iter().map(|e| place(e.get("range.start"))).collect();
            assert!(edits.list().iter().all(|e| e.get("newText").text() == Some(new)));
            all.push(format!("{} {}", uri.strip_prefix(&folder).unwrap_or(uri), ranges.join(" ")));
        }
        Ok(all)
    }

    /// Ends the server. It must not have had an error of its own.
    fn quit(mut self) {
        self.ask("shutdown", Json::Null);
        self.tell("exit", Json::Null);
        assert!(self.server.wait().unwrap().success());
        let mut said = String::new();
        self.server.stderr.take().unwrap().read_to_string(&mut said).unwrap();
        assert_eq!(said, "");
        if self.made {
            std::fs::remove_dir_all(&self.folder).unwrap();
        }
    }
}

const SHAPES: &str = r##"# A shape of the plane.
enum Shape
  Circle(radius: Float)
  Rect(w: Float, h: Float)

  # Its surface.
  def area -> Float
    match self
      Shape.Circle(r) => 3.14 * r * r,
      Shape.Rect(w, h) => w * h,
    end
  end
end

struct Point
  x: Float
  y: Float

  def norm -> Float
    (@x * @x + @y * @y).sqrt
  end
end

def middle(a: Point, b: Point) -> Point
  Point.new(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
end
"##;

const MAIN: &str = r##"import "./shapes.zs"

const LIMIT = 10

# How many are large.
def count_big(shapes: Shape[], limit: Float) -> Int
  total = 0
  for s in shapes
    total += 1 if s.area > limit
  end
  total
end

name = "déjà 🎉"
shapes = [Shape.Circle(1.0), Shape.Rect(2.0, 30.0)]
p = middle(Point.new(0.0, 0.0), Point.new(2.0, 4.0))
print("🎉 #{p.norm} #{name}", count_big(shapes, 10.0), LIMIT)
names = shapes.map { |s| s.variant }
print(names.join(", "))
"##;

fn shapes(name: &str) -> Editor {
    let mut e = Editor::new(name, &[("shapes.zs", SHAPES), ("main.zs", MAIN)]);
    e.open("main.zs", MAIN);
    assert_eq!(e.settle("main.zs"), Vec::<String>::new());
    e
}

#[test]
fn shows_the_errors_while_they_are_there() {
    let mut e = shapes("errors");
    // Several at once, and the places in the units of the protocol.
    e.write(&MAIN.replace("LIMIT)\n", "LIMTI)\n").replace("total += 1 if", "total += 1.5 if"));
    let found = e.settle("main.zs");
    assert_eq!(found.len(), 2, "{found:?}");
    assert!(found[0].starts_with("8:4 "), "{found:?}");
    assert!(found[1].starts_with("16:55 ") && found[1].contains("LIMIT"), "{found:?}");

    // An error in what a file imports is shown there, in the text of the editor
    // and not in that of the disk.
    e.write(MAIN);
    let shapes = SHAPES.replace("w * h", "w * nothing");
    e.open("shapes.zs", &shapes);
    let found = e.settle("shapes.zs");
    assert_eq!(found.len(), 1, "{found:?}");
    assert!(found[0].starts_with("9:30 "), "{found:?}");
    e.write(SHAPES);
    assert_eq!(e.settle("shapes.zs"), Vec::<String>::new());

    // The disk counts again when it is closed.
    e.write(&shapes);
    assert_eq!(e.settle("shapes.zs").len(), 1);
    e.close();
    assert_eq!(e.settle("shapes.zs"), Vec::<String>::new());

    // A file that was never saved has no folder.
    let doc = [("uri", "untitled:Untitled-1".into()), ("text", "print(1 + true)\n".into())];
    e.tell("textDocument/didOpen", map([("textDocument", map(doc))]));
    assert_eq!(e.settle("untitled:Untitled-1").len(), 1);
    e.quit();
}

#[test]
fn says_what_a_name_is() {
    let mut e = shapes("names");
    let code = |s: &str| format!("```zeus\n{s}\n```");
    let known = [
        (
            "count_big(shapes,",
            code("def count_big(shapes: Shape[], limit: Float) -> Int") + "\n\nHow many are large.",
            "main.zs 5:4",
        ),
        ("shapes, 10", code("shapes: Shape[]"), "main.zs 14:0"),
        ("limit\n", code("limit: Float"), "main.zs 5:31"),
        ("s.area", code("s: Shape"), "main.zs 7:6"),
        ("area", code("def area -> Float") + "\n\nIts surface.", "shapes.zs 6:6"),
        ("LIMIT)", code("const LIMIT = 10"), "main.zs 2:6"),
        ("p.norm", code("p: Point"), "main.zs 15:0"),
        ("norm}", code("def norm -> Float"), "shapes.zs 18:6"),
        ("name}", code("name: String"), "main.zs 13:0"),
        ("Circle", code("Shape.Circle(radius: Float)"), "shapes.zs 2:2"),
        (
            "Shape.Circle",
            code("enum Shape\n  Circle(radius: Float)\n  Rect(w: Float, h: Float)\nend") + "\n\nA shape of the plane.",
            "shapes.zs 1:5",
        ),
        ("\"./shapes", "nothing".to_string(), "shapes.zs 0:0"),
    ];
    for (mark, says, from) in known {
        assert_eq!(e.hover(mark), says, "{mark}");
        assert_eq!(e.definition(mark), from, "{mark}");
    }
    assert!(e.hover("join").starts_with("```zeus\njoin(between: String) -> String\n```"));
    assert!(e.hover("print").contains("print("));
    assert_eq!(e.hover("10\n"), "nothing");

    let [doc, at] = e.about(e.find("norm}"));
    let all = map([("includeDeclaration", true.into())]);
    let found = e.ask("textDocument/references", map([doc, at, ("context", all)]));
    let found: Vec<String> = found.list().iter().map(|l| e.location(l)).collect();
    assert_eq!(found, ["main.zs 16:14", "shapes.zs 18:6"]);

    let there = e.about(e.find("total"));
    let found = e.ask("textDocument/documentHighlight", map(there));
    let found: Vec<String> = found.list().iter().map(|h| range(h.get("range"))).collect();
    assert_eq!(found, ["6:2-6:7", "8:4-8:9", "10:2-10:7"]);
    e.quit();
}

#[test]
fn renames_only_what_keeps_its_meaning() {
    let mut e = shapes("rename");
    // Also in a file that is not open.
    assert_eq!(e.rename("norm}", "length").unwrap(), ["main.zs 16:14", "shapes.zs 18:6"]);
    assert_eq!(e.rename("Shape[]", "Form").unwrap(), ["main.zs 5:22 14:10 14:29", "shapes.zs 1:5 8:6 9:6"]);
    assert_eq!(e.rename("total", "sum").unwrap(), ["main.zs 6:2 8:4 10:2"]);
    assert_eq!(e.rename("s in", "one").unwrap(), ["main.zs 7:6 8:18"]);
    assert_eq!(e.rename("LIMIT", "MOST").unwrap(), ["main.zs 2:6 16:55"]);
    for (mark, new) in [
        ("total", "limit"),
        ("total", "s"),
        ("total", "if"),
        ("total", "a b"),
        ("total", ""),
        ("middle", "print"),
        ("middle", "count_big"),
        ("Shape[]", "Point"),
        ("Shape[]", "Int"),
        ("name =", "shapes"),
    ] {
        assert!(e.rename(mark, new).is_err(), "{mark} -> {new}");
    }
    // A built-in name has no place that could change.
    let there = e.about(e.find("join"));
    assert_eq!(e.ask("textDocument/prepareRename", map(there)), Json::Null);
    e.write(&MAIN.replace("LIMIT)\n", "LIMTI)\n"));
    assert!(e.rename("total", "sum").is_err());
    e.quit();
}

#[test]
fn completes_what_is_being_written() {
    let mut e = shapes("complete");
    let point = &["x", "y", "norm", "with"][..];
    let forms = &["Circle", "Rect"][..];
    for (before, after, first) in [
        ("p.", "", point),
        ("p.no", "", point),
        ("print(p.", "", point),
        ("print(p.", ")", point),
        ("print(\"a #{p.", "}\")", point),
        ("print(\"a #{p.", "", point),
        ("q = [p].map { |k| k.", "", point),
        ("q = [p].map { |k| k.", " }", point),
        ("def g(a: Point) -> Float\n  if a.x > 2.0\n    a.", "\n\ndef h\n  print(1)\nend\n", point),
        ("q = [p].first\nq.", "", &["nil?", "x", "y", "norm"]),
        ("q = Shape.", "", forms),
        ("match shapes[0]\n  Shape.", "\nend\n", forms),
        ("match shapes[0]\n  Shape.Rect(a, b) => 1,\n  Shape.C", "\nend\n", forms),
        ("q = Point.", "", &["new"]),
        ("let q: ", "", &["Shape", "Point", "Int"]),
        ("def f(a: ", ")\nend\n", &["Shape", "Point", "Int"]),
        ("def f(a: Int) -> ", "\n  a\nend\n", &["Shape", "Point", "Int"]),
        ("co", "", &["name", "names", "p", "shapes", "middle", "count_big", "LIMIT"]),
        ("struct A\n  a: Int\n\n  def m -> Int\n    @", "\n  end\nend\n", &["a", "m"]),
        ("print(\"p.", "\")", &[]),
        ("# p.", "", &[]),
        ("q = 1.", "", &["to_s"]),
    ] {
        let all = e.typed("textDocument/completion", &format!("{MAIN}{before}¦{after}"));
        let names: Vec<&str> = all.list().iter().filter_map(|i| i.get("label").text()).collect();
        assert!(names.starts_with(first), "after `{before}`: {names:?}");
        assert!(!first.is_empty() || names.is_empty(), "after `{before}`: {names:?}");
        let mut once = names.clone();
        once.sort();
        once.dedup();
        assert_eq!(once.len(), names.len(), "after `{before}`: {names:?}");
    }
    // It replaces the word that was started, and says what it is.
    let all = e.typed("textDocument/completion", &format!("{MAIN}print(\"🎉\", p.no¦)\n"));
    let norm = &all.list()[2];
    assert_eq!(range(norm.get("textEdit.range")), "19:14-19:16");
    assert_eq!(norm.get("detail").text(), Some("def norm -> Float"));
    let all = e.typed("textDocument/completion", &format!("{MAIN}mid¦"));
    let one = |name| all.list().iter().find(|i| i.get("label").text() == Some(name)).unwrap();
    assert_eq!(one("count_big").get("documentation.value").text(), Some("How many are large."));
    assert_eq!(one("print").get("kind").number(), Some(3));

    for (text, label, current) in [
        ("count_big(¦", "def count_big(shapes: Shape[], limit: Float) -> Int", 0),
        ("count_big(shapes, ¦)", "def count_big(shapes: Shape[], limit: Float) -> Int", 1),
        ("print(count_big([shapes[0]], ¦), 2)", "def count_big(shapes: Shape[], limit: Float) -> Int", 1),
        ("count_big(\n  shapes,\n  ¦\n)", "def count_big(shapes: Shape[], limit: Float) -> Int", 1),
        ("names[0].replace(\"a, b\", ¦", "replace(part: String, by: String) -> String", 1),
        ("Point.new(1.0, ¦", "Point.new(x: Float, y: Float)", 1),
        ("Shape.Rect(¦)", "Shape.Rect(w: Float, h: Float)", 0),
        ("Math.atan2(1.0, ¦)", "atan2(y, x) -> Float", 1),
    ] {
        let s = e.typed("textDocument/signatureHelp", &format!("{MAIN}{text}"));
        let [one] = s.get("signatures").list() else { panic!("{text}: {s}") };
        assert_eq!(
            (one.get("label").text(), s.get("activeParameter").number()),
            (Some(label), Some(current)),
            "{text}"
        );
    }
    assert_eq!(e.typed("textDocument/signatureHelp", &format!("{MAIN}count_big(shapes, 2.0)\nq = 3¦")), Json::Null);
    e.quit();
}

#[test]
fn changes_a_file_as_the_commands_do() {
    let mut e = shapes("changes");
    let doc = map([("textDocument", e.document())]);
    assert_eq!(e.ask("textDocument/formatting", doc.clone()), Json::List(Vec::new()));
    e.write(&MAIN.replace("  total = 0\n", "      total=0\n"));
    let edits = e.ask("textDocument/formatting", doc.clone());
    let [edit] = edits.list() else { panic!("{edits}") };
    assert_eq!((range(edit.get("range")), edit.get("newText").text()), ("6:0-7:0".into(), Some("  total = 0\n")));
    // A file with a mistake keeps its layout.
    e.write("def f(\n     x = 1\n");
    assert_eq!(e.ask("textDocument/formatting", doc.clone()), Json::Null);

    // The corrections of `zeus fix`, where the error is.
    e.write(&MAIN.replace("LIMIT)\n", "LIMTI)\n"));
    let at = e.point(e.find("LIMTI"));
    let there = map([("start", at.clone()), ("end", at)]);
    let all = e.ask("textDocument/codeAction", map([("textDocument", e.document()), ("range", there)]));
    let [one] = all.list() else { panic!("{all}") };
    assert_eq!(one.get("title").text(), Some("Write `LIMIT`"));
    let Json::Map(files) = one.get("edit.changes") else { panic!("{all}") };
    assert_eq!(range(files[0].1.list()[0].get("range")), "16:55-16:60");
    let start = e.point(0);
    let there = map([("start", start.clone()), ("end", start)]);
    let all = e.ask("textDocument/codeAction", map([("textDocument", e.document()), ("range", there)]));
    assert_eq!(all, Json::List(Vec::new()));

    e.write(MAIN);
    let names = |all: &Json| -> Vec<String> {
        all.list().iter().map(|s| format!("{} {}", s.get("name").text().unwrap(), range(s.get("range")))).collect()
    };
    let all = e.ask("textDocument/documentSymbol", doc);
    assert_eq!(names(&all), ["LIMIT 2:6-2:16", "count_big 5:0-11:3"]);
    e.open("shapes.zs", SHAPES);
    let all = e.ask("textDocument/documentSymbol", map([("textDocument", e.document())]));
    assert_eq!(names(&all), ["Shape 1:0-12:3", "Point 14:0-21:3", "middle 23:0-25:3"]);
    assert_eq!(names(all.list()[1].get("children")).len(), 3);
    e.quit();
}

/// What a library keeps is a name of the whole file.
#[test]
fn follows_what_is_kept() {
    const KEPT: &str = "# How many calls.\nkeep calls = 0\n\nexport def add -> Int\n  calls += 1\n  calls\nend\n";
    let mut e = Editor::new("kept", &[("kept.zs", KEPT)]);
    e.open("kept.zs", KEPT);
    assert_eq!(e.settle("kept.zs"), Vec::<String>::new());
    assert_eq!(e.hover("calls +"), "```zeus\nkeep calls: Int\n```\n\nHow many calls.");
    assert_eq!(e.hover("calls = "), "```zeus\nkeep calls: Int\n```\n\nHow many calls.");
    let there = map([("textDocument", e.document()), ("position", e.point(e.find("calls +")))]);
    assert_eq!(range(e.ask("textDocument/definition", there).get("range")), "1:5-1:10");
    let all = e.ask("textDocument/documentSymbol", map([("textDocument", e.document())]));
    let names: Vec<_> = all.list().iter().map(|s| s.get("name").text().unwrap()).collect();
    assert_eq!(names, ["calls", "add"]);
    e.quit();
}

fn programs(folder: &Path, all: &mut Vec<PathBuf>) {
    let mut entries: Vec<PathBuf> = std::fs::read_dir(folder).unwrap().map(|e| e.unwrap().path()).collect();
    entries.sort();
    for p in entries {
        match p.is_dir() {
            true => programs(&p, all),
            false if p.extension().is_some_and(|x| x == "zs") => all.push(p),
            false => {}
        }
    }
}

/// Every word of a correct program is something, and the server knows what.
#[test]
fn knows_every_name() {
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).canonicalize().unwrap();
    let mut e = Editor::on(root.clone());
    let mut files = Vec::new();
    ["examples", "tests/run", "tests/soli", "tests/units", "tests/system", "tests/lib"]
        .iter()
        .for_each(|f| programs(&root.join(f), &mut files));
    assert!(files.len() > 60);
    let mut unknown = Vec::new();
    for path in files {
        let file = path.strip_prefix(&root).unwrap().display().to_string().replace('\\', "/");
        let text = std::fs::read_to_string(&path).unwrap();
        e.open(&file, &text);
        assert_eq!(e.settle(&file), Vec::<String>::new(), "{file}");
        let doc = map([("textDocument", e.document())]);
        let colors = e.ask("textDocument/semanticTokens/full", doc);
        let mut lines: Vec<Vec<u16>> = text.lines().map(|l| l.encode_utf16().collect()).collect();
        let (mut line, mut column) = (0, 0);
        for word in colors.get("data").list().chunks(5) {
            let [down, right, length] = [0, 1, 2].map(|i| word[i].number().unwrap());
            column = if down > 0 { right } else { column + right };
            line += down;
            lines[line][column..column + length].fill(b' ' as u16);
        }
        for (n, l) in lines.iter().enumerate() {
            let left = String::from_utf16_lossy(l);
            let words = left.split(|c: char| !c.is_alphanumeric() && c != '_').filter(|w| !w.is_empty() && *w != "_");
            unknown.extend(words.map(|w| format!("{file}:{} {w}", n + 1)));
        }
        e.close();
    }
    // `up` is a field of a value in the text of an error, which has no type.
    assert!(unknown.len() <= 1, "{unknown:#?}");
    e.quit();
}

/// A file is broken most of the time that it is written.
#[test]
fn survives_a_file_that_is_not_finished() {
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).canonicalize().unwrap();
    let mut e = Editor::on(root.clone());
    let mut files = Vec::new();
    ["tests/soli", "tests/bad"].iter().for_each(|f| programs(&root.join(f), &mut files));
    let mut seed = 7usize;
    let mut next = |most: usize| {
        seed = seed.wrapping_mul(1_103_515_245).wrapping_add(12_345) & 0x7fff_ffff;
        (seed >> 8) % most.max(1)
    };
    let parts =
        ["(", ")", "[", "}", "\"", "#{", "end\n", "\nend\n", " do |x|", "def ", "struct ", "match ", ".", "@", "?"];
    for path in files {
        let file = path.strip_prefix(&root).unwrap().display().to_string().replace('\\', "/");
        let text = std::fs::read_to_string(&path).unwrap();
        let cut = |mut i: usize| {
            while !text.is_char_boundary(i) {
                i -= 1;
            }
            i
        };
        e.open(&file, &text);
        for turn in 0..4 {
            let at = cut(next(text.len()));
            let rest = if turn == 0 { "" } else { &text[cut((at + next(20)).min(text.len()))..] };
            let broken = format!("{}{}¦{rest}", &text[..at], parts[next(parts.len())]);
            e.typed("textDocument/completion", &broken);
            for method in ["hover", "definition", "signatureHelp"] {
                let there = e.about(broken.find('¦').unwrap());
                e.ask(&format!("textDocument/{method}"), map(there));
            }
            for method in ["documentSymbol", "semanticTokens/full", "formatting"] {
                let doc = e.document();
                e.ask(&format!("textDocument/{method}"), map([("textDocument", doc)]));
            }
        }
        e.close();
    }
    e.quit();
}

/// Neovim takes `.zs` files for another language, unless the plugin is there.
#[test]
fn works_in_neovim() {
    let version = Command::new("nvim").arg("--version").output().ok();
    let version = version.map(|o| String::from_utf8_lossy(&o.stdout).into_owned()).unwrap_or_default();
    let minor = |v: &str| v.strip_prefix("NVIM v0.")?.split('.').next()?.parse::<u32>().ok();
    if version.starts_with("NVIM v0.") && minor(&version).is_none_or(|n| n < 11) || !version.starts_with("NVIM") {
        eprintln!("Neovim 0.11 is not here: the plugin is not tested");
        return;
    }
    let folder = std::env::temp_dir().join(format!("zeus-nvim-{}", std::process::id()));
    std::fs::create_dir_all(&folder).unwrap();
    std::fs::write(folder.join("a.zs"), "count = 3\ncount = 2.5\n").unwrap();
    std::fs::write(
        folder.join("ask.lua"),
        "vim.wait(20000, function() return #vim.diagnostic.get(0) > 0 end, 20)
        local d = vim.diagnostic.get(0)[1] or { lnum = -1, code = 'none' }
        print(vim.bo.filetype, vim.b.current_syntax, d.lnum, d.code)
        vim.cmd('checkhealth zeus')
        print(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\\n'))
        vim.cmd('qa!')",
    )
    .unwrap();
    let zeus = Path::new(env!("CARGO_BIN_EXE_zeus")).parent().unwrap();
    let path = std::env::var_os("PATH").unwrap_or_default();
    let path = std::env::join_paths([zeus.to_path_buf()].into_iter().chain(std::env::split_paths(&path))).unwrap();
    let plugin = Path::new(env!("CARGO_MANIFEST_DIR")).join("editors/nvim");
    let out = Command::new("nvim")
        .args(["--clean", "--headless", "--cmd"])
        .arg(format!("lua vim.opt.rtp:append([[{}]])", plugin.display()))
        .args(["a.zs", "-c", "luafile ask.lua"])
        .current_dir(&folder)
        .env("PATH", path)
        .envs(["XDG_STATE_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME"].map(|name| (name, folder.join(name))))
        .output()
        .unwrap();
    // What a program without a screen says goes to its errors.
    let said = String::from_utf8_lossy(&out.stderr).replace('\r', "");
    std::fs::remove_dir_all(&folder).unwrap();
    assert!(said.starts_with("zeus zeus 1 E0202"), "{said}");
    assert!(said.contains(&format!("zeus {}", env!("CARGO_PKG_VERSION"))) && said.contains("files are Zeus"), "{said}");
    assert!(!said.contains("ERROR"), "{said}");
}

/// The server of the compiler in Zeus passes the same tests. Those of this file run
/// again, in a process that starts that one.
#[test]
#[cfg(unix)]
fn the_server_in_zeus_answers_too() {
    if std::env::var("ZEUS_SERVER").is_ok() {
        return;
    }
    let folder = std::env::temp_dir().join(format!("zeus-editor-{}", std::process::id()));
    std::fs::create_dir_all(&folder).unwrap();
    let program = folder.join("zeus-in-zeus");
    let main = Path::new(env!("CARGO_MANIFEST_DIR")).join("compiler/main.zs");
    let made = Command::new(env!("CARGO_BIN_EXE_zeus")).arg("build").args([&main, Path::new("-o"), &program]).output();
    let made = made.unwrap();
    assert!(made.status.success(), "{}", String::from_utf8_lossy(&made.stderr));
    let own = Path::new(env!("CARGO_MANIFEST_DIR")).join("src");
    let again = Command::new(std::env::current_exe().unwrap())
        .env("ZEUS_SERVER", &program)
        .env("ZEUS_OWN", own)
        .output()
        .unwrap();
    let _ = std::fs::remove_dir_all(&folder);
    assert!(again.status.success(), "{}", String::from_utf8_lossy(&again.stdout));
}
