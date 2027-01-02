//! Runs the `zeus` binary on the programs beside this file.
//!
//! - `bad/`: programs the checker refuses. A line that ends with `#! E0301`
//!   must get exactly that error, and no other line may get one. Text between
//!   backquotes after the code is the correction to suggest.
//! - `fail/`: programs that stop while running, with the message on line 1.
//! - `fmt/`: programs without layout, and their `.out` with it.
//! - `past/`: the programs of past versions, which still give the same answers.
//! - `spec/`: the grammar of the specification, compared with the compiler.
//! - `random/`: makers of random programs, and what to compare them with.
//! - `run/`: programs that only Zeus runs. The `.out` file is the answer.
//!   What they import is in `parts/`.
//! - `system/`: programs that use files, the input and the arguments.
//! - `soli/`: programs that mean the same in Soli and in Zeus. The `.out` file
//!   is the answer, and Soli is asked too when it is installed.
//! - `turns/`: loops at the largest numbers, which `--wrap` would let go on.
//! - `units/`: files of tests for `zeus test`. Those of `passes.zs` pass in Soli
//!   too, and `more/fails.out` is what the command says of the others.

use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::process::{Command, Output, Stdio};
use std::time::{Duration, Instant};

/// The compiler, with a cache that is not the user's.
fn compiler() -> Command {
    let mut c = Command::new(env!("CARGO_BIN_EXE_zeus"));
    c.env("XDG_CACHE_HOME", env!("CARGO_TARGET_TMPDIR"));
    c
}
fn zeus(args: &[&str]) -> Output {
    compiler().current_dir(env!("CARGO_MANIFEST_DIR")).args(args).output().expect("zeus starts")
}
/// The same, for a program that asks for `ZEUS`.
fn compiler_for(c: &mut Command) -> &mut Command {
    c.env("ZEUS", env!("CARGO_BIN_EXE_zeus"))
        .env("PYTHONUTF8", "1")
        .env("XDG_CACHE_HOME", env!("CARGO_TARGET_TMPDIR"))
        .env("PYTHONDONTWRITEBYTECODE", "1")
}
fn text(b: &[u8]) -> String {
    String::from_utf8_lossy(b).into_owned()
}
/// What a program in C says: its lines end as those of the system do.
fn said(out: &Output) -> String {
    (text(&out.stdout) + &text(&out.stderr)).replace("\r\n", "\n")
}
fn root(p: &str) -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join(p)
}
fn read(p: impl AsRef<Path>) -> String {
    std::fs::read_to_string(p.as_ref()).unwrap_or_else(|e| panic!("{}: {e}", p.as_ref().display()))
}

const PYTHON: &str = if cfg!(windows) { "python" } else { "python3" };

fn python(args: &[&str], folder: &Path) -> Output {
    Command::new(PYTHON)
        .current_dir(folder)
        .envs([("PYTHONPATH", root("python").as_os_str()), ("PYTHONDONTWRITEBYTECODE", "1".as_ref())])
        .env("PYTHONUTF8", "1")
        .args(args)
        .output()
        .expect("python3 starts")
}
fn has_python() -> bool {
    // Windows has a `python` that only says where to find one.
    let found = Command::new(PYTHON).arg("--version").output().is_ok_and(|o| o.status.success());
    if !found {
        eprintln!("python3 is not installed: python/zeus.py is not tested");
    }
    found
}

