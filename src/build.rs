//! From a checked module to a file on disk: writes the IR and the C around it,
//! and hands both to clang.

use std::path::{Path, PathBuf};
use std::process::Command;

use crate::ast::FnKind;
use crate::codegen;
use crate::diag::json_str;
use crate::ir::*;
use crate::writes;

const RUNTIME: &str = include_str!("runtime.c");

pub struct Options {
    pub overflow: bool,
    pub native: bool,
    pub lib: bool,
}

/// A directory that goes away with the value.
pub struct Scratch(pub PathBuf);

impl Scratch {
    pub fn new() -> Result<Self, String> {
        let nanos = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.subsec_nanos());
        let dir = std::env::temp_dir().join(format!("zeus-{}-{nanos}", std::process::id()));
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

pub fn compile(m: &Module, src: &str, path: &Path, out: &Path, opts: &Options) -> Result<(), String> {
    let dir = Scratch::new()?;
    let ir = dir.0.join("module.ll");
    let c = dir.0.join("runtime.c");
    let file = path.display().to_string();
    write(&ir, &codegen::generate(m, src, &file, &codegen::Options { overflow: opts.overflow }))?;
    let name = module_name(path);
    let mut runtime = RUNTIME.to_string();
    if opts.lib {
        runtime.push_str(&wrappers(m, &name));
    }
    write(&c, &runtime)?;
    let mut cmd = Command::new("clang");
    cmd.args(["-O2", "-Wno-override-module"]);
    if opts.native {
        cmd.arg("-march=native");
    }
    if opts.lib {
        cmd.args(["-DZS_LIB", "-shared", "-fPIC", "-fvisibility=hidden"]);
        if cfg!(target_os = "macos") {
            // Without it, a C program would look for the library where it was built.
            let file = out.file_name().unwrap_or_default().to_string_lossy();
            cmd.arg(format!("-Wl,-install_name,@rpath/{file}"));
        }
    }
    cmd.arg(&ir).arg(&c).arg("-o").arg(out).args(["-lm", "-lpthread"]);
    let done = cmd.output().map_err(|e| match e.kind() {
        std::io::ErrorKind::NotFound => "clang is not installed, and Zeus needs it to produce machine code".to_string(),
        _ => format!("cannot run clang: {e}"),
    })?;
    if !done.status.success() {
        let text = String::from_utf8_lossy(&done.stderr);
        return Err(format!("clang refused what Zeus generated. This is a bug in Zeus.\n{text}"));
    }
    if opts.lib {
        write(&out.with_file_name(format!("{name}.h")), &header(m, &name))?;
        write(&out.with_file_name(format!("{name}.json")), &manifest(m, &name))?;
    }
    Ok(())
}

/// The exported functions, each with the array parameters it may write.
fn exports(m: &Module) -> Vec<(&Func, Vec<bool>)> {
    let written = writes::written(m);
    m.fns.iter().zip(written).filter(|(f, _)| f.kind == FnKind::Export).collect()
}

fn c_scalar(t: &Ty) -> &'static str {
    match t {
        Ty::Float => "double",
        Ty::Bool | Ty::Byte => "uint8_t",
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
        t => p.push(format!("{} *result", c_scalar(t))),
    }
    let p = if p.is_empty() { "void".to_string() } else { p.join(", ") };
    format!("int32_t {name}_{}({p})", f.name)
}

fn header(m: &Module, name: &str) -> String {
    let mut o = format!(
        "// Generated by zeus. Every function returns 0, or 1 when it failed:\n\
         // {name}_error() then says why, until the next call on this thread.\n\
         // Arrays are used in place; a const one is only read. A string that comes back is\n\
         // released with {name}_free().\n\
         #pragma once\n#include <stdint.h>\n\n#ifdef __cplusplus\nextern \"C\" {{\n#endif\n\n"
    );
    for (f, w) in exports(m) {
        o.push_str(&format!("// {}\n{};\n", m.signature(f), prototype(f, name, &header_names(f), &w)));
    }
    o.push_str(&format!("\nconst char *{name}_error(void);\nvoid {name}_free(void *p);\n\n"));
    o.push_str("#ifdef __cplusplus\n}\n#endif\n");
    o
}

