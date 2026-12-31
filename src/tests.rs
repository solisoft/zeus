//! `test` and `describe`, and `zeus test`, which runs them: each test in its own
//! process, so one that stops does not stop the others.

use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::Mutex;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, Instant};

use crate::ast::*;
use crate::diag::{self, Diag, Span};
use crate::json::json_str;
use crate::source::{self, Edited, Sources};
use crate::{build, check};

/// Tells a program of tests which one to run.
const WHICH: &str = "ZEUS_TEST_NUMBER";
/// A test that takes longer has probably lost its way.
const LONGEST: Duration = Duration::from_secs(60);

const PREFIX: &str = "test ";

/// Is this function a test? No program can write its name.
pub fn is_test(function: &str) -> bool {
    function.starts_with(PREFIX)
}

// ---- in a file --------------------------------------------------------------

/// Takes the tests out of what a file runs, and gives each one as a function.
pub fn take(prog: &mut Program, diags: &mut Vec<Diag>) {
    // A program that has its own `test` keeps it.
    let known = ["test", "it", "describe", "context"];
    let known: Vec<&str> = known.into_iter().filter(|n| prog.fns.iter().all(|f| f.name != *n)).collect();
    let main = std::mem::take(&mut prog.main);
    prog.main = tests_of(main, "", &known, &mut prog.tests, diags);
}

/// What is left of `body` without its tests.
fn tests_of(
    body: Vec<Stmt>,
    group: &str,
    known: &[&str],
    to: &mut Vec<(String, FnDecl)>,
    diags: &mut Vec<Diag>,
) -> Vec<Stmt> {
    let mut left = Vec::new();
    for s in body {
        let StmtKind::Expr(Expr { kind: ExprKind::Call { name, name_span, args }, .. }) = &s.kind else {
            left.push(s);
            continue;
        };
        if !known.contains(&name.as_str()) {
            left.push(s);
            continue;
        }
        let [Expr { kind: ExprKind::Str(title), span: at }, Expr { kind: ExprKind::Block(names, body), .. }] =
            &args[..]
        else {
            let d = Diag::new("E0101", s.span, format!("`{name}` takes a name, and what it holds"));
            diags.push(d.help(format!("write `{name}(\"…\") do`, the lines, and `end`")));
            continue;
        };
        if let Some((_, at)) = names.first() {
            diags.push(Diag::new("E0101", *at, format!("the block of `{name}` takes no argument")));
        }
        let title = if group.is_empty() { title.clone() } else { format!("{group} {title}") };
        if matches!(name.as_str(), "describe" | "context") {
            if let Some(first) = tests_of(body.clone(), &title, known, to, diags).first() {
                let d =
                    Diag::new("E0105", first.span, format!("`{name}` only holds tests, and this would have to run"));
                diags.push(d.help("move it into the tests, or into a function that they call"));
            }
            continue;
        }
        let f = FnDecl {
            kind: FnKind::Normal,
            pure: false,
            // What messages and `zeus context` say of it.
            name: format!("{PREFIX}{title:?}"),
            name_span: *at,
            owner: None,
            generics: Vec::new(),
            outer: 0,
            params: Vec::new(),
            ret: None,
            head: name_span.to(*at),
            body: body.clone(),
            span: s.span,
        };
        to.push((title, f));
    }
    left
}

/// Makes a program that runs one of its tests.
fn only_tests(prog: &mut Program) {
    let span = Span::default();
    let write = |kind| Expr { kind, span };
    let call = |name: &str, args| write(ExprKind::Call { name: name.into(), name_span: span, args });
    let line = |kind| Stmt { kind, span };
    let which = call("getenv", vec![write(ExprKind::Str(WHICH.into()))]);
    prog.main = vec![line(StmtKind::Let { name: WHICH.into(), name_span: span, ty: None, value: which })];
    for (i, (_, f)) in prog.tests.iter().enumerate() {
        let which = Box::new(write(ExprKind::Name(WHICH.into())));
        let number = Box::new(write(ExprKind::Str(i.to_string())));
        prog.main.push(line(StmtKind::If {
            cond: write(ExprKind::Bin(BinOp::Eq, which, number)),
            then: vec![line(StmtKind::Expr(Expr { span: f.span, ..call(&f.name, Vec::new()) }))],
            els: Vec::new(),
        }));
    }
    keep(prog);
}

