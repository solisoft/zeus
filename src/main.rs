mod around;
mod ast;
mod build;
mod builtins;
mod cache;
mod card;
mod check;
mod codegen;
mod context;
mod debug;
mod diag;
mod editor;
mod even;
mod fmt;
mod grids;
mod held;
mod ir;
#[cfg(test)]
mod itself;
mod json;
mod lexer;
mod lsp;
mod maths;
mod natives;
mod parser;
mod places;
mod source;
mod spirv;
mod sums;
mod tests;
mod tiles;
mod uses;
mod wasm;
mod writes;

use std::env::consts::{DLL_SUFFIX, EXE_EXTENSION};
use std::path::{Path, PathBuf};
use std::process::ExitCode;

use diag::Diag;
use source::{Edited, Sources};

const USAGE: &str = "zeus — a compiled sibling of Soli for low-level work

  zeus run FILE.zs [ARGUMENTS]     compile and run
  zeus build FILE.zs [-o OUT]      compile to an executable
  zeus build FILE.zs --lib         compile to a shared library, with its C
                                   header and a JSON manifest beside it
  zeus build FILE.zs --wasm        compile to WebAssembly, with a JavaScript
                                   module beside it that loads it
  zeus test [PATH...]              run the tests of these files and folders,
                                   or of all that is in this one
  zeus check FILE.zs [--json]      report errors, without compiling
  zeus fix FILE.zs                 apply the corrections that are safe
  zeus fmt FILE.zs... [--check]    put spaces, indentation and empty lines in
                                   order, or only name the files to change
  zeus context FILE.zs NAME [--json]
                                   what is needed to change one function
  zeus lsp                         the language server, for an editor

Options of test:
  --filter TEXT   only the tests whose name has this text
  --jobs N        how many run at the same time (one for each core)
  --json          what happened, for a tool

Options of run, build and test:
  --wrap       integer overflow wraps instead of stopping the program
  --native     use every instruction of this processor (not portable)
  -g           keep the lines and the variables for a debugger or a profiler
  -O0          do not optimise: every variable can be read, and it runs slowly
  --emit-ir    print the LLVM IR and stop
";

/// A program and what it is once checked, or its mistakes.
type Front = (Sources, Result<ir::Module, Vec<Diag>>);

/// Reads and checks a program, and its tests if they are wanted.
fn front(file: &str, edited: &Edited, tested: bool) -> Result<Front, String> {
    let (src, mut prog, diags) = source::load(file, edited)?;
    if !diags.is_empty() {
        return Ok((src, Err(diags)));
    }
    if tested {
        tests::keep(&mut prog);
    }
    let module = check::check(&src, &prog);
    Ok((src, module))
}

fn report(src: &Sources, diags: &[Diag]) {
    eprintln!("{}", diag::render_all(src, diags, diag::in_colors(&std::io::stderr())));
    let n = diags.len();
    eprintln!("{n} error{}", if n == 1 { "" } else { "s" });
}

/// Applies the safe fixes of one pass, last one first so offsets stay true.
fn apply(src: &Sources, diags: &[Diag], edited: &mut Edited) -> usize {
    let mut fixes: Vec<_> = diags.iter().filter_map(|d| d.fix.as_deref()).filter(|f| f.safe).collect();
    fixes.sort_by_key(|f| std::cmp::Reverse(f.span.start));
    let (mut limit, mut n, mut last) = (usize::MAX, 0, None);
    for f in fixes {
        if f.span.end <= limit {
            let i = src.file(f.span.start);
            let file = &src.files[i];
            let text = edited.entry(file.real.clone()).or_default();
            if last.replace(i) != Some(i) {
                *text = src.text[src.range(i)].to_string();
            }
            text.replace_range(f.span.start - file.start..f.span.end - file.start, &f.replacement);
            limit = f.span.start;
            n += 1;
        }
    }
    n
}

/// Applies the safe fixes until there are none, and says how many there were.
fn fix(file: &str, edited: &mut Edited) -> Result<(Front, usize), String> {
    let (mut src, mut checked) = front(file, edited, true)?;
    let mut total = 0;
    while let Err(d) = &checked {
        let n = apply(&src, d, edited);
        if n == 0 {
            break;
        }
        total += n;
        (src, checked) = front(file, edited, true)?;
    }
    Ok(((src, checked), total))
}