fn wrappers(m: &Module, name: &str) -> String {
    let mut o = String::from("\n#define ZS_API __attribute__((visibility(\"default\")))\n");
    o.push_str(&format!("ZS_API const char *{name}_error(void) {{ return z_error; }}\n"));
    o.push_str(&format!("ZS_API void {name}_free(void *p) {{ free(p); }}\n"));
    let mut cases = String::new();
    for (index, (f, w)) in exports(m).into_iter().enumerate() {
        cases.push_str(&slot_case(f, name, index));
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
        let (out, after) = match f.ret {
            Ty::Void => ("(void *)0", ""),
            Ty::Str => (
                "&z_s",
                "  char *z_p = malloc((size_t)z_s.len + 1);\n  if (!z_p) fail(0, 0, \"out of memory\");\n  \
                 memcpy(z_p, z_s.ptr, (size_t)z_s.len);\n  z_p[z_s.len] = 0;\n  *result = z_p;\n  *result_len = z_s.len;\n",
            ),
            _ => ("result", ""),
        };
        if f.ret == Ty::Str {
            setup.push_str("  ZStr z_s;\n");
        }
        o.push_str(&format!(
            "\nvoid zx_{0}(ZArena *{types}, void *);\nZS_API {1} {{\n  ZGuard z_g, *volatile z_outer = z_guard;\n  \
             z_g.top = z_top;\n  if (setjmp(z_g.jump)) {{\n    z_guard = z_outer;\n    return 1;\n  }}\n  \
             z_guard = &z_g;\n  ZArena z_a;\n  zs_arena_open(&z_a);\n{setup}  zx_{0}(&z_a{args}, {out});\n{after}  \
             zs_arena_close(&z_a);\n  z_guard = z_outer;\n  return 0;\n}}\n",
            f.name,
            prototype(f, name, &names, &w),
        ));
    }
    o.push_str(&format!(
        "\nZS_API const char *zeus_manifest(void) {{\n  return {};\n}}\n",
        c_string(&manifest(m, name))
    ));
    o.push_str("ZS_API const char *zeus_error(void) { return z_error; }\n");
    o.push_str("ZS_API void zeus_free(void *p) { free(p); }\n");
    o.push_str(&format!(
        "typedef struct {{ union {{ int64_t i; double f; void *p; }} v; int64_t len; }} ZSlot;\n\
         ZS_API int32_t zeus_call(int32_t index, const ZSlot *a, ZSlot *r) {{\n  (void)a;\n  (void)r;\n  \
         switch (index) {{\n{cases}  }}\n  snprintf(z_error, sizeof z_error, \"there is no function %d\", index);\n  \
         return 1;\n}}\n"
    ));
    o
}

/// One function called with its arguments in slots of 16 bytes: a number, or
/// an address and a length. A host then needs no knowledge of C signatures.
fn slot_case(f: &Func, name: &str, index: usize) -> String {
    let mut args = Vec::new();
    for (i, (_, t)) in f.params.iter().enumerate() {
        args.push(match t {
            Ty::Str | Ty::Array(_) => format!("a[{i}].v.p, a[{i}].len"),
            Ty::Float => format!("a[{i}].v.f"),
            t => format!("({})a[{i}].v.i", c_scalar(t)),
        });
    }
    let (setup, out, after) = match &f.ret {
        Ty::Void => (String::new(), None, ""),
        Ty::Str => (String::new(), Some("(char **)&r->v.p, &r->len"), ""),
        Ty::Float => (String::new(), Some("&r->v.f"), ""),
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
    let all = [(e.prints, "prints"), (e.allocates, "allocates"), (e.calls_c, "calls_c")];
    let on: Vec<String> = all.iter().filter(|(b, _)| *b).map(|(_, n)| json_str(n)).collect();
    format!("[{}]", on.join(","))
}

fn manifest(m: &Module, name: &str) -> String {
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
    format!(
        "{{\n  \"module\": {},\n  \"abi\": 1,\n  \"error\": {},\n  \"free\": {},\n  \"functions\": [\n{}\n  ]\n}}\n",
        json_str(name),
        json_str(&format!("{name}_error")),
        json_str(&format!("{name}_free")),
        fns.join(",\n")
    )
}