/// The tests are functions of the program.
pub fn keep(prog: &mut Program) {
    prog.fns.extend(prog.tests.drain(..).map(|(_, f)| f));
}

// ---- running them -----------------------------------------------------------

pub struct Wanted<'a> {
    /// Files, and folders to look into.
    pub paths: &'a [&'a str],
    /// Only the tests whose name has this text.
    pub filter: Option<String>,
    pub jobs: usize,
    pub json: bool,
}

struct Test {
    which: usize,
    name: String,
    line: usize,
    outcome: Option<Outcome>,
}

/// How a test went.
struct Outcome {
    error: Option<Failure>,
    output: String,
    time: Duration,
}

struct Failure {
    message: String,
    /// The file, the line and the column.
    at: Option<(String, usize, usize)>,
}

/// A file with tests.
struct Suite {
    path: String,
    tests: Vec<Test>,
    program: PathBuf,
    /// It does not compile: for people, and for tools.
    broken: Option<(String, String)>,
}

/// Every `.zs` file in a folder, except in those that hide or that tools fill,
/// and in links to other folders, which can go round.
pub fn files_in(folder: &Path, to: &mut Vec<PathBuf>) {
    let Ok(entries) = std::fs::read_dir(folder) else { return };
    let mut all: Vec<_> = entries.flatten().map(|e| (e.file_name(), e.file_type())).collect();
    all.sort_by(|a, b| a.0.cmp(&b.0));
    for (name, kind) in all {
        let (path, name) = (folder.join(&name), name.to_string_lossy());
        if kind.is_ok_and(|k| k.is_dir()) {
            if !name.starts_with('.') && !matches!(&*name, "target" | "node_modules") {
                files_in(&path, to);
            }
        } else if name.ends_with(".zs") && path.is_file() {
            to.push(path);
        }
    }
}

fn compile(path: &str, program: PathBuf, filter: Option<&str>, opts: &build::Options) -> Result<Suite, String> {
    let mut suite = Suite { path: path.to_string(), tests: Vec::new(), program, broken: None };
    let colors = diag::in_colors(&std::io::stdout());
    let broken =
        |src: &Sources, diags: &[Diag]| Some((diag::render_all(src, diags, colors), diag::to_json(src, diags)));
    let (src, mut prog, diags) = source::load(path, &Edited::new())?;
    if !diags.is_empty() {
        suite.broken = broken(&src, &diags);
        return Ok(suite);
    }
    for (i, (title, f)) in prog.tests.iter().enumerate() {
        if filter.is_none_or(|part| title.contains(part)) {
            suite.tests.push(Test { which: i, name: title.clone(), line: src.at(f.span.start).1, outcome: None });
        }
    }
    if suite.tests.is_empty() {
        return Ok(suite);
    }
    only_tests(&mut prog);
    match check::check(&src, &prog) {
        Ok(m) => suite.program = build::compile(&m, &src, Path::new(path), &suite.program, opts)?,
        Err(d) => suite.broken = broken(&src, &d),
    }
    Ok(suite)
}

