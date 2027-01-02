//! From a checked module to a file on disk: writes the IR and the C around it,
//! and hands both to clang.

use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicUsize, Ordering};

use crate::ast::FnKind;
use crate::cache::Cache;
use crate::card;
use crate::codegen;
use crate::ir::*;
use crate::json::json_str;
use crate::source::Sources;
use crate::wasm;
use crate::writes;

/// The C that is part of every program: what a system gives, and the rest.
const NATIVE: &str = include_str!("runtime/native.c");
const WASM: [(&str, &str); 2] =
    [("wasm.c", include_str!("runtime/wasm.c")), ("workers.c", include_str!("runtime/workers.c"))];
const SHARED: [(&str, &str); 11] = [
    ("runtime.h", include_str!("runtime/runtime.h")),
    ("core.c", include_str!("runtime/core.c")),
    ("keep.c", include_str!("runtime/keep.c")),
    ("team.c", include_str!("runtime/team.c")),
    ("card.c", include_str!("runtime/card.c")),
    ("vulkan.c", include_str!("runtime/vulkan.c")),
    ("text.c", include_str!("runtime/text.c")),
    ("letters.h", include_str!("runtime/letters.h")),
    ("posix.c", include_str!("runtime/posix.c")),
    ("windows.c", include_str!("runtime/windows.c")),
    ("powers.h", include_str!("runtime/powers.h")),
];

pub struct Options {
    pub overflow: bool,
    pub native: bool,
    pub lib: bool,
    /// Keep what a debugger needs.
    pub debug: bool,
    pub fast: bool,
}

impl Options {
    fn codegen(&self, wasm: bool, threads: bool) -> codegen::Options {
        // The lines are for the debuggers of a system.
        codegen::Options { overflow: self.overflow, debug: self.debug && !wasm, fast: self.fast, wasm, threads }
    }
}

/// A directory that goes away with the value.
pub struct Scratch(pub PathBuf);

impl Scratch {
    pub fn new() -> Result<Self, String> {
        // Several threads make one at the same time, and the clock of macOS only
        // counts microseconds.
        static MADE: AtomicUsize = AtomicUsize::new(0);
        let made = MADE.fetch_add(1, Ordering::Relaxed);
        let nanos = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.subsec_nanos());
        let dir = std::env::temp_dir().join(format!("zeus-{}-{nanos}-{made}", std::process::id()));
        std::fs::create_dir(&dir).map_err(|e| format!("cannot create {}: {e}", dir.display()))?;
        Ok(Scratch(dir))
    }
}

impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

pub fn write(path: &Path, text: &str) -> Result<(), String> {
    std::fs::write(path, text).map_err(|e| format!("cannot write {}: {e}", path.display()))
}

/// The name of a module, as C can spell it.
pub fn module_name(path: &Path) -> String {
    let stem = path.file_stem().map_or("lib".into(), |s| s.to_string_lossy().into_owned());
    let mut name: String = stem.chars().map(|c| if c.is_ascii_alphanumeric() { c } else { '_' }).collect();
    if name.starts_with(|c: char| c.is_ascii_digit()) {
        name.insert(0, '_');
    }
    name
}

/// The command that installs clang, by what the system says of itself in
/// `/etc/os-release`: its name, then those of the systems it is made from.
fn gets_clang(system: &str) -> Option<&'static str> {
    let value = |key: &str| system.lines().find_map(|l| l.strip_prefix(key)?.strip_prefix('='));
    let names = ["ID", "ID_LIKE"].into_iter().filter_map(value);
    names.flat_map(|v| v.trim_matches(['"', '\'']).split_whitespace()).find_map(|name| match name {
        "arch" => Some("sudo pacman -S clang"),
        "debian" | "ubuntu" => Some("sudo apt install clang"),
        "fedora" => Some("sudo dnf install clang"),
        "alpine" => Some("sudo apk add clang"),
        _ => None,
    })
}

fn no_clang() -> String {
    let how = if cfg!(target_os = "macos") {
        Some("xcode-select --install")
    } else {
        gets_clang(&std::fs::read_to_string("/etc/os-release").unwrap_or_default())
    };
    let how = how.map_or(String::new(), |how| format!("\nTo install it: {how}"));
    format!("clang is not installed, and Zeus needs it to produce machine code{how}")
}

