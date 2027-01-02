//! WebAssembly: from the object file that clang writes to a module that an
//! engine loads, and the JavaScript that makes it look like any other one.
//!
//! clang already put the program and the runtime in one object, so there is
//! nothing to link: the addresses move to leave room for the stack, and the
//! memory, the table and the stack pointer that the object asks for become its
//! own.

use crate::ast::FnKind;
use crate::card;
use crate::ir::*;
use crate::source::Sources;

/// The stack is at the start of the memory: past its end, an engine stops.
const STACK: u32 = 1 << 20;
const PAGE: u32 = 1 << 16;
/// The most pages that 32 bits can tell apart.
const PAGES: u32 = 1 << 16;

/// The functions of C that JavaScript has too, on 64-bit floats. Those on 32
/// bits have one more letter, `sinf`, and the module rounds what comes back.
const MATH: [(&str, &str); 30] = [
    ("acos", "Math.acos"),
    ("acosh", "Math.acosh"),
    ("asin", "Math.asin"),
    ("asinh", "Math.asinh"),
    ("atan", "Math.atan"),
    ("atan2", "Math.atan2"),
    ("atanh", "Math.atanh"),
    ("cbrt", "Math.cbrt"),
    ("ceil", "Math.ceil"),
    ("cos", "Math.cos"),
    ("cosh", "Math.cosh"),
    ("exp", "Math.exp"),
    ("exp2", "(x) => 2 ** x"),
    ("expm1", "Math.expm1"),
    ("fabs", "Math.abs"),
    ("floor", "Math.floor"),
    ("fmod", "(x, y) => x % y"),
    ("hypot", "Math.hypot"),
    ("ldexp", "(x, n) => x * 2 ** n"), // LLVM makes it from a power of 2
    ("log", "Math.log"),
    ("log10", "Math.log10"),
    ("log1p", "Math.log1p"),
    ("log2", "Math.log2"),
    ("pow", "(x, y) => (x === 1 || (x === -1 && Math.abs(y) === Infinity) ? 1 : x ** y)"),
    ("round", "$round"),
    ("sin", "Math.sin"),
    ("sinh", "Math.sinh"),
    ("tan", "Math.tan"),
    ("tanh", "Math.tanh"),
    ("trunc", "Math.trunc"),
];

// ---- the format -----------------------------------------------------------

/// Reads an object. Past the end it gives zeros, which no check accepts.
struct Reader<'a> {
    b: &'a [u8],
    at: usize,
}
impl<'a> Reader<'a> {
    fn new(b: &'a [u8]) -> Self {
        Reader { b, at: 0 }
    }
    fn end(&self) -> bool {
        self.at >= self.b.len()
    }
    fn byte(&mut self) -> u8 {
        self.at += 1;
        self.b.get(self.at - 1).copied().unwrap_or(0)
    }
    /// A number in groups of 7 bits, from the lowest.
    fn number(&mut self) -> u32 {
        let mut n = 0u64;
        for shift in (0..35).step_by(7) {
            let b = self.byte();
            n |= u64::from(b & 127) << shift;
            if b < 128 {
                break;
            }
        }
        n as u32
    }
    fn signed(&mut self) -> i32 {
        let from = self.at;
        let n = self.number();
        let bits = 7 * (self.at - from);
        if bits < 32 { ((n << (32 - bits)) as i32) >> (32 - bits) } else { n as i32 }
    }
    fn take(&mut self, n: u32) -> &'a [u8] {
        let from = self.at.min(self.b.len());
        self.at = (from + n as usize).min(self.b.len());
        &self.b[from..self.at]
    }
    fn list(&mut self) -> &'a [u8] {
        let n = self.number();
        self.take(n)
    }
}

fn number(out: &mut Vec<u8>, mut n: u32) {
    while n > 127 {
        out.push(n as u8 | 128);
        n >>= 7;
    }
    out.push(n as u8);
}
fn list(out: &mut Vec<u8>, b: &[u8]) {
    number(out, b.len() as u32);
    out.extend(b);
}
const END: u8 = 0x0b;

/// `i32.const n`. No address reaches the sign bit.
fn constant(out: &mut Vec<u8>, n: u32) {
    out.push(0x41);
    let mut n = n;
    while n > 63 {
        out.push(n as u8 & 127 | 128);
        n >>= 7;
    }
    out.push(n as u8);
}