/// Lays out each file, or names the ones that are not.
fn fmt(files: &[&str], check: bool) -> Result<ExitCode, String> {
    let mut ok = true;
    for file in files {
        let src = source::one(file)?;
        let text = &src.text[src.range(0)];
        let tokens = lexer::lex(&src.text, src.range(0));
        // Only a program that can be read has a layout.
        let tokens = match tokens.and_then(|t| parser::parse(t.clone()).map(|_| t)) {
            Ok(t) => t,
            Err(d) => {
                report(&src, &[d]);
                ok = false;
                continue;
            }
        };
        let new = fmt::format(text, &tokens).ok_or(format!("cannot lay out {file}. This is a bug in Zeus."))?;
        if new != *text {
            println!("{file}");
            if check {
                ok = false;
            } else {
                build::write(Path::new(file), &new)?;
            }
        }
    }
    Ok(if ok { ExitCode::SUCCESS } else { ExitCode::FAILURE })
}

/// What follows the file of `zeus run` is for the program, from the first word
/// that is not an option of `zeus`. After `--`, everything is.
fn arguments(args: &mut Vec<String>) -> Vec<String> {
    const OPTIONS: [&str; 5] = ["--wrap", "--native", "-g", "-O0", "--emit-ir"];
    let words = |a: &String| !a.starts_with('-');
    let Some(run) = args.iter().position(words).filter(|i| args[*i] == "run") else { return Vec::new() };
    let Some(file) = args[run + 1..].iter().position(words).map(|i| run + 1 + i) else { return Vec::new() };
    let options = args[file + 1..].iter().take_while(|a| OPTIONS.contains(&a.as_str())).count();
    let mut rest = args.split_off(file + 1 + options);
    if rest.first().is_some_and(|a| a == "--") {
        rest.remove(0);
    }
    rest
}