fn clang(cmd: &mut Command) -> Result<(), String> {
    let done = cmd.output().map_err(|e| match e.kind() {
        std::io::ErrorKind::NotFound => no_clang(),
        _ => format!("cannot run clang: {e}"),
    })?;
    if !done.status.success() {
        let text = String::from_utf8_lossy(&done.stderr);
        if text.contains("No available targets are compatible with triple \"wasm32") {
            return Err("this clang cannot make WebAssembly, and LLVM's own can: on macOS, `brew install llvm` has \
                        it, to put first in the PATH"
                .into());
        }
        // Where Microsoft's linker says what is wrong.
        let more = String::from_utf8_lossy(&done.stdout);
        return Err(format!("clang refused what Zeus generated. This is a bug in Zeus.\n{more}{text}"));
    }
    Ok(())
}

/// What every engine has since 2021, except that Safari waited for 2023.
const WASM_TARGET: [&str; 6] = [
    "--target=wasm32-unknown-unknown",
    "-msimd128",
    "-mbulk-memory",
    "-msign-ext",
    "-mnontrapping-fptoint",
    "-mmutable-globals",
];

/// For a program with a parallel loop.
const WASM_THREADS: [&str; 2] = ["-matomics", "-ftls-model=local-exec"];

/// So that the linker can leave out the functions that a program does not use.
const SECTIONS: [&str; 2] = ["-ffunction-sections", "-fdata-sections"];

/// A processor keeps its code by lines of 64 bytes, and a short loop across one
/// more of these can take a third longer. Without this it depends on what comes
/// before.
const FAST: [&str; 2] = ["-O2", "-falign-loops=64"];

/// The processor that `--native` compiles for, or `None` when nothing says it.
fn processor() -> Option<String> {
    const SAYS: [&str; 7] = ["vendor_id", "cpu family", "model", "flags", "Features", "CPU ", "isa"];
    let all = std::fs::read_to_string("/proc/cpuinfo").ok()?;
    let one = all.split("\n\n").next()?.lines().filter(|l| SAYS.iter().any(|s| l.starts_with(s)));
    Some(one.collect::<Vec<_>>().join("\n")).filter(|p| !p.is_empty())
}

/// A file for clang, and the object it becomes.
struct Part {
    file: String,
    text: String,
    args: Vec<&'static str>,
    /// Where the object is kept, if it is.
    kept: Option<PathBuf>,
}

/// Does `work` on every item, on all the processors.
fn each<T: Sync>(items: &[T], work: impl Fn(&T) -> Result<(), String> + Sync) -> Result<(), String> {
    let next = AtomicUsize::new(0);
    let take = || {
        while let Some(item) = items.get(next.fetch_add(1, Ordering::Relaxed)) {
            work(item)?;
        }
        Ok(())
    };
    let threads = std::thread::available_parallelism().map_or(1, |n| n.get()).min(items.len());
    std::thread::scope(|s| {
        let all: Vec<_> = (0..threads).map(|_| s.spawn(take)).collect();
        all.into_iter().try_for_each(|t| t.join().expect("no panic in it"))
    })
}