/// Adds `base` to the addresses that a `reloc` section lists.
fn relocate(section: &mut [u8], relocations: &[u8], base: u32) -> Result<(), String> {
    let mut r = Reader::new(relocations);
    r.number(); // the section, that its name gives too
    for _ in 0..r.number() {
        let (kind, at) = (r.byte(), r.number() as usize);
        r.number();
        // Which ones have something to add: addresses, and places in a section.
        if matches!(kind, 3..=5 | 8 | 9 | 21) {
            r.signed();
        }
        let place = section.get_mut(at..).ok_or("an address is out of place")?;
        match kind {
            // In code: a number on 5 bytes, without or with a sign.
            3 | 4 => {
                let mut n = Reader::new(place).number().wrapping_add(base);
                for (i, b) in place.iter_mut().take(5).enumerate() {
                    *b = n as u8 & 127 | if i < 4 { 128 } else { 0 };
                    n >>= 7;
                }
            }
            5 => {
                let word = place.first_chunk_mut::<4>().ok_or("an address is out of place")?;
                *word = u32::from_le_bytes(*word).wrapping_add(base).to_le_bytes();
            }
            // Functions, types, globals and tables stay where they are. So do the
            // variables that each thread has (21), see `Threads`.
            0..=2 | 6 | 7 | 20 | 21 | 26 => {}
            _ => return Err(format!("relocation {kind} is not known")),
        }
    }
    Ok(())
}

/// The limits of a memory or of a table, which are not kept.
fn limits(r: &mut Reader) {
    if r.number() & 1 == 1 {
        r.number();
    }
    r.number();
}

/// The room for the functions that are called by their address.
fn table_size(elements: &[u8]) -> u32 {
    let mut r = Reader::new(elements);
    let mut size = 1;
    for _ in 0..r.number() {
        let flags = r.number();
        if flags & 2 != 0 {
            r.number();
        }
        r.byte();
        let from = r.signed() as u32;
        r.byte();
        if flags & 2 != 0 {
            r.byte();
        }
        let count = r.number();
        size = size.max(from + count);
        for _ in 0..count {
            r.number();
        }
    }
    size
}

/// The pieces of data for the variables that each thread has.
fn own_variables(linking: &[u8]) -> Vec<u32> {
    let mut r = Reader::new(linking);
    r.number();
    let mut out = Vec::new();
    while !r.end() {
        let (id, mut r) = (r.byte(), Reader::new(r.list()));
        if id == 5 {
            for i in 0..r.number() {
                r.list();
                r.number(); // the alignment
                if r.number() & 2 != 0 {
                    out.push(i);
                }
            }
        }
    }
    out
}

pub struct Linked {
    pub module: Vec<u8>,
    /// The functions of C that it calls.
    pub wanted: Vec<String>,
    /// It has a `try`.
    pub tries: bool,
    pub threads: Option<Threads>,
}

/// What a module with a parallel loop needs. Each of its threads is an instance
/// of it, and JavaScript gives them the same memory.
///
/// The variables that each thread has are at the address `own`, a global, plus
/// their place in the object. The first thread has them in its data, like the
/// others: only the workers need room for them.
pub struct Threads {
    /// Where the module says if its memory is shared, or not as it is written.
    pub kind: usize,
    /// The pages it starts with.
    pub pages: u32,
    /// From where to where the variables of a thread are, in the object.
    pub own: (u32, u32),
}

/// Adds an item to a section, and answers how many there were.
fn append(section: &mut Vec<u8>, item: &[u8]) -> u32 {
    let mut r = Reader::new(section);
    let count = r.number();
    let mut all = Vec::with_capacity(section.len() + item.len() + 1);
    number(&mut all, count + 1);
    all.extend(&section[r.at.min(section.len())..]);
    all.extend(item);
    *section = all;
    count
}