fn run() -> Result<ExitCode, String> {
    let mut args: Vec<String> = std::env::args().skip(1).collect();
    let given = arguments(&mut args);
    let mut flag = |name: &str| {
        let at = args.iter().position(|a| a == name);
        at.map(|i| args.remove(i)).is_some()
    };
    let (json, wrap, native) = (flag("--json"), flag("--wrap"), flag("--native"));
    let (lib, emit, debug, wasm) = (flag("--lib"), flag("--emit-ir"), flag("-g"), flag("--wasm"));
    let fast = !flag("-O0");
    let only_check = flag("--check");
    let mut option = |name: &str, what: &str| {
        let Some(i) = args.iter().position(|a| a == name) else { return Ok(None) };
        if i + 1 >= args.len() {
            return Err(format!("`{name}` needs {what}"));
        }
        let value = args.remove(i + 1);
        args.remove(i);
        Ok(Some(value))
    };
    let out = option("-o", "a file name")?.map(PathBuf::from);
    if let Some(folder) = out.as_ref().filter(|out| out.is_dir()) {
        return Err(format!("`{}` is a folder: `-o` needs the name of a file", folder.display()));
    }
    let filter = option("--filter", "a text")?;
    let jobs = option("--jobs", "a number")?;
    if let Some(a) = args.iter().find(|a| a.starts_with('-') && !matches!(a.as_str(), "--help" | "-h" | "--version")) {
        return Err(format!("unknown option `{a}`\n\n{USAGE}"));
    }
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    let tests = args.first() == Some(&"test");
    if !tests && (filter.is_some() || jobs.is_some()) {
        return Err("`--filter` and `--jobs` are options of `zeus test`".into());
    }
    if tests && (lib || wasm || emit || only_check || out.is_some()) {
        return Err(format!("`zeus test` does not have this option\n\n{USAGE}"));
    }
    let (cmd, file, rest) = match args.as_slice() {
        ["--version"] => {
            println!("zeus {}", env!("CARGO_PKG_VERSION"));
            return Ok(ExitCode::SUCCESS);
        }
        [] | ["--help" | "-h" | "help"] => {
            print!("{USAGE}");
            return Ok(ExitCode::SUCCESS);
        }
        ["lsp"] => {
            lsp::serve();
            return Ok(ExitCode::SUCCESS);
        }
        ["fmt", files @ ..] if !files.is_empty() => return fmt(files, only_check),
        ["test", paths @ ..] => {
            let cores = std::thread::available_parallelism().map_or(1, |n| n.get());
            let jobs = match jobs {
                Some(n) => n.parse().ok().filter(|n| *n > 0).ok_or("`--jobs` needs a number from 1")?,
                None => cores,
            };
            let paths = if paths.is_empty() { &["."][..] } else { paths };
            let opts = build::Options { overflow: !wrap, native, lib: false, debug, fast };
            let passed = tests::run(&tests::Wanted { paths, filter, jobs, json }, &opts)?;
            return Ok(if passed { ExitCode::SUCCESS } else { ExitCode::FAILURE });
        }
        [cmd @ ("run" | "build" | "check" | "fix" | "context"), file, rest @ ..] => (*cmd, *file, rest),
        [cmd @ ("run" | "build" | "check" | "fix" | "fmt" | "context")] => {
            return Err(format!("`zeus {cmd}` needs a file"));
        }
        [cmd, ..] => return Err(format!("unknown command `{cmd}`\n\n{USAGE}")),
    };
    if rest.len() != (cmd == "context") as usize {
        return Err(format!("wrong number of arguments for `zeus {cmd}`\n\n{USAGE}"));
    }
    if wasm && (cmd != "build" || lib || native) {
        return Err("`--wasm` is an option of `zeus build`, without `--lib` or `--native`".into());
    }
    let path = Path::new(file);
    let (src, checked) = if cmd == "fix" {
        let mut edited = Edited::new();
        let (front, total) = fix(file, &mut edited)?;
        for (path, text) in &edited {
            build::write(path, text)?;
        }
        println!("{total} correction{} applied", if total == 1 { "" } else { "s" });
        front
    } else {
        front(file, &Edited::new(), matches!(cmd, "check" | "context"))?
    };
    if cmd == "check" && json {
        let diags = checked.as_ref().err().map_or(&[][..], |d| d);
        println!("{}", diag::to_json(&src, diags));
        return Ok(if diags.is_empty() { ExitCode::SUCCESS } else { ExitCode::FAILURE });
    }
    let module = match checked {
        Ok(m) => m,
        Err(d) => {
            report(&src, &d);
            return Ok(ExitCode::FAILURE);
        }
    };
    let opts = build::Options { overflow: !wrap, native, lib, debug, fast };
    match cmd {
        "context" => {
            let name = rest[0];
            let text = context::context(&module, &src, name, json)
                .ok_or_else(|| format!("there is no function `{name}` in {file}"))?;
            println!("{}", text.trim_end());
        }
        "run" | "build" if emit => {
            let threads = wasm && writes::uses_threads(&module);
            let options = codegen::Options { overflow: !wrap, debug, fast, wasm, threads };
            print!("{}", codegen::generate(&module, &src, &options));
        }
        "run" => {
            let dir = build::Scratch::new()?;
            let exe = dir.0.join("program").with_extension(EXE_EXTENSION);
            let exe = build::compile(&module, &src, path, &exe, &build::Options { lib: false, ..opts })?;
            let status =
                std::process::Command::new(&exe).args(&given).status().map_err(|e| format!("cannot run it: {e}"))?;
            // The system stops a program with a number below 0 on Windows, and
            // without one elsewhere.
            return Ok(match status.code().filter(|c| cfg!(not(windows)) || *c >= 0) {
                Some(c) => ExitCode::from(c as u8),
                None => {
                    eprintln!("error: the program was stopped by the system ({status})");
                    ExitCode::FAILURE
                }
            });
        }
        "build" => {
            let name = build::module_name(path);
            let default = if wasm {
                path.with_extension("js")
            } else if lib {
                path.with_file_name(format!("lib{name}{}", DLL_SUFFIX))
            } else {
                path.with_extension(EXE_EXTENSION)
            };
            let mut out = out.unwrap_or(default);
            // Windows only starts a file with an extension.
            if cfg!(windows) && !wasm && !lib && out.extension().is_none() {
                out.set_extension(EXE_EXTENSION);
            }
            if wasm {
                build::compile_wasm(&module, &src, &out, &opts)?;
            } else {
                build::compile_to(&module, &src, path, &out, &opts)?;
            }
            println!("{}", out.display());
        }
        _ => {}
    }
    Ok(ExitCode::SUCCESS)
}

/// The C library of Linux gives each thread a heap of its own, which grows by
/// small steps: a check would take a fifth more time.
fn one_heap() {
    #[cfg(all(target_os = "linux", target_env = "gnu"))]
    {
        unsafe extern "C" {
            safe fn mallopt(what: i32, value: i32) -> i32;
        }
        const M_ARENA_MAX: i32 = -8;
        mallopt(M_ARENA_MAX, 1);
    }
}

/// Room for a program as deep as `parser::DEEPEST` allows.
const STACK: usize = 256 << 20;

fn main() -> ExitCode {
    let work = || {
        run().unwrap_or_else(|e| {
            eprintln!("zeus: {e}");
            ExitCode::FAILURE
        })
    };
    one_heap();
    match std::thread::Builder::new().stack_size(STACK).spawn(work) {
        Ok(t) => t.join().unwrap_or(ExitCode::from(101)),
        Err(_) => work(),
    }
}