/// `NAME.js` and `NAME.wasm`: a module of JavaScript and what it loads.
pub fn compile_wasm(m: &Module, src: &Sources, out: &Path, opts: &Options) -> Result<(), String> {
    const FIRST: &str = "// Generated by zeus";
    if std::fs::read_to_string(out).is_ok_and(|old| !old.starts_with(FIRST)) {
        return Err(format!("{} exists and is not from zeus: choose another name with `-o`", out.display()));
    }
    if let Some(at) = writes::uses_system(m) {
        let (file, line, col) = src.at(at.start);
        return Err(format!(
            "{}:{line}:{col}: WebAssembly has no files, no input, no environment and no arguments. Let JavaScript \
             give what the program needs to one of its functions",
            file.path
        ));
    }
    let dir = Scratch::new()?;
    let cache = Cache::open((SHARED, WASM, WASM_TARGET, WASM_THREADS));
    let threads = writes::uses_threads(m);
    let program = codegen::generate(m, src, &opts.codegen(true, threads)) + &wasm::bridge(m, threads);
    let object = cache.as_ref().map(|c| c.path(("wasm", &program, opts.fast, threads)));
    let object = match object.clone().filter(|p| cache.as_ref().is_some_and(|c| c.has(p))) {
        Some(p) => p,
        None => {
            let made = wasm_object(&dir.0, &program, cache.as_ref(), opts, threads)?;
            if let (Some(cache), Some(kept)) = (&cache, object) {
                cache.keep(&made, &kept);
                cache.clean();
            }
            made
        }
    };
    let object = std::fs::read(object).map_err(|e| format!("cannot read what clang wrote: {e}"))?;
    let linked = wasm::link(&object, opts.debug, threads)
        .map_err(|e| format!("cannot make a module of what clang wrote. This is a bug in Zeus.\n{e}"))?;
    let name = out.file_stem().unwrap_or_default().to_string_lossy();
    let js = wasm::module(m, src, &name, &linked)?;
    let beside = out.with_extension("wasm");
    std::fs::write(&beside, linked.module).map_err(|e| format!("cannot write {}: {e}", beside.display()))?;
    write(out, &js)
}

/// The program with what it uses of the runtime, in one object.
fn wasm_object(
    dir: &Path,
    program: &str,
    cache: Option<&Cache>,
    opts: &Options,
    threads: bool,
) -> Result<PathBuf, String> {
    let file = |name: &str| dir.join(name);
    let clang_with = |args: &[&str], from: &str, to: &str| {
        let mut cmd = Command::new("clang");
        let more = if threads { &WASM_THREADS[..] } else { &[] };
        clang(cmd.args(WASM_TARGET).args(more).args(args).arg("-c").arg(file(from)).arg("-o").arg(file(to)))
    };
    let kept = cache.map(|c| c.path(("wasm.c", threads)));
    let runtime = match kept.clone().filter(|p| cache.is_some_and(|c| c.has(p))) {
        Some(p) => p,
        None => {
            for (name, text) in SHARED.iter().chain(&WASM) {
                write(&file(name), text)?;
            }
            clang_with(&["-O2", "-ffreestanding", "-emit-llvm"], "wasm.c", "wasm.bc")?;
            if let (Some(cache), Some(kept)) = (cache, kept) {
                cache.keep(&file("wasm.bc"), &kept);
            }
            file("wasm.bc")
        }
    };
    write(&file("program.ll"), program)?;
    clang_with(&["-emit-llvm", "-O0", "-Wno-override-module"], "program.ll", "program.bc")?;
    // clang links nothing for WebAssembly, but adds bitcode to the C that it
    // compiles, here none. Only what the program uses of the runtime goes in,
    // and is optimised with it.
    write(&file("all.c"), "")?;
    let (program, runtime) = (file("program.bc"), runtime.display().to_string());
    let mut link = vec![if opts.fast { "-O2" } else { "-O0" }, "-S", "-emit-llvm"];
    link.extend(["-Xclang", "-mlink-bitcode-file", "-Xclang", program.to_str().unwrap_or_default()]);
    link.extend(["-Xclang", "-mlink-builtin-bitcode", "-Xclang", &runtime]);
    clang_with(&link, "all.c", "all.ll")?;
    let all = std::fs::read_to_string(file("all.ll")).map_err(|e| format!("cannot read what clang wrote: {e}"))?;
    write(&file("last.ll"), &wasm::quick_products(&all))?;
    clang_with(&[link[0], "-Wno-override-module"], "last.ll", "program.o")?;
    Ok(file("program.o"))
}