/// The module in an object. `names` keeps those of the functions, which a
/// profiler and the trace of an error show. With `threads` the memory comes from
/// JavaScript, and the function `load` fills it: only one of the instances does.
pub fn link(object: &[u8], names: bool, threads: bool) -> Result<Linked, String> {
    let mut sections: Vec<Vec<u8>> = vec![Vec::new(); 14];
    let (mut linking, mut moves) = (&[][..], Vec::new());
    let mut r = Reader::new(object);
    if r.take(8) != b"\0asm\x01\0\0\0" {
        return Err("this is not a WebAssembly object".into());
    }
    while !r.end() {
        let (id, body) = (r.byte(), r.list());
        if id > 0 {
            *sections.get_mut(id as usize).ok_or("a section is not known")? = body.to_vec();
            continue;
        }
        let mut c = Reader::new(body);
        match c.list() {
            b"linking" => linking = &body[c.at..],
            b"reloc.CODE" => moves.push((10, &body[c.at..])),
            b"reloc.DATA" => moves.push((11, &body[c.at..])),
            _ => {}
        }
    }
    for (id, relocations) in moves {
        relocate(&mut sections[id], relocations, STACK)?;
    }

    // Only functions are still imported.
    let mut imports: Vec<u8> = Vec::new();
    let (mut wanted, mut tries) = (Vec::new(), false);
    let mut count = 0;
    let mut globals: Vec<&[u8]> = Vec::new();
    let old = std::mem::take(&mut sections[2]);
    let mut r = Reader::new(&old);
    for _ in 0..r.number() {
        let from = r.at;
        let (module, name) = (r.list(), r.list());
        match r.byte() {
            0 => {
                r.number();
                imports.extend(&old[from..r.at]);
                count += 1;
                match module {
                    b"env" => wanted.push(String::from_utf8_lossy(name).into_owned()),
                    _ => tries |= name == b"attempt",
                }
            }
            1 => {
                let kind = r.byte();
                limits(&mut r);
                sections[4] = vec![1, kind, 0];
                let size = table_size(&sections[9]);
                number(&mut sections[4], size);
            }
            2 => limits(&mut r),
            3 if matches!(name, b"__stack_pointer" | b"__tls_base") && r.take(2) == [0x7f, 1] => globals.push(name),
            _ => return Err(format!("it needs `{}`", String::from_utf8_lossy(name))),
        }
    }
    let mut kind = 0;
    if threads {
        for name in ["js", "memory"] {
            list(&mut imports, name.as_bytes());
        }
        imports.extend([2, 1]);
        kind = imports.len() - 1;
        number(&mut imports, 0); // see `Threads::pages`
        number(&mut imports, PAGES);
    }
    let before = imports.len();
    number(&mut sections[2], count + u32::from(threads));
    sections[2].extend(imports);
    let kind_from_end = before - kind;

    // The memory starts with zeros, so what ends a piece with some is left out.
    let own = own_variables(linking);
    let (mut data, mut load) = (Vec::new(), vec![0]);
    let mut top = STACK;
    let mut own_place: Option<(u32, u32)> = None;
    let mut r = Reader::new(&sections[11]);
    let mut pieces = 0;
    for i in 0..r.number() {
        if r.number() != 0 || r.byte() != 0x41 {
            return Err("a piece of data is not known".into());
        }
        let place = r.signed() as u32;
        r.byte();
        let bytes = r.list();
        let (at, end) = (STACK + place, place + bytes.len() as u32);
        top = top.max(STACK + end);
        let last = bytes.iter().rposition(|b| *b != 0);
        if own.contains(&i) {
            if last.is_some() {
                return Err("a variable that each thread has does not start with 0".into());
            }
            let (from, to) = own_place.unwrap_or((place, end));
            own_place = Some((from.min(place), to.max(end)));
        }
        let Some(last) = last else { continue };
        if threads {
            data.push(1); // it waits for `load`
            for n in [at, 0, last as u32 + 1] {
                constant(&mut load, n);
            }
            load.extend([0xfc, 8]);
            number(&mut load, pieces);
            load.push(0);
        } else {
            data.push(0);
            constant(&mut data, at);
            data.push(END);
        }
        list(&mut data, &bytes[..=last]);
        pieces += 1;
    }
    sections[11].clear();
    number(&mut sections[11], pieces);
    sections[11].extend(data);
    if threads || !sections[12].is_empty() {
        sections[12].clear();
        number(&mut sections[12], pieces);
    }

    let pages = top.div_ceil(PAGE);
    if !threads {
        number(&mut sections[5], 1);
        sections[5].push(0);
        number(&mut sections[5], pages);
    }
    // One for the stack, and one for the variables that each thread has.
    number(&mut sections[6], globals.len() as u32);
    for _ in &globals {
        sections[6].extend([0x7f, 1]);
        constant(&mut sections[6], STACK);
        sections[6].push(END);
    }
    let global = |name: &[u8]| globals.iter().position(|g| *g == name).map(|i| i as u32);

    // The names are in a table of the `linking` section.
    let stack = global(b"__stack_pointer").ok_or("it has no stack")?;
    let mut exports: Vec<(&[u8], u8, u32)> = vec![(b"memory", 2, 0), (b"stack", 3, stack)];
    if tries {
        exports.push((b"table", 1, 0)); // JavaScript calls the body
    }
    if threads {
        load.push(END);
        let kind = append(&mut sections[1], &[0x60, 0, 0]); // nothing in, nothing out
        let mut index = Vec::new();
        number(&mut index, kind);
        let place = append(&mut sections[3], &index);
        let mut body = Vec::new();
        list(&mut body, &load);
        append(&mut sections[10], &body);
        exports.push((b"load", 0, count + place));
        exports.push((b"own", 3, global(b"__tls_base").ok_or("its threads have nothing of their own")?));
    }
    let mut all: Vec<(u32, &[u8])> = Vec::new();
    let mut r = Reader::new(linking);
    r.number();
    while !r.end() {
        let (id, body) = (r.byte(), r.list());
        if id != 8 {
            continue;
        }
        let mut t = Reader::new(body);
        for _ in 0..t.number() {
            let (kind, flags) = (t.byte(), t.number());
            let (missing, named) = (flags & 0x10 != 0, flags & 0x40 != 0);
            match kind {
                0 | 2 | 4 | 5 => {
                    let index = t.number();
                    let name = if !missing || named { t.list() } else { b"" };
                    if kind == 0 && !name.is_empty() {
                        all.push((index, name));
                        if let Some(name) = name.strip_prefix(b"js:") {
                            exports.push((name, 0, index));
                        }
                    }
                }
                1 => {
                    let name = t.list();
                    if missing {
                        return Err(format!("it needs `{}`", String::from_utf8_lossy(name)));
                    }
                    for _ in 0..3 {
                        t.number();
                    }
                }
                _ => {
                    t.number();
                }
            }
        }
    }
    number(&mut sections[7], exports.len() as u32);
    for (name, kind, index) in exports {
        list(&mut sections[7], name);
        sections[7].push(kind);
        number(&mut sections[7], index);
    }

    let mut module = object[..8].to_vec();
    let mut kind = 0;
    for id in [1, 2, 3, 4, 5, 6, 7, 9, 12, 10, 11] {
        if !sections[id].is_empty() {
            module.push(id as u8);
            list(&mut module, &sections[id]);
        }
        if id == 2 {
            kind = module.len() - kind_from_end;
        }
    }
    if names {
        all.sort();
        all.dedup_by_key(|(index, _)| *index);
        let mut map = Vec::new();
        number(&mut map, all.len() as u32);
        for (index, name) in all {
            number(&mut map, index);
            list(&mut map, name);
        }
        let mut body = b"\x04name\x01".to_vec();
        list(&mut body, &map);
        module.push(0);
        list(&mut module, &body);
    }
    // They start on 16 bytes, as in the object.
    let own = own_place.map_or((0, 0), |(from, to)| (from & !15, to));
    let threads = threads.then_some(Threads { kind, pages, own });
    Ok(Linked { module, wanted, tries, threads })
}