/// A folder for one test, removed with it.
struct Temp(PathBuf);
impl Temp {
    fn new(name: &str) -> Temp {
        let p = std::env::temp_dir().join(format!("zeus-test-{name}-{}", std::process::id()));
        std::fs::create_dir_all(&p).unwrap();
        Temp(p)
    }
    fn file(&self, name: &str) -> String {
        self.0.join(name).display().to_string()
    }
    fn lib(&self, name: &str) -> String {
        self.file(&format!("lib{name}{}", std::env::consts::DLL_SUFFIX))
    }
}
impl Drop for Temp {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// Runs `test` on every program of a folder, all at once, and reports every
/// one that fails.
fn each(dir: &str, test: impl Fn(&str) -> Result<(), String> + Sync) {
    let mut files: Vec<String> = std::fs::read_dir(root(dir))
        .unwrap()
        .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
        .filter(|n| n.ends_with(".zs"))
        .map(|n| format!("{dir}/{n}"))
        .collect();
    files.sort();
    assert!(!files.is_empty());
    let failed: Vec<String> = std::thread::scope(|s| {
        let runs: Vec<_> = files.iter().map(|f| (f, s.spawn(|| test(f)))).collect();
        runs.into_iter().filter_map(|(f, r)| r.join().unwrap().err().map(|e| format!("{f}: {e}"))).collect()
    });
    assert!(failed.is_empty(), "\n{}", failed.join("\n"));
}

fn same(what: &str, got: &str, want: &str) -> Result<(), String> {
    if got == want { Ok(()) } else { Err(format!("{what}\n--- got\n{got}\n--- expected\n{want}")) }
}

#[test]
fn refuses_bad_programs() {
    each("tests/bad", |f| {
        let mut want: Vec<(usize, String)> = Vec::new();
        let mut fixes: Vec<String> = Vec::new();
        for (i, l) in read(root(f)).lines().enumerate() {
            let codes = l.split_once("#! ").map_or("", |(_, c)| c);
            let (codes, fix) = codes.split_once('`').unwrap_or((codes, ""));
            fixes.extend(fix.strip_suffix('`').map(|f| format!("\"replacement\":\"{f}\"")));
            want.extend(codes.split_whitespace().map(|c| (i + 1, c.to_string())));
        }
        let out = zeus(&["check", f, "--json"]);
        let json = text(&out.stdout);
        let mut got: Vec<(usize, String)> = Vec::new();
        for d in json.split("{\"code\":\"").skip(1) {
            let line = d.split("\"line\":").nth(1).and_then(|s| s.split(',').next()).unwrap_or("0");
            got.push((line.parse().unwrap(), d[..5].to_string()));
        }
        got.sort();
        want.sort();
        if out.status.success() || want.is_empty() {
            return Err("nothing was refused, or nothing was expected".into());
        }
        if let Some(f) = fixes.iter().find(|f| !json.contains(f.as_str())) {
            return Err(format!("no {f} in {json}"));
        }
        same("errors differ", &format!("{got:?}"), &format!("{want:?}"))
    });
}

#[test]
fn stops_on_runtime_errors() {
    each("tests/fail", |f| {
        let src = read(root(f));
        let want = src.lines().next().and_then(|l| l.strip_prefix("# fails: ")).ok_or("line 1 has no message")?;
        let (msg, at) = want.rsplit_once(" at ").ok_or("line 1 has no position")?;
        let out = zeus(&["run", f]);
        same("message differs", &text(&out.stderr), &format!("error: {msg}\n  --> {f}:{at}\n"))?;
        same("exit status differs", &format!("{:?}", out.status.code()), "Some(1)")
    });
}

/// The output of a program, whatever the options.
fn prints(f: &str, want: &str) -> Result<(), String> {
    for extra in [&[][..], &["--wrap"], &["--native"], &["-g"], &["-g", "-O0"]] {
        let out = zeus(&[&["run", f], extra].concat());
        same(&format!("zeus {extra:?}"), &(text(&out.stdout) + &text(&out.stderr)), want)?;
    }
    Ok(())
}

#[test]
fn runs_programs() {
    each("tests/run", |f| prints(f, &read(root(f).with_extension("out"))));
}

/// A loop that checks once for all its turns stops where it would otherwise.
#[test]
fn stops_at_the_right_turn() {
    each("tests/turns", |f| {
        for extra in [&[][..], &["-O0"], &["--native"], &["-g"]] {
            let out = zeus(&[&["run", f], extra].concat());
            let want = read(root(f).with_extension("out"));
            same(&format!("zeus {extra:?}"), &(text(&out.stdout) + &text(&out.stderr)), &want)?;
        }
        Ok(())
    });
}

/// Every program that a past version ran, and the hosts that it had.
#[test]
fn keeps_its_word() {
    if has_python() {
        let out = compiler_for(Command::new(PYTHON).arg(root("tests/past/past.py"))).output().unwrap();
        assert!(out.status.success(), "{}{}", text(&out.stdout), text(&out.stderr));
    }
}

/// The grammar of the specification and the compiler read the same programs.
#[test]
fn follows_its_grammar() {
    if has_python() {
        let out = compiler_for(Command::new(PYTHON).arg(root("tests/spec/grammar.py"))).output().unwrap();
        assert!(out.status.success(), "{}{}", text(&out.stdout), text(&out.stderr));
    }
}

/// A few programs of each kind that `tests/random` makes, always the same ones.
/// Every night, the CI makes thousands of others.
#[test]
fn survives_random_programs() {
    if cfg!(windows) || !has_python() {
        return;
    }
    let tmp = Temp::new("random");
    let out = compiler_for(&mut Command::new(PYTHON))
        .arg(root("tests/random/run.py"))
        .args(["--first", "1", "--count", "8", "--seconds", "60", "--keep"])
        .arg(&tmp.0)
        .output()
        .unwrap();
    assert!(out.status.success(), "{}{}", text(&out.stdout), text(&out.stderr));
}

#[test]
fn agrees_with_soli() {
    let tmp = Temp::new("soli");
    let soli = Command::new("soli").arg("--version").output().is_ok();
    if !soli {
        eprintln!("soli is not installed: compared with the recorded output only");
    }
    // What the programs import, in Soli's files.
    let in_soli = |from: &Path, to: &str| {
        std::fs::write(to, read(from).replace(".zs\"", ".sl\"")).unwrap();
    };
    std::fs::create_dir_all(tmp.0.join("parts/deep")).unwrap();
    for part in ["parts/shapes", "parts/words", "parts/deep/units"] {
        in_soli(&root(&format!("tests/soli/{part}.zs")), &tmp.file(&format!("{part}.sl")));
    }
    each("tests/soli", |f| {
        let want = read(root(f).with_extension("out"));
        prints(f, &want)?;
        if soli {
            let copy = tmp.file(&f.replace('/', "_").replace(".zs", ".sl"));
            in_soli(&root(f), &copy);
            let out = Command::new("soli").arg(&copy).output().unwrap();
            same("soli", &text(&out.stdout), &want)?;
        }
        Ok(())
    });
}

/// Runs a program in a folder of its own, with files to make there.
fn in_folder(program: &mut Command, folder: &Path, input: &str) -> Output {
    std::fs::create_dir_all(folder).unwrap();
    std::fs::write(folder.join("input"), input).unwrap();
    let input = std::fs::File::open(folder.join("input")).unwrap();
    program.current_dir(folder).env("ZEUS_TEST", "a b").env_remove("ZEUS_NOPE").stdin(input);
    program.output().unwrap()
}

#[test]
fn uses_the_system() {
    let tmp = Temp::new("system");
    let given = ["x", "y z", "--wrap"];
    let input = "Ada\n\n1\n2\r\n3";
    let want = read(root("tests/system/both.out"));
    for (i, extra) in ["", "-O0", "-g"].iter().enumerate() {
        let exe = tmp.file("both");
        let args = ["build", "tests/system/both.zs", "-o", &exe, extra];
        let out = zeus(&args[..if extra.is_empty() { 4 } else { 5 }]);
        assert!(out.status.success(), "{}", text(&out.stderr));
        let out = in_folder(Command::new(&exe).args(given), &tmp.0.join(i.to_string()), input);
        assert_eq!(text(&out.stdout) + &text(&out.stderr), want, "{extra}");
    }
    // What follows the file is for the program, and so is all that follows `--`.
    let file = root("tests/system/both.zs").display().to_string();
    for (folder, args) in [("run", &["run", "-O0", &file][..]), ("dashes", &["run", &file, "-O0", "--"])] {
        let out = in_folder(compiler().args(args).args(given), &tmp.0.join(folder), input);
        assert_eq!(text(&out.stdout) + &text(&out.stderr), want, "{args:?}");
    }
    if Command::new("soli").arg("--version").output().is_ok() {
        let copy = tmp.file("both.sl");
        std::fs::copy(&file, &copy).unwrap();
        let out = in_folder(Command::new("soli").arg(&copy).args(given), &tmp.0.join("soli"), input);
        assert_eq!(text(&out.stdout) + &text(&out.stderr), want, "soli");
    }

    let exe = tmp.file("only");
    let out = zeus(&["build", "tests/system/only.zs", "-o", &exe]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    let out = in_folder(&mut Command::new(&exe), &tmp.0.join("alone"), "a\n\nb\nc\nd\n");
    assert_eq!(text(&out.stdout) + &text(&out.stderr), read(root("tests/system/only.out")));
    assert_eq!(out.status.code(), Some(7));
}

#[test]
fn starts_other_programs() {
    let tmp = Temp::new("starts");
    let exe = tmp.file(if cfg!(windows) { "starts.exe" } else { "starts" });
    let out = zeus(&["build", "tests/system/starts.zs", "-o", &exe]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    // One file for both outputs: what was printed before a program starts comes
    // before what this program writes.
    let both = tmp.file("both.txt");
    let to = std::fs::File::create(&both).unwrap();
    let status = Command::new(&exe).arg(&exe).stdout(to.try_clone().unwrap()).stderr(to).status().unwrap();
    assert!(status.success());
    assert_eq!(read(&both), read(root("tests/system/starts.out")));
}

#[test]
fn runs_tests() {
    let with = |args: &[&str]| {
        let out = zeus(&[&["test"], args].concat());
        assert_eq!(text(&out.stderr), "", "{args:?}");
        // The last line says how long it took.
        let said = text(&out.stdout);
        let said = said.trim_end().rsplit_once(", in ").map_or(said.clone(), |(before, _)| before.to_string());
        (said + "\n", out.status.success())
    };
    let want = read(root("tests/units/more/fails.out"));
    for extra in [&[][..], &["-O0"], &["-g"], &["--jobs", "1"]] {
        let (said, passed) = with(&[&["tests/units"], extra].concat());
        same("zeus test", &said, &want).unwrap_or_else(|e| panic!("{extra:?}: {e}"));
        assert!(!passed);
    }
    let (said, passed) = with(&["tests/units/passes.zs", "--filter", "half"]);
    assert_eq!((said.as_str(), passed), ("ok   tests/units/passes.zs (3 tests)\n3 tests\n", true));
    let (said, passed) = with(&["tests/units", "--filter", "nothing like this"]);
    assert_eq!((said.as_str(), passed), ("no test found\n", false));

    let out = zeus(&["test", "tests/units/more", "--json", "--filter", "eq"]);
    let said = text(&out.stdout);
    let place = r#""file":"tests/units/more/fails.zs","line":24,"column":3"#;
    let error = format!(r#""output":"before\n","error":{{"message":"expected 4, got 3",{place}}}"#);
    assert!(said.contains(&error) && said.starts_with(r#"{"ok":false,"files":[{"file":"#), "{said}");
    let out = zeus(&["test", "tests/bad/tests.zs", "--json"]);
    assert!(text(&out.stdout).contains(r#""check":{"file":"tests/bad/tests.zs","ok":false,"diagnostics":["#));

    // A program runs without its tests, and even without checking them.
    let out = zeus(&["run", "tests/units/more/fails.zs"]);
    assert_eq!(text(&out.stdout), "a program does not run with its tests\n");
    let out = zeus(&["context", "tests/units/passes.zs", "add"]);
    assert!(
        text(&out.stdout).contains("# called by: test \"numbers and values adds two numbers\""),
        "{}",
        text(&out.stdout)
    );

    if Command::new("soli").arg("--version").output().is_ok() {
        let tmp = Temp::new("units");
        std::fs::copy(root("tests/units/passes.zs"), tmp.file("passes_spec.sl")).unwrap();
        std::fs::write(tmp.file(".env.test"), "").unwrap();
        let args = ["test", "--no-coverage", "--strict", "passes_spec.sl"];
        let out = Command::new("soli").current_dir(&tmp.0).args(args).output().unwrap();
        assert!(out.status.success(), "{}{}", text(&out.stdout), text(&out.stderr));
    }
}

/// The compiler in Zeus answers as this one does: the same words, and the same code
/// when something is wrong.
#[test]
#[cfg(unix)]
fn answers_like_the_one_in_zeus() {
    let tmp = Temp::new("answers");
    let exe = tmp.file("zeus-in-zeus");
    let out = zeus(&["build", "compiler/main.zs", "-o", &exe]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    let odd = "test(\"leaves\") do\n  exit(3)\nend\n\nit(\"says much\") do\n  System.warn(\"a word\")\n  \
               print(\"é\\ttab\")\n  throw \"two\\nlines\"\nend\n\ndef deep(n: Int) -> Int\n  deep(n + 1) + 1\nend\n\n\
               test(\"goes too deep\") do\n  print(deep(0))\nend\n";
    for (file, source) in [
        ("with space/odd.zs", odd),
        ("with space/target/no.zs", odd),
        (".hidden/no.zs", odd),
        // In the order of a folder, `a` comes before `a.zs`.
        ("a/z.zs", "test(\"a\") do\n  assert(true)\nend\n"),
        ("a.zs", "test(\"a\") do\n  assert(true)\nend\n"),
        ("bad.zs", "test(\"a\") do\n  assert(x)\nend\n"),
    ] {
        std::fs::create_dir_all(Path::new(&tmp.file(file)).parent().unwrap()).unwrap();
        std::fs::write(tmp.file(file), source).unwrap();
    }
    let all = tmp.0.to_string_lossy().into_owned();
    let run = |exe: &str, args: &[&str]| {
        let mut zeus = Command::new(exe);
        zeus.current_dir(env!("CARGO_MANIFEST_DIR")).env("XDG_CACHE_HOME", env!("CARGO_TARGET_TMPDIR"));
        let out = zeus.env("ZEUS_OWN", root("src")).args(args).output().unwrap();
        // How long it took changes each time.
        let plain = |line: &str| {
            let line = line.rsplit_once(", in ").filter(|(_, ms)| ms.ends_with(" ms")).map_or(line, |(line, _)| line);
            let mut parts = line.split("\"ms\":");
            let first = parts.next().unwrap_or("").to_string();
            parts.fold(first, |all, part| all + part.trim_start_matches(|c: char| c.is_ascii_digit() || c == '.'))
        };
        let said = text(&out.stdout) + "== errors\n" + &text(&out.stderr);
        (said.lines().map(plain).collect::<Vec<_>>().join("\n"), out.status.code())
    };
    let commands: [&[&str]; 24] = [
        &["test", "tests/units"],
        &["test", "tests/units", "-O0", "--jobs", "3"],
        &["test", "tests/units/", "--json"],
        &["test", "tests/units/passes.zs", "--filter", "half", "--jobs", "1"],
        &["test", "tests/units", "--filter", "nothing like this"],
        &["test", "tests/bad/tests.zs"],
        &["test", "tests/bad/tests.zs", "--json"],
        &["test", &all],
        &["test", &all, "--json"],
        &["test", "nofile.zs"],
        &["test", "--jobs", "0"],
        &["test", "--jobs"],
        &["check", "examples/tour.zs", "--filter", "a"],
        &["check", "tests/bad/imports.zs"],
        &["check", "tests/bad/imports.zs", "--json"],
        &["context", "examples/tour.zs", "length"],
        &["context", "tests/run/methods.zs", "Ball.shake", "--json"],
        &["context", "examples/tour.zs", "nothere"],
        &["context", "tests/bad/imports.zs", "a"],
        &["fix", "nofile.zs"],
        &["fix"],
        &["fmt", "--check", "examples/tour.zs", "nofile.zs"],
        &["run", "tests/bad/imports.zs"],
        &["build", "examples/tour.zs", "-o", &all],
    ];
    for args in commands {
        let (want, got) = (run(env!("CARGO_BIN_EXE_zeus"), args), run(&exe, args));
        same(&args.join(" "), &got.0, &want.0).unwrap_or_else(|e| panic!("{e}"));
        assert_eq!(got.1, want.1, "{args:?}");
    }
    // A correction goes to the file that needs it, and the rest is left alone.
    let fixed = [env!("CARGO_BIN_EXE_zeus"), &exe].map(|exe| {
        let f = tmp.file("push.zs");
        std::fs::copy(root("tests/bad/escape_push.zs"), &f).unwrap();
        (run(exe, &["fix", &f]), read(&f))
    });
    assert!(fixed[0] == fixed[1] && fixed[1].1.contains("push_copy"), "{fixed:?}");
}

#[test]
fn runs_the_examples() {
    for name in ["tour", "torture"] {
        let out = zeus(&["run", &format!("examples/{name}.zs")]);
        assert_eq!(text(&out.stdout) + &text(&out.stderr), read(root(&format!("examples/{name}.out"))));
    }
    // The part of the application that is in Zeus. The rest has `bin/test`.
    let out = zeus(&["test", &root("examples/mural/src").to_string_lossy()]);
    assert!(out.status.success(), "{}{}", text(&out.stdout), text(&out.stderr));
}

/// The library of `examples/train`: its own tests, the properties that
/// `examples/prop` checks on it, and a training that learns.
#[test]
fn trains_models() {
    let out = zeus(&["test", &root("examples/train").to_string_lossy(), &root("examples/prop").to_string_lossy()]);
    assert!(out.status.success(), "{}{}", text(&out.stdout), text(&out.stderr));
    let out = zeus(&["run", &root("examples/train/train.zs").to_string_lossy()]);
    let said = text(&out.stdout);
    let answers = said.lines().filter_map(|l| l.split_once(" -> ")?.1.split_once(" (expected "));
    let far = answers.map(|(got, want)| {
        let want: f64 = want.trim_end_matches(')').parse().unwrap();
        (got.parse::<f64>().unwrap() - want).abs()
    });
    assert_eq!(far.filter(|far| *far < 0.01).count(), 4, "{said}{}", text(&out.stderr));
}

/// `examples/four`, the model of the first post of the blog: its rules, and that it learns.
#[test]
fn learns_connect_four() {
    let out = zeus(&["test", &root("examples/four").to_string_lossy()]);
    assert!(out.status.success(), "{}{}", text(&out.stdout), text(&out.stderr));
}

/// The exchange between machines: sums, and machines that are gone, silent, or strangers.
#[test]
#[cfg(target_os = "linux")]
fn adds_up_over_a_ring_of_machines() {
    let tmp = Temp::new("ring");
    let program = tmp.file("test_ring");
    let sources = ["test_ring.c", "ring.c"].map(|f| root("examples/train/cluster").join(f));
    let flags = ["-O2", "-Wall", "-Wextra", "-Werror", "-DWAIT_SECONDS=1", "-fsanitize=address,undefined"];
    let out = Command::new("clang").args(flags).args(sources).args(["-lm", "-o", &program]).output().unwrap();
    assert!(out.status.success(), "{}", text(&out.stderr));
    let out = Command::new(&program).output().unwrap();
    assert!(out.status.success(), "{}", text(&out.stderr));
}

/// One machine or three: the model is the same. It goes on from its file.
#[test]
#[cfg(target_os = "linux")]
fn trains_a_model_on_several_machines() {
    let tmp = Temp::new("cluster");
    std::fs::write(tmp.file("text"), "Zeus reads this text again and again, and then it writes it. ").unwrap();
    let file = tmp.file("model.bin");
    // The last loss, what each machine writes, and all that they said.
    let train = |machines: &str, options: &[&str]| {
        let free = |port: &u16| (0..3).all(|k| std::net::TcpListener::bind(("127.0.0.1", port + k)).is_ok());
        let first = 20000 + (std::process::id() % 100 * 100) as u16 + options.len() as u16 * 10;
        let port = (first..).step_by(3).find(free).unwrap().to_string();
        let out = Command::new("bash")
            .arg(root("examples/train/cluster/run.sh"))
            .args(["--start", "Zeus "])
            .args(options)
            .envs([("MACHINES", machines), ("STEPS", "150"), ("PORT", &port), ("CFLAGS", "-Werror")])
            .envs([("ZEUS", env!("CARGO_BIN_EXE_zeus")), ("CC", "clang")])
            .envs([("OUT", tmp.0.as_os_str()), ("TEXT", tmp.file("text").as_ref())])
            .output()
            .unwrap();
        let said = text(&out.stdout);
        assert!(out.status.success(), "{said}{}", text(&out.stderr));
        let after = |mark: &str| -> Vec<String> {
            said.lines().filter_map(|l| Some(l.split_once(mark)?.1.to_string())).collect()
        };
        let all = after(" writes: ");
        assert_eq!(all.len().to_string(), machines, "{said}");
        assert!(all.iter().all(|one| *one == all[0]), "{said}");
        (after("step 150: loss ").pop().map(|loss| loss.parse::<f64>().unwrap()), all[0].clone(), said)
    };
    let (alone, wrote, said) = train("1", &[]);
    let alone = alone.unwrap();
    assert!(alone < 0.5 && wrote.starts_with("Zeus reads this text "), "{said}");
    let (three, same, said) = train("3", &["--file", &file]);
    assert!((three.unwrap() - alone).abs() < 0.02 && same == wrote, "{said}");
    let (_, same, said) = train("3", &["--file", &file, "--small"]);
    assert!(said.contains("goes on after step 150") && same == wrote, "{said}");
    let (small, _, said) = train("3", &["--small"]);
    assert!((small.unwrap() - alone).abs() < 0.1, "{said}");
}

/// Long enough to be compiled in several units, with calls from one to another,
/// to small functions and to large ones, and a failure in the last unit. The
/// lines at the top have the same name as `main`, and another number.
#[test]
fn builds_a_long_program_in_units() {
    let tmp = Temp::new("units");
    let mut src = String::from(
        "struct Pair\n  a: Int\n  b: Bool\nend\n\ndef twice(n: Int) -> Int\n  n * 2\nend\n\n\
         def each_of(xs: Int[], f: Fn(Int) -> Int) -> Int\n  s = 0\n  for x in xs\n    s += f(x)\n  end\n  s\nend\n",
    );
    let mut want = 0;
    for k in 0..400 {
        let before = if k == 0 { "x".into() } else { format!("step{}(x, xs)", k - 1) };
        src += &format!(
            "def step{k}(x: Int, xs: Int[]) -> Int\n  p = Pair.new(a: {before}, b: x > {k})\n  n = \"{k}\".length\n  \
             n += each_of(xs) do |x|\n    if p.b\n      x % 7 - 1\n    else\n      x % 7\n    end\n  end\n  \
             assert(n > -100)\n  p.a + twice(n)\nend\n"
        );
        let digits = k.to_string().len() as i64;
        want += 2 * (digits + 1 + 2 + 3 - if 9 > k { 3 } else { 0 });
    }
    src += "def main(xs: Int[]) -> Int\n  xs[0]\nend\nassert(main([4]) == 4)\n";
    src += "print(step399(9, [8, 9, 10]))\nprint(step399(9, [8])[0])\n";
    let src = src.replace("print(step399(9, [8])[0])", "print([1, 2][step399(9, [8])])");
    let f = tmp.file("long.zs");
    std::fs::write(&f, &src).unwrap();
    let out = zeus(&["run", &f]);
    assert_eq!(text(&out.stdout), format!("{}\n", want + 9), "{}", text(&out.stderr));
    let line = src.lines().count();
    assert!(
        text(&out.stderr).contains(&format!("is out of bounds (length 2)\n  --> {f}:{line}:14")),
        "{}",
        text(&out.stderr)
    );
}

/// The numbers of the units change with an edit, and what is in the cache does not.
#[test]
fn makes_the_same_file_whatever_the_cache_has() {
    let tmp = Temp::new("same");
    let step =
        |k: usize| format!("def step{k}(x: Int) -> Int\n  n = \"{k}\".length\n  assert(n > x - {k})\n  n * x\nend\n");
    let steps = |from: usize, to: usize| (from..to).map(step).collect::<String>();
    let calls: String = (200..800).map(|k| format!("s += step{k}(1)\n")).collect();
    let (long, short) = (steps(0, 800) + "s = 0\n" + &calls, steps(200, 800) + "s = 0\n" + &calls);
    let f = tmp.file("steps.zs");
    let build = |src: &str, cache: &str| {
        std::fs::write(&f, format!("{src}print(s)\n")).unwrap();
        let exe = tmp.file("steps");
        let out = compiler().env("XDG_CACHE_HOME", tmp.file(cache)).args(["build", &f, "-o", &exe]).output().unwrap();
        assert!(out.status.success(), "{}", text(&out.stderr));
        std::fs::read(if cfg!(windows) { exe + ".exe" } else { exe }).unwrap()
    };
    build(&long, "used");
    assert!(build(&short, "used") == build(&short, "new"));
}

/// What did not change is not compiled again, and still says the right line.
#[test]
fn compiles_only_what_changed() {
    let tmp = Temp::new("again");
    let cache = tmp.0.join("cache");
    let names =
        || -> HashSet<PathBuf> { std::fs::read_dir(cache.join("zeus")).unwrap().map(|e| e.unwrap().path()).collect() };
    let f = tmp.file("large.zs");
    let run = |src: &str, options: &[&str]| {
        std::fs::write(&f, src).unwrap();
        let mut args = vec!["run"];
        args.extend(options);
        args.push(&f);
        let out = compiler().env("XDG_CACHE_HOME", &cache).args(&args).output().unwrap();
        (text(&out.stdout), text(&out.stderr))
    };
    // How many files a run adds, where one is the program.
    let adds = |src: &str| {
        let before = names();
        let (said, error) = run(src, &[]);
        let after = names();
        assert!(before.is_subset(&after));
        (after.len() - before.len(), said, error)
    };
    let mut src = String::from("struct Unit\n  a: Int\nend\n\n");
    for k in 0..300 {
        src += &format!(
            "def step{k}(xs: Int[], at: Int) -> Int\n  u = Unit.new(a: {k})\n  for x in xs\n    u.a += x * {k} if x > at\n    \
             u.a -= xs[at] / (x + 1)\n  end\n  u.a\nend\n\n"
        );
    }
    let calls: String = (0..300).map(|k| format!("t += step{k}(xs, 1)\n")).collect();
    src += &format!("xs = [1, 2, 3]\nt = 0\n{calls}print(t)\nprint(step150(xs, 3))\n");
    let total: i64 = (0..300).map(|k| k + 5 * k - 1).sum();
    let place = |src: &str| {
        let line = src.lines().position(|l| l.starts_with("def step150(")).unwrap() + 5;
        format!("error: index 3 is out of bounds (length 3)\n  --> {f}:{line}:15\n")
    };
    let (said, error) = run(&src, &[]);
    assert_eq!((said, error), (format!("{total}\n"), place(&src)));
    assert!(names().len() > 8, "it is not cut: {:?}", names());

    // The same program is the same file.
    assert_eq!(adds(&src), (0, format!("{total}\n"), place(&src)));
    // A line at the top moves all the others.
    let moved = format!("# A comment.\n\n{src}");
    assert_eq!(adds(&moved), (2, format!("{total}\n"), place(&moved)));
    // One function: its unit and the program.
    let changed = src.replace("x * 150 if", "x * 151 if");
    let (added, said, _) = adds(&changed);
    assert_eq!((added, said), (2, format!("{}\n", total + 5)));
    // One more before it: where the functions start too.
    let more = src.replace("def step100(", "def extra(a: Int) -> Int\n  a * 2\nend\n\ndef step100(");
    assert_eq!(adds(&more), (3, format!("{total}\n"), place(&more)));

    // The options make other files, even if the program prints the same.
    for option in ["--wrap", "-O0", "-g", "--native"] {
        assert_eq!(run(&src, &[option]), (format!("{total}\n"), place(&src)), "{option}");
    }
    // A file that is not used for a week goes away, and the others stay.
    let old = std::time::SystemTime::now() - std::time::Duration::from_secs(8 * 24 * 60 * 60);
    let date = |p: &Path| std::fs::File::options().write(true).open(p).unwrap().set_modified(old).unwrap();
    let unused = cache.join("zeus/runtime-0123.o");
    std::fs::write(&unused, "").unwrap();
    for name in names() {
        date(&name);
    }
    assert_eq!(run(&src, &[]).0, format!("{total}\n"));
    assert!(unused.exists(), "nothing was made, so nothing is cleaned");
    assert_eq!(run("print(1)\n", &[]), ("1\n".into(), "".into()));
    assert!(!unused.exists());
    assert_eq!(adds(&src).0, 0, "it was used a moment ago");
}

/// clang drops what it does not accept with a warning, and gdb shows the rest.
#[test]
fn tells_a_debugger_where_things_are() {
    let tmp = Temp::new("debug");
    for name in ["examples/tour", "examples/torture", "tests/run/blocks", "tests/run/hashes", "tests/run/imports"] {
        let ir = tmp.file("program.ll");
        std::fs::write(&ir, zeus(&["build", &format!("{name}.zs"), "-g", "--emit-ir"]).stdout).unwrap();
        let out = Command::new("clang")
            .args(["-O2", "-Wno-override-module", "-c", &ir, "-o", &tmp.file("program.o")])
            .output()
            .unwrap();
        assert_eq!(text(&out.stderr), "", "{name}");
    }
    if cfg!(not(target_os = "linux")) || Command::new("gdb").arg("--version").output().is_err() {
        eprintln!("gdb is not here: its answers are not tested");
        return;
    }
    let exe = tmp.file("debug");
    let out = zeus(&["build", "tests/host/debug.zs", "-g", "-O0", "-o", &exe]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    let mut gdb = Command::new("gdb");
    gdb.args(["-q", "-nx", "-batch", "-ex", "set debuginfod enabled off"]);
    for ask in ["break total", "run", "next", "next", "next", "info locals", "delete", "break zs_fail", "continue"]
        .iter()
        .chain(&["backtrace", "frame function pick", "print p", "print *points", "print points->data[0].on"])
        .chain(&["print names->pairs[0].value", "print *p.name.ptr@p.name.length"])
        .chain(&["delete", "break debug.zs:40", "run", "info locals", "backtrace 3"])
    {
        gdb.args(["-ex", ask]);
    }
    let out = gdb.arg(&exe).output().unwrap();
    let got = text(&out.stdout);
    for want in [
        "limit=7) at tests/host/debug.zs:11\n",
        "part = 6\ni = 0\nsum = 0\n",
        "i=1) at tests/host/debug.zs:24\n",
        "in main () at tests/host/debug.zs:42\n",
        " = {on = true, small = 2.5, x = 1.5, name = {ptr = ",
        "length = 1}\n",
        " = true\n",
        " = 4\n",
        " = \"ada\"\n",
        "part = 8\n",
        "base = 5\n",
        "#0  block in ",
        "in apply (",
    ] {
        assert!(got.contains(want), "gdb does not say {want:?}\n{got}{}", text(&out.stderr));
    }
}

#[test]
fn lays_out_programs() {
    let tmp = Temp::new("fmt");
    each("tests/fmt", |f| {
        let copy = tmp.file(f.rsplit('/').next().unwrap());
        std::fs::copy(root(f), &copy).unwrap();
        let ask = zeus(&["fmt", &copy, "--check"]);
        same("--check", &text(&ask.stdout), &format!("{copy}\n"))?;
        same("--check changes the file", &read(&copy), &read(root(f)))?;
        assert_eq!(ask.status.code(), Some(1));
        let out = zeus(&["fmt", &copy]);
        same("fmt", &read(&copy), &(read(root(f).with_extension("out")) + &text(&out.stderr)))?;
        same("a second time", &text(&zeus(&["fmt", &copy]).stdout), "")
    });
    // Nothing is written when the program cannot be read.
    let broken = tmp.file("broken.zs");
    std::fs::write(&broken, "if  1\n").unwrap();
    assert_eq!(zeus(&["fmt", &broken]).status.code(), Some(1));
    assert_eq!(read(&broken), "if  1\n");

    // Every program here has that layout.
    let folders =
        ["examples", "bench", "tests/fail", "tests/host", "tests/lib", "tests/run", "tests/soli", "tests/system"];
    let mut files = Vec::new();
    for folder in folders.iter().chain(&[
        "bench/builds/router",
        "bench/rb2c",
        "examples/four",
        "examples/writer",
        "examples/mural/src",
        "compiler",
        "tests/run/parts",
        "tests/run/parts/deep",
        "tests/soli/parts",
    ]) {
        let all = std::fs::read_dir(root(folder)).unwrap().map(|e| e.unwrap().path().display().to_string());
        files.extend(all.filter(|f| f.ends_with(".zs")));
    }
    let args: Vec<&str> = ["fmt", "--check"].into_iter().chain(files.iter().map(String::as_str)).collect();
    let out = zeus(&args);
    assert!(out.status.success() && files.len() > 30, "{}{}", text(&out.stdout), text(&out.stderr));
}

#[test]
fn applies_safe_fixes_only() {
    let tmp = Temp::new("fix");
    let f = tmp.file("push.zs");
    std::fs::copy(root("tests/bad/escape_push.zs"), &f).unwrap();
    let out = zeus(&["fix", &f]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert!(read(&f).contains("names.push_copy(\"line #{n}\")"));
    assert_eq!(text(&zeus(&["run", &f]).stdout), "line 1 line 2\n");

    // A guess is shown, never applied.
    let g = tmp.file("guess.zs");
    let src = "count = 1\nprint(cuont)\n";
    std::fs::write(&g, src).unwrap();
    let out = zeus(&["fix", &g]);
    assert!(!out.status.success());
    assert!(text(&out.stderr).contains("did you mean `count`?"));
    assert_eq!(read(&g), src);
}

/// Messages, corrections, the context of a function and the manifest all name
/// the right one of several files.
#[test]
fn knows_which_file_it_talks_about() {
    let tmp = Temp::new("files");
    let main = tmp.file("main.zs");
    let write = |name: &str, text: &str| std::fs::write(tmp.file(name), text).unwrap();
    std::fs::create_dir(tmp.file("lib")).unwrap();
    write(
        "main.zs",
        "import \"./lib/a.zs\"\nimport \"./lib/b.zs\"\nlet xs: String[] = []\narena\n  fill(xs, 2)\nend\nprint(xs[1], at(3))\n",
    );
    write("lib/a.zs", "def fill(xs: String[], n: Int)\n  for i in 0...n\n    xs.push(\"é#{i}\")\n  end\nend\n");
    write("lib/b.zs", "\nexport def at(i: Int) -> Int\n  [5, 6][i]\nend\n");

    let json = text(&zeus(&["check", &main, "--json"]).stdout);
    // An imported file is shown with `/`, as it is written in the program.
    let shown = |name: &str| if cfg!(windows) { tmp.file(name).replace('\\', "/") } else { tmp.file(name) };
    let a = shown("lib/a.zs");
    assert!(
        json.contains("\"fix\":{\"span\":{\"start\":55,\"end\":59,\"line\":3,\"column\":8}") && json.contains(&a),
        "{json}"
    );
    let before = read(&main);
    let fixed = zeus(&["fix", &main]);
    assert!(fixed.status.success(), "{}", text(&fixed.stderr));
    assert!(read(&a).contains("    xs.push_copy(\"é#{i}\")\n  end\nend\n"), "{}", read(&a));
    assert_eq!(read(&main), before);

    let out = zeus(&["run", &main]);
    let b = shown("lib/b.zs");
    assert_eq!(text(&out.stderr), format!("error: index 3 is out of bounds (length 2)\n  --> {b}:3:10\n"));
    assert!(text(&zeus(&["context", &main, "at"]).stdout).starts_with(&format!("# in {b}\n")));

    // A library has the exported functions of every file.
    let out = zeus(&["build", &main, "--lib", "-o", &tmp.lib("main")]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    let manifest = read(tmp.file("main.json"));
    assert!(manifest.contains("\"sources\": [\"main.zs\", \"lib/a.zs\", \"lib/b.zs\"]"), "{manifest}");
    assert!(manifest.contains("\"symbol\":\"main_at\""), "{manifest}");
}

#[test]
fn gives_the_context_of_a_function() {
    let out = text(&zeus(&["context", "examples/tour.zs", "length"]).stdout);
    for part in ["# effects: none", "# called by: main", "struct Point", "def length(points: Point[]) -> Float"] {
        assert!(out.contains(part), "{part} is missing from\n{out}");
    }
    assert!(!out.contains("struct Person"), "{out}");
    let json = text(&zeus(&["context", "examples/tour.zs", "split_lines", "--json"]).stdout);
    assert!(json.contains("\"effects\":[\"allocates\"]"), "{json}");
    let out = text(&zeus(&["context", "tests/soli/blocks.zs", "keep"]).stdout);
    assert!(out.contains("# effects: allocates, runs its block\n"), "{out}");
    let out = text(&zeus(&["context", "tests/run/methods.zs", "Ball.shake"]).stdout);
    for part in [
        "# changes: @at, @rng\n# called by: main\n",
        "# calls: def Point.move(dx: Float, dy: Float)\n#        def Rng.below(n: Int) -> Int\n",
        "  def below(n: Int) -> Int\nend\n",
        "\ndef shake -> Float\n  @at.move(",
    ] {
        assert!(out.contains(part), "{part} is missing from\n{out}");
    }
    let json = text(&zeus(&["context", "tests/run/methods.zs", "Bag.reset", "--json"]).stdout);
    assert!(json.contains("\"changes\":[\"@items\",\"@count\",\"@label\"]"), "{json}");
    let out = text(&zeus(&["context", "tests/soli/generics.zs", "top"]).stdout);
    assert!(out.contains("# called by: main\n# calls: def reversed<T>(xs: T[]) -> T[]\n"), "{out}");
}

/// Linux on ARM leaves anything above a small value that crosses: only what is
/// given to C can be said to be filled.
#[test]
fn assumes_nothing_of_small_values() {
    let tmp = Temp::new("small");
    let main = tmp.file("small.zs");
    let source = "extern def flip(a: Bool) -> Bool\nextern def less(a: Int8) -> Int8\n\n\
                  export def f(a: Bool, b: Byte, c: Int8, d: Int16) -> Int\n  \
                  return 1 if flip(a) || \"x\".includes?(\"y\")\n\n  b + less(c) + d\nend\n";
    std::fs::write(&main, source).unwrap();
    let out = zeus(&["build", &main, "--lib", "--emit-ir"]);
    let ir = text(&out.stdout);
    for part in [
        "@\"zx_f\"(ptr %arena, i8 %a0, i8 %a1, i8 %a2, i16 %a3, ptr %out)",
        "declare i1 @flip(i1 zeroext)",
        "declare i8 @less(i8 signext)",
        "call i8 @less(i8 signext ",
        "declare i1 @zs_str_has(ptr, ptr)",
    ] {
        assert!(ir.contains(part), "{part} is missing: {}\n{ir}", text(&out.stderr));
    }
}

/// An engine replaces its first code only between two calls, so in WebAssembly a
/// function with a loop stays one.
#[test]
fn keeps_loops_apart_in_webassembly() {
    let tmp = Temp::new("apart");
    let main = tmp.file("apart.zs");
    let source = "def long(n: Int) -> Int\n  sum = 0\n  for i in 0...n\n    sum += i % 7\n  end\n  sum\nend\n\n\
                  def short(n: Int) -> Int\n  sum = n\n  for i in 0...3\n    sum += i * n\n  end\n  sum\nend\n\n\
                  export def both(n: Int) -> Int\n  long(n) + short(n)\nend\n";
    std::fs::write(&main, source).unwrap();
    for (kind, name, apart) in
        [("--wasm", "long", true), ("--wasm", "short", false), ("--lib", "long", false), ("--lib", "short", false)]
    {
        let out = zeus(&["build", &main, kind, "--emit-ir"]);
        let ir = text(&out.stdout);
        let line = ir.lines().find(|l| l.starts_with("define") && l.contains(&format!("z.{name}\"(")));
        let line = line.unwrap_or_else(|| panic!("no {name}: {}\n{ir}", text(&out.stderr)));
        assert_eq!(line.contains("noinline"), apart, "{kind}: {line}");
    }
}

#[test]
fn builds_a_library_for_c() {
    let tmp = Temp::new("lib");
    let so = tmp.lib("stats");
    let out = zeus(&["build", "examples/stats.zs", "--lib", "-o", &so]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert!(read(tmp.file("stats.json")).contains("\"symbol\": \"stats_summary\"".replace(": ", ":").as_str()));
    let dir = tmp.0.display().to_string();
    let host = tmp.file("host");
    let link = if cfg!(windows) {
        // It looks for the library beside the program.
        vec![tmp.file("libstats.lib")]
    } else {
        vec![format!("-L{dir}"), format!("-Wl,-rpath,{dir}"), "-lstats".into(), "-lm".into()]
    };
    let cc = Command::new("clang")
        .args(["-Wall", "-Werror", "tests/host/host.c", "-o", &host, &format!("-I{dir}")])
        .args(link)
        .current_dir(env!("CARGO_MANIFEST_DIR"))
        .output()
        .unwrap();
    assert!(cc.status.success(), "{}", text(&cc.stderr));
    let run = Command::new(&host).output().unwrap();
    assert_eq!(said(&run), "host ok\n");
}

/// The threads of parallel loops survive a call, and not the library: see
/// `tests/host/threads.c`.
#[test]
fn keeps_threads_between_calls() {
    let tmp = Temp::new("threads");
    let (so, host) = (tmp.lib("threads"), tmp.file("host"));
    let out = zeus(&["build", "tests/host/threads.zs", "--lib", "-o", &so]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    let cc = Command::new("clang")
        .args(["-Wall", "-Werror", "tests/host/threads.c", "-o", &host])
        .args(if cfg!(windows) { &[][..] } else { &["-ldl", "-lpthread"] })
        .current_dir(env!("CARGO_MANIFEST_DIR"))
        .output()
        .unwrap();
    assert!(cc.status.success(), "{}", text(&cc.stderr));
    for threads in ["2", "5", "16"] {
        let run = Command::new(&host).arg(&so).env("ZEUS_THREADS", threads).output().unwrap();
        assert_eq!(said(&run), "threads ok\n", "with {threads} threads");
    }
}

/// A recursion without end is an error on the stack of a coroutine too: see
/// `tests/host/stacks.c`.
#[test]
#[cfg(target_os = "linux")]
fn finds_the_end_of_any_stack() {
    let tmp = Temp::new("stacks");
    let (so, host) = (tmp.lib("stacks"), tmp.file("host"));
    let out = zeus(&["build", "tests/host/stacks.zs", "--lib", "-o", &so]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    let cc = Command::new("clang")
        .args(["-D_GNU_SOURCE", "-Wall", "-Werror", "tests/host/stacks.c", "-o", &host, "-ldl"])
        .current_dir(env!("CARGO_MANIFEST_DIR"))
        .output()
        .unwrap();
    assert!(cc.status.success(), "{}", text(&cc.stderr));
    let run = Command::new(&host).arg(&so).output().unwrap();
    assert_eq!(text(&run.stdout) + &text(&run.stderr), "stacks ok\n", "{:?}", run.status);
}

/// `examples/writer`: a few steps of learning, then a few characters.
#[test]
fn learns_to_write() {
    let tmp = Temp::new("writer");
    let weights = tmp.file("weights.bin");
    let out = zeus(&["run", "examples/writer/train.zs", "www/content/specification.md", &weights, "4"]);
    assert!(out.status.success(), "{}{}", text(&out.stdout), text(&out.stderr));
    assert_eq!(std::fs::metadata(&weights).unwrap().len(), 7_471_104);
    // Longer than what the model sees at once.
    let write = || {
        let out = zeus(&["run", "examples/writer/write.zs", &weights, "Zeus", "300", "0"]);
        assert!(out.status.success(), "{}{}", text(&out.stdout), text(&out.stderr));
        let all = text(&out.stdout);
        let (written, speed) = all.trim_end().rsplit_once('\n').unwrap();
        assert!(speed.ends_with(" characters in a second"), "{speed}");
        written.to_string()
    };
    let first = write();
    assert!(first.starts_with("Zeus") && first.len() == 304, "{first}");
    assert_eq!(first, write());
}

fn has_webassembly() -> bool {
    let has = |program: &str, ask: &str, word: &str| {
        Command::new(program).arg(ask).output().is_ok_and(|o| text(&o.stdout).contains(word))
    };
    let found = has("clang", "--print-targets", "wasm32") && has("node", "--version", "v");
    if !found {
        eprintln!("node or the wasm32 target of clang is not here: WebAssembly is not tested");
    }
    found
}

/// A `gpu for` gives the same answer on a graphics card, the one of this machine
/// or one that the processor plays.
#[test]
fn runs_on_a_graphics_card() {
    let tmp = Temp::new("vulkan");
    for (name, loops, back) in ON_A_CARD {
        let program = tmp.file(name);
        assert_eq!(text(&zeus(&["build", &format!("tests/run/{name}.zs"), "-o", &program]).stderr), "");
        let run = |how: &str| Command::new(&program).env("ZEUS_CARD", how).output().unwrap();
        let cores = run("off");
        assert_eq!(text(&cores.stderr), "");
        same("the cores", &text(&cores.stdout), &read(root(&format!("tests/run/{name}.out")))).unwrap();
        // One with its own memory, one without the products of four numbers, and one
        // without those of matrices.
        for how in ["soft,say", "soft,apart,say", "soft,plain,say", "soft,tiles,say"] {
            let out = run(how);
            same(how, &text(&out.stdout), &text(&cores.stdout)).unwrap();
            let said = text(&out.stderr);
            if said == "graphics card: none, loops: 0, given back to the cores: 0\n" {
                eprintln!("Vulkan has no card here: a program without a browser is not tested on one");
                return;
            }
            // The loops that it cannot compute come back, and only those.
            let end = format!(", loops: {loops}, given back to the cores: {back}\n");
            assert!(said.ends_with(&end), "{name} {how}: {said}");
        }
    }
}

/// Programs for a card: how many loops it gets, and how many it gives back.
const ON_A_CARD: [(&str, u32, u32); 12] = [
    ("gpu", 34, 2),
    ("fours", 9, 1),
    ("sure", 138, 0),
    ("stays", 24, 0),
    ("tables", 18, 0),
    ("lent", 21, 0),
    ("mixed", 237, 0),
    ("pieces", 60, 0),
    ("products", 30, 0),
    ("heads", 13, 0),
    ("fields", 43, 0),
    ("card_lost", 2, 0),
];

/// A library uses the card for the arrays of its host, and gives them back.
#[test]
fn a_library_uses_a_graphics_card() {
    let cores = calls_a_library_with_a_card("card");
    assert!(cores.is_empty() || cores.contains("threads []"), "{cores}");
}

/// What a library keeps from one call to the next stays on the card, and is the
/// same without one.
#[test]
fn a_library_keeps_values() {
    let cores = calls_a_library_with_a_card("kept");
    if cores.is_empty() {
        return;
    }
    let want = read(root("tests/host/kept.out"));
    // Only Linux has the lines about a copy of the process.
    let here = |l: &&str| cfg!(target_os = "linux") || !l.starts_with("child") && !l.starts_with("parent");
    let want: String = want.lines().filter(here).map(|l| format!("{l}\n")).collect();
    same("what is kept", &cores, &want).unwrap();
}

/// What `tests/host/NAME.py` prints with the cores, which is also what it prints
/// with the card, or nothing without Python.
fn calls_a_library_with_a_card(name: &str) -> String {
    if !has_python() {
        return String::new();
    }
    let tmp = Temp::new(&format!("{name}-library"));
    let so = tmp.lib(name);
    assert_eq!(text(&zeus(&["build", &format!("tests/host/{name}.zs"), "--lib", "-o", &so]).stderr), "");
    let run = |how: &str| {
        let out = Command::new(PYTHON)
            .envs([("PYTHONPATH", root("python").as_os_str()), ("PYTHONDONTWRITEBYTECODE", "1".as_ref())])
            .env("ZEUS_CARD", how)
            .arg(root(&format!("tests/host/{name}.py")))
            .arg(&so)
            .output()
            .unwrap();
        assert!(out.status.success(), "{how}: {}", text(&out.stderr));
        // Python ends its lines as the system does.
        text(&out.stdout).replace("\r\n", "\n")
    };
    let cores = run("off");
    for how in ["soft", "soft,apart"] {
        same(how, &run(how), &cores).unwrap();
    }
    cores
}

/// The same in a browser, on a card that Chromium plays on the processor, so that
/// any machine with this browser has it.
#[test]
fn runs_on_a_graphics_card_in_a_browser() {
    if !has_webassembly() {
        return;
    }
    let tmp = Temp::new("card");
    let mut files = Vec::new();
    for (name, ..) in ON_A_CARD {
        let js = tmp.file(&format!("{name}.js"));
        let built = zeus(&["build", &format!("tests/run/{name}.zs"), "--wasm", "-o", &js]);
        assert_eq!(text(&built.stderr), "");
        files.push(js);
    }
    let out = Command::new("node").args(["tests/wasm/card.mjs", "--soft"]).args(&files).output().unwrap();
    if out.status.code() == Some(3) {
        eprintln!("Chromium is not here: the graphics card is not tested");
        return;
    }
    assert!(out.status.success(), "{}", text(&out.stderr));
    let said = ON_A_CARD.map(|(name, on, back)| format!("{name}.js: {on} on the card, {back} given back\n"));
    assert_eq!(text(&out.stdout), said.concat());
    for ((name, ..), js) in ON_A_CARD.into_iter().zip(files) {
        same("the card", &read(js + ".out"), &read(root(&format!("tests/run/{name}.out")))).unwrap();
    }
}

/// A module without what each version of clang does in its own way: where a byte
/// is, how much room a thread needs, and which function of `Math` comes first.
fn without_clang(js: &str) -> String {
    let mut out = String::new();
    for line in js.lines().filter(|l| !l.trim_start().starts_with("env: {")) {
        let mut rest = line;
        for from in ["$code[", "$wasm.room(", "own: stack - "] {
            if let Some(at) = rest.find(from) {
                let (before, after) = rest.split_at(at + from.len());
                out.push_str(before);
                rest = after.trim_start_matches(|c: char| c.is_ascii_digit());
            }
        }
        out.push_str(rest);
        out.push('\n');
    }
    out
}

/// Every program gives the same answer in WebAssembly, and its functions are
/// called from JavaScript.
#[test]
fn runs_in_webassembly() {
    if !has_webassembly() {
        return;
    }
    let tmp = Temp::new("wasm");
    let build = |f: &str, js: &str, extra: &str| {
        let out = zeus(
            &["build", f, "--wasm", extra, "-o", js][..].iter().filter(|a| !a.is_empty()).copied().collect::<Vec<_>>(),
        );
        same("build", &text(&out.stderr), "")
    };
    // Without the traps of the processor, as on some systems, an engine refuses
    // what is past the end of the memory that it knows.
    let bounds = "--wasm-enforce-bounds-checks";
    let node = |script: &str, args: &[String], cores: &str, how: &[&str]| {
        let mut node = Command::new("node");
        node.args(how).arg(script).args(args).env("ZEUS_THREADS", cores);
        let mut child = node.stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().unwrap();
        // Threads that wait for each other would never end.
        let start = Instant::now();
        while child.try_wait().unwrap().is_none() {
            if start.elapsed() > Duration::from_secs(120) {
                child.kill().unwrap();
                panic!("{script} does not end on {cores} cores, {how:?}");
            }
            std::thread::sleep(Duration::from_millis(5));
        }
        let out = child.wait_with_output().unwrap();
        assert!(out.status.success(), "{}", text(&out.stderr));
        text(&out.stdout)
    };
    let copy = |f: &str, extra: &str| tmp.file(&format!("{}{extra}.js", f.replace(['/', '.'], "_")));
    let folders = ["tests/run", "tests/soli", "tests/fail"];
    let mut made = Vec::new();
    for folder in folders {
        each(folder, |f| ["", "-O0"].iter().try_for_each(|extra| build(f, &copy(f, extra), extra)));
        for e in std::fs::read_dir(root(folder)).unwrap() {
            let name = e.unwrap().file_name().to_string_lossy().into_owned();
            if name.ends_with(".zs") {
                made.extend(["", "-O0"].map(|extra| copy(&format!("{folder}/{name}"), extra)));
            }
        }
    }
    // Those that have a parallel loop, on several cores too.
    let several: Vec<String> = made.iter().filter(|js| read(js).contains("get cores()")).cloned().collect();
    assert!(several.len() > 20, "{}", several.len());
    for (made, cores, how) in [(made, "1", &[][..]), (several.clone(), "3", &[]), (several, "3", &[bounds])] {
        node("tests/wasm/run.mjs", &made, cores, how);
        for folder in folders {
            each(folder, |f| {
                for extra in ["", "-O0"].into_iter().filter(|extra| made.contains(&copy(f, extra))) {
                    let got = read(copy(f, extra) + ".out");
                    let Some(fails) =
                        read(root(f)).strip_prefix("# fails: ").map(|s| s.lines().next().unwrap().to_string())
                    else {
                        same(extra, &got, &read(root(f).with_extension("out")))?;
                        continue;
                    };
                    // The engine stops a recursion, and does not say where.
                    let (message, at) = fails.rsplit_once(" at ").unwrap();
                    let want = match message.strip_prefix("too many nested calls") {
                        Some(_) => "error: too many nested calls: a function calls itself".into(),
                        None => format!("error: {message}\n  --> {f}:{at}\n"),
                    };
                    if !got.contains(&want) {
                        return Err(format!("{extra} {got}\n--- expected\n{want}"));
                    }
                }
                Ok(())
            });
        }
    }

    for name in ["compact", "cores", "errors", "kept", "names", "results", "singles", "turns", "writes"] {
        build(&format!("tests/lib/{name}.zs"), &tmp.file(&format!("{name}.js")), "").unwrap();
    }
    std::fs::copy(root("tests/wasm/calls.mjs"), tmp.file("calls.mjs")).unwrap();
    for (cores, how) in [("1", &[][..]), ("4", &[]), ("4", &[bounds])] {
        assert_eq!(node(&tmp.file("calls.mjs"), &[], cores, how), "calls ok\n");
    }

    // The demos of the site are what this compiler makes, and work as they are there.
    let (kept, fresh) = (root("www/public/js/zeus"), PathBuf::from(tmp.file("demos")));
    std::fs::create_dir(&fresh).unwrap();
    for file in [
        "dust",
        "engraving",
        "four/duel",
        "island",
        "network",
        "playground",
        "ripples",
        "storm",
        "temple",
        "workshop",
        "writer/scribe",
    ] {
        let name = file.rsplit('/').next().unwrap();
        let js = fresh.join(format!("{name}.js"));
        build(&format!("examples/{file}.zs"), &js.to_string_lossy(), "").unwrap();
        let (made, there) = (without_clang(&read(js)), without_clang(&read(kept.join(format!("{name}.js")))));
        let other = made.lines().zip(there.lines()).find(|(a, b)| a != b);
        let again = format!("run zeus build examples/{file}.zs --wasm -o www/public/js/zeus/{name}.js");
        assert!(made == there, "{again}\nthe first lines that differ: {other:?}");
    }
    for folder in [kept, fresh] {
        let both = [folder, root("www/public/js/plain")].map(|f| f.to_string_lossy().into_owned());
        assert_eq!(node("tests/wasm/demos.mjs", &both, "2", &[]), "demos ok\n");
    }

    // A file that zeus did not write stays.
    let mine = tmp.file("mine.js");
    std::fs::write(&mine, "let x;\n").unwrap();
    assert!(build("tests/lib/names.zs", &mine, "").unwrap_err().contains("choose another name with `-o`"));
    assert_eq!(read(&mine), "let x;\n");
    let c = tmp.file("c.zs");
    std::fs::write(&c, "extern def getpid -> Int\nprint(getpid())\n").unwrap();
    assert!(build(&c, &tmp.file("c.js"), "").unwrap_err().contains("`getpid` is a function of C"));

    // A page has no files. What it cannot reach may use them.
    let own = "export def words(s: String) -> Int\n  s.split.length\nend\n";
    let reads = "\ndef load(path: String) -> Int\n  words(File.read(path))\nend\n";
    std::fs::write(&c, format!("{own}{reads}")).unwrap();
    build(&c, &tmp.file("c.js"), "").unwrap();
    std::fs::write(&c, format!("{own}{reads}\nprint(load(\"a\"))\n")).unwrap();
    let out = build(&c, &tmp.file("c.js"), "").unwrap_err();
    assert!(out.contains("c.zs:6:9: WebAssembly has no files"), "{out}");
}

fn has_ruby() -> bool {
    Command::new("ruby").args(["-rfiddle", "-rjson", "-e", "exit"]).output().is_ok_and(|o| o.status.success())
}

#[test]
fn is_called_from_ruby() {
    if !has_ruby()
        || !Command::new("ruby").args(["-rminitest", "-e", "exit"]).output().is_ok_and(|o| o.status.success())
    {
        eprintln!("Ruby with fiddle, json and minitest is not installed: ruby/lib/zeus.rb is not tested");
        return;
    }
    let tmp = Temp::new("ruby");
    for file in [
        "examples/stats",
        "examples/pixels",
        "ruby/bridge",
        "tests/lib/results",
        "tests/lib/compact",
        "tests/lib/singles",
    ] {
        let so = tmp.lib(file.rsplit('/').next().unwrap());
        let out = zeus(&["build", &format!("{file}.zs"), "--lib", "-o", &so]);
        assert!(out.status.success(), "{}", text(&out.stderr));
    }
    let test = |native: &str| {
        let mut ruby = Command::new("ruby");
        ruby.arg("-I").arg(&tmp.0).arg(root("ruby/test_zeus.rb")).arg(&tmp.0).env("ZEUS_NATIVE", native);
        let out = ruby.output().unwrap();
        assert!(out.status.success(), "{native}: {}{}", text(&out.stdout), text(&out.stderr));
    };
    test("no");
    // The extension needs a C compiler and the headers of Ruby. `make` also takes
    // what another build left beside the sources, so it gets a copy of them.
    let made = tmp.0.join("made");
    std::fs::create_dir(&made).unwrap();
    for file in ["extconf.rb", "native.c"] {
        std::fs::copy(root("ruby/ext/zeus").join(file), made.join(file)).unwrap();
    }
    // On Windows, Ruby has a `make` of its own, which reads the paths of its Makefile.
    let tools: &[&str] = if cfg!(windows) { &["-rdevkit"] } else { &[] };
    let run = |args: &[&str]| {
        let out = Command::new("ruby").args(tools).args(args).current_dir(&made).output();
        out.map(|o| (o.status.success(), format!("{}{}", text(&o.stdout), text(&o.stderr)))).unwrap_or_default()
    };
    let (_, said) = run(&["extconf.rb"]);
    if !said.contains("ruby/thread.h... yes") {
        eprintln!("an extension of Ruby cannot be compiled here: ruby/ext is not tested");
        return;
    }
    let place = format!("sitearchdir={}", tmp.0.display()).replace('\\', "/");
    let (installed, log) = run(&["-e", "exit system('make', *ARGV)", "--", "install", &place]);
    assert!(installed, "{said}{log}");
    test("yes");
}

#[test]
fn is_called_from_python() {
    if !has_python() {
        return;
    }
    let tmp = Temp::new("python");
    for file in [
        "examples/stats",
        "examples/diff",
        "tests/lib/writes",
        "tests/lib/deep",
        "tests/lib/errors",
        "tests/lib/singles",
        "tests/lib/compact",
        "tests/lib/results",
        "tests/lib/cores",
        "tests/lib/system",
    ] {
        let so = tmp.lib(file.rsplit('/').next().unwrap());
        let out = zeus(&["build", &format!("{file}.zs"), "--lib", "-o", &so]);
        assert!(out.status.success(), "{}", text(&out.stderr));
    }
    let out = python(&["test_zeus.py", &tmp.0.display().to_string()], &root("python"));
    assert!(out.status.success(), "{}", text(&out.stderr));
}

#[test]
fn knows_which_arrays_a_library_writes() {
    let tmp = Temp::new("writes");
    let out = zeus(&["build", "tests/lib/writes.zs", "--lib", "-o", &tmp.lib("writes")]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    let mut seen = 0;
    for line in read(tmp.file("writes.json")).lines().filter(|l| l.contains("\"symbol\"")) {
        let name = line.split('"').nth(3).unwrap();
        let got: String =
            line.split("\"writes\":").skip(1).map(|s| if s.starts_with("true") { 'w' } else { 'r' }).collect();
        assert_eq!(name.rsplit('_').next().unwrap(), got, "{name}");
        seen += 1;
    }
    assert_eq!(seen, 16);
}

/// An array that grows gives its old places back, and so does a hash.
#[test]
#[cfg(target_os = "linux")]
fn gives_back_the_old_places_of_what_grows() {
    let tmp = Temp::new("grows");
    let program = tmp.file("grows.zs");
    // A loop that Zeus sees through makes room once, so the pushes are in a function.
    let source = "def add(xs: Int[], seen: Hash<Int, Int>, i: Int)\n  xs.push(i)\n  \
                  seen[i * 7] = i if i % 20 == 0\nend\n\n\
                  let xs: Int[] = []\nlet seen: Hash<Int, Int> = {}\n\
                  while xs.length < 30_000_000\n  add(xs, seen, xs.length)\nend\n\
                  print(xs.sum, seen[700])\nfor line in File.lines(\"/proc/self/status\")\n  \
                  print(line) if line.starts_with?(\"VmHWM\")\nend\n";
    std::fs::write(&program, source).unwrap();
    let out = zeus(&["run", &program]);
    let said = said(&out);
    assert!(said.starts_with("449999985000000 100\n"), "{said}");
    let most: u64 = said.split_whitespace().nth(3).unwrap().parse().unwrap();
    // 240 MB of numbers, and some 130 for the hash. It was 670 with the old places.
    assert!(most < 450_000, "{said}");
}

/// Each allocation of a call fails in turn, and the library is used again after
/// each failure: see `tests/host/oom.c`. A `clang` ahead of the real one on the
/// PATH gives the library that allocator.
#[cfg(unix)]
#[test]
fn recovers_when_memory_runs_out() {
    use std::os::unix::fs::PermissionsExt;
    let tmp = Temp::new("oom");
    let path = std::env::var("PATH").unwrap();
    let shim = tmp.file("clang");
    // The program that opens the library has them, which macOS wants to be told.
    let undefined = if cfg!(target_os = "macos") { "-Wl,-undefined,dynamic_lookup" } else { "" };
    let script =
        format!("#!/bin/sh\nPATH='{path}' exec clang \"$@\" -Dmalloc=test_malloc -Dfree=test_free {undefined}\n");
    std::fs::write(&shim, script).unwrap();
    std::fs::set_permissions(&shim, std::fs::Permissions::from_mode(0o755)).unwrap();
    let out = compiler()
        .current_dir(env!("CARGO_MANIFEST_DIR"))
        .env("PATH", format!("{}:{path}", tmp.0.display()))
        .args(["build", "tests/host/oom.zs", "--lib", "-o", &tmp.lib("oom")])
        .output()
        .unwrap();
    assert!(out.status.success(), "{}", text(&out.stderr));
    let dir = tmp.0.display();
    let out = Command::new("clang")
        .args(["-rdynamic", "tests/host/oom.c", &format!("-I{dir}"), &format!("-L{dir}"), "-loom"])
        .args([&format!("-Wl,-rpath,{dir}"), "-o", &tmp.file("host")])
        .current_dir(env!("CARGO_MANIFEST_DIR"))
        .output()
        .unwrap();
    assert!(out.status.success(), "{}", text(&out.stderr));
    let out = Command::new(tmp.file("host")).output().unwrap();
    assert!(out.status.success(), "{}{}", text(&out.stdout), text(&out.stderr));
}

/// The code blocks of a page: the words after the fence, and the text.
fn blocks(page: &str) -> Vec<(String, String)> {
    let (mut out, mut open) = (Vec::new(), None::<(String, String)>);
    for l in read(page).lines() {
        match (l.strip_prefix("```"), &mut open) {
            (Some(info), None) => open = Some((info.to_string(), String::new())),
            (Some(_), Some(_)) => out.extend(open.take()),
            (None, Some((_, text))) => *text += &format!("{l}\n"),
            (None, None) => {}
        }
    }
    assert!(open.is_none(), "{page}: a code block is never closed");
    out
}
fn no_space(s: &str) -> String {
    s.split_whitespace().collect()
}

/// Thousands of levels, one inside another: `zeus` compiles them or says that
/// there are too many, and never falls.
#[test]
fn answers_to_deep_programs() {
    type Written = fn(usize) -> String;
    let kinds: [(&str, Written); 12] = [
        ("brackets", |n| format!("print({}1{})", "(".repeat(n), ")".repeat(n))),
        ("arrays", |n| format!("x = {}1{}", "[".repeat(n), "]".repeat(n))),
        ("signs", |n| format!("a = 1\nprint({}a)", "- ".repeat(n))),
        ("sums", |n| format!("a = 1\nprint(a{})", " + a".repeat(n))),
        ("calls", |n| format!("print(\"a\"{})", ".reverse".repeat(n))),
        ("types", |n| format!("let x: Int{} = []", "[]".repeat(n))),
        ("texts", |n| format!("print({}1{})", "\"#{".repeat(n), "}\"".repeat(n))),
        ("nil", |n| format!("let a: Int? = nil\nprint({}1)", "a ?? ".repeat(n))),
        ("blocks", |n| format!("{}print(1)\n{}", "arena\n".repeat(n), "end\n".repeat(n))),
        ("ways", |n| format!("a = 1\nif a == 0\n  print(0)\n{}end", "elsif a == 1\n  print(1)\n".repeat(n))),
        ("cases", |n| format!("a = 1\ncase a\n{}end", "when 1 then print(1)\n".repeat(n))),
        ("errors", |n| format!("print({}1)", "1 rescue ".repeat(n))),
    ];
    let tmp = Temp::new("deep");
    std::thread::scope(|s| {
        for (name, written) in &kinds {
            let file = tmp.file(&format!("{name}.zs"));
            s.spawn(move || {
                std::fs::write(&file, written(900)).unwrap();
                let out = zeus(&["build", &file, "--emit-ir"]);
                assert!(out.status.success(), "{name}: {:?} {:.300}", out.status, text(&out.stderr));
                for n in [5100, 20_000] {
                    std::fs::write(&file, written(n)).unwrap();
                    for command in [&["check", &file, "--json"][..], &["fmt", &file, "--check"], &["check", &file]] {
                        let out = zeus(command);
                        assert_eq!(out.status.code(), Some(1), "{name}, {n}, {command:?}");
                        let said = text(&out.stdout) + &text(&out.stderr);
                        assert!(said.contains("there are more than 5000 levels here"), "{name}, {n}: {said:.300}");
                        assert!(said.len() < 1000, "{name}, {n}: {} bytes", said.len());
                    }
                }
            });
        }
    });
}

const SKIPPED: &str = "not run here";

/// What the documentation shows is what the compiler does.
#[test]
fn agrees_with_the_documentation() {
    let tmp = Temp::new("docs");
    let main = tmp.file("main.zs");
    let run = |args: &[&str]| compiler().current_dir(&tmp.0).args(args).output().expect("zeus starts");
    let lib = zeus(&["build", "examples/stats.zs", "--lib", "-o", &tmp.file("libstats.so")]);
    assert!(lib.status.success(), "{}", text(&lib.stderr));
    let web = has_webassembly();
    let ruby = has_ruby();
    let mut codes_shown = String::new();
    let mut pages = 0;
    // The pages, and the posts of the blog.
    let folders = ["www/content", "www/content/blog"].map(|f| std::fs::read_dir(root(f)).unwrap());
    let files = folders.into_iter().flatten().map(|e| e.unwrap().path());
    for page in files.filter(|f| f.extension().is_some_and(|e| e == "md")) {
        let page = page.to_str().unwrap();
        let mut last = String::new();
        for (info, body) in blocks(page) {
            let at = format!("{page}, in a `{info}` block:\n{body}");
            let words: Vec<&str> = info.split_whitespace().collect();
            match words.as_slice() {
                ["zeus"] | ["zeus", "run"] => {
                    std::fs::write(&main, &body).unwrap();
                    let out = run(&["fmt", "main.zs"]);
                    assert_eq!(text(&out.stdout) + &text(&out.stderr), "", "{at}\nshould be\n{}", read(&main));
                    let out = run(&[words.get(1).unwrap_or(&"check"), "main.zs"]);
                    assert!(out.status.success(), "{at}\n{}", text(&out.stderr));
                    last = text(&out.stdout);
                }
                ["zeus", "in", file] => {
                    std::fs::write(tmp.file(file), &body).unwrap();
                    let out = run(&["fmt", file]);
                    assert_eq!(text(&out.stdout) + &text(&out.stderr), "", "{at}\nshould be\n{}", read(tmp.file(file)));
                    if page.ends_with("browser.md") && web {
                        let out = run(&["build", file, "--wasm"]);
                        assert_eq!(text(&out.stderr), "", "{at}");
                    }
                }
                ["zeus", "test", file] => {
                    std::fs::write(tmp.file(file), &body).unwrap();
                    let out = run(&["fmt", file]);
                    assert_eq!(text(&out.stdout) + &text(&out.stderr), "", "{at}\nshould be\n{}", read(tmp.file(file)));
                    last = text(&run(&["test", file]).stdout);
                    // Nobody knows the time it will take.
                    let end = last.rfind(", in ").unwrap_or_else(|| panic!("{at}\n{last}"));
                    last.replace_range(end.., ", in 60 ms\n");
                }
                // Some lines of a program of the repository.
                ["zeus", "from", file] => {
                    let whole = read(root(file));
                    body.lines().for_each(|l| assert!(whole.contains(l), "{file} has no `{l}`. {at}"));
                }
                ["zeus", kind, json @ ..] => {
                    std::fs::write(&main, &body).unwrap();
                    let cmd = if *kind == "stops" { "run" } else { "check" };
                    let out = run(&[&[cmd, "main.zs"][..], if json.is_empty() { &[] } else { &["--json"] }].concat());
                    assert_eq!(out.status.code(), Some(1), "{at}");
                    last = text(if json.is_empty() { &out.stderr } else { &out.stdout });
                    if *kind != "stops" {
                        let all: Vec<_> = last.match_indices("E0").map(|(i, _)| &last[i..i + 5]).collect();
                        assert_eq!(all, [*kind], "{at}\n{last}");
                        codes_shown += kind;
                    }
                }
                ["ruby"] if ruby => {
                    let out = Command::new("ruby")
                        .current_dir(&tmp.0)
                        .arg("-I")
                        .arg(root("ruby/lib"))
                        .args(["-e", &body])
                        .output()
                        .unwrap();
                    assert!(out.status.success(), "{at}\n{}", text(&out.stderr));
                    last = text(&out.stdout).replace("\r\n", "\n");
                }
                ["python"] if has_python() => {
                    let out = python(&["-c", &body], &tmp.0);
                    assert!(out.status.success(), "{at}\n{}", text(&out.stderr));
                    last = said(&out);
                }
                ["javascript"] if web => {
                    let mut node = Command::new("node");
                    let out = node.current_dir(&tmp.0).args(["--input-type=module", "-e", &body]).output().unwrap();
                    assert!(out.status.success(), "{at}\n{}", text(&out.stderr));
                    last = text(&out.stdout);
                }
                ["python" | "ruby" | "javascript"] => last = SKIPPED.to_string(),
                ["output"] if last == SKIPPED => {}
                ["output"] => assert_eq!(body, last, "{at}"),
                ["error"] => assert_eq!(body.trim(), last.replace("\n1 error\n", "").trim(), "{at}"),
                ["json"] => assert_eq!(no_space(&body), no_space(&last), "{at}"),
                ["help"] => assert_eq!(body, text(&run(&["--help"]).stdout), "{at}"),
                ["context", file, name] => {
                    let file = root("examples").join(file);
                    assert_eq!(body, text(&run(&["context", file.to_str().unwrap(), name]).stdout), "{at}");
                }
                [_, file] => {
                    let made = read(tmp.file(file));
                    for l in body.lines() {
                        assert!(made.contains(l), "{file} has no such line. {at}");
                    }
                }
                // `follows_its_grammar` reads this one.
                ["grammar"] => {}
                ["bash" | "c" | "soli" | "text"] => {}
                _ => panic!("nothing checks this. {at}"),
            }
        }
        pages += 1;
    }
    assert!(pages >= 14, "{pages} pages");
    let sources: String =
        ["lexer", "parser", "check", "source"].iter().map(|f| read(root(&format!("src/{f}.rs")))).collect();
    for (i, _) in sources.match_indices("\"E0") {
        let code = &sources[i + 1..i + 6];
        assert!(codes_shown.contains(code), "www/content/errors.md has no example of {code}");
    }
}