/// Makes an executable or a library at `out`.
pub fn compile_to(m: &Module, src: &Sources, path: &Path, out: &Path, opts: &Options) -> Result<(), String> {
    let made = compile(m, src, path, out, opts)?;
    if made == out {
        return Ok(());
    }
    let failed = |e| format!("cannot write {}: {e}", out.display());
    if std::fs::metadata(out).is_ok_and(|m| !m.is_file()) {
        return std::fs::copy(made, out).map(|_| ()).map_err(failed);
    }
    // A program that uses the old one keeps it: the new file takes its name.
    let name = out.file_name().unwrap_or_default().to_string_lossy();
    let part = out.with_file_name(format!(".{name}.{}.tmp", std::process::id()));
    let done = std::fs::copy(made, &part).and_then(|_| std::fs::rename(&part, out));
    done.inspect_err(|_| drop(std::fs::remove_file(&part))).map_err(failed)
}

/// Makes an executable or a library, and gives its path: `out`, or a place in
/// the cache if the same one was made before.
pub fn compile(m: &Module, src: &Sources, path: &Path, out: &Path, opts: &Options) -> Result<PathBuf, String> {
    let name = module_name(path);
    let runtime: Vec<&str> = FAST.into_iter().chain(SECTIONS).collect();
    let mut parts = vec![("native.c".to_string(), NATIVE.to_string(), runtime)];
    let mut own = if opts.fast { FAST.to_vec() } else { vec!["-O0"] };
    if opts.native {
        own.push("-march=native");
    }
    if opts.lib {
        let all = wrappers(m, src, &name).into_iter().enumerate();
        parts.extend(all.map(|(i, text)| (format!("library{i}.c"), text, own.clone())));
    }
    let all = codegen::units(m, src, &opts.codegen(false, false)).into_iter().enumerate();
    parts.extend(all.map(|(i, text)| (format!("unit{i}.ll"), text, own.clone())));

    let processor = if opts.native { processor() } else { Some(String::new()) };
    let cache = Cache::open(SHARED);
    let place = |file: &str, text: &str, args: &[&str]| {
        let processor = if args.contains(&"-march=native") { processor.as_deref()? } else { "" };
        // The extension says to clang what it is, and nothing else counts.
        let kind = Path::new(file).extension().map(|e| e.to_os_string());
        // Microsoft's linker takes a file without an extension for a `.obj`.
        Some(cache.as_ref()?.path((kind, text, args, opts.lib, processor)).with_extension("o"))
    };
    let parts: Vec<Part> = parts
        .into_iter()
        .map(|(file, text, args)| Part { kept: place(&file, &text, &args), file, text, args })
        .collect();

    let mut link = Vec::new();
    if opts.lib {
        link.push("-shared".to_string());
        if cfg!(target_os = "macos") {
            // Without it, a C program would look for the library where it was built.
            let file = out.file_name().unwrap_or_default().to_string_lossy();
            link.push(format!("-Wl,-install_name,@rpath/{file}"));
        }
    }
    if cfg!(target_os = "macos") {
        link.push("-Wl,-dead_strip".into());
    } else if cfg!(windows) {
        // Microsoft's linker leaves out what nothing uses without being asked. But it
        // writes the time in the file, and the same program has to give the same one.
        link.push("-Wl,/Brepro".into());
    } else {
        link.push("-Wl,--gc-sections".into());
    }
    if cfg!(target_os = "linux") && !card::all(m).is_empty() {
        link.push("-ldl".into()); // apart until glibc 2.34
    }

    // On a Mac, what a debugger needs is not in the file: it is made beside it.
    // So is, on Windows, what a C program needs to be linked with a library.
    let beside = opts.debug && cfg!(target_os = "macos") || opts.lib && cfg!(windows);
    let all: Option<Vec<&PathBuf>> = parts.iter().map(|p| p.kept.as_ref()).collect();
    let kept = all.filter(|_| !beside).and_then(|all| Some(cache.as_ref()?.path((all, &link))));
    let kept = kept.map(|p| p.with_extension(std::env::consts::EXE_EXTENSION));
    let has = |p: &Option<PathBuf>| p.as_ref().is_some_and(|p| cache.as_ref().is_some_and(|c| c.has(p)));
    if opts.lib {
        write(&out.with_file_name(format!("{name}.h")), &header(m, &name))?;
        write(&out.with_file_name(format!("{name}.json")), &manifest(m, src, &name))?;
    }
    if let Some(kept) = kept.clone().filter(|_| has(&kept)) {
        return Ok(kept);
    }

    let dir = Scratch::new()?;
    for (name, text) in SHARED {
        write(&dir.0.join(name), text)?;
    }
    let made = |p: &Part| dir.0.join(&p.file).with_extension("o");
    let missing: Vec<&Part> = parts.iter().filter(|p| !has(&p.kept)).collect();
    each(&missing, |part| {
        let file = dir.0.join(&part.file);
        write(&file, &part.text)?;
        let mut cmd = Command::new("clang");
        cmd.args(&part.args).args(["-Wno-override-module", "-c"]);
        if opts.lib {
            cmd.arg("-DZS_LIB");
            // All code can move on Windows, and what is not exported is hidden.
            if cfg!(not(windows)) {
                cmd.args(["-fPIC", "-fvisibility=hidden"]);
            }
        }
        clang(cmd.arg(file).arg("-o").arg(made(part)))?;
        if let (Some(cache), Some(kept)) = (&cache, &part.kept) {
            cache.keep(&made(part), kept);
        }
        Ok(())
    })?;
    // What was just made is there for sure.
    let objects = parts.iter().map(|p| match &p.kept {
        Some(kept) if !missing.iter().any(|m| std::ptr::eq(*m, p)) => kept.clone(),
        _ => made(p),
    });
    let mut cmd = Command::new("clang");
    cmd.args(objects).args(&link).arg("-o").arg(out);
    if cfg!(not(windows)) {
        cmd.args(["-lm", "-lpthread"]);
    }
    clang(&mut cmd)?;
    if beside && cfg!(target_os = "macos") {
        // The linker leaves the lines in the objects, which are about to go.
        let done = Command::new("dsymutil").arg(out).output().map_err(|e| format!("cannot run dsymutil: {e}"))?;
        if !done.status.success() {
            return Err(format!("dsymutil failed: {}", String::from_utf8_lossy(&done.stderr)));
        }
    }
    if let (Some(cache), Some(kept)) = (&cache, kept) {
        cache.keep(out, &kept);
        cache.clean();
    }
    Ok(out.to_path_buf())
}