/// WebAssembly has no product with more than 64 bits, and LLVM calls a function
/// to know that one overflows. Two numbers of 32 bits cannot, and they are most
/// of them. This comes after LLVM has removed the checks it can, because it
/// would not see through it.
pub fn quick_products(optimised: &str) -> String {
    const SLOW: &str = "call { i64, i1 } @llvm.smul.with.overflow.i64(";
    if !optimised.contains(SLOW) {
        return optimised.to_string();
    }
    optimised.replace(SLOW, "call { i64, i1 } @zs_mul(")
        + "
define internal { i64, i1 } @zs_mul(i64 %a, i64 %b) alwaysinline nounwind {
  %a32 = trunc i64 %a to i32
  %b32 = trunc i64 %b to i32
  %a64 = sext i32 %a32 to i64
  %b64 = sext i32 %b32 to i64
  %asame = icmp eq i64 %a, %a64
  %bsame = icmp eq i64 %b, %b64
  %small = and i1 %asame, %bsame
  br i1 %small, label %fits, label %other
fits:
  %product = mul i64 %a, %b
  %yes = insertvalue { i64, i1 } { i64 undef, i1 false }, i64 %product, 0
  ret { i64, i1 } %yes
other:
  %maybe = call { i64, i1 } @llvm.smul.with.overflow.i64(i64 %a, i64 %b)
  ret { i64, i1 } %maybe
}
"
}