/// Runs one test, in the folder where `zeus` was started.
fn run_one(program: &Path, which: usize) -> Outcome {
    let (out, err) = (program.with_extension(format!("{which}.out")), program.with_extension(format!("{which}.err")));
    let start = Instant::now();
    let ended = (|| {
        let files = (std::fs::File::create(&out)?, std::fs::File::create(&err)?);
        let mut child = Command::new(program)
            .env(WHICH, which.to_string())
            .stdin(Stdio::null())
            .stdout(files.0)
            .stderr(files.1)
            .spawn()?;
        let mut pause = Duration::from_micros(100);
        loop {
            if let Some(status) = child.try_wait()? {
                return Ok(Some(status));
            }
            if start.elapsed() > LONGEST {
                child.kill()?;
                child.wait()?;
                return Ok(None);
            }
            std::thread::sleep(pause);
            pause = (pause * 2).min(Duration::from_millis(10));
        }
    })();
    let time = start.elapsed();
    let read = |p: &Path| std::fs::read(p).map_or(String::new(), |b| String::from_utf8_lossy(&b).into_owned());
    let (output, said) = (read(&out), read(&err));
    let _ = (std::fs::remove_file(&out), std::fs::remove_file(&err));
    let error = match ended {
        Ok(Some(status)) if status.success() => None,
        Ok(Some(status)) if said.is_empty() => Some(match status.code().filter(|c| cfg!(not(windows)) || *c >= 0) {
            Some(code) => format!("the test left with `exit({code})`"),
            None => format!("the test was stopped by the system ({status})"),
        }),
        Ok(Some(_)) => Some(said.trim_end().to_string()),
        Ok(None) => Some(format!("the test did not end in {} seconds", LONGEST.as_secs())),
        Err(e) => {
            let e: std::io::Error = e;
            Some(format!("cannot run the test: {e}"))
        }
    };
    Outcome { error: error.map(failure), output, time }
}

/// What the runtime says when a program stops: a message, then its place on a
/// line of its own.
fn failure(said: String) -> Failure {
    let said = said.strip_prefix("error: ").map_or(said.clone(), str::to_string);
    let place = said.rsplit_once("\n  --> ").and_then(|(message, place)| {
        let mut parts = place.rsplitn(3, ':');
        let (column, line) = (parts.next()?.parse().ok()?, parts.next()?.parse().ok()?);
        Some((message.to_string(), (parts.next()?.to_string(), line, column)))
    });
    match place {
        Some((message, at)) => Failure { message, at: Some(at) },
        None => Failure { message: said, at: None },
    }
}

/// Does the work of `todo` on several threads.
fn on_threads(threads: usize, todo: usize, work: impl Fn(usize) + Sync) {
    let next = AtomicUsize::new(0);
    std::thread::scope(|s| {
        for _ in 0..threads.min(todo) {
            s.spawn(|| {
                loop {
                    let i = next.fetch_add(1, Ordering::Relaxed);
                    if i >= todo {
                        return;
                    }
                    work(i);
                }
            });
        }
    });
}

/// Compiles the files and runs their tests. Did all of them pass?
pub fn run(wanted: &Wanted, opts: &build::Options) -> Result<bool, String> {
    let start = Instant::now();
    let mut paths = Vec::new();
    for p in wanted.paths {
        let path = Path::new(p);
        if path.is_dir() {
            let mut found = Vec::new();
            files_in(path, &mut found);
            // Most files have no tests, and need no reading in full.
            found.retain(|p| std::fs::read_to_string(p).is_ok_and(|t| t.contains("test(") || t.contains("it(")));
            paths.extend(found.iter().map(|p| source::shown(p.strip_prefix("./").unwrap_or(p))));
        } else {
            paths.push(p.to_string());
        }
    }
    let dir = build::Scratch::new()?;
    let made: Vec<Mutex<Option<Result<Suite, String>>>> = paths.iter().map(|_| Mutex::new(None)).collect();
    on_threads(wanted.jobs, paths.len(), |i| {
        let program = dir.0.join(i.to_string()).with_extension(std::env::consts::EXE_EXTENSION);
        let suite = compile(&paths[i], program, wanted.filter.as_deref(), opts);
        *made[i].lock().unwrap_or_else(|e| e.into_inner()) = Some(suite);
    });
    let mut suites = Vec::new();
    for m in made {
        suites.extend(m.into_inner().unwrap_or_else(|e| e.into_inner()).transpose()?);
    }
    let all: Vec<(usize, usize)> = (0..suites.len())
        .filter(|&s| suites[s].broken.is_none())
        .flat_map(|s| (0..suites[s].tests.len()).map(move |t| (s, t)))
        .collect();
    let done: Vec<Mutex<Option<Outcome>>> = all.iter().map(|_| Mutex::new(None)).collect();
    on_threads(wanted.jobs, all.len(), |i| {
        let suite = &suites[all[i].0];
        let outcome = run_one(&suite.program, suite.tests[all[i].1].which);
        *done[i].lock().unwrap_or_else(|e| e.into_inner()) = Some(outcome);
    });
    for ((s, t), d) in all.into_iter().zip(done) {
        suites[s].tests[t].outcome = d.into_inner().unwrap_or_else(|e| e.into_inner());
    }
    let failed = suites.iter().flat_map(|s| &s.tests).filter(|t| t.failed().is_some()).count();
    let broken = suites.iter().filter(|s| s.broken.is_some()).count();
    let count: usize = suites.iter().filter(|s| s.broken.is_none()).map(|s| s.tests.len()).sum();
    if wanted.json {
        println!("{}", to_json(&suites, failed == 0 && broken == 0 && count > 0));
    } else {
        suites.iter().for_each(show);
        let s = |n: usize| if n == 1 { "" } else { "s" };
        let mut end =
            if count == 0 && broken == 0 { "no test found".into() } else { format!("{count} test{}", s(count)) };
        if failed > 0 {
            end.push_str(&format!(", {failed} failed"));
        }
        if broken > 0 {
            end.push_str(&format!(", {broken} file{} did not compile", s(broken)));
        }
        println!("{end}, in {} ms", start.elapsed().as_millis());
    }
    Ok(failed == 0 && broken == 0 && count > 0)
}