/// The exported functions, each with the array parameters it may write.
fn exports(m: &Module) -> Vec<(&Func, Vec<bool>)> {
    let written = writes::written(m);
    m.fns.iter().zip(written).filter(|(f, _)| f.kind == FnKind::Export).collect()
}

fn c_scalar(t: &Ty) -> &'static str {
    match t {
        Ty::Float => "double",
        Ty::Float32 => "float",
        Ty::Bool | Ty::Byte => "uint8_t",
        Ty::Int8 => "int8_t",
        Ty::Int16 => "int16_t",
        Ty::Int32 => "int32_t",
        _ => "int64_t",
    }
}

/// Names for the header: the ones in the source, unless C cannot take them.
fn header_names(f: &Func) -> Vec<String> {
    const TAKEN: &str = " auto bool break case char const continue default do double else enum extern false float for \
        goto if inline int long register restrict return short signed sizeof static struct switch true typedef union \
        unsigned void volatile while class new delete this template operator private public result result_len ";
    let mut used: Vec<String> = Vec::new();
    let mut names = Vec::new();
    for (n, _) in &f.params {
        let mut n = n.clone();
        while TAKEN.contains(&format!(" {n} ")) || used.contains(&n) || used.contains(&format!("{n}_len")) {
            n.push('_');
        }
        used.extend([n.clone(), format!("{n}_len")]);
        names.push(n);
    }
    names
}

fn prototype(f: &Func, name: &str, params: &[String], writes: &[bool]) -> String {
    let mut p = Vec::new();
    for ((n, (_, t)), w) in params.iter().zip(&f.params).zip(writes) {
        match t {
            Ty::Str => p.push(format!("const char *{n}, int64_t {n}_len")),
            Ty::Array(t) => p.push(format!("{}{} *{n}, int64_t {n}_len", if *w { "" } else { "const " }, c_scalar(t))),
            t => p.push(format!("{} {n}", c_scalar(t))),
        }
    }
    match &f.ret {
        Ty::Void => {}
        Ty::Str => p.push("char **result, int64_t *result_len".into()),
        Ty::Array(t) => p.push(format!("{} **result, int64_t *result_len", c_scalar(t))),
        t => p.push(format!("{} *result", c_scalar(t))),
    }
    let p = if p.is_empty() { "void".to_string() } else { p.join(", ") };
    format!("int32_t {name}_{}({p})", f.name)
}