/// What the module gives to JavaScript, as IR to add to the program. A name
/// that starts with `js:` is exported without it.
pub fn bridge(m: &Module, threads: bool) -> String {
    let mut out = String::from(
        "\ndeclare ptr @llvm.stacksave.p0()\ndeclare ptr @zs_open(ptr)\ndeclare ptr @zs_before(ptr)\n\
         declare void @zs_close(ptr)\ndeclare ptr @zs_given(ptr, i32, i32)\n\
         define ptr @\"js:open\"() {\n  %s = call ptr @llvm.stacksave.p0()\n  \
         %c = call ptr @zs_open(ptr %s)\n  ret ptr %c\n}\n\
         define ptr @\"js:before\"(ptr %c) { %s = call ptr @zs_before(ptr %c) ret ptr %s }\n\
         define void @\"js:close\"(ptr %c) { call void @zs_close(ptr %c) ret void }\n\
         define ptr @\"js:given\"(ptr %c, i32 %n, i32 %size) {\n  \
         %a = call ptr @zs_given(ptr %c, i32 %n, i32 %size)\n  ret ptr %a\n}\n\
         define void @\"js:run\"(ptr %a) { call void @zs_main(ptr %a) ret void }\n\
         declare void @zs_product(ptr, i64, i64, i64, i64)\n\
         define void @__multi3(ptr %out, i64 %a, i64 %ah, i64 %b, i64 %bh) nounwind {\n  \
         call void @zs_product(ptr %out, i64 %a, i64 %ah, i64 %b, i64 %bh)\n  ret void\n}\n",
    );
    if threads {
        out.push_str(
            "declare ptr @zs_room(i32)\ndeclare void @zs_help(ptr)\n\
             define ptr @\"js:room\"(i32 %own) { %r = call ptr @zs_room(i32 %own) ret ptr %r }\n\
             define void @\"js:help\"(ptr %room) { call void @zs_help(ptr %room) ret void }\n",
        );
        if !card::all(m).is_empty() {
            out.push_str(
                "declare ptr @zs_asked()\ndefine ptr @\"js:asked\"() { %a = call ptr @zs_asked() ret ptr %a }\n",
            );
        }
    }
    for f in exports(m) {
        let types = f.params.iter().map(|(_, t)| match t {
            Ty::Int => "i64",
            Ty::Float => "double",
            Ty::Float32 => "float",
            Ty::Bool | Ty::Byte => "i8 zeroext",
            Ty::Int8 => "i8 signext",
            Ty::Int16 => "i16 signext",
            Ty::Int32 => "i32",
            _ => "ptr",
        });
        let types: Vec<&str> = std::iter::once("ptr").chain(types).chain(["ptr"]).collect();
        let list = |sep: &str| -> String {
            let one = |(i, t): (usize, &&str)| format!("{t} %a{i}");
            types.iter().enumerate().map(one).collect::<Vec<_>>().join(sep)
        };
        out.push_str(&format!(
            "define void @\"js:zx_{0}\"({1}) {{ call void @\"zx_{0}\"({1}) ret void }}\n",
            f.name,
            list(", ")
        ));
    }
    out
}

fn exports(m: &Module) -> impl Iterator<Item = &Func> {
    m.fns.iter().filter(|f| f.kind == FnKind::Export)
}

// ---- JavaScript -----------------------------------------------------------

const RESERVED: &str = " arguments await break case catch class const continue debugger default delete do else enum \
    eval export extends false finally for function if implements import in instanceof interface let new null package \
    private protected public return static super switch this throw true try typeof undefined var void while with \
    yield ";

/// A name of the program, in JavaScript. None of Zeus has a `$`.
fn js_name(name: &str) -> String {
    if RESERVED.contains(&format!(" {name} ")) { format!("${name}") } else { name.to_string() }
}