impl Test {
    fn failed(&self) -> Option<&Failure> {
        self.outcome.as_ref()?.error.as_ref()
    }
}

fn show(s: &Suite) {
    if let Some((text, _)) = &s.broken {
        println!("FAIL {}\n\n{text}", s.path);
        return;
    }
    if s.tests.is_empty() {
        return;
    }
    let failed = s.tests.iter().filter(|t| t.failed().is_some()).count();
    let n = s.tests.len();
    let tests = format!("{n} test{}", if n == 1 { "" } else { "s" });
    match failed {
        0 => println!("ok   {} ({tests})", s.path),
        _ => println!("FAIL {} ({tests}, {failed} failed)", s.path),
    }
    for t in &s.tests {
        let Some(o) = &t.outcome else { continue };
        if o.error.is_none() && o.output.is_empty() {
            continue;
        }
        println!("\n  {}", t.name);
        o.output.lines().for_each(|l| println!("    | {l}"));
        if let Some(f) = &o.error {
            f.message.lines().for_each(|l| println!("    {l}"));
            if let Some((file, line, column)) = &f.at {
                println!("    --> {file}:{line}:{column}");
                let text = std::fs::read_to_string(file).unwrap_or_default();
                if let Some(text) = text.lines().nth(line.saturating_sub(1)) {
                    println!("    {line} | {}", text.trim());
                }
            }
        }
    }
    if s.tests.iter().any(|t| t.outcome.as_ref().is_some_and(|o| o.error.is_some() || !o.output.is_empty())) {
        println!();
    }
}

fn to_json(suites: &[Suite], ok: bool) -> String {
    let file = |s: &Suite| {
        let one = |t: &Test| {
            let Some(o) = &t.outcome else { return String::new() };
            let mut out = format!(
                "{{\"name\":{},\"line\":{},\"ok\":{},\"ms\":{:.3},\"output\":{}",
                json_str(&t.name),
                t.line,
                o.error.is_none(),
                o.time.as_secs_f64() * 1000.0,
                json_str(&o.output)
            );
            if let Some(f) = &o.error {
                out.push_str(&format!(",\"error\":{{\"message\":{}", json_str(&f.message)));
                if let Some((file, line, column)) = &f.at {
                    out.push_str(&format!(",\"file\":{},\"line\":{line},\"column\":{column}", json_str(file)));
                }
                out.push('}');
            }
            out + "}"
        };
        if let Some((_, errors)) = &s.broken {
            return format!("{{\"file\":{},\"check\":{errors},\"tests\":[]}}", json_str(&s.path));
        }
        let tests: Vec<String> = s.tests.iter().map(one).collect();
        format!("{{\"file\":{},\"tests\":[{}]}}", json_str(&s.path), tests.join(","))
    };
    let files: Vec<String> = suites.iter().map(file).collect();
    format!("{{\"ok\":{ok},\"files\":[{}]}}", files.join(","))
}