pub fn header(m: &Module, name: &str) -> String {
    let mut o = format!(
        "// Generated by zeus. Every function returns 0, or 1 when it failed:\n\
         // {name}_error() then says why, until the next call on this thread.\n\
         // Arrays are used in place; a const one is only read. A string or an array that\n\
         // comes back is released with {name}_free().\n\
         #pragma once\n#include <stdint.h>\n\n#ifdef __cplusplus\nextern \"C\" {{\n#endif\n\n"
    );
    for (f, w) in exports(m) {
        o.push_str(&format!("// {}\n{};\n", m.signature(f), prototype(f, name, &header_names(f), &w)));
    }
    o.push_str(&format!("\nconst char *{name}_error(void);\nvoid {name}_free(void *p);\n\n"));
    o.push_str("#ifdef __cplusplus\n}\n#endif\n");
    o
}

/// The C around a library, in files for as many clangs at once: what every
/// library has, then its functions.
pub fn wrappers(m: &Module, src: &Sources, name: &str) -> Vec<String> {
    const HEAD: &str = "#include \"runtime.h\"\n#include <stdio.h>\n#include <stdlib.h>\n#include <string.h>\n\
        #ifdef _WIN32\n#define ZS_API __declspec(dllexport)\n\
        #else\n#define ZS_API __attribute__((visibility(\"default\")))\n#endif\n\
        __attribute__((unused)) static void *give(const void *from, size_t size) {\n  \
        char *to = zs_memory(size + 1);\n  \
        if (size) memcpy(to, from, size);\n  to[size] = 0;\n  return to;\n}\n";
    const FUNCTIONS: usize = 50;
    let mut files: Vec<String> = Vec::new();
    let mut o = String::from(HEAD);
    // After a failure too, the caller finds what the graphics card wrote.
    let cards = !card::all(m).is_empty();
    let mut know = String::from(if cards { "void zs_card_end(void);\n" } else { "" });
    if m.fns.iter().any(|f| !f.keeps.is_empty()) {
        know.push_str("int32_t zs_keep_enter(void);\nvoid zs_keep_leave(void);\n");
    }
    o.push_str(&format!("ZS_API const char *{name}_error(void) {{ return z_error; }}\n"));
    o.push_str(&format!("ZS_API void {name}_free(void *p) {{ free(p); }}\n"));
    let mut cases = String::new();
    for (index, (f, w)) in exports(m).into_iter().enumerate() {
        cases.push_str(&slot_case(f, name, index));
        if index % FUNCTIONS == 0 {
            files.push(format!("{HEAD}{know}"));
        }
        let (mut types, mut args, mut setup) = (String::new(), String::new(), String::new());
        // No source name appears here: one called `free` would hide C's.
        let names: Vec<String> = (0..f.params.len()).map(|i| format!("p{i}")).collect();
        for (n, (_, t)) in names.iter().zip(&f.params) {
            match t {
                Ty::Str => {
                    types.push_str(", const ZStr *");
                    setup.push_str(&format!("  ZStr z_{n} = {{{n}, {n}_len}};\n"));
                    args.push_str(&format!(", &z_{n}"));
                }
                Ty::Array(_) => {
                    types.push_str(", ZArray *");
                    setup.push_str(&format!("  ZArray z_{n} = {{(char *){n}, {n}_len, {n}_len, &z_a}};\n"));
                    args.push_str(&format!(", &z_{n}"));
                }
                t => {
                    types.push_str(&format!(", {}", c_scalar(t)));
                    args.push_str(&format!(", {n}"));
                }
            }
        }
        // What comes back lives in the arena of the call: the caller gets a copy.
        let (out, after) = match &f.ret {
            Ty::Void => ("(void *)0", String::new()),
            Ty::Str => {
                setup.push_str("  ZStr z_r;\n");
                ("&z_r", "  *result = give(z_r.ptr, (size_t)z_r.len);\n  *result_len = z_r.len;\n".into())
            }
            Ty::Array(t) => {
                setup.push_str("  ZArray *z_r;\n");
                let size = format!("(size_t)z_r->len * sizeof({})", c_scalar(t));
                ("&z_r", format!("  *result = give(z_r->data, {size});\n  *result_len = z_r->len;\n"))
            }
            _ => ("result", String::new()),
        };
        // The calls that use what the library keeps wait for one another.
        let (enter, leave) = match f.keeps.is_empty() {
            true => ("", ""),
            false => ("  if (!zs_keep_enter()) return 1;\n", "  zs_keep_leave();\n"),
        };
        let mut failed = String::from("return 1;");
        if cards || !leave.is_empty() {
            let back = if cards { "zs_card_end(); " } else { "" };
            failed = format!("{{ {back}{}return 1; }}", leave.trim_start().replace('\n', " "));
        }
        let prototype = prototype(f, name, &names, &w);
        o.push_str(&format!("{prototype};\n"));
        files[index / FUNCTIONS].push_str(&format!(
            "\nvoid zx_{0}(ZArena *{types}, void *);\nZS_API {prototype} {{\n{enter}  ZGuard z_g;\n  z_g.top = z_top;\n  \
             z_g.outer = z_guard;\n  z_g.caught = 0;\n  if (ZS_SET(z_g.jump)) {failed}\n  \
             z_guard = &z_g;\n  ZArena z_a;\n  zs_arena_open(&z_a);\n{setup}  zx_{0}(&z_a{args}, {out});\n{after}  \
             zs_arena_close(&z_a);\n  z_guard = z_g.outer;\n{leave}  return 0;\n}}\n",
            f.name,
        ));
    }
    o.push_str(&format!(
        "\nZS_API const char *zeus_manifest(void) {{\n  return {};\n}}\n",
        c_string(&manifest(m, src, name))
    ));
    o.push_str("ZS_API const char *zeus_error(void) { return z_error; }\n");
    o.push_str("ZS_API void zeus_free(void *p) { free(p); }\n");
    o.push_str(&format!(
        "typedef struct {{ union {{ int64_t i; double f; void *p; }} v; int64_t len; }} ZSlot;\n\
         ZS_API int32_t zeus_call(int32_t index, const ZSlot *a, ZSlot *r) {{\n  (void)a;\n  (void)r;\n  \
         switch (index) {{\n{cases}  }}\n  snprintf(z_error, sizeof z_error, \"there is no function %d\", index);\n  \
         return 1;\n}}\n"
    ));
    files.push(o);
    files
}