/// The array of JavaScript that has the same bytes, and what a comment calls
/// the values it is made from.
fn js_array(t: &Ty) -> (&'static str, &'static str) {
    match t {
        Ty::Float => ("Float64Array", "number[]"),
        Ty::Float32 => ("Float32Array", "number[]"),
        Ty::Int => ("BigInt64Array", "number[]"),
        Ty::Bool => ("Uint8Array", "boolean[]"),
        Ty::Int8 => ("Int8Array", "number[]"),
        Ty::Int16 => ("Int16Array", "number[]"),
        Ty::Int32 => ("Int32Array", "number[]"),
        _ => ("Uint8Array", "number[]"),
    }
}
/// The view of the memory with the same items.
fn js_kind(t: &Ty) -> &'static str {
    match t {
        Ty::Float => "$f64",
        Ty::Float32 => "$f32",
        Ty::Int => "$i64",
        Ty::Int8 => "$i8",
        Ty::Int16 => "$i16",
        Ty::Int32 => "$i32",
        _ => "$u8",
    }
}
/// What checks that a number fits.
fn small(t: &Ty) -> Option<&'static str> {
    match t {
        Ty::Byte => Some("$byte"),
        Ty::Int8 => Some("$int8"),
        Ty::Int16 => Some("$int16"),
        Ty::Int32 => Some("$int32"),
        _ => None,
    }
}
fn js_type(t: &Ty, result: bool, writes: bool) -> String {
    match t {
        Ty::Int => "number | bigint".into(),
        Ty::Bool => "boolean".into(),
        t if t.is_number() => "number".into(),
        Ty::Str => "string".into(),
        Ty::Array(t) => match (js_array(t), **t == Ty::Bool) {
            ((_, plain), true) if result => plain.into(),
            ((array, _), _) if result || writes => array.into(),
            ((array, plain), _) => format!("{array} | {plain}"),
        },
        _ => "void".into(),
    }
}

/// The text without the parts that are not wanted. One goes from the line
/// `// NAME:` to the line `// end of NAME`.
fn parts(text: &str, wanted: &[(&str, bool)]) -> String {
    let (mut out, mut keep) = (String::new(), true);
    for line in text.lines() {
        let mark = line.trim_start().strip_prefix("// ").unwrap_or_default();
        match wanted.iter().find(|(n, _)| mark.strip_suffix(':') == Some(n)) {
            Some((_, yes)) => keep = *yes,
            None if wanted.iter().any(|(n, _)| mark.strip_prefix("end of ") == Some(n)) => keep = true,
            None if keep => out.extend([line, "\n"]),
            None => {}
        }
    }
    out
}