/// One function called with its arguments in slots of 16 bytes: a number, or
/// an address and a length. A host then needs no knowledge of C signatures.
fn slot_case(f: &Func, name: &str, index: usize) -> String {
    let mut args = Vec::new();
    for (i, (_, t)) in f.params.iter().enumerate() {
        args.push(match t {
            Ty::Str | Ty::Array(_) => format!("a[{i}].v.p, a[{i}].len"),
            Ty::Float => format!("a[{i}].v.f"),
            Ty::Float32 => format!("(float)a[{i}].v.f"),
            t => format!("({})a[{i}].v.i", c_scalar(t)),
        });
    }
    let (setup, out, after) = match &f.ret {
        Ty::Void => (String::new(), None, ""),
        Ty::Str => ("char *z = 0; ".into(), Some("&z, &r->len"), "r->v.p = z; "),
        Ty::Array(t) => (format!("{} *z = 0; ", c_scalar(t)), Some("&z, &r->len"), "r->v.p = z; "),
        Ty::Float => (String::new(), Some("&r->v.f"), ""),
        Ty::Float32 => ("float z = 0; ".into(), Some("&z"), "r->v.f = z; "),
        t => (format!("{} z = 0; ", c_scalar(t)), Some("&z"), "r->v.i = z; "),
    };
    args.extend(out.map(str::to_string));
    format!("    case {index}: {{ {setup}int32_t e = {name}_{}({}); {after}return e; }}\n", f.name, args.join(", "))
}

/// A C string literal, one line of source for each line of text.
fn c_string(s: &str) -> String {
    let mut o = String::from("\"");
    for b in s.bytes() {
        match b {
            b'"' => o.push_str("\\\""),
            b'\\' => o.push_str("\\\\"),
            b'\n' => o.push_str("\\n\"\n    \""),
            32..127 => o.push(b as char),
            // Three octal digits: a hexadecimal escape would swallow what follows.
            b => o.push_str(&format!("\\{b:03o}")),
        }
    }
    o + "\""
}

pub fn effects_json(e: Effects) -> String {
    let all = [
        (e.prints, "prints"),
        (e.allocates, "allocates"),
        (e.calls_c, "calls_c"),
        (e.reads_system, "reads_system"),
        (e.changes_system, "changes_system"),
        (e.runs_block, "runs_block"),
        (e.keeps, "keeps"),
    ];
    let on: Vec<String> = all.iter().filter(|(b, _)| *b).map(|(_, n)| json_str(n)).collect();
    format!("[{}]", on.join(","))
}

pub fn manifest(m: &Module, src: &Sources, name: &str) -> String {
    let fns: Vec<String> = exports(m)
        .iter()
        .map(|(f, w)| {
            let params: Vec<String> = f
                .params
                .iter()
                .zip(w)
                .map(|((n, t), w)| {
                    let writes = if matches!(t, Ty::Array(_)) { format!(",\"writes\":{w}") } else { String::new() };
                    format!("{{\"name\":{},\"type\":{}{writes}}}", json_str(n), json_str(&m.ty_name(t)))
                })
                .collect();
            let ret = if f.ret == Ty::Void { "null".to_string() } else { json_str(&m.ty_name(&f.ret)) };
            format!(
                "    {{\"name\":{},\"symbol\":{},\"params\":[{}],\"returns\":{ret},\"effects\":{}}}",
                json_str(&f.name),
                json_str(&format!("{name}_{}", f.name)),
                params.join(","),
                effects_json(f.effects)
            )
        })
        .collect();
    // What to look at to know that the library is out of date.
    let files = (0..src.files.len()).filter(|&i| !src.files[i].own);
    let sources: Vec<String> = files.map(|i| json_str(src.route(0, i).trim_start_matches("./"))).collect();
    // Version 1 of the convention had no arrays for results: a host that knows
    // only that one can still call a library without them.
    let abi = if exports(m).iter().any(|(f, _)| matches!(f.ret, Ty::Array(_))) { 2 } else { 1 };
    format!(
        "{{\n  \"module\": {},\n  \"sources\": [{}],\n  \"abi\": {abi},\n  \"error\": {},\n  \"free\": {},\n  \"functions\": [\n{}\n  ]\n}}\n",
        json_str(name),
        sources.join(", "),
        json_str(&format!("{name}_error")),
        json_str(&format!("{name}_free")),
        fns.join(",\n")
    )
}

#[cfg(test)]
mod tests {
    use super::{Scratch, gets_clang};

    /// `zeus test` builds its files at the same time, each in a folder.
    #[test]
    fn threads_do_not_share_a_folder() {
        std::thread::scope(|s| {
            let make = || (0..100).map(|_| Scratch::new()).collect::<Vec<_>>();
            let all: Vec<_> = (0..8).map(|_| s.spawn(make)).collect();
            assert!(all.into_iter().flat_map(|t| t.join().unwrap()).all(|made| made.is_ok()));
        });
    }

    #[test]
    fn says_how_to_install_clang() {
        let omarchy = "NAME=\"Omarchy\"\nID=omarchy\nID_LIKE=arch\nBUILD_ID=\"4.6.1\"\n";
        assert_eq!(gets_clang(omarchy), Some("sudo pacman -S clang"));
        assert_eq!(gets_clang("ID=arch\n"), Some("sudo pacman -S clang"));
        assert_eq!(gets_clang("ID=pop\nID_LIKE=\"ubuntu debian\"\n"), Some("sudo apt install clang"));
        assert_eq!(gets_clang("ID=nixos\n"), None);
        assert_eq!(gets_clang(""), None);
    }
}