/// The JavaScript module, next to `NAME.wasm`.
pub fn module(m: &Module, src: &Sources, name: &str, linked: &Linked) -> Result<String, String> {
    let Linked { wanted, tries, threads, .. } = linked;
    let math: Vec<String> = wanted
        .iter()
        .map(|w| match MATH.iter().find(|(c, _)| w.strip_prefix(c).is_some_and(|end| end.is_empty() || end == "f")) {
            Some((_, js)) => Ok(format!("{w}: {js}")),
            None => Err(format!(
                "`{w}` is a function of C, and WebAssembly has no C library: only the mathematical ones that \
                 JavaScript has too can be called"
            )),
        })
        .collect::<Result<_, _>>()?;
    let cards = card::all(m);
    let runs = m.fns.last().is_some_and(|f| !f.body.is_empty());
    let shown = [("run", runs), ("try", *tries), ("threads", threads.is_some()), ("card", !cards.is_empty())];
    let mut o = parts(include_str!("runtime/wasm.js"), &shown);
    if let Some(Threads { kind, pages, own: (from, to) }) = threads {
        let (kind, own) = (*kind as u32, to - from);
        let numbers =
            [("KIND", kind), ("PAGES", *pages), ("STACK_SIZE", STACK), ("OWN_FROM", *from), ("OWN_SIZE", own)];
        for (name, n) in numbers {
            o = o.replace(name, &n.to_string());
        }
    }
    if !cards.is_empty() {
        o = o.replace("GROUP", &card::GROUP.to_string()).replace("SIDE", &card::SIDE.to_string());
        for (name, n) in [
            ("ASKED", 1),
            ("DONE", 2),
            ("WRONG", 3),
            ("SEND", 1),
            ("SAVE", 4),
            ("BRING", 8),
            ("BLANK", 16),
            ("PLACES", 1024),
            ("USES", 64),
        ] {
            o = o.replace(name, &n.to_string());
        }
        let list = card::list(m);
        let plain = card::WITHOUT_FOURS.iter().filter(|(has, _)| list.contains(has));
        let plain: Vec<String> = plain.map(|(has, plain)| format!("[\"{has}\", \"{plain}\"]")).collect();
        o = o.replace("PLAIN", &format!("[{}]", plain.join(", ")));
        o = o.replace("LOOPS", &list);
    }
    o = o
        .replace("PROGRAM", src.route(0, 0).trim_start_matches("./"))
        .replace("NAME", name)
        .replace("/* MATH */", &math.join(", "));
    let written = crate::writes::written(m);
    for (f, writes) in m.fns.iter().zip(written).filter(|(f, _)| f.kind == FnKind::Export) {
        if f.name == "default" {
            return Err("JavaScript gives another meaning to an export named `default`: choose another name".into());
        }
        let mut params: Vec<String> = Vec::new();
        for (n, _) in &f.params {
            params.push(js_name(n));
        }
        o.push_str(&format!("\n/**\n * {}\n", m.signature(f)));
        for ((p, (_, t)), w) in params.iter().zip(&f.params).zip(&writes) {
            o.push_str(&format!(" * @param {{{}}} {p}\n", js_type(t, false, *w)));
        }
        let me = js_name(&f.name);
        let export = if me == f.name { "export " } else { "" };
        o.push_str(&format!(
            " * @returns {{{}}}\n */\n{export}function {me}({}) {{\n  const $c = $wasm.open();\n  \
             try {{\n",
            js_type(&f.ret, true, false),
            params.join(", ")
        ));
        let mut args = String::new();
        let mut after = String::new();
        for (i, ((p, (_, t)), w)) in params.iter().zip(&f.params).zip(&writes).enumerate() {
            args.push_str(&match t {
                Ty::Float | Ty::Float32 => format!(", $number(\"{p}\", {p})"),
                Ty::Int => format!(", $int(\"{p}\", {p})"),
                t if small(t).is_some() => format!(", {}(\"{p}\", {p})", small(t).unwrap_or_default()),
                Ty::Bool => format!(", $bool(\"{p}\", {p})"),
                Ty::Str => format!(", $text($c, \"{p}\", {p})"),
                Ty::Array(t) => {
                    let kind = js_kind(t);
                    if *w {
                        // The function may put its variable in another place.
                        o.push_str(&format!(
                            "    const ${i} = $given($c, \"{p}\", {p}, {kind}), $at{i} = $place(${i}, 0, {kind});\n"
                        ));
                        after.push_str(&format!("    $back({p}, $at{i}, {kind});\n"));
                        format!(", ${i}")
                    } else {
                        let one = match **t {
                            Ty::Int => "$int",
                            Ty::Bool => "$bool",
                            _ => small(t).unwrap_or("$number"),
                        };
                        format!(", $given($c, \"{p}\", {p}, {kind}, {one})")
                    }
                }
                _ => String::new(),
            });
        }
        o.push_str(&format!("    $wasm.zx_{}($c + 16{args}, $c);\n{after}", f.name));
        let result = match &f.ret {
            Ty::Void => "",
            Ty::Int => "$whole($c)",
            Ty::Float => "$one($c, $f64)",
            Ty::Float32 => "$one($c, $f32)",
            Ty::Byte => "$one($c, $u8)",
            Ty::Int8 => "$one($c, $i8)",
            Ty::Int16 => "$one($c, $i16)",
            Ty::Int32 => "$one($c, $i32)",
            Ty::Bool => "$one($c, $u8) === 1",
            Ty::Str => "$said($c)",
            Ty::Array(t) => match **t {
                Ty::Bool => "Array.from($items($c, $u8), (b) => b === 1)",
                _ => "$copy",
            },
            _ => "",
        };
        let result = match &f.ret {
            Ty::Array(t) if result == "$copy" => {
                format!("$items($c, {})", js_kind(t))
            }
            _ => result.to_string(),
        };
        if !result.is_empty() {
            o.push_str(&format!("    return {result};\n"));
        }
        o.push_str(
            "  } catch ($e) {\n    throw $failed($e, $wasm.before($c));\n  } finally {\n    $wasm.close($c);\n  }\n}\n",
        );
        if me != f.name {
            o.push_str(&format!("export {{ {me} as {} }};\n", f.name));
        }
    }
    Ok(o)
}
