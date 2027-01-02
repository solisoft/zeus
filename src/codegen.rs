//! The typed tree to LLVM IR, as text. Variables are stack slots, which LLVM
//! turns into registers.

mod bounds;
mod choice;
mod turns;

use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::fmt::Write;

use crate::ast::{BinOp, FnKind};
use crate::card;
use crate::debug::Debug;
use crate::diag::Span;
use crate::held::{Held, These, Touch};
use crate::ir::*;
use crate::maths;
use crate::natives::{self, Kind, Native};
use crate::source::Sources;
use crate::sums::{self, Total};
use turns::{Ends, Sure, same};

pub struct Options {
    /// Integer overflow stops the program, as in Soli. Without it, it wraps.
    pub overflow: bool,
    pub debug: bool,
    /// LLVM will optimise.
    pub fast: bool,
    pub wasm: bool,
    /// With `wasm`: the program has a parallel loop, so perhaps several threads.
    pub threads: bool,
}

/// The object that clang makes has the name of its source. The same text always has
/// the same one, or an object from the cache would show that it was another unit
/// once.
const HEADER: &str = "source_filename = \"zeus\"
%str = type { ptr, i64 }
%arr = type { ptr, i64, i64, ptr }
%arena = type { ptr, ptr, ptr, ptr, ptr }
%fn = type { ptr, ptr }
%failure = type { %str, i64, i32 }
%hash = type { ptr, i64, i64, ptr, ptr, i64, i64, i64 }

declare void @zs_arena_open(ptr) nounwind
declare void @zs_arena_close(ptr) nounwind
declare noalias nonnull ptr @zs_array_new(ptr, i64, i64, i64) nounwind
declare i64 @zs_small_dot(ptr, ptr, i64, i64) nounwind memory(argmem: read)
declare void @zs_array_grow(ptr, i64) nounwind
declare void @zs_array_room(ptr, i64, i64) nounwind
declare void @zs_concat(ptr, ptr, ptr, i64) nounwind
declare i32 @zs_str_cmp(ptr, ptr) nounwind memory(read)
declare i16 @llvm.cttz.i16(i16, i1)
declare i32 @memcmp(ptr nocapture, ptr nocapture, i64) nounwind willreturn memory(argmem: read)
declare i64 @zs_str_chars(ptr) nounwind memory(read)
declare i64 @zs_char_end(ptr, i64) cold nounwind memory(read)
declare noalias nonnull ptr @zs_str_bytes(ptr, ptr) nounwind
declare void @zs_bytes_str(ptr, ptr, ptr) nounwind
declare void @zs_int_str(ptr, ptr, i64) nounwind
declare void @zs_float_str(ptr, ptr, double) nounwind
declare void @zs_print_str(ptr) nounwind
declare void @zs_print_int(i64) nounwind
declare void @zs_print_float(double) nounwind
declare void @zs_print_float32(float) nounwind
declare void @zs_float32_str(ptr, ptr, float) nounwind
declare void @zs_print_char(i32) nounwind
declare double @zs_clock() nounwind
declare double @zs_sum_float(ptr) nounwind memory(read)
declare double @zs_min_float(ptr) nounwind memory(read)
declare double @zs_max_float(ptr) nounwind memory(read)
declare float @zs_min_float32(ptr) nounwind memory(read)
declare float @zs_max_float32(ptr) nounwind memory(read)
declare i64 @zs_min_int(ptr) nounwind memory(read)
declare i64 @llvm.smax.i64(i64, i64)
declare i64 @llvm.smin.i64(i64, i64)
declare i64 @zs_max_int(ptr) nounwind memory(read)
declare double @zs_sum_float32(ptr) nounwind memory(read)
declare i64 @zs_sum_byte(ptr) nounwind memory(read)
declare i64 @zs_sum_int(ptr, i1 zeroext, i64) nounwind
declare double @zs_dot_float(ptr, ptr, i64) nounwind
declare double @zs_dot_float32(ptr, ptr, i64) nounwind
declare i64 @zs_dot_int(ptr, ptr, i1 zeroext, i64) nounwind
declare noalias nonnull ptr @zs_hash_new(ptr) nounwind
declare ptr @zs_hash_find_int(ptr, i64, i64) nounwind memory(read)
declare ptr @zs_hash_find_str(ptr, ptr, i64) nounwind memory(read)
declare nonnull ptr @zs_hash_add_int(ptr, i64, i64) nounwind
declare nonnull ptr @zs_hash_add_str(ptr, ptr, i64, i1 zeroext) nounwind
declare void @zs_hash_delete(ptr, ptr) nounwind
declare void @llvm.memcpy.p0.p0.i64(ptr nocapture writeonly, ptr nocapture readonly, i64, i1)
declare i1 @zs_overlap(ptr, ptr, i64) nounwind memory(read)
declare i32 @zs_try(ptr, ptr, ptr, ptr, i32) nounwind
declare void @zs_fail_again(ptr) cold noreturn nounwind
declare void @zs_parallel(ptr, ptr, i64, i64, i32) nounwind
declare i32 @zs_card(i32, ptr, ptr, i32, i32) nounwind
declare void @zs_card_touch(ptr, i64, i32) nounwind
declare void @zs_card_back() nounwind
declare void @zs_card_leave() nounwind
declare i32 @zs_keep_open(ptr) nounwind
declare void @zs_keep_done(ptr) nounwind
declare void @zs_keep_enter() nounwind
declare void @zs_card_look() nounwind
declare void @zs_card_start(ptr, i32) nounwind
declare noalias nonnull ptr @zs_sort(ptr, ptr, i64, ptr, i32) nounwind
declare noalias nonnull ptr @zs_hash_list(ptr, ptr, i64, i64, i64) nounwind
declare void @zs_fail_key_int(i64, i64) cold noreturn nounwind
declare void @zs_fail_key_str(ptr, i64) cold noreturn nounwind
declare void @zs_fail_walk(i64) cold noreturn nounwind
declare void @zs_fail_index(i64, i64, i64) cold noreturn nounwind
declare void @zs_fail_slice(i64, i64, i64) cold noreturn nounwind
declare void @zs_fail_overflow(i64) cold noreturn nounwind
declare void @zs_fail_added(ptr, i64, i64) cold noreturn nounwind
declare void @zs_fail_zero(i64) cold noreturn nounwind
declare void @zs_fail_empty(i64) cold noreturn nounwind
declare preserve_mostcc void @zs_deep(i64) cold nounwind
declare void @zs_fail_assert(i64) cold noreturn nounwind
declare void @zs_fail_user(ptr, i64) cold noreturn nounwind
declare void @zs_fail_text(ptr, i64) cold noreturn nounwind
declare void @zs_exit(i64, i64) cold noreturn nounwind
declare {i64, i1} @llvm.sadd.with.overflow.i64(i64, i64)
declare {i64, i1} @llvm.ssub.with.overflow.i64(i64, i64)
declare {i64, i1} @llvm.smul.with.overflow.i64(i64, i64)
declare i32 @llvm.fshr.i32(i32, i32, i32)
declare void @llvm.assume(i1)
declare ptr @llvm.stacksave()
declare i64 @llvm.fptosi.sat.i64.f32(float)
declare i64 @llvm.fptosi.sat.i64.f64(double)
declare i64 @llvm.abs.i64(i64, i1)
declare double @llvm.fabs.f64(double)
declare double @llvm.floor.f64(double)
declare float @llvm.floor.f32(float)
declare double @llvm.ceil.f64(double)
declare float @llvm.ceil.f32(float)
declare float @llvm.fabs.f32(float)
declare double @llvm.sqrt.f64(double)
declare float @llvm.sqrt.f32(float)
declare <8 x float> @llvm.sqrt.v8f32(<8 x float>)
declare <4 x double> @llvm.sqrt.v4f64(<4 x double>)
declare <8 x float> @llvm.fabs.v8f32(<8 x float>)
declare <4 x double> @llvm.fabs.v4f64(<4 x double>)
declare i64 @llvm.usub.sat.i64(i64, i64)
declare ptr @zs_array_recast(ptr, ptr, i64, i64, i64)
declare void @zs_fail_lanes(i64, i64, i64, i64) cold noreturn
declare double @llvm.sin.f64(double)
declare double @llvm.cos.f64(double)
declare double @llvm.exp.f64(double)
declare double @llvm.log.f64(double)
declare double @llvm.log2.f64(double)
declare double @llvm.log10.f64(double)
declare double @llvm.pow.f64(double, double)
declare float @llvm.sin.f32(float)
declare float @llvm.cos.f32(float)
declare float @llvm.exp.f32(float)
declare float @llvm.log.f32(float)
declare float @llvm.log2.f32(float)
declare float @llvm.log10.f32(float)
declare float @llvm.pow.f32(float, float)
declare i64 @zs_sum_int8(ptr) nounwind memory(read)
declare i64 @zs_sum_int16(ptr) nounwind memory(read)
declare i64 @zs_sum_int32(ptr) nounwind memory(read)
declare double @zs_sum_float16(ptr) nounwind memory(read)
declare i64 @zs_dot_byte(ptr, ptr, i64) nounwind
declare i64 @zs_dot_int8(ptr, ptr, i64) nounwind
declare i64 @zs_dot_int16(ptr, ptr, i64) nounwind
declare i64 @zs_dot_int32(ptr, ptr, i1 zeroext, i64) nounwind
declare double @zs_dot_float16(ptr, ptr, i64) nounwind
declare void @zs_fail_fit(i64, i32, i64) cold noreturn nounwind
declare i64 @zs_power(i64, i64, i1 zeroext, i64) nounwind
declare double @llvm.copysign.f64(double, double)
declare float @llvm.copysign.f32(float, float)
declare i64 @llvm.ssub.sat.i64(i64, i64)
declare i64 @llvm.sadd.sat.i64(i64, i64)
";

/// The functions of `Math` that LLVM knows by itself.
const KNOWN: [&str; 7] = ["sin", "cos", "exp", "log", "log2", "log10", "pow"];
/// Those that it calls in the library of C, and the number of their arguments.
const OF_C: [(&str, usize); 9] = [
    ("tan", 1),
    ("asin", 1),
    ("acos", 1),
    ("atan", 1),
    ("sinh", 1),
    ("cosh", 1),
    ("tanh", 1),
    ("atan2", 2),
    ("hypot", 2),
];

/// Between `Float16` and the others, with whole numbers only: the same everywhere,
/// and LLVM does several at once.
const HALF: &str = "
define internal float @half.to.float(i16 %h) alwaysinline nounwind {
  %w = zext i16 %h to i32
  %rest = and i32 %w, 32767
  %minus = and i32 %w, 32768
  %sign = shl i32 %minus, 16
  %wide = shl i32 %rest, 13
  %usual = add i32 %wide, 939524096
  %endless = add i32 %wide, 1879048192
  %tiny = add i32 %wide, 947912704
  %tiny.f = bitcast i32 %tiny to float
  %tiny.g = fsub float %tiny.f, 0x3F10000000000000
  %tiny.i = bitcast float %tiny.g to i32
  %is.endless = icmp uge i32 %rest, 31744
  %is.tiny = icmp ult i32 %rest, 1024
  %a = select i1 %is.endless, i32 %endless, i32 %usual
  %b = select i1 %is.tiny, i32 %tiny.i, i32 %a
  %c = or i32 %b, %sign
  %f = bitcast i32 %c to float
  ret float %f
}
define internal i16 @half.of.float(float %f) alwaysinline nounwind {
  %w = bitcast float %f to i32
  %rest = and i32 %w, 2147483647
  %high = lshr i32 %w, 16
  %sign = and i32 %high, 32768
  %no.number = icmp ugt i32 %rest, 2139095040
  %endless = select i1 %no.number, i32 32256, i32 31744
  %rest.f = bitcast i32 %rest to float
  %tiny.f = fadd float %rest.f, 5.0e-1
  %tiny.i = bitcast float %tiny.f to i32
  %tiny = sub i32 %tiny.i, 1056964608
  %last = lshr i32 %rest, 13
  %odd = and i32 %last, 1
  %moved = add i32 %rest, -939520001
  %even = add i32 %moved, %odd
  %usual = lshr i32 %even, 13
  %is.endless = icmp uge i32 %rest, 1199570944
  %is.tiny = icmp ult i32 %rest, 947912704
  %a = select i1 %is.endless, i32 %endless, i32 %usual
  %b = select i1 %is.tiny, i32 %tiny, i32 %a
  %c = or i32 %b, %sign
  %h = trunc i32 %c to i16
  ret i16 %h
}
; A float between the two would be rounded twice, unless its last bit says that
; something was lost.
define internal i16 @half.of.double(double %d) alwaysinline nounwind {
  %f = fptrunc double %d to float
  %back = fpext float %f to double
  %lost = fcmp one double %back, %d
  %size = call double @llvm.fabs.f64(double %d)
  %size.f = call double @llvm.fabs.f64(double %back)
  %more = fcmp ogt double %size.f, %size
  %bits = bitcast float %f to i32
  %less = add i32 %bits, -1
  %cut = select i1 %more, i32 %less, i32 %bits
  %odd = or i32 %cut, 1
  %all = select i1 %lost, i32 %odd, i32 %bits
  %g = bitcast i32 %all to float
  %h = call i16 @half.of.float(float %g)
  ret i16 %h
}
";

// An array's header is never written by a write to its elements. Telling LLVM
// so lets it keep the length and the data pointer in registers inside a loop.
const TBAA: &str = "
!0 = !{!\"zeus\"}
!1 = !{!\"header\", !0, i64 0}
!2 = !{!\"data\", !0, i64 0}
!3 = !{!\"int\", !2, i64 0}
!4 = !{!\"float\", !2, i64 0}
!5 = !{!\"byte\", !2, i64 0}
!6 = !{!\"float32\", !2, i64 0}
!11 = !{!1, !1, i64 0}
!12 = !{!2, !2, i64 0}
!13 = !{!3, !3, i64 0}
!14 = !{!4, !4, i64 0}
!15 = !{!5, !5, i64 0}
!16 = !{!6, !6, i64 0}
!21 = !{!\"int16\", !2, i64 0}
!22 = !{!21, !21, i64 0}
!23 = !{!\"int32\", !2, i64 0}
!24 = !{!23, !23, i64 0}
!25 = !{!\"float16\", !2, i64 0}
!26 = !{!25, !25, i64 0}
";
const HDR: &str = ", !tbaa !11";
// Fields of `%hash`, which starts like `%arr`.
const LIVE: usize = 6;
const ADDED: usize = 7;

/// A program with fewer lines is one module, which clang takes about 0.15 s for.
const WHOLE: usize = 5000;
/// A unit has at least this many lines, about `MORE` more, and stops at `MOST`.
const LEAST: usize = 2500;
const MORE: u64 = 1000;
const MOST: usize = 6000;
/// LLVM may want to inline a function up to this size into another unit.
const SMALL: usize = 100;
/// The same for a function that takes a block, which is always worth it.
const WITH_BLOCK: usize = 1000;

/// How the body of a `try` ends, unless it goes on after it.
const RETURNS: usize = 1;
const BREAKS: usize = 2;
const NEXT: usize = 3;
/// The runtime says it: see `zs_try`.
const FAILED: i32 = -1;

/// The body of a `try` is a function, and cannot leave the one around: it says
/// what to do.
struct Exit {
    /// Where the value to return goes.
    slot: Option<String>,
    /// The answers that it can give.
    used: [bool; 4],
}

/// What a body that becomes a function of its own is.
#[derive(Clone, Copy, PartialEq)]
enum Inner {
    Block,
    /// The turns of a parallel loop.
    Turns,
    Try,
}

/// A body that became a function.
struct Inside {
    name: String,
    /// The list of what it uses.
    env: String,
    /// For a `try`: where the value to return is, and how it can end.
    back: Option<String>,
    used: [bool; 4],
}

/// What the lines do about the arrays that the graphics card holds.
#[derive(Clone, Copy, PartialEq)]
enum Asks {
    /// It holds none, or it gave back those of these lines.
    No,
    /// Each line asks for what it touches.
    Each,
    /// They touch arrays all along: they ask again after each loop. `after` has
    /// what they touch.
    Again,
    /// The loops are in blocks that this line gives, whose lines ask for
    /// themselves.
    InBlocks,
    /// The same in a line that touches arrays after such a block.
    AfterBlocks,
}

/// What stands for a `ZKeep` of the runtime.
const ROOM: &str = "{ [6 x ptr], i64 }";

/// Where the library keeps what this function makes, and the memory for it.
fn kept(maker: &Func) -> (String, String) {
    (format!("@\"value.{}\"", maker.symbol), format!("@\"room.{}\"", maker.symbol))
}
fn kept_type(maker: &Func) -> &Ty {
    maker.keeps.last().map_or(&Ty::Void, |(var, _)| &maker.vars[*var].ty)
}

/// How the code says a place: see `ZAt` in the runtime.
#[derive(Clone, Copy, PartialEq)]
enum Places {
    /// By the number of the file: they are short.
    InFile,
    /// By a number for the function, made of its name and a salt: its code does
    /// not change when what comes before it does.
    InFunction(u64),
}

/// One function as text, with its blocks and the constants it uses.
struct Piece {
    code: String,
    /// What C calls, for an exported function.
    bridge: String,
    globals: String,
    lines: usize,
}

/// Every function as text, or nothing when there are more lines than `most`.
fn pieces<'a>(
    m: &'a Module,
    src: &'a Sources,
    opts: &'a Options,
    places: Places,
    most: usize,
) -> Option<(Gen<'a>, Vec<Piece>)> {
    let mut g = Gen::new(m, src, opts, places);
    let (mut all, mut size) = (Vec::with_capacity(m.fns.len()), 0);
    for id in 0..m.fns.len() {
        let (code, bridge) = g.function(id);
        let lines = code.lines().count();
        size += lines;
        if size > most {
            return None;
        }
        all.push(Piece { code, bridge, globals: g.taken(), lines });
    }
    Some((g, all))
}

/// The program as LLVM modules, for as many clangs at once. The cut depends on
/// the program only, so every machine makes the same file. A short program is
/// one module.
///
/// A change in a function changes its unit, and those with a copy of it. The
/// name and the size of a function decide whether a unit ends there, and not
/// what comes before: so after a change, the next cuts are where they were.
pub fn units(m: &Module, src: &Sources, opts: &Options) -> Vec<String> {
    if let Some((g, pieces)) = pieces(m, src, opts, Places::InFile, WHOLE) {
        return vec![g.unit(&pieces, &(0..pieces.len()).collect::<Vec<_>>(), true)];
    }
    // Two functions have the same number about once in 10,000 programs of 1,000
    // functions. Another salt then gives other numbers.
    let mut all = (0..).filter_map(|salt| pieces(m, src, opts, Places::InFunction(salt), usize::MAX));
    let (g, pieces) = all.find(|(g, _)| !g.clash).expect("one of them");
    let mut cuts: Vec<Vec<usize>> = vec![Vec::new()];
    let mut size = 0;
    for (id, p) in pieces.iter().enumerate() {
        size += p.lines;
        cuts.last_mut().expect("never empty").push(id);
        let ends = mix(0, &m.fns[id].symbol) % MORE < p.lines as u64;
        if id + 1 < pieces.len() && (size >= MOST || size >= LEAST && ends) {
            cuts.push(Vec::new());
            size = 0;
        }
    }
    let units = cuts.iter().map(|ids| g.unit(&pieces, ids, false));
    // What moves with the lines is apart, and quick to compile.
    units.chain([g.starts()]).collect()
}

/// The whole program as one module, to read.
pub fn generate(m: &Module, src: &Sources, opts: &Options) -> String {
    let Some((g, pieces)) = pieces(m, src, opts, Places::InFile, usize::MAX) else { return String::new() };
    g.unit(&pieces, &(0..pieces.len()).collect::<Vec<_>>(), true)
}

/// A number for a text, the same on every machine (FNV-1a).
fn mix(from: u64, text: &str) -> u64 {
    let start = 0xcbf2_9ce4_8422_2325 ^ from.wrapping_mul(0x9e37_79b9_7f4a_7c15);
    let all = text.bytes().fold(start, |h, b| (h ^ u64::from(b)).wrapping_mul(0x100_0000_01b3));
    // Its low bits are weaker.
    all ^ all >> 32
}

fn bytes(s: &str, zero: bool) -> String {
    let mut o = String::from("c\"");
    for b in s.bytes().chain(zero.then_some(0)) {
        if (32..127).contains(&b) && b != b'"' && b != b'\\' {
            o.push(b as char);
        } else {
            let _ = write!(o, "\\{b:02X}");
        }
    }
    o + "\""
}

/// The body of the loop that sets `var`, which is there or in the first loop.
fn loop_on(var: usize, lines: &mut [TStmt]) -> Option<&mut Vec<TStmt>> {
    lines.iter_mut().find_map(|s| match s {
        TStmt::ForRange { var: v, body, .. } => {
            if *v == var {
                Some(body)
            } else {
                loop_on(var, body)
            }
        }
        _ => None,
    })
}

/// `ZKernel` in the runtime.
const CARD: &str = "{ [4 x ptr], [4 x i32], i32, i32, i32, ptr }";

/// What a variable is, for the checks before a loop: a number, or what a turn
/// computes once.
#[derive(Clone)]
enum Stands<'a> {
    For(String),
    Once(&'a TExpr),
}

struct Loop {
    next: String,
    stop: String,
    arenas: usize,
}

/// How LLVM writes the type of a struct.
fn struct_name(s: &Struct) -> String {
    let name = &s.name;
    let simple = name.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'.');
    if simple { format!("%S.{name}") } else { format!("%\"S.{name}\"") }
}

struct Gen<'a> {
    m: &'a Module,
    /// By the names that LLVM has for them: the structs, and the functions of C.
    structs: HashMap<String, usize>,
    externs: HashMap<&'a str, usize>,
    src: &'a Sources,
    opts: &'a Options,
    debug: Option<Debug>,
    /// The position of the next instructions, for the debugger.
    here: Option<usize>,
    /// The loops for the graphics card: the function and the variable of each.
    cards: Vec<(usize, usize)>,
    /// For each of them, the number of another one for few turns, or 0.
    small: Vec<usize>,
    /// Where the cores need what is there, and whether the lines being written
    /// have to ask for it.
    held: Option<Held<'a>>,
    asks: Asks,
    after: Touch,
    // The function being written.
    id: usize,
    /// The file it is in, and its first line in it.
    home: (usize, usize),
    globals: String,
    strings: usize,
    body: String,
    slots: String,
    next: usize,
    /// The current block already ended with a jump.
    done: bool,
    vars: Vec<String>,
    var_types: Vec<Ty>,
    arenas: Vec<String>,
    loops: Vec<Loop>,
    /// The indexes and the numbers that a loop checked before its first turn.
    sure: Sure,
    /// The pair of a hash that the statement of now has looked for.
    looked: Option<Looked>,
    /// A variable, and a number that divides it on this side of an `if`.
    exact: Option<(usize, i64)>,
    /// The totals that a loop adds up apart: where, and on 32 bits or 64.
    apart: HashMap<usize, (String, &'static str)>,
    ret: Ty,
    /// In the body of a `try`.
    exit: Option<Exit>,
    /// The blocks of the function, each as a function.
    blocks: String,
    /// Where each function starts, by its number: a file, and a line in it.
    starts: BTreeMap<u32, (usize, i64)>,
    places: Places,
    /// Two functions have the same number.
    clash: bool,
}

impl<'a> Gen<'a> {
    fn new(m: &'a Module, src: &'a Sources, opts: &'a Options, places: Places) -> Self {
        let cards = if opts.threads || !opts.wasm { card::all(m) } else { Vec::new() };
        // The first of several functions counts.
        let externs = m.fns.iter().enumerate().rev().filter(|(_, f)| f.kind == FnKind::Extern);
        let structs = m.structs.iter().enumerate().filter(|(_, s)| !s.open);
        Gen {
            m,
            structs: structs.map(|(i, s)| (struct_name(s), i)).collect(),
            externs: externs.map(|(i, f)| (f.name.as_str(), i)).collect(),
            src,
            opts,
            held: (!cards.is_empty()).then(|| Held::new(m)),
            small: if cards.is_empty() { Vec::new() } else { card::small(m) },
            cards,
            asks: Asks::No,
            after: Touch::Any,
            debug: opts.debug.then(|| Debug::new(src)),
            here: None,
            id: 0,
            home: (0, 0),
            globals: String::new(),
            strings: 0,
            body: String::new(),
            slots: String::new(),
            next: 0,
            done: false,
            vars: Vec::new(),
            var_types: Vec::new(),
            arenas: Vec::new(),
            loops: Vec::new(),
            sure: Sure::default(),
            looked: None,
            exact: None,
            apart: HashMap::new(),
            ret: Ty::Void,
            exit: None,
            blocks: String::new(),
            starts: BTreeMap::new(),
            places,
            clash: false,
        }
    }

    /// The constants and the nodes made since the last time.
    fn taken(&mut self) -> String {
        let mut all = std::mem::take(&mut self.globals);
        if let Some(d) = &mut self.debug {
            all.push_str(&d.take());
        }
        all
    }

    /// The functions `ids` as a module. Unless it is the `whole` program, it
    /// also declares what it calls elsewhere, and carries a copy of the small
    /// ones for LLVM to inline.
    fn unit(&self, pieces: &[Piece], ids: &[usize], whole: bool) -> String {
        let mut out = String::new();
        natives::all().for_each(|n| out.push_str(&n.declaration()));
        // A program can declare them too, with `extern def`. Then its line is the one.
        for (n, count) in OF_C {
            for (n, t) in [(n.to_string(), "double"), (format!("{n}f"), "float")] {
                match self.externs.get(n.as_str()) {
                    Some(id) => out.push_str(&pieces[*id].code),
                    None => {
                        let _ = writeln!(out, "declare {t} @{n}({}) nounwind", vec![t; count].join(", "));
                    }
                }
            }
        }
        let of_c = |f: &Func| {
            f.kind == FnKind::Extern && OF_C.iter().any(|(n, _)| f.name.strip_suffix('f').unwrap_or(&f.name) == *n)
        };
        let mut seen = vec![false; pieces.len()];
        ids.iter().for_each(|&id| seen[id] = true);
        let mut next: Vec<usize> = Vec::new();
        let mut globals = String::new();
        for &id in ids.iter().filter(|&&id| !self.m.fns[id].generic && !of_c(&self.m.fns[id])) {
            let p = &pieces[id];
            globals.push_str(&p.globals);
            let hidden = "define hidden fastcc";
            out.push_str(&if whole { p.code.clone() } else { p.code.replacen("define internal fastcc", hidden, 1) });
            out.push_str(&p.bridge);
            next.extend(&self.m.fns[id].calls);
        }
        while let Some(id) = next.pop() {
            if std::mem::replace(&mut seen[id], true) {
                continue;
            }
            let (f, p) = (&self.m.fns[id], &pieces[id]);
            if of_c(f) {
                continue;
            }
            if f.kind == FnKind::Keep {
                let (value, room) = kept(f);
                let _ = writeln!(out, "{value} = external hidden global {}", self.mem(kept_type(f)));
                let _ = writeln!(out, "{room} = external hidden global {ROOM}");
            }
            if f.kind == FnKind::Extern {
                out.push_str(&p.code);
            } else if p.lines <= (if takes_block(f) { WITH_BLOCK } else { SMALL }) && !f.recursive {
                out.push_str(&p.code.replacen("define internal", "define available_externally hidden", 1));
                globals.push_str(&p.globals);
                next.extend(&f.calls);
            } else {
                let types: String = f.params.iter().map(|(_, t)| format!(", {}", self.reg(t))).collect();
                let _ = writeln!(
                    out,
                    "declare hidden fastcc {} @\"z.{}\"(ptr{types}) nounwind",
                    self.reg(&f.ret),
                    f.symbol
                );
            }
        }
        // Before the texts of the program, which can have any word.
        let cards = out.contains("@zs_cards");
        if out.contains("@half.") {
            out.push_str(HALF);
        }
        for lanes in [1, 8] {
            let end = maths::suffix(lanes);
            if maths::HERE.iter().any(|f| out.contains(&format!("@math.{f}.{end}("))) {
                out.push_str(&maths::text(lanes));
            }
        }
        out.push_str("@.true = private unnamed_addr constant [4 x i8] c\"true\"\n");
        out.push_str("@.false = private unnamed_addr constant [5 x i8] c\"false\"\n");
        out.push_str(&globals);
        out.push_str(TBAA);
        // A length is never negative, nor larger than what a memory holds: with
        // that, LLVM sees that much of the arithmetic on indexes cannot overflow.
        let most = 1i64 << if self.opts.wasm { 31 } else { 56 };
        let _ = writeln!(out, "!17 = !{{i64 0, i64 {most}}}\n!18 = !{{}}");
        out.push_str("!19 = !{!\"branch_weights\", i32 2000, i32 1}\n"); // a jump that nearly always goes the first way
        if let Some(d) = &self.debug {
            out.push_str("declare void @llvm.dbg.declare(metadata, metadata, metadata)\n");
            out.push_str(d.shared());
        }
        if whole {
            out.push_str(&self.starts());
        } else if cards {
            let _ = writeln!(out, "@zs_cards = external hidden constant [{} x {CARD}]", self.cards.len());
        }
        // clang has only the usual way to call there.
        let header = if self.opts.wasm { HEADER.replace("preserve_mostcc ", "") } else { HEADER.to_string() };
        format!("{header}{}{out}", self.struct_types(&out))
    }

    /// Where each function starts: see `ZStart` in the runtime.
    fn starts(&self) -> String {
        let mut out = String::new();
        // The first one is for a failure without a place.
        let mut starts = self.starts.clone();
        starts.entry(0).or_insert((0, 0));
        let files: BTreeSet<usize> = starts.values().map(|(file, _)| *file).collect();
        for i in files {
            let path = &self.src.files[i].path;
            let (len, text) = (path.len() + 1, bytes(path, true));
            let _ = writeln!(out, "@zs_file{i} = private unnamed_addr constant [{len} x i8] {text}");
        }
        let table: Vec<String> = starts
            .iter()
            .map(|(n, (file, line))| format!("{{ ptr, i32, i32 }} {{ ptr @zs_file{file}, i32 {n}, i32 {line} }}"))
            .collect();
        let (n, table) = (table.len(), table.join(", "));
        let _ = writeln!(out, "@zs_starts = hidden constant [{n} x {{ ptr, i32, i32 }}] [{table}]");
        let _ = writeln!(out, "@zs_start_count = hidden constant i64 {n}");
        if !self.cards.is_empty() && !self.opts.wasm {
            out.push_str(&self.kernels());
        }
        out
    }

    /// The loops for the graphics card, as Vulkan takes them: see `ZKernel` in the
    /// runtime. JavaScript has its own list.
    fn kernels(&self) -> String {
        let (mut out, mut table) = (String::new(), Vec::new());
        for (i, k) in card::binaries(self.m).iter().enumerate() {
            let mut place = |name: &str, code: &[u32]| {
                if code.is_empty() {
                    return "null".into();
                }
                let (n, code) = (code.len(), code.iter().map(|w| format!("i32 {w}")).collect::<Vec<_>>());
                let _ = writeln!(out, "@{name}{i} = private unnamed_addr constant [{n} x i32] [{}]", code.join(", "));
                format!("@{name}{i}")
            };
            let all = [&k.code.code, &k.code.plain, &k.code.halves, &k.code.grid];
            let names = ["zs_card", "zs_plain", "zs_halves", "zs_grid"];
            let codes = all.iter().zip(names).map(|(code, name)| format!("ptr {}", place(name, code)));
            let codes = codes.collect::<Vec<_>>().join(", ");
            let sizes = all.map(|code| format!("i32 {}", 4 * code.len())).join(", ");
            let (words, tile, arrays) = (k.words, k.tile, k.writes.len());
            let (file, line, _) = self.src.at(k.at.start);
            let name = format!("{}:{line}", file.path).replace(['\\', '"'], "/");
            let _ =
                writeln!(out, "@zs_loop{i} = private unnamed_addr constant [{} x i8] c\"{name}\\00\"", name.len() + 1);
            table.push(format!(
                "{CARD} {{ [4 x ptr] [{codes}], [4 x i32] [{sizes}], i32 {words}, i32 {tile}, i32 {arrays}, ptr @zs_loop{i} }}"
            ));
        }
        let _ = writeln!(out, "@zs_cards = hidden constant [{} x {CARD}] [{}]", table.len(), table.join(", "));
        out
    }

    /// What starts the card, in a function that is called from outside.
    fn card_start(&self) -> String {
        let comes = self.held.as_ref().is_some_and(|h| h.comes[self.id]) && !self.opts.wasm;
        let count = self.cards.len() + self.small.iter().filter(|n| **n > 0).count();
        if comes { format!("  call void @zs_card_start(ptr @zs_cards, i32 {count})\n") } else { String::new() }
    }

    /// The structs that a text uses, and those that are in them. The others are
    /// left out: they may change, and this text does not.
    fn struct_types(&self, text: &str) -> String {
        let used = |text: &str| -> Vec<usize> {
            let end = |at: usize| match text[at..].strip_prefix("%\"S.") {
                Some(rest) => rest.find('"').map_or(text.len(), |n| at + 4 + n + 1),
                None => {
                    let rest = &text[at + 1..];
                    let part = |b: u8| b.is_ascii_alphanumeric() || b == b'_' || b == b'.';
                    at + 1 + rest.bytes().position(|b| !part(b)).unwrap_or(rest.len())
                }
            };
            let all = text.match_indices("%S.").chain(text.match_indices("%\"S."));
            all.filter_map(|(at, _)| self.structs.get(&text[at..end(at)]).copied()).collect()
        };
        let mut found = BTreeMap::new();
        let mut next = used(text);
        while let Some(i) = next.pop() {
            if found.contains_key(&i) {
                continue;
            }
            let fields: Vec<String> = self.m.structs[i].fields.iter().map(|(_, t)| self.mem(t)).collect();
            let line = format!("{} = type {{ {} }}\n", self.struct_name(i), fields.join(", "));
            next.extend(used(&line));
            found.insert(i, line);
        }
        found.into_values().collect()
    }

    fn struct_name(&self, i: usize) -> String {
        struct_name(&self.m.structs[i])
    }
    /// The type of a value in a register.
    fn reg(&self, t: &Ty) -> String {
        match t {
            Ty::Int => "i64".into(),
            Ty::Float => "double".into(),
            Ty::Float32 => "float".into(),
            Ty::Bool => "i1".into(),
            Ty::Byte | Ty::Int8 => "i8".into(),
            // The bits: the few processors that compute with them are not asked to.
            Ty::Int16 | Ty::Float16 => "i16".into(),
            Ty::Int32 => "i32".into(),
            Ty::Float32x8 => "<8 x float>".into(),
            Ty::Floatx4 => "<4 x double>".into(),
            Ty::Str => "%str".into(),
            Ty::Array(_) | Ty::Hash(..) => "ptr".into(),
            Ty::Fn(..) => "%fn".into(),
            Ty::Struct(i) => self.struct_name(*i),
            Ty::Opt(t) => format!("{{ i8, {} }}", self.mem(t)),
            Ty::Void | Ty::Error => "void".into(),
        }
    }
    /// The type of a value in memory, where a Bool takes a byte, and a vector
    /// needs no more room between two of them than its floats do.
    fn mem(&self, t: &Ty) -> String {
        match t {
            Ty::Bool => "i8".into(),
            Ty::Float32x8 => "[8 x float]".into(),
            Ty::Floatx4 => "[4 x double]".into(),
            _ => self.reg(t),
        }
    }
    /// A value from what a struct holds.
    fn loaded(&mut self, t: &Ty, v: String) -> String {
        if let Some((lane, count)) = t.lanes() {
            let (lane, list) = (self.reg(&lane), self.mem(t));
            return (0..count).fold("undef".to_string(), |all, i| {
                let x = self.tmp(&format!("extractvalue {list} {v}, {i}"));
                self.tmp(&format!("insertelement <{count} x {lane}> {all}, {lane} {x}, i64 {i}"))
            });
        }
        if *t == Ty::Bool { self.tmp(&format!("trunc i8 {v} to i1")) } else { v }
    }
    fn stored(&mut self, t: &Ty, v: String) -> String {
        if let Some((lane, count)) = t.lanes() {
            let (lane, list) = (self.reg(&lane), self.mem(t));
            return (0..count).fold("undef".to_string(), |all, i| {
                let x = self.tmp(&format!("extractelement <{count} x {lane}> {v}, i64 {i}"));
                self.tmp(&format!("insertvalue {list} {all}, {lane} {x}, {i}"))
            });
        }
        if *t == Ty::Bool { self.tmp(&format!("zext i1 {v} to i8")) } else { v }
    }
    fn size(&self, t: &Ty) -> String {
        format!("ptrtoint (ptr getelementptr ({}, ptr null, i64 1) to i64)", self.mem(t))
    }
    fn tag(t: &Ty) -> &'static str {
        match t {
            Ty::Int => ", !tbaa !13",
            Ty::Float => ", !tbaa !14",
            Ty::Float32 => ", !tbaa !16",
            Ty::Bool | Ty::Byte | Ty::Int8 => ", !tbaa !15",
            Ty::Int16 => ", !tbaa !22",
            Ty::Int32 => ", !tbaa !24",
            Ty::Float16 => ", !tbaa !26",
            Ty::Float32x8 => ", !tbaa !16",
            Ty::Floatx4 => ", !tbaa !14",
            _ => ", !tbaa !12",
        }
    }

    fn line(&mut self, s: &str) {
        self.body.push_str("  ");
        self.body.push_str(s);
        self.end_line();
    }
    fn tmp(&mut self, s: &str) -> String {
        self.next += 1;
        let t = format!("%t{}", self.next);
        let _ = write!(self.body, "  {t} = {s}");
        self.end_line();
        t
    }
    fn end_line(&mut self) {
        if let Some(n) = self.here {
            let _ = write!(self.body, ", !dbg !{n}");
        }
        self.body.push('\n');
    }
    fn slot(&mut self, ty: &str) -> String {
        self.next += 1;
        let t = format!("%s{}", self.next);
        let _ = writeln!(self.slots, "  {t} = alloca {ty}");
        t
    }
    fn label(&mut self, name: &str) -> String {
        self.next += 1;
        format!("{name}{}", self.next)
    }
    fn open(&mut self, label: &str) {
        let _ = writeln!(self.body, "{label}:");
        self.done = false;
    }
    fn jump(&mut self, label: &str) {
        if !self.done {
            self.line(&format!("br label %{label}"));
            self.done = true;
        }
    }
    fn branch(&mut self, cond: &str, yes: &str, no: &str) {
        self.line(&format!("br i1 {cond}, label %{yes}, label %{no}"));
        self.done = true;
    }
    /// The same, when it nearly always goes to `yes`.
    fn likely(&mut self, cond: &str, yes: &str, no: &str) {
        self.line(&format!("br i1 {cond}, label %{yes}, label %{no}, !prof !19"));
        self.done = true;
    }
    /// A place as the runtime takes it: see `ZAt` there.
    fn at(&mut self, s: Span) -> String {
        const LINES: i64 = 1 << 16;
        let (line, column) = self.src.place(s.start);
        let file = self.src.file(s.start);
        let line = (line - self.src.files[file].line) as i64;
        let (home, first) = self.home;
        let first = if file == home && self.places != Places::InFile { first as i64 } else { 0 };
        // What is longer than that has several numbers.
        let part = (line - first).div_euclid(LINES);
        let from = first + part * LINES;
        let number = match self.places {
            Places::InFile => file as u32 + part as u32 * self.src.files.len() as u32,
            Places::InFunction(salt) => {
                let elsewhere = if file == home { 0 } else { file + 1 };
                // A program can have its own `main`, beside the lines at its top.
                let top = self.id + 1 == self.m.fns.len();
                let symbol = if top { "" } else { &self.m.fns[self.id].symbol };
                mix(salt, &format!("{symbol} {part} {elsewhere}")) as u32
            }
        };
        let known = *self.starts.entry(number).or_insert((file, from));
        self.clash |= known != (file, from) || number == 0 && self.places != Places::InFile;
        format!("i64 {}", u64::from(number) << 32 | ((line - from) as u64) << 16 | column.min(0xffff) as u64)
    }
    // ---- for the debugger ---------------------------------------------------

    /// The next instructions come from here.
    fn mark(&mut self, offset: usize) {
        if let Some(d) = &mut self.debug {
            self.here = Some(d.place(offset, self.src));
        }
    }
    /// Says where a variable is, the first time it gets a value.
    fn show(&mut self, var: usize, at: Span) {
        self.show_in(var, at, &self.vars[var].clone(), "");
    }
    fn show_in(&mut self, var: usize, at: Span, slot: &str, how: &str) {
        let Some(d) = &mut self.debug else { return };
        let name = &self.m.fns[self.id].vars[var].name;
        // One that the compiler made has no name, or a name with a space.
        if name.is_empty() || name.ends_with(' ') {
            return;
        }
        if let Some(n) = d.variable(self.m, &self.m.fns[self.id], var, at, self.src) {
            let how = format!("metadata !DIExpression({how})");
            self.line(&format!("call void @llvm.dbg.declare(metadata ptr {slot}, metadata !{n}, {how})"));
        }
    }

    /// Go on if `ok`, or call a function that does not come back.
    fn guard(&mut self, ok: &str, fail: &str) {
        let (good, bad) = (self.label("ok"), self.label("bad"));
        self.branch(ok, &good, &bad);
        self.open(&bad);
        self.line(&format!("call void {fail}"));
        self.line("unreachable");
        self.open(&good);
    }

    fn load(&mut self, t: &Ty, ptr: &str, tag: &str) -> String {
        if let Some(align) = align(t) {
            return self.tmp(&format!("load {}, ptr {ptr}{align}{tag}", self.reg(t)));
        }
        let v = self.tmp(&format!("load {}, ptr {ptr}{tag}", self.mem(t)));
        self.loaded(t, v)
    }
    fn store(&mut self, t: &Ty, v: &str, ptr: &str, tag: &str) {
        if let Some(align) = align(t) {
            return self.line(&format!("store {} {v}, ptr {ptr}{align}{tag}", self.reg(t)));
        }
        let v = self.stored(t, v.to_string());
        self.line(&format!("store {} {v}, ptr {ptr}{tag}", self.mem(t)));
    }
    fn arena(&self) -> String {
        self.arenas.last().cloned().unwrap_or_else(|| "%arena".into())
    }
    /// A string value in memory, for the runtime to read.
    fn spill(&mut self, v: &str) -> String {
        let p = self.slot("%str");
        self.line(&format!("store %str {v}, ptr {p}"));
        p
    }

    // ---- functions ----------------------------------------------------------

    /// Gives a loop to the graphics card, and goes to `after` when it did it. The
    /// numbers are those of `u` in the code of the card, on 32 bits.
    fn card(&mut self, kernel: i32, p: &Parallel, (from, to): (&str, &str), after: &str) {
        let Ok(k) = card::kernel(self.m, &self.m.fns[self.id], p) else { return };
        let count = self.tmp(&format!("sub i64 {to}, {from}"));
        let count = self.tmp(&format!("add i64 {count}, {}", p.inclusive as i32));
        let mut fits = vec![self.tmp(&format!("icmp sgt i64 {count}, 0"))];
        let mut small = |g: &mut Self, x: &str| {
            let short = g.tmp(&format!("trunc i64 {x} to i32"));
            let again = g.tmp(&format!("sext i32 {short} to i64"));
            fits.push(g.tmp(&format!("icmp eq i64 {again}, {x}")));
            short
        };
        let end = self.tmp(&format!("add i64 {from}, {count}"));
        small(self, &end);
        let mut numbers = vec![small(self, from), small(self, &count), "0".into()];
        // The loop inside, when its turns run at the same time too.
        let mut turns = count;
        match &k.across {
            None => numbers.extend(["0".into(), "1".into()]),
            Some(a) => {
                let mut one = |g: &mut Self, a: &card::Ends| {
                    let (from, to) = (g.expr(&a.from), g.expr(&a.to));
                    let some = g.tmp(&format!("icmp {} i64 {from}, {to}", if a.inclusive { "sle" } else { "slt" }));
                    let count = g.tmp(&format!("sub i64 {to}, {from}"));
                    let count = g.tmp(&format!("add i64 {count}, {}", a.inclusive as i32));
                    let count = g.tmp(&format!("select i1 {some}, i64 {count}, i64 0"));
                    small(g, &to);
                    turns = g.tmp(&format!("mul i64 {turns}, {count}"));
                    [small(g, &from), small(g, &count)]
                };
                if let Some(rows) = &a.rows {
                    let [from, count] = one(self, rows);
                    numbers = vec![from, count, numbers[1].clone()];
                }
                numbers.extend(one(self, &a.columns));
            }
        }
        for card::Scalar { var, path, ty: t } in &k.scalars {
            let whole = self.m.fns[self.id].vars[*var].ty.clone();
            let (_, slot) = self.field_ptr(whole, self.vars[*var].clone(), path);
            let x = self.load(t, &slot, "");
            numbers.push(match t {
                Ty::Float32 => self.tmp(&format!("bitcast float {x} to i32")),
                Ty::Float16 => {
                    let wide = self.resize(t, &Ty::Float32, &x);
                    self.tmp(&format!("bitcast float {wide} to i32"))
                }
                Ty::Bool => self.tmp(&format!("zext i1 {x} to i32")),
                Ty::Int => small(self, &x),
                _ => {
                    let how = if *t == Ty::Byte { "zext" } else { "sext" };
                    let wide = self.tmp(&format!("{how} {} {x} to i64", self.reg(t)));
                    small(self, &wide)
                }
            });
        }
        let mut arrays = Vec::new();
        for a in &k.arrays {
            let array = self.tmp(&format!("load ptr, ptr {}", self.vars[a.var]));
            let data = self.header(&array, 0);
            let len = self.header(&array, 1);
            numbers.push(small(self, &len));
            if !a.used() {
                continue;
            }
            arrays.push(self.tmp(&format!("ptrtoint ptr {data} to i64")));
            arrays.push(self.tmp(&format!("mul i64 {len}, {}", self.size(&a.item))));
            arrays.push(if a.whole > 0 {
                // The turns have all the elements, and each one its own.
                let all = self.tmp(&format!("mul i64 {turns}, {}", a.whole));
                let whole = self.tmp(&format!("icmp eq i64 {all}, {len}"));
                self.tmp(&format!("select i1 {whole}, i64 3, i64 1"))
            } else {
                (a.writes as i32).to_string()
            });
        }
        let sure = k.check.is_some() as i32;
        if let Some(check) = &k.check {
            let last = self.tmp(&format!("sub i64 {end}, 1"));
            fits.push(self.good(check, (from, &last), &HashMap::new()));
        }
        let all = self.all(fits);
        let (ask, cores) = (self.label("card"), self.label("cores"));
        self.branch(&all, &ask, &cores);
        self.open(&ask);
        let list = |g: &mut Self, t: &str, items: &[String]| {
            let kind = format!("[{} x {t}]", items.len().max(1));
            let slot = g.slot(&kind);
            for (i, x) in items.iter().enumerate() {
                let at = g.tmp(&format!("getelementptr {kind}, ptr {slot}, i32 0, i32 {i}"));
                g.line(&format!("store {t} {x}, ptr {at}"));
            }
            slot
        };
        let (numbers, arrays) = (list(self, "i32", &numbers), list(self, "i64", &arrays));
        let count = k.given().count();
        let ran = self.tmp(&format!(
            "call i32 @zs_card(i32 {}, ptr {numbers}, ptr {arrays}, i32 {count}, i32 {sure})",
            kernel | (self.small[kernel as usize] as i32) << 16
        ));
        let ran = self.tmp(&format!("icmp ne i32 {ran}, 0"));
        self.branch(&ran, after, &cores);
        self.open(&cores);
        let vars = k.given().map(|a| (a.var, a.writes)).collect();
        self.touch(&Touch::These(These { vars, ..These::default() }));
    }

    fn all(&mut self, these: Vec<String>) -> String {
        these.into_iter().reduce(|a, b| self.tmp(&format!("and i1 {a}, {b}"))).unwrap_or("true".into())
    }

    /// Is all right at both ends of a loop that has a turn, and at both ends of
    /// those inside each time?
    fn good(&mut self, c: &card::Check, (first, last): (&str, &str), around: &HashMap<usize, Stands>) -> String {
        let mut good = Vec::new();
        for end in [first, last] {
            let mut known: HashMap<usize, Stands> = around.clone();
            known.insert(c.var, Stands::For(end.to_string()));
            known.extend(c.once.iter().map(|(v, e)| (*v, Stands::Once(e))));
            for e in &c.all {
                self.at_end(e, &known, &mut good);
            }
            for (v, idx) in &c.places {
                let i = self.at_end(idx, &known, &mut good);
                let array = self.tmp(&format!("load ptr, ptr {}", self.vars[*v]));
                let len = self.header(&array, 1);
                good.push(self.tmp(&format!("icmp ult i64 {i}, {len}")));
            }
            for i in &c.inner {
                let mut inside = Vec::new();
                let (from, to) = (self.at_end(&i.from, &known, &mut good), self.at_end(&i.to, &known, &mut good));
                let last = self.tmp(&format!("add i64 {to}, {}", i.inclusive as i32 - 1));
                let none = self.tmp(&format!("icmp sgt i64 {from}, {last}"));
                let more = self.tmp(&format!("sub i64 {last}, {from}"));
                inside.push(self.tmp(&format!("icmp slt i64 {more}, {}", i.most)));
                inside.push(self.tmp(&format!("icmp slt i64 {last}, {}", i32::MAX)));
                inside.push(self.good(&i.check, (&from, &last), &known));
                let inside = self.all(inside);
                good.push(self.tmp(&format!("or i1 {none}, {inside}")));
            }
        }
        self.all(good)
    }

    /// A whole number at one end of a loop. `good` gets whether it fits in 32 bits.
    fn at_end(&mut self, e: &TExpr, known: &HashMap<usize, Stands>, good: &mut Vec<String>) -> String {
        match &e.kind {
            TKind::Var(v) => match known.get(v) {
                Some(Stands::For(x)) => x.clone(),
                Some(Stands::Once(e)) => self.at_end(e, known, good),
                None => self.expr(e),
            },
            TKind::Bin(op, l, r) => {
                let (l, r) = (self.at_end(l, known, good), self.at_end(r, known, good));
                if *op == BinOp::Div {
                    return self.tmp(&format!("sdiv i64 {l}, {r}")); // by a number that is not 0
                }
                let how = match op {
                    BinOp::Add => "add",
                    BinOp::Sub => "sub",
                    _ => "mul",
                };
                let x = self.tmp(&format!("{how} i64 {l}, {r}"));
                let moved = self.tmp(&format!("add i64 {x}, {}", 1i64 << 31));
                good.push(self.tmp(&format!("icmp ult i64 {moved}, {}", 1i64 << 32)));
                x
            }
            _ => self.expr(e),
        }
    }

    /// The cores are about to touch these arrays: the graphics card gives them back.
    fn touch(&mut self, what: &Touch) {
        let these = match what {
            Touch::Any => return self.line("call void @zs_card_back()"),
            Touch::Reads(these) => {
                self.line("call void @zs_card_look()");
                these
            }
            Touch::These(these) => these,
        };
        for (v, writes) in &these.vars {
            let Ty::Array(t) = self.var_types[*v].clone() else { continue };
            let array = self.tmp(&format!("load ptr, ptr {}", self.vars[*v]));
            let size = self.size(&t);
            self.line(&format!("call void @zs_card_touch(ptr {array}, i64 {size}, i32 {})", *writes as i32));
        }
        for (e, writes) in &these.fields {
            let Ty::Array(t) = &e.ty else { continue };
            let (array, size) = (self.expr(e), self.size(t));
            self.line(&format!("call void @zs_card_touch(ptr {array}, i64 {size}, i32 {})", *writes as i32));
        }
    }

    /// Before some lines, or an expression as a line: asks for what they touch,
    /// and says what the lines inside have to do. `split` when each line inside
    /// asks for itself.
    fn ask(&mut self, lines: &[TStmt], split: bool) -> Asks {
        let before = self.asks;
        let (Asks::Each, Some(held)) = (before, &self.held) else { return before };
        let inside = held.inside(lines);
        // The lines of an `if` may not run: each one asks for itself then.
        if split && (inside || matches!(lines, [TStmt::If { .. }])) {
            return before;
        }
        if inside && held.in_blocks(lines) {
            // The one that runs the block asks after it, if it touches arrays.
            let (what, asks) = match held.only_call(lines) {
                Some((g, others)) if held.is_blind(g) => (held.touched(self.id, &others), Asks::InBlocks),
                Some(_) => (Touch::Any, Asks::InBlocks),
                None => (Touch::Any, Asks::AfterBlocks),
            };
            self.touch(&what);
            self.asks = asks;
            return before;
        }
        let what = held.touched(self.id, lines);
        if inside && what.nothing() {
            return before;
        }
        self.touch(&what);
        self.asks = if inside { Asks::Again } else { Asks::No };
        self.after = what;
        before
    }
    fn asked(&mut self, e: &TExpr) -> String {
        let asks = self.ask_value(e);
        let value = self.expr(e);
        self.asks = asks;
        value
    }
    fn ask_value(&mut self, e: &TExpr) -> Asks {
        if self.asks != Asks::Each {
            return self.asks;
        }
        self.ask(&[TStmt::Expr(e.clone())], false)
    }

    /// A line can ask for an array before the variable has one.
    fn no_arrays(&mut self, vars: impl IntoIterator<Item = usize>) {
        if self.asks == Asks::No {
            return;
        }
        for v in vars {
            if let Ty::Array(_) = self.var_types[v] {
                let _ = writeln!(self.slots, "  store ptr null, ptr {}", self.vars[v]);
            }
        }
    }

    /// After a loop for the graphics card, or a call that may run one.
    fn settle(&mut self) {
        if self.asks == Asks::Again {
            let what = std::mem::replace(&mut self.after, Touch::Any);
            self.touch(&what);
            self.after = what;
        }
    }

    /// What such a call gives comes back too, when the line touches it.
    fn settle_value(&mut self, value: &str, t: &Ty) {
        let given = match &self.after {
            Touch::These(all) | Touch::Reads(all) if self.asks == Asks::Again => all.given,
            _ => return,
        };
        let Some(held) = &self.held else { return };
        if held.has(t) {
            let (Some(writes), Ty::Array(item)) = (given, t) else { return };
            let size = self.size(item);
            self.line(&format!("call void @zs_card_touch(ptr {value}, i64 {size}, i32 {})", writes as i32));
        } else if held.deep(t) {
            self.touch(&Touch::Any);
        }
    }

    /// After a block of the caller, which may have run a loop for the card.
    fn after_block(&mut self) {
        if self.held.as_ref().is_some_and(|h| h.asks_after(self.id)) {
            self.touch(&Touch::Any);
        }
    }

    /// The code of a function, and what C calls if it is exported.
    fn function(&mut self, id: usize) -> (String, String) {
        let m = self.m;
        let f = &m.fns[id];
        if f.generic {
            return Default::default();
        }
        let types: Vec<String> = f.params.iter().map(|(_, t)| self.reg(t)).collect();
        let ret = self.reg(&f.ret);
        if f.kind == FnKind::Extern {
            let params: Vec<String> =
                f.params.iter().zip(&types).map(|((_, t), r)| format!("{r}{}", extended(t))).collect();
            return (format!("declare {ret} @{}({}) nounwind\n", f.name, params.join(", ")), String::new());
        }
        self.body.clear();
        self.slots.clear();
        self.next = 0;
        self.strings = 0;
        let home = self.src.file(f.span.start);
        self.home = (home, self.src.place(f.span.start).0 - self.src.files[home].line);
        self.done = false;
        self.arenas.clear();
        self.ret = f.ret.clone();
        self.vars.clear();
        self.var_types = f.vars.iter().map(|v| v.ty.clone()).collect();
        for (i, v) in f.vars.iter().enumerate() {
            let t = self.mem(&v.ty);
            let s = match f.keeps.iter().find(|(var, _)| *var == i) {
                Some((_, maker)) => kept(&m.fns[*maker]).0,
                None => self.slot(&t),
            };
            self.vars.push(s);
        }
        self.id = id;
        self.asks = match &self.held {
            Some(h) if h.comes[id] => Asks::Each,
            _ => Asks::No,
        };
        self.no_arrays((0..f.vars.len()).filter(|i| f.keeps.iter().all(|(var, _)| var != i)));
        // The attributes let a profiler walk up the calls.
        let (attrs, end) = match &mut self.debug {
            Some(d) => {
                let n = d.function(f, self.src);
                (format!("nounwind uwtable \"frame-pointer\"=\"all\" !dbg !{n}"), f.span.end.saturating_sub(1))
            }
            // The block of a call is then copied where the function calls it.
            None if takes_block(f) && !f.recursive => ("nounwind alwaysinline".into(), 0),
            None if only_fails(m, f) => ("nounwind cold noinline".into(), 0),
            // V8 compiles in haste, then better, and a call that has begun ends in
            // the first code. So a long one has to call something.
            None if self.opts.wasm && takes_time(&f.body) => ("nounwind noinline".into(), 0),
            None => ("nounwind".into(), 0),
        };
        for (i, (_, t)) in f.params.iter().enumerate() {
            // Without a position, so a breakpoint on the function comes after.
            self.here = None;
            let slot = self.vars[i].clone();
            self.store(t, &format!("%a{i}"), &slot, "");
            self.mark(f.span.start);
            self.show(i, f.span);
        }
        self.mark(f.span.start);
        for &(var, maker) in f.keeps.iter().filter(|(_, maker)| *maker != id) {
            self.make_kept(maker);
            self.show(var, f.vars[var].at);
        }
        let store_params = std::mem::take(&mut self.body);
        self.statements(&f.body);
        if !self.done {
            self.mark(end);
            self.line(if f.ret == Ty::Void { "ret void" } else { "unreachable" });
        }
        let blocks = std::mem::take(&mut self.blocks);
        if id + 1 == m.fns.len() {
            let code = format!(
                "\ndefine hidden void @zs_main(ptr %arena) {attrs} {{\nentry:\n{}{}{}}}\n{blocks}",
                self.slots,
                self.card_start(),
                self.body
            );
            return (code, String::new());
        }
        let body = std::mem::take(&mut self.body);
        // An engine of WebAssembly stops a recursion without end by itself, but
        // knows nothing of the stacks of the workers.
        if f.recursive && (self.opts.threads || !self.opts.wasm) {
            self.mark(f.span.start);
            self.stack_check(f.span);
        }
        let check = std::mem::take(&mut self.body);
        let params: String = types.iter().enumerate().map(|(i, t)| format!(", {t} %a{i}")).collect();
        let me = format!("@\"z.{}\"(", f.symbol);
        let copies = if self.opts.debug || loops(&f.body, id) { 0 } else { copies(&body, &me) };
        let mut names: Vec<String> = (1..=copies).map(|i| format!("@\"z.{}.{i}\"(", f.symbol)).collect();
        names.push(me.clone());
        let slots = &self.slots;
        // The steps of a reader are many and short. LLVM would copy them in one
        // program and not in another. Without optimisation, the variables of each
        // copy would stay apart, and take room at every level of a deep value.
        let short = self.opts.fast
            && self.src.files[home].own
            && !f.recursive
            && !takes_time(&f.body)
            && body.lines().count() < 200;
        let attrs = if short && attrs == "nounwind" { "nounwind alwaysinline" } else { &attrs };
        let mut out = format!(
            "\ndefine internal fastcc {ret} {me}ptr %arena{params}) {attrs} {{\nentry:\n\
             {slots}{check}{store_params}{}}}\n",
            body.replace(&me, &names[0])
        );
        // Each copy calls the next, and the last one the function itself.
        for pair in names.windows(2) {
            let _ = write!(
                out,
                "\ndefine internal fastcc {ret} {}ptr %arena{params}) nounwind alwaysinline {{\nentry:\n\
                 {slots}{store_params}{}}}\n",
                pair[0],
                body.replace(&me, &pair[1])
            );
        }
        out.push_str(&blocks);
        let bridge = match f.kind {
            FnKind::Export => self.bridge(f, &types),
            FnKind::Keep => {
                let ((value, room), t) = (kept(f), self.mem(kept_type(f)));
                format!("{value} = hidden global {t} zeroinitializer\n{room} = hidden global {ROOM} zeroinitializer\n")
            }
            _ => String::new(),
        };
        (out, bridge)
    }

    /// The first call that needs what the library keeps makes it.
    fn make_kept(&mut self, maker: usize) {
        let f = &self.m.fns[maker];
        let room = kept(f).1;
        let new = self.tmp(&format!("call i32 @zs_keep_open(ptr {room})"));
        let new = self.tmp(&format!("icmp ne i32 {new}, 0"));
        let (make, there) = (self.label("make"), self.label("there"));
        self.branch(&new, &make, &there);
        self.open(&make);
        self.line(&format!("call fastcc void @\"z.{}\"(ptr {room})", f.symbol));
        self.line(&format!("call void @zs_keep_done(ptr {room})"));
        self.jump(&there);
        self.open(&there);
    }

    /// A block as a function, and the pair that stands for it: the address of
    /// that function, and the one of a list with the arena of the block and
    /// the variables it uses.
    fn block_value(&mut self, b: &Block, span: Span) -> String {
        let asks = self.asks;
        if matches!(asks, Asks::InBlocks | Asks::AfterBlocks) {
            self.asks = Asks::Each;
        }
        let Inside { name, env, .. } =
            self.inner(&b.body, &b.params, &b.ret, &|v| b.own.contains(&v), span, Inner::Block);
        self.asks = asks;
        self.tmp(&format!("insertvalue %fn {{ ptr {name}, ptr undef }}, ptr {env}, 1"))
    }

    /// Writes a body as a function, and the list of what it uses. The one of a
    /// parallel loop is called by the runtime, with an arena of its own, and
    /// copies the variables: no turn changes them. The one of a `try` is given
    /// the values that it does not change, so that the function around can keep
    /// them in registers.
    fn inner(
        &mut self,
        b: &[TStmt],
        params: &[usize],
        ret: &Ty,
        mine: &dyn Fn(usize) -> bool,
        span: Span,
        what: Inner,
    ) -> Inside {
        let (mut used, mut set) = (BTreeSet::new(), BTreeSet::new());
        walk(b, &mut |n| match n {
            Node::Sets(v, _) => {
                used.insert(v);
                set.insert(v);
            }
            Node::Expr(&TExpr { kind: TKind::Var(v), .. }) => {
                used.insert(v);
            }
            _ => {}
        });
        used.extend(params);
        let (own, taken): (Vec<usize>, Vec<usize>) = used.into_iter().partition(|v| mine(*v));
        let given = |v: &usize| what == Inner::Try && !set.contains(v);

        let mut held = vec![("ptr".to_string(), self.arena())];
        for &v in &taken {
            let slot = self.vars[v].clone();
            held.push(if given(&v) {
                let t = self.mem(&self.var_types[v].clone());
                let value = self.tmp(&format!("load {t}, ptr {slot}"));
                (t, value)
            } else {
                ("ptr".into(), slot)
            });
        }
        // Where the value of a `return` goes: in the function, not in a `try` around.
        let back = (what == Inner::Try && self.ret != Ty::Void).then(|| match &self.exit {
            Some(Exit { slot: Some(slot), .. }) => slot.clone(),
            _ => {
                let t = self.mem(&self.ret);
                self.slot(&t)
            }
        });
        held.extend(back.iter().map(|slot| ("ptr".to_string(), slot.clone())));
        let types: Vec<&str> = held.iter().map(|(t, _)| t.as_str()).collect();
        let list = format!("{{ {} }}", types.join(", "));
        let env = self.slot(&list);
        for (i, (t, p)) in held.iter().enumerate() {
            let at = self.tmp(&format!("getelementptr {list}, ptr {env}, i32 0, i32 {i}"));
            self.line(&format!("store {t} {p}, ptr {at}"));
        }

        // The function around waits while the block is written.
        let f = &self.m.fns[self.id];
        let (body, slots) = (std::mem::take(&mut self.body), std::mem::take(&mut self.slots));
        let (arenas, loops) = (std::mem::take(&mut self.arenas), std::mem::take(&mut self.loops));
        let (vars, outer_ret, exit) = (self.vars.clone(), self.ret.clone(), self.exit.take());
        // It does not have all the variables of the line around it.
        let after = std::mem::replace(&mut self.after, Touch::Any);
        if what != Inner::Try {
            self.ret = ret.clone();
        }
        let (here, outer) = (self.here.take(), self.debug.as_mut().map(|d| d.block(f, span, self.src)));
        let mut attrs = if what == Inner::Block { "nounwind alwaysinline" } else { "nounwind" }.to_string();
        if let Some((node, _)) = &outer {
            attrs = format!("nounwind uwtable \"frame-pointer\"=\"all\" !dbg !{node}");
        }
        self.mark(span.start);
        if what != Inner::Turns {
            let first = self.tmp(&format!("getelementptr {list}, ptr %env, i32 0, i32 0"));
            self.line(&format!("%arena = load ptr, ptr {first}"));
        }
        for (i, &v) in taken.iter().enumerate() {
            let at = self.tmp(&format!("getelementptr {list}, ptr %env, i32 0, i32 {}", i + 1));
            let copied = if given(&v) { Some(at.clone()) } else { None };
            let p = if copied.is_some() { String::new() } else { self.tmp(&format!("load ptr, ptr {at}")) };
            if let Some(from) = copied.or((what == Inner::Turns).then(|| p.clone())) {
                let t = self.mem(&self.var_types[v].clone());
                let value = self.tmp(&format!("load {t}, ptr {from}"));
                self.vars[v] = self.slot(&t);
                self.line(&format!("store {t} {value}, ptr {}", self.vars[v]));
                self.show(v, span);
                continue;
            }
            if self.debug.is_some() {
                // The address stays in memory, for the debugger to find it.
                let slot = self.slot("ptr");
                self.line(&format!("store ptr {p}, ptr {slot}"));
                self.show_in(v, span, &slot, "DW_OP_deref");
            }
            self.vars[v] = p;
        }
        for &v in &own {
            let t = self.mem(&self.var_types[v].clone());
            self.vars[v] = self.slot(&t);
        }
        self.no_arrays(own);
        if what == Inner::Try {
            let slot = back.as_ref().map(|_| {
                let at = self.tmp(&format!("getelementptr {list}, ptr %env, i32 0, i32 {}", taken.len() + 1));
                self.tmp(&format!("load ptr, ptr {at}"))
            });
            self.exit = Some(Exit { slot, used: [false; 4] });
        }
        let mut taking = String::new();
        for (i, &v) in params.iter().enumerate() {
            let (t, slot) = (self.var_types[v].clone(), self.vars[v].clone());
            let _ = write!(taking, ", {} %a{i}", self.reg(&t));
            self.store(&t, &format!("%a{i}"), &slot, "");
            self.show(v, span);
        }
        self.block(b);
        if !self.done {
            self.line(match what {
                Inner::Try => "ret i32 0",
                _ if *ret == Ty::Void => "ret void",
                _ => "unreachable",
            });
        }
        self.next += 1;
        let name = format!("@\"z.{}.b{}\"", f.symbol, self.next);
        let gives = match what {
            Inner::Block => format!("fastcc {}", self.reg(ret)),
            Inner::Turns => "void".into(),
            Inner::Try => "i32".into(),
        };
        let code = format!(
            "\ndefine internal {gives} {name}(ptr %env{}{taking}) {attrs} {{\nentry:\n{}{}}}\n",
            if what == Inner::Turns { ", ptr %arena" } else { "" },
            self.slots,
            self.body
        );
        self.blocks.push_str(&code);
        (self.body, self.slots, self.arenas, self.loops) = (body, slots, arenas, loops);
        (self.vars, self.ret, self.here, self.done, self.after) = (vars, outer_ret, here, false, after);
        let used = std::mem::replace(&mut self.exit, exit).map_or([false; 4], |e| e.used);
        if let (Some(d), Some((_, outer))) = (&mut self.debug, outer) {
            d.back(outer);
        }
        Inside { name, env, back, used }
    }

    // ---- try ----------------------------------------------------------------

    /// Leaves the function, or the body of a `try`, with one of its answers.
    fn give_back(&mut self, value: Option<String>) {
        if let Some(Exit { slot, .. }) = &self.exit {
            if let (Some(v), Some(slot)) = (value, slot.clone()) {
                let t = self.ret.clone();
                self.store(&t, &v, &slot, "");
            }
            return self.answer(RETURNS);
        }
        self.close_arenas(0);
        let line = match value {
            Some(v) => format!("ret {} {v}", self.reg(&self.ret)),
            None => "ret void".into(),
        };
        self.line(&line);
        self.done = true;
    }
    fn answer(&mut self, what: usize) {
        self.close_arenas(0);
        self.line(&format!("ret i32 {what}"));
        self.done = true;
        if let Some(e) = &mut self.exit {
            e.used[what] = true;
        }
    }
    /// `break`, or `next`.
    fn leave_loop(&mut self, stop: bool) {
        match self.loops.last() {
            Some(l) => {
                let to = if stop { l.stop.clone() } else { l.next.clone() };
                self.close_arenas(l.arenas);
                self.jump(&to);
            }
            None => self.answer(if stop { BREAKS } else { NEXT }),
        }
    }

    fn attempt(&mut self, t: &Try) {
        let own = |v: usize| t.own.contains(&v);
        let body = self.inner(&t.body, &[], &Ty::Void, &own, t.span, Inner::Try);
        let failure = match &t.then {
            After::Catch(None, _) => "null".to_string(),
            _ => self.slot("%failure"),
        };
        let shown = matches!(t.then, After::Catch(..)) as i32;
        let arena = self.arena();
        let end = self.tmp(&format!(
            "call i32 @zs_try(ptr {}, ptr {}, ptr {arena}, ptr {failure}, i32 {shown})",
            body.name, body.env
        ));
        let after = self.label("after");
        match &t.then {
            After::Catch(error, handler) => {
                let (caught, went) = (self.label("caught"), self.label("went"));
                let failed = self.tmp(&format!("icmp eq i32 {end}, {FAILED}"));
                self.branch(&failed, &caught, &went);
                self.open(&caught);
                if let Some(v) = *error {
                    let message = self.tmp(&format!("load %str, ptr {failure}"));
                    self.show(v, t.span);
                    self.line(&format!("store %str {message}, ptr {}", self.vars[v]));
                }
                self.block(handler);
                self.jump(&after);
                self.open(&went);
                self.go_on(&end, &body, None, &after);
            }
            After::Finally(last) => {
                self.block(last);
                if !self.done {
                    self.go_on(&end, &body, Some(&failure), &after);
                }
            }
        }
        self.open(&after);
    }

    /// After the body of a `try`: what it answered.
    fn go_on(&mut self, end: &str, body: &Inside, failure: Option<&str>, after: &str) {
        let mut ways = String::new();
        let mut labels = Vec::new();
        for what in [RETURNS, BREAKS, NEXT].into_iter().filter(|w| body.used[*w]) {
            let l = self.label("way");
            let _ = write!(ways, "i32 {what}, label %{l} ");
            labels.push((what, l));
        }
        let again = failure.map(|f| (self.label("again"), f));
        if let Some((l, _)) = &again {
            let _ = write!(ways, "i32 {FAILED}, label %{l} ");
        }
        self.line(&format!("switch i32 {end}, label %{after} [ {ways}]"));
        for (what, l) in labels {
            self.open(&l);
            match what {
                // The value is already where the `try` around looks for it.
                RETURNS if self.exit.is_some() => self.answer(RETURNS),
                RETURNS => {
                    let value = body.back.as_ref().map(|slot| self.load(&self.ret.clone(), slot, ""));
                    self.give_back(value);
                }
                _ => self.leave_loop(what == BREAKS),
            }
        }
        if let Some((l, failure)) = again {
            self.open(&l);
            self.line(&format!("call void @zs_fail_again(ptr {failure})"));
            self.line("unreachable");
        }
        self.done = true;
    }

    /// A recursion that never ends stops here, and not on a memory fault.
    fn stack_check(&mut self, span: Span) {
        let here = self.tmp("call ptr @llvm.stacksave()");
        let limit = self.tmp("getelementptr %arena, ptr %arena, i32 0, i32 4");
        let limit = self.tmp(&format!("load ptr, ptr {limit}"));
        let ok = self.tmp(&format!("icmp uge ptr {here}, {limit}"));
        let at = self.at(span);
        let (go, deep) = (self.label("ok"), self.label("deep"));
        self.branch(&ok, &go, &deep);
        self.open(&deep);
        let how = if self.opts.wasm { "" } else { "preserve_mostcc " };
        self.line(&format!("call {how}void @zs_deep({at})"));
        self.jump(&go);
        self.open(&go);
    }

    /// The same function with the C calling convention and its result behind a
    /// pointer, for the generated C wrapper.
    fn bridge(&self, f: &Func, types: &[String]) -> String {
        let mut p = String::new();
        let mut code = String::new();
        let mut args = String::new();
        for (i, ((_, t), r)) in f.params.iter().zip(types).enumerate() {
            match t {
                Ty::Str => {
                    let _ = write!(p, ", ptr %a{i}");
                    let _ = writeln!(code, "  %v{i} = load %str, ptr %a{i}");
                }
                Ty::Bool => {
                    let _ = write!(p, ", i8 %a{i}");
                    let _ = writeln!(code, "  %v{i} = icmp ne i8 %a{i}, 0");
                }
                _ => {
                    let _ = write!(p, ", {r} %a{i}");
                }
            }
            let loaded = matches!(t, Ty::Str | Ty::Bool);
            let _ = write!(args, ", {r} %{}{i}", if loaded { "v" } else { "a" });
        }
        let ret = self.reg(&f.ret);
        let call = format!("call fastcc {ret} @\"z.{}\"(ptr %arena{args})", f.name);
        // A library takes a lock around the call: see `wrappers`.
        if self.opts.wasm && !f.keeps.is_empty() {
            code.push_str("  call void @zs_keep_enter()\n");
        }
        code.push_str(&self.card_start());
        // Who called looks at the arrays when this ends. What the library keeps
        // can stay on the card.
        let keeps = self.m.fns.iter().any(|f| f.kind == FnKind::Keep);
        let mut back = String::new();
        if let Some(held) = self.held.as_ref().filter(|h| h.comes[self.id]) {
            if let (Ty::Array(t), false) = (&f.ret, f.keeps.is_empty())
                && held.has(&f.ret)
            {
                let _ = writeln!(back, "  call void @zs_card_touch(ptr %r, i64 {}, i32 0)", self.size(t));
            }
            let how = if keeps { "leave" } else { "back" };
            let _ = writeln!(back, "  call void @zs_card_{how}()");
        }
        if f.ret == Ty::Void {
            let _ = writeln!(code, "  {call}\n{back}");
        } else {
            let _ = writeln!(code, "  %r = {call}\n{back}");
            if f.ret == Ty::Bool {
                let _ = writeln!(code, "  %b = zext i1 %r to i8\n  store i8 %b, ptr %out");
            } else {
                let _ = writeln!(code, "  store {ret} %r, ptr %out");
            }
        }
        format!("define hidden void @\"zx_{}\"(ptr %arena{p}, ptr %out) nounwind {{\n{code}  ret void\n}}\n", f.name)
    }

    // ---- statements ---------------------------------------------------------

    /// The statements of a block, whose variables end with it.
    fn block(&mut self, b: &[TStmt]) {
        let outer = self.enter(b.iter().find_map(start));
        self.statements(b);
        self.leave(outer);
    }
    fn enter(&mut self, at: Option<Span>) -> Option<usize> {
        self.debug.as_mut().zip(at).map(|(d, at)| d.enter(at, self.src))
    }
    fn leave(&mut self, outer: Option<usize>) {
        if let (Some(d), Some(outer)) = (&mut self.debug, outer) {
            d.leave(outer);
        }
    }

    fn statements(&mut self, b: &[TStmt]) {
        let here = self.here;
        for s in b {
            if self.done {
                break; // Nothing runs after a jump.
            }
            // The variable of a loop is not for what follows the loop.
            let one = matches!(s, TStmt::ForRange { .. } | TStmt::ForEach { .. } | TStmt::ForHash { .. });
            let outer = if one { self.enter(start(s)) } else { None };
            if let Some(at) = start(s) {
                self.mark(at.start);
            }
            self.stmt(s);
            self.leave(outer);
        }
        self.here = here;
    }

    fn allocates(&self, b: &[TStmt]) -> bool {
        use Builtin as B;
        let mut found = false;
        walk(b, &mut |n| {
            let e = match n {
                Node::Try(t) => return found |= !matches!(t.then, After::Catch(None, _)),
                Node::Expr(e) => e,
                _ => return,
            };
            found |= match &e.kind {
                TKind::Concat(_) | TKind::Array(_) | TKind::ArrayFill(..) | TKind::ArrayRoom(_) => true,
                TKind::Hash(_) | TKind::CallBlock(..) => true,
                TKind::Call(f, _) => self.m.fns[*f].effects.allocates,
                TKind::Builtin(b, _) => {
                    matches!(
                        b,
                        B::Push
                            | B::PushCopy
                            | B::Append
                            | B::ToStr
                            | B::StrBytes
                            | B::BytesToStr
                            | B::HashKeys
                            | B::HashValues
                            | B::Sort
                            | B::SortBy
                            | B::Recast
                    ) || matches!(b, B::Native(n) if n.makes)
                }
                _ => false,
            }
        });
        found
    }

    fn close_arenas(&mut self, keep: usize) {
        for i in (keep..self.arenas.len()).rev() {
            let a = self.arenas[i].clone();
            self.line(&format!("call void @zs_arena_close(ptr {a})"));
        }
    }

    fn field_ptr(&mut self, mut ty: Ty, mut ptr: String, path: &[usize]) -> (Ty, String) {
        for &i in path {
            if let Ty::Opt(t) = &ty {
                ptr = self.tmp(&format!("getelementptr {}, ptr {ptr}, i32 0, i32 {i}", self.reg(&ty)));
                ty = if i == 0 { Ty::Bool } else { (**t).clone() };
                continue;
            }
            let Ty::Struct(s) = ty else { break };
            ptr = self.tmp(&format!("getelementptr {}, ptr {ptr}, i32 0, i32 {i}", self.struct_name(s)));
            ty = self.m.structs[s].fields[i].1.clone();
        }
        (ty, ptr)
    }

    fn stmt(&mut self, s: &TStmt) {
        if self.asks != Asks::Each {
            return self.statement(s);
        }
        let split = !matches!(s, TStmt::Set { .. } | TStmt::Store { .. } | TStmt::Expr(_) | TStmt::Return(_));
        let before = self.ask(std::slice::from_ref(s), split);
        self.statement(s);
        self.asks = before;
    }

    fn statement(&mut self, s: &TStmt) {
        match s {
            TStmt::Set { var, value, .. } if self.apart.contains_key(var) => self.add_apart(*var, value),
            TStmt::Set { var, path, value } => {
                let v = self.expr(value);
                self.show(*var, value.span);
                let slot = self.vars[*var].clone();
                let (t, p) = self.field_ptr(self.var_types[*var].clone(), slot, path);
                self.store(&t, &v, &p, "");
            }
            TStmt::Store { arr, idx, path, value, .. } if path.is_empty() && self.add_there(arr, idx, value) => {}
            TStmt::Store { arr, idx, path, value, known } => {
                let a = self.expr(arr);
                let i = self.expr(idx);
                // `h[k] = h.get(k, 0) + 1` looks for the key once.
                let outer = self.looked.take();
                if matches!(arr.ty, Ty::Hash(..)) && path.is_empty() && looks_again(arr, idx, value) {
                    let entry = self.find(&a, &arr.ty, &i);
                    self.looked = Some((arr.clone(), idx.clone(), entry));
                }
                let mut v = self.expr(value);
                let looked = std::mem::replace(&mut self.looked, outer);
                let (p, t) = match &arr.ty {
                    Ty::Array(t) if *known => (self.elem_at(&a, &i, t), t),
                    Ty::Array(t) => (self.elem(&a, idx, &i, t), t),
                    Ty::Hash(_, t) if path.is_empty() => {
                        if **t == Ty::Str && !outlives(value, arr) {
                            let home = self.header(&a, 3);
                            v = self.copy(&v, &home);
                        }
                        (self.add_or(looked, &a, arr, &i, idx), t)
                    }
                    Ty::Hash(_, t) => (self.value_of(&a, arr, &i, idx), t),
                    _ => return,
                };
                let (t, p) = self.field_ptr((**t).clone(), p, path);
                self.store(&t, &v, &p, Self::tag(&t));
            }
            TStmt::Expr(e) => {
                self.expr(e);
            }
            TStmt::If { cond, then, els } => {
                if !self.choice(cond, then, els) {
                    let (yes, no, end) = (self.label("then"), self.label("else"), self.label("end"));
                    let asks = self.ask_value(cond);
                    self.test(cond, &yes, &no);
                    self.asks = asks;
                    if self.sides((&yes, then), (&no, els), &end) {
                        self.open(&end);
                    }
                }
            }
            TStmt::While { cond, body, .. } => self.while_loop(cond, body),
            TStmt::ForRange { var, from, to, inclusive, body } => {
                let a = self.asked(from);
                let b = self.asked(to);
                self.show(*var, from.span);
                let slot = self.vars[*var].clone();
                let (run, stop) = (self.label("for"), self.label("end"));
                let first = self.tmp(&format!("icmp {} i64 {a}, {b}", if *inclusive { "sle" } else { "slt" }));
                // The counter lives apart from the variable and stops on the
                // last value, so `0..n` works up to the largest Int.
                let last = if *inclusive { b.clone() } else { self.tmp(&format!("sub i64 {b}, 1")) };
                // One comparison without signs says both ends, when it can.
                let end = if *inclusive { "le" } else { "lt" };
                let known = match a.parse::<i64>() {
                    Ok(0..) => vec![format!("u{end} {b}")],
                    _ => vec![format!("sge {a}"), format!("s{end} {b}")],
                };
                self.line(&format!("store i64 {a}, ptr {slot}"));
                self.branch(&first, &run, &stop);
                self.open(&run);
                if self.opts.fast {
                    self.line(&format!("call void @llvm.assume(i1 {first})"));
                }
                if let Some(once) = self.once(Some(*var), None, body, None) {
                    let turns = self.tmp(&format!("sub i64 {last}, {a}"));
                    let ends = Ends { first: &a, last: &last, turns: &turns };
                    let (mut ok, sure) = self.all_right(&once, &ends, None, "true".into());
                    let totals = sums::find_with(body, &sure.right, &sure.fits);
                    for t in &totals {
                        ok = self.has_room(t, &turns, &ok);
                    }
                    let (quick, checked) = (self.label("quick"), self.label("checked"));
                    self.branch(&ok, &quick, &checked);
                    self.open(&quick);
                    self.make_room(&once, &turns);
                    let outer = std::mem::replace(&mut self.sure, sure);
                    if totals.is_empty() {
                        if a == "0" && !inclusive {
                            self.try_dot(*var, &b, body, &stop);
                        }
                        self.count(&slot, &last, &known, body, &stop);
                    } else {
                        self.totals(&totals, &slot, (&a, &last), &known, body, &stop);
                    }
                    self.sure = outer;
                    self.open(&checked);
                }
                self.count(&slot, &last, &known, body, &stop);
                self.open(&stop);
            }
            TStmt::Parallel(p) => {
                let a = self.asked(&p.from);
                let b = self.asked(&p.to);
                self.block(&p.guards);
                let asks = self.asks;
                if p.card {
                    self.asks = Asks::No;
                } else if asks == Asks::Each {
                    // A loop inside runs on the cores too, when several run the turns.
                    self.touch(&Touch::Any);
                }
                let mut turns = p.turns.clone();
                if let Some(body) = loop_on(p.var, &mut turns.body)
                    && self.allocates(body)
                {
                    // What a turn allocates is freed with it.
                    *body = vec![TStmt::Arena(std::mem::take(body))];
                }
                let own = |v: usize| turns.own.contains(&v);
                let Inside { name, env, .. } =
                    self.inner(&turns.body, &turns.params, &turns.ret, &own, p.span, Inner::Turns);
                let last = p.inclusive as i32;
                let after = self.label("ran");
                if let Some(i) = self.cards.iter().position(|c| *c == (self.id, p.var)) {
                    self.card(i as i32, p, (&a, &b), &after);
                }
                self.line(&format!("call void @zs_parallel(ptr {name}, ptr {env}, i64 {a}, i64 {b}, i32 {last})"));
                self.jump(&after);
                self.open(&after);
                self.asks = asks;
                if p.card {
                    self.settle();
                }
            }
            TStmt::ForEach { var, arr, body, .. } if arr.ty == Ty::Str => self.each_char(*var, arr, body),
            TStmt::ForEach { var, index, arr, body } => {
                let Ty::Array(t) = &arr.ty else { return };
                let a = self.asked(arr);
                self.show(*var, arr.span);
                let i = match index {
                    Some(v) => {
                        self.show(*v, arr.span);
                        self.vars[*v].clone()
                    }
                    None => self.slot("i64"),
                };
                let stop = self.label("end");
                self.line(&format!("store i64 0, ptr {i}"));
                if let Some(once) = self.once(*index, Some(*var), body, None).filter(|o| o.keeps(arr)) {
                    let len = self.header(&a, 1);
                    let last = self.tmp(&format!("sub i64 {len}, 1"));
                    let some = self.tmp(&format!("icmp ne i64 {len}, 0"));
                    let ends = Ends { first: "0", last: &last, turns: &last };
                    let ok = self.apart_from((arr, &a), &once.grown, some);
                    let (ok, sure) = self.all_right(&once, &ends, None, ok);
                    let (quick, checked) = (self.label("quick"), self.label("checked"));
                    self.branch(&ok, &quick, &checked);
                    self.open(&quick);
                    self.make_room(&once, &last);
                    let outer = std::mem::replace(&mut self.sure, sure);
                    self.each(&a, t, &i, *var, body, &stop);
                    self.sure = outer;
                    self.open(&checked);
                }
                self.each(&a, t, &i, *var, body, &stop);
                self.open(&stop);
            }
            TStmt::ForHash { key, value, hash, body } => {
                let h = self.asked(hash);
                let i = self.slot("i64");
                let before = self.counter(&h, ADDED);
                let (test, look, run, step, stop) =
                    (self.label("walk"), self.label("look"), self.label("do"), self.label("next"), self.label("end"));
                self.line(&format!("store i64 0, ptr {i}"));
                self.jump(&test);
                self.open(&test);
                let n = self.tmp(&format!("load i64, ptr {i}"));
                let len = self.header(&h, 1);
                let c = self.tmp(&format!("icmp ult i64 {n}, {len}"));
                self.branch(&c, &look, &stop);
                self.open(&look);
                let entries = self.header(&h, 0);
                let entry = self.tmp(&format!("getelementptr {}, ptr {entries}, i64 {n}", self.entry(&hash.ty)));
                let mark = self.tmp(&format!("load i64, ptr {entry}"));
                let there = self.tmp(&format!("icmp ne i64 {mark}, 0"));
                self.branch(&there, &run, &step);
                self.open(&run);
                for (field, var) in [(1, Some(key)), (2, value.as_ref())] {
                    if let (Some(var), Ty::Hash(k, v)) = (var, &hash.ty) {
                        let t = if field == 1 { k } else { v };
                        let p = self.entry_field(&hash.ty, &entry, field);
                        let x = self.load(t, &p, Self::tag(t));
                        self.show(*var, hash.span);
                        let slot = self.vars[*var].clone();
                        self.store(t, &x, &slot, "");
                    }
                }
                self.loop_body(body, &step, &stop);
                self.jump(&step);
                self.open(&step);
                let now = self.counter(&h, ADDED);
                let ok = self.tmp(&format!("icmp eq i64 {now}, {before}"));
                let at = self.at(hash.span);
                self.guard(&ok, &format!("@zs_fail_walk({at})"));
                let n = self.tmp(&format!("load i64, ptr {i}"));
                let n = self.tmp(&format!("add nuw nsw i64 {n}, 1"));
                self.line(&format!("store i64 {n}, ptr {i}"));
                self.jump(&test);
                self.open(&stop);
            }
            TStmt::Arena(body) => {
                let a = self.slot("%arena");
                self.line(&format!("call void @zs_arena_open(ptr {a})"));
                self.arenas.push(a);
                self.block(body);
                if !self.done {
                    self.close_arenas(self.arenas.len() - 1);
                }
                self.arenas.pop();
            }
            TStmt::Return(e) => {
                let v = e.as_ref().map(|e| self.expr(e));
                self.give_back(v);
            }
            TStmt::Break | TStmt::Next => self.leave_loop(matches!(s, TStmt::Break)),
            TStmt::Try(t) => self.attempt(t),
        }
    }

    fn loop_body(&mut self, b: &[TStmt], next: &str, stop: &str) {
        self.loops.push(Loop { next: next.into(), stop: stop.into(), arenas: self.arenas.len() });
        self.block(b);
        self.loops.pop();
    }

    /// The two ways of an `if`. Does one of them go to `end`?
    fn sides(&mut self, then: (&str, &[TStmt]), els: (&str, &[TStmt]), end: &str) -> bool {
        let mut goes = false;
        for (label, lines) in [then, els] {
            self.open(label);
            self.block(lines);
            goes |= !self.done;
            self.jump(end);
        }
        goes
    }

    /// The turns of `for x in xs`, with the number of each in `i`.
    fn each(&mut self, a: &str, t: &Ty, i: &str, var: usize, body: &[TStmt], stop: &str) {
        let (test, run, step) = (self.label("each"), self.label("do"), self.label("next"));
        self.jump(&test);
        self.open(&test);
        let n = self.tmp(&format!("load i64, ptr {i}"));
        let len = self.header(a, 1);
        let c = self.tmp(&format!("icmp ult i64 {n}, {len}"));
        self.branch(&c, &run, stop);
        self.open(&run);
        if self.asks == Asks::Each {
            let size = self.size(t);
            self.line(&format!("call void @zs_card_touch(ptr {a}, i64 {size}, i32 0)"));
        }
        let p = self.elem_at(a, &n, t);
        let v = self.load(t, &p, Self::tag(t));
        let slot = self.vars[var].clone();
        self.store(t, &v, &slot, "");
        self.loop_body(body, &step, stop);
        self.jump(&step);
        self.open(&step);
        let n = self.tmp(&format!("load i64, ptr {i}"));
        let n = self.tmp(&format!("add nuw nsw i64 {n}, 1"));
        self.line(&format!("store i64 {n}, ptr {i}"));
        self.jump(&test);
    }

    /// The turns of a loop, from the number in `slot` to `last`. `known` is what
    /// is true of the counter at each of them.
    fn count(&mut self, slot: &str, last: &str, known: &[String], body: &[TStmt], stop: &str) {
        let (turn, step) = (self.label("turn"), self.label("next"));
        self.jump(&turn);
        self.open(&turn);
        if self.opts.fast {
            // LLVM does not find it by itself, and then knows that much of the
            // arithmetic on the counter cannot overflow.
            let i = self.tmp(&format!("load i64, ptr {slot}"));
            for (is, end) in known.iter().filter_map(|k| k.split_once(' ')) {
                let true_ = self.tmp(&format!("icmp {is} i64 {i}, {end}"));
                self.line(&format!("call void @llvm.assume(i1 {true_})"));
            }
        }
        self.loop_body(body, &step, stop);
        self.jump(&step);
        self.open(&step);
        let i = self.tmp(&format!("load i64, ptr {slot}"));
        let n = self.tmp(&format!("add nsw i64 {i}, 1"));
        let end = self.tmp(&format!("icmp eq i64 {i}, {last}"));
        self.line(&format!("store i64 {n}, ptr {slot}"));
        self.branch(&end, stop, &turn);
    }

    /// The turns of a loop that only computes `totals`. They are added on 32 bits
    /// when what a turn adds is small, in parts of as many turns as fit there.
    fn totals(
        &mut self,
        totals: &[Total],
        slot: &str,
        (first, last): (&str, &str),
        known: &[String],
        body: &[TStmt],
        stop: &str,
    ) {
        let most = totals.iter().map(|t| t.most).max().unwrap_or(1);
        let turns = i32::MAX as u64 / most;
        // A part of a few turns would cost more than it brings.
        let ty = if turns >= 1024 { "i32" } else { "i64" };
        let all = first.parse::<i64>().ok().zip(last.parse::<i64>().ok()).map(|(a, b)| b.abs_diff(a));
        let at_once = ty == "i64" || all.is_some_and(|n| n < turns);
        let (part, end) = (self.label("part"), self.label("added"));
        self.jump(&part);
        self.open(&part);
        for t in totals {
            let sum = self.slot(ty);
            self.line(&format!("store {ty} 0, ptr {sum}"));
            self.apart.insert(t.var, (sum, ty));
        }
        let mut to = last.to_string();
        if !at_once {
            let from = self.tmp(&format!("load i64, ptr {slot}"));
            let left = self.tmp(&format!("sub i64 {last}, {from}"));
            let few = self.tmp(&format!("icmp ult i64 {left}, {turns}"));
            let next = self.tmp(&format!("add i64 {from}, {}", turns - 1));
            to = self.tmp(&format!("select i1 {few}, i64 {last}, i64 {next}"));
        }
        self.count(slot, &to, known, body, &end);
        self.open(&end);
        for t in totals {
            let (sum, _) = self.apart.remove(&t.var).unwrap_or_default();
            let mut more = self.tmp(&format!("load {ty}, ptr {sum}"));
            if ty == "i32" {
                more = self.tmp(&format!("sext i32 {more} to i64"));
            }
            let total = self.vars[t.var].clone();
            let before = self.tmp(&format!("load i64, ptr {total}"));
            let after = self.tmp(&format!("add nsw i64 {before}, {more}"));
            self.line(&format!("store i64 {after}, ptr {total}"));
        }
        if at_once {
            self.jump(stop);
        } else {
            let done = self.tmp(&format!("icmp eq i64 {to}, {last}"));
            self.branch(&done, stop, &part);
        }
    }

    /// `total += x`, where it is added up apart.
    fn add_apart(&mut self, var: usize, value: &TExpr) {
        let TKind::Bin(op, l, r) = &value.kind else { return };
        let added = if matches!(l.kind, TKind::Var(v) if v == var) { r } else { l };
        let mut x = self.expr(added);
        let (sum, ty) = self.apart[&var].clone();
        if ty == "i32" {
            x = self.tmp(&format!("trunc i64 {x} to i32"));
        }
        let before = self.tmp(&format!("load {ty}, ptr {sum}"));
        let after = self.tmp(&format!("{} nsw {ty} {before}, {x}", plain(*op)));
        self.line(&format!("store {ty} {after}, ptr {sum}"));
    }

    // ---- arrays -------------------------------------------------------------

    fn header(&mut self, a: &str, field: usize) -> String {
        let p = self.tmp(&format!("getelementptr %arr, ptr {a}, i32 0, i32 {field}"));
        if field == 0 || field == 3 {
            return self.tmp(&format!("load ptr, ptr {p}{HDR}"));
        }
        self.tmp(&format!("load i64, ptr {p}{HDR}, !range !17"))
    }

    fn elem_at(&mut self, a: &str, i: &str, t: &Ty) -> String {
        let d = self.header(a, 0);
        self.tmp(&format!("getelementptr inbounds {}, ptr {d}, i64 {i}", self.mem(t)))
    }

    /// The address of an element, with its bounds checked. A negative literal
    /// counts from the end.
    fn elem(&mut self, a: &str, idx: &TExpr, i: &str, t: &Ty) -> String {
        if self.is_right(idx) {
            return self.elem_at(a, i, t);
        }
        let len = self.header(a, 1);
        let shown = i;
        let i = match idx.kind {
            TKind::Int(n) if n < 0 => self.tmp(&format!("add i64 {len}, {n}")),
            _ => i.to_string(),
        };
        let ok = self.tmp(&format!("icmp ult i64 {i}, {len}"));
        let at = self.at(idx.span);
        self.guard(&ok, &format!("@zs_fail_index(i64 {shown}, i64 {len}, {at})"));
        self.elem_at(a, &i, t)
    }

    // ---- hashes -------------------------------------------------------------

    /// One pair: its hash, or 0 once it is deleted, the key and the value.
    fn entry(&self, hash: &Ty) -> String {
        let Ty::Hash(k, v) = hash else { return "{}".into() };
        format!("{{ i64, {}, {} }}", self.mem(k), self.mem(v))
    }
    fn entry_size(&self, hash: &Ty) -> String {
        format!("ptrtoint (ptr getelementptr ({}, ptr null, i64 1) to i64)", self.entry(hash))
    }
    fn entry_field(&mut self, hash: &Ty, entry: &str, field: usize) -> String {
        self.tmp(&format!("getelementptr {}, ptr {entry}, i32 0, i32 {field}", self.entry(hash)))
    }
    fn counter(&mut self, h: &str, field: usize) -> String {
        let p = self.tmp(&format!("getelementptr %hash, ptr {h}, i32 0, i32 {field}"));
        self.tmp(&format!("load i64, ptr {p}{HDR}"))
    }
    /// A key as the runtime takes it, with the end of the name of its functions.
    fn key(&mut self, hash: &Ty, key: &str) -> (&'static str, String) {
        match hash {
            Ty::Hash(k, _) if **k == Ty::Str => ("str", format!("ptr {}", self.spill(key))),
            _ => ("int", format!("i64 {key}")),
        }
    }
    /// The pair of a key, or null.
    fn find(&mut self, h: &str, hash: &Ty, key: &str) -> String {
        let ((kind, key), size) = (self.key(hash, key), self.entry_size(hash));
        self.tmp(&format!("call ptr @zs_hash_find_{kind}(ptr {h}, {key}, i64 {size})"))
    }
    /// Where the value of a key goes, with the key added if it is new.
    fn add(&mut self, h: &str, hash: &TExpr, key: &str, from: &TExpr) -> String {
        let ((kind, key), size) = (self.key(&hash.ty, key), self.entry_size(&hash.ty));
        let copy = if kind == "str" { format!(", i1 zeroext {}", !outlives(from, hash)) } else { String::new() };
        let entry = self.tmp(&format!("call ptr @zs_hash_add_{kind}(ptr {h}, {key}, i64 {size}{copy})"));
        self.entry_field(&hash.ty, &entry, 2)
    }
    /// The same, when the pair was looked for already.
    fn add_or(&mut self, looked: Option<Looked>, h: &str, hash: &TExpr, key: &str, from: &TExpr) -> String {
        let Some((_, _, entry)) = looked else { return self.add(h, hash, key, from) };
        let (there, new, end) = (self.label("there"), self.label("new"), self.label("end"));
        let slot = self.slot("ptr");
        let is = self.tmp(&format!("icmp ne ptr {entry}, null"));
        self.branch(&is, &there, &new);
        self.open(&there);
        let p = self.entry_field(&hash.ty, &entry, 2);
        self.line(&format!("store ptr {p}, ptr {slot}"));
        self.jump(&end);
        self.open(&new);
        let p = self.add(h, hash, key, from);
        self.line(&format!("store ptr {p}, ptr {slot}"));
        self.jump(&end);
        self.open(&end);
        self.tmp(&format!("load ptr, ptr {slot}"))
    }
    /// The pair of a key, or null, which may be known.
    fn look(&mut self, h: &str, hash: &TExpr, key: &str, from: &TExpr) -> String {
        match &self.looked {
            Some((a, i, entry)) if same(a, hash) && same(i, from) => entry.clone(),
            _ => self.find(h, &hash.ty, key),
        }
    }
    /// The value of a key that has to be there.
    fn value_of(&mut self, h: &str, hash: &TExpr, key: &str, from: &TExpr) -> String {
        let entry = self.look(h, hash, key, from);
        let ok = self.tmp(&format!("icmp ne ptr {entry}, null"));
        let ((kind, key), at) = (self.key(&hash.ty, key), self.at(from.span));
        self.guard(&ok, &format!("@zs_fail_key_{kind}({key}, {at})"));
        self.entry_field(&hash.ty, &entry, 2)
    }
    /// The same text in another arena.
    fn copy(&mut self, v: &str, arena: &str) -> String {
        let (p, out) = (self.spill(v), self.slot("%str"));
        self.line(&format!("call void @zs_concat(ptr {out}, ptr {arena}, ptr {p}, i64 1)"));
        self.tmp(&format!("load %str, ptr {out}"))
    }

    /// The address of a value that already has one, to read a field without
    /// loading the whole struct.
    fn addr(&mut self, e: &TExpr) -> Option<(String, bool)> {
        match &e.kind {
            TKind::Var(v) => Some((self.vars[*v].clone(), false)),
            TKind::Index(a, i) => {
                let av = self.expr(a);
                let iv = self.expr(i);
                match &a.ty {
                    Ty::Array(t) if self.is_right(i) => Some((self.elem_at(&av, &iv, t), true)),
                    Ty::Array(t) => Some((self.elem(&av, i, &iv, t), true)),
                    _ => Some((self.value_of(&av, a, &iv, i), true)),
                }
            }
            TKind::Field(b, i) => {
                let (p, heap) = self.addr(b)?;
                let (_, p) = self.field_ptr(b.ty.clone(), p, &[*i]);
                Some((p, heap))
            }
            _ => None,
        }
    }

    // ---- expressions --------------------------------------------------------

    fn expr(&mut self, e: &TExpr) -> String {
        let before = self.here;
        self.mark(e.span.start);
        let v = self.eval(e);
        self.here = before;
        v
    }

    /// A constant with its type, as memory holds it.
    fn in_table(&mut self, e: &TExpr) -> String {
        let value = match &e.kind {
            TKind::Bool(v) => u8::from(*v).to_string(),
            TKind::Struct(fields) => {
                let m = self.m;
                let types: Vec<&Ty> = match &e.ty {
                    Ty::Opt(t) => vec![&Ty::Bool, t],
                    Ty::Struct(s) => m.structs[*s].fields.iter().map(|(_, t)| t).collect(),
                    _ => Vec::new(),
                };
                // Nil has no value, and a variant of an enum has only its own.
                let value = |(i, t): (usize, &&Ty)| match fields.iter().find(|(j, _)| *j == i) {
                    Some((_, f)) => self.in_table(f),
                    None => format!("{} zeroinitializer", self.mem(t)),
                };
                let vals: Vec<String> = types.iter().enumerate().map(value).collect();
                format!("{{ {} }}", vals.join(", "))
            }
            _ => self.eval(e),
        };
        format!("{} {value}", self.mem(&e.ty))
    }

    /// A name for a constant of this function.
    fn constant(&mut self) -> String {
        self.strings += 1;
        format!("@\"s.{}.{}\"", self.m.fns[self.id].symbol, self.strings)
    }

    fn eval(&mut self, e: &TExpr) -> String {
        match &e.kind {
            TKind::Int(v) => v.to_string(),
            // LLVM writes a float as the double of the same value.
            TKind::Float(v) if e.ty == Ty::Float16 => half(*v).to_string(),
            TKind::Float(v) if e.ty == Ty::Float32 => format!("0x{:016X}", f64::from(*v as f32).to_bits()),
            TKind::Float(v) => format!("0x{:016X}", v.to_bits()),
            TKind::Bool(v) => v.to_string(),
            TKind::Str(s) => {
                let (name, text) = (self.constant(), bytes(s, false));
                let _ = writeln!(self.globals, "{name} = private unnamed_addr constant [{} x i8] {text}", s.len());
                format!("{{ ptr {name}, i64 {} }}", s.len())
            }
            TKind::Var(_) | TKind::Index(..) => {
                let Some((p, heap)) = self.addr(e) else { return "undef".into() };
                let x = self.load(&e.ty, &p, if heap { Self::tag(&e.ty) } else { "" });
                if let TKind::Var(v) = e.kind
                    && let Some(most) = self.sure.narrow.get(&v)
                {
                    let is = self.tmp(&format!("icmp ule i64 {x}, {most}"));
                    self.line(&format!("call void @llvm.assume(i1 {is})"));
                }
                x
            }
            TKind::Field(b, i) => {
                if let Some((p, heap)) = self.addr(e) {
                    return self.load(&e.ty, &p, if heap { Self::tag(&e.ty) } else { "" });
                }
                let v = self.expr(b);
                let v = self.tmp(&format!("extractvalue {} {v}, {i}", self.reg(&b.ty)));
                self.loaded(&e.ty, v)
            }
            TKind::Concat(parts) => {
                let vals: Vec<String> = parts.iter().map(|p| self.expr(p)).collect();
                let list = self.slot(&format!("[{} x %str]", vals.len()));
                for (i, v) in vals.iter().enumerate() {
                    let p = self.tmp(&format!("getelementptr %str, ptr {list}, i64 {i}"));
                    self.line(&format!("store %str {v}, ptr {p}"));
                }
                let (out, arena) = (self.slot("%str"), self.arena());
                self.line(&format!("call void @zs_concat(ptr {out}, ptr {arena}, ptr {list}, i64 {})", vals.len()));
                self.tmp(&format!("load %str, ptr {out}"))
            }
            TKind::Bin(op, l, r) if self.fits(e) => {
                let (a, b) = (self.expr(l), self.expr(r));
                self.tmp(&format!("{} nsw i64 {a}, {b}", plain(*op)))
            }
            TKind::Bin(BinOp::BitAnd, l, r) if self.opts.fast && rotation(l, r).is_some() => {
                let Some((x, n)) = rotation(l, r) else { return String::new() };
                self.rotate(x, n, l)
            }
            TKind::Bin(op, l, r) => self.bin(*op, l, r, e.span),
            TKind::And(..) | TKind::Or(..) => self.short(e),
            TKind::Not(x) => {
                let v = self.expr(x);
                self.tmp(&format!("xor i1 {v}, true"))
            }
            TKind::Neg(x) => {
                let v = self.expr(x);
                if x.ty != Ty::Int {
                    return self.tmp(&format!("fneg {} {v}", self.reg(&x.ty)));
                }
                self.arith("sub", "0", &v, e.span)
            }
            TKind::Call(g, args) => {
                let f = &self.m.fns[*g];
                let c = f.kind == FnKind::Extern;
                let mut list = Vec::new();
                if !c {
                    list.push(format!("ptr {}", self.arena()));
                }
                for a in args {
                    let v = self.expr(a);
                    list.push(format!("{}{} {v}", self.reg(&a.ty), if c { extended(&a.ty) } else { "" }));
                }
                let name = if c { f.name.clone() } else { format!("\"z.{}\"", f.symbol) };
                let conv = if c { "" } else { "fastcc " };
                let call = format!("call {conv}{} @{name}({})", self.reg(&f.ret), list.join(", "));
                let comes = self.held.as_ref().is_some_and(|h| h.comes[*g]);
                let value = if f.ret == Ty::Void {
                    self.line(&call);
                    String::new()
                } else {
                    self.tmp(&call)
                };
                if comes {
                    self.settle();
                    self.settle_value(&value, &f.ret);
                }
                if args.iter().any(|a| matches!(a.ty, Ty::Fn(..)) && !matches!(a.kind, TKind::Block(_))) {
                    self.after_block();
                }
                if self.asks == Asks::AfterBlocks && args.iter().any(|a| matches!(a.kind, TKind::Block(_))) {
                    self.touch(&Touch::Any);
                }
                value
            }
            TKind::Array(items) => {
                let Ty::Array(t) = &e.ty else { return "null".into() };
                // A long table of constants is copied in one go. Written one by
                // one, LLVM needs a time that grows with the cube of its length.
                if items.len() >= 16 && items.iter().all(is_constant) {
                    let vals: Vec<String> = items.iter().map(|x| self.in_table(x)).collect();
                    let (n, list) = (vals.len(), format!("[{} x {}]", vals.len(), self.mem(t)));
                    let name = self.constant();
                    let _ =
                        writeln!(self.globals, "{name} = private unnamed_addr constant {list} [{}]", vals.join(", "));
                    let a = self.new_array(&n.to_string(), t, e.span);
                    let d = self.header(&a, 0);
                    let size = format!("ptrtoint (ptr getelementptr ({list}, ptr null, i64 1) to i64)");
                    self.line(&format!("call void @llvm.memcpy.p0.p0.i64(ptr {d}, ptr {name}, i64 {size}, i1 false)"));
                    return a;
                }
                let vals: Vec<String> = items.iter().map(|x| self.expr(x)).collect();
                let a = self.new_array(&vals.len().to_string(), t, e.span);
                if !vals.is_empty() {
                    let d = self.header(&a, 0);
                    for (i, v) in vals.iter().enumerate() {
                        let p = self.tmp(&format!("getelementptr inbounds {}, ptr {d}, i64 {i}", self.mem(t)));
                        self.store(t, v, &p, Self::tag(t));
                    }
                }
                a
            }
            TKind::Hash(items) => {
                let Ty::Hash(_, t) = &e.ty else { return "null".into() };
                let h = self.tmp(&format!("call ptr @zs_hash_new(ptr {})", self.arena()));
                for (key, value) in items {
                    let k = self.expr(key);
                    let v = self.expr(value);
                    let p = self.add(&h, e, &k, key);
                    self.store(t, &v, &p, Self::tag(t));
                }
                h
            }
            TKind::ArrayFill(n, v) => {
                let Ty::Array(t) = &e.ty else { return "null".into() };
                let n = self.expr(n);
                let v = self.expr(v);
                let a = self.new_array(&n, t, e.span);
                let d = self.header(&a, 0);
                let i = self.slot("i64");
                let (test, run, stop) = (self.label("fill"), self.label("do"), self.label("end"));
                self.line(&format!("store i64 0, ptr {i}"));
                self.jump(&test);
                self.open(&test);
                let k = self.tmp(&format!("load i64, ptr {i}"));
                let c = self.tmp(&format!("icmp slt i64 {k}, {n}"));
                self.branch(&c, &run, &stop);
                self.open(&run);
                let p = self.tmp(&format!("getelementptr inbounds {}, ptr {d}, i64 {k}", self.mem(t)));
                self.store(t, &v, &p, Self::tag(t));
                let k = self.tmp(&format!("add nuw nsw i64 {k}, 1"));
                self.line(&format!("store i64 {k}, ptr {i}"));
                self.jump(&test);
                self.open(&stop);
                a
            }
            TKind::Struct(fields) => {
                let vals: Vec<(usize, Ty, String)> =
                    fields.iter().map(|(i, f)| (*i, f.ty.clone(), self.expr(f))).collect();
                let start = if matches!(e.ty, Ty::Opt(_)) { "zeroinitializer" } else { "undef" };
                self.insert(start.into(), &e.ty, vals)
            }
            TKind::With(b, fields) => {
                let base = self.expr(b);
                let vals = fields.iter().map(|(i, f)| (*i, f.ty.clone(), self.expr(f))).collect();
                self.insert(base, &e.ty, vals)
            }
            TKind::ArrayRoom(n) => {
                let Ty::Array(t) = &e.ty else { return "null".into() };
                let n = self.expr(n);
                self.new_array(&n, t, e.span)
            }
            TKind::Do(first, value) => {
                self.statements(first);
                self.expr(value)
            }
            TKind::Block(b) => self.block_value(b, e.span),
            TKind::CallBlock(f, args) => {
                let f = self.expr(f);
                let vals: Vec<String> =
                    args.iter().map(|a| format!(", {} {}", self.reg(&a.ty), self.expr(a))).collect();
                let code = self.tmp(&format!("extractvalue %fn {f}, 0"));
                let env = self.tmp(&format!("extractvalue %fn {f}, 1"));
                let call = format!("call fastcc {} {code}(ptr {env}{})", self.reg(&e.ty), vals.concat());
                let value = if e.ty == Ty::Void {
                    self.line(&call);
                    String::new()
                } else {
                    self.tmp(&call)
                };
                self.after_block();
                value
            }
            TKind::Builtin(b, args) => self.builtin(*b, args, e),
            TKind::Nothing => String::new(),
            TKind::Error => "undef".into(),
        }
    }

    fn insert(&mut self, mut agg: String, ty: &Ty, vals: Vec<(usize, Ty, String)>) -> String {
        let st = self.reg(ty);
        for (i, t, v) in vals {
            let v = self.stored(&t, v);
            agg = self.tmp(&format!("insertvalue {st} {agg}, {} {v}, {i}", self.mem(&t)));
        }
        agg
    }

    fn new_array(&mut self, n: &str, t: &Ty, span: Span) -> String {
        let (arena, size, at) = (self.arena(), self.size(t), self.at(span));
        self.tmp(&format!("call ptr @zs_array_new(ptr {arena}, i64 {n}, i64 {size}, {at})"))
    }

    /// Goes to `yes` or to `no`. Each part of the condition has its own jump, so
    /// LLVM knows which ones are true further on.
    fn test(&mut self, cond: &TExpr, yes: &str, no: &str) {
        if let Some(c) = self.at_once(cond) {
            return self.branch(&c, yes, no);
        }
        match &cond.kind {
            TKind::And(l, r) => {
                let more = self.label("and");
                self.test(l, &more, no);
                self.open(&more);
                self.test(r, yes, no);
            }
            TKind::Or(l, r) => {
                let more = self.label("or");
                self.test(l, yes, &more);
                self.open(&more);
                self.test(r, yes, no);
            }
            TKind::Not(x) => self.test(x, no, yes),
            _ => {
                let c = self.expr(cond);
                self.branch(&c, yes, no);
            }
        }
    }

    /// The value of `and` and of `or`, which may not need their second part.
    fn short(&mut self, e: &TExpr) -> String {
        if let Some(c) = self.at_once(e) {
            return c;
        }
        let (TKind::And(l, r) | TKind::Or(l, r)) = &e.kind else { return String::new() };
        let and = matches!(e.kind, TKind::And(..));
        let out = self.slot("i1");
        let (more, end) = (self.label("more"), self.label("end"));
        let a = self.expr(l);
        self.line(&format!("store i1 {a}, ptr {out}"));
        if and {
            self.branch(&a, &more, &end)
        } else {
            self.branch(&a, &end, &more)
        }
        self.open(&more);
        let b = self.expr(r);
        self.line(&format!("store i1 {b}, ptr {out}"));
        self.jump(&end);
        self.open(&end);
        self.tmp(&format!("load i1, ptr {out}"))
    }

    /// Most texts that differ do not have the same length.
    fn same_text(&mut self, a: &str, b: &str, same: bool) -> String {
        let out = self.slot("i1");
        self.line(&format!("store i1 {}, ptr {out}", !same));
        let (la, lb) = (self.tmp(&format!("extractvalue %str {a}, 1")), self.tmp(&format!("extractvalue %str {b}, 1")));
        let c = self.tmp(&format!("icmp eq i64 {la}, {lb}"));
        let (look, end) = (self.label("look"), self.label("end"));
        self.branch(&c, &look, &end);
        self.open(&look);
        let c = if self.opts.wasm {
            let (pa, pb) = (self.spill(a), self.spill(b));
            self.tmp(&format!("call i32 @zs_str_cmp(ptr {pa}, ptr {pb})"))
        } else {
            // LLVM knows this one, and compares a short literal in one go.
            let (pa, pb) =
                (self.tmp(&format!("extractvalue %str {a}, 0")), self.tmp(&format!("extractvalue %str {b}, 0")));
            self.tmp(&format!("call i32 @memcmp(ptr {pa}, ptr {pb}, i64 {lb})"))
        };
        let v = self.tmp(&format!("icmp {} i32 {c}, 0", if same { "eq" } else { "ne" }));
        self.line(&format!("store i1 {v}, ptr {out}"));
        self.jump(&end);
        self.open(&end);
        self.tmp(&format!("load i1, ptr {out}"))
    }

    /// `for c in text`: each character is a part of the text. It ends before a
    /// byte that does not continue it, which is the next one in most texts.
    fn each_char(&mut self, var: usize, text: &TExpr, body: &[TStmt]) {
        let s = self.expr(text);
        self.show(var, text.span);
        let (whole, at) = (self.spill(&s), self.slot("i64"));
        let (data, len) =
            (self.tmp(&format!("extractvalue %str {s}, 0")), self.tmp(&format!("extractvalue %str {s}, 1")));
        let (test, first, look, more, run, stop) = (
            self.label("each"),
            self.label("char"),
            self.label("look"),
            self.label("more"),
            self.label("do"),
            self.label("end"),
        );
        self.line(&format!("store i64 0, ptr {at}"));
        let end = self.slot("i64");
        self.jump(&test);
        self.open(&test);
        let from = self.tmp(&format!("load i64, ptr {at}"));
        let c = self.tmp(&format!("icmp slt i64 {from}, {len}"));
        self.branch(&c, &first, &stop);
        self.open(&first);
        let next = self.tmp(&format!("add nuw nsw i64 {from}, 1"));
        self.line(&format!("store i64 {next}, ptr {end}"));
        let last = self.tmp(&format!("icmp eq i64 {next}, {len}"));
        self.branch(&last, &run, &look);
        self.open(&look);
        let p = self.tmp(&format!("getelementptr inbounds i8, ptr {data}, i64 {next}"));
        let b = self.tmp(&format!("load i8, ptr {p}{}", Self::tag(&Ty::Byte)));
        let c = self.tmp(&format!("icmp slt i8 {b}, -64")); // 10xxxxxx
        self.branch(&c, &more, &run);
        self.open(&more);
        let e = self.tmp(&format!("call i64 @zs_char_end(ptr {whole}, i64 {next})"));
        self.line(&format!("store i64 {e}, ptr {end}"));
        self.jump(&run);
        self.open(&run);
        let to = self.tmp(&format!("load i64, ptr {end}"));
        self.line(&format!("store i64 {to}, ptr {at}"));
        let size = self.tmp(&format!("sub nuw nsw i64 {to}, {from}"));
        let p = self.tmp(&format!("getelementptr inbounds i8, ptr {data}, i64 {from}"));
        let c = self.tmp(&format!("insertvalue %str undef, ptr {p}, 0"));
        let c = self.tmp(&format!("insertvalue %str {c}, i64 {size}, 1"));
        let slot = self.vars[var].clone();
        self.store(&Ty::Str, &c, &slot, "");
        self.loop_body(body, &test, &stop);
        self.jump(&test);
        self.open(&stop);
    }

    /// Calls a function of the runtime with values as they are.
    fn native(&mut self, n: &Native, args: &[TExpr], v: &[String], at: &str, ty: &Ty) -> String {
        let out = n.gives_text().then(|| self.slot("%str"));
        let mut list: Vec<String> = out.iter().map(|p| format!("ptr {p}")).collect();
        if n.makes {
            list.push(format!("ptr {}", self.arena()));
        }
        for (i, k) in n.params.iter().enumerate() {
            let v = match v.get(i) {
                Some(v) if *k == Kind::Str => self.spill(v),
                Some(v) => v.clone(),
                None => "null".into(),
            };
            list.push(format!("{} {v}", k.reg()));
        }
        if let (Some(Kind::Items), Some(Ty::Array(t))) = (n.params.first(), args.first().map(|a| &a.ty)) {
            list.push(format!("i64 {}", self.size(t)));
        }
        if n.fails {
            list.push(at.into());
        }
        let call = |ret: &str| format!("call {ret} @zs_{}({})", n.name, list.join(", "));
        match out {
            Some(p) => {
                self.line(&call("void"));
                let s = self.tmp(&format!("load %str, ptr {p}"));
                if n.ret == Kind::Str {
                    return s;
                }
                let p = self.tmp(&format!("extractvalue %str {s}, 0"));
                let there = self.tmp(&format!("icmp ne ptr {p}, null"));
                self.insert("undef".into(), ty, vec![(0, Ty::Bool, there), (1, Ty::Str, s)])
            }
            None if n.ret == Kind::Nothing => {
                self.line(&call("void"));
                String::new()
            }
            None => self.tmp(&call(if n.ret == Kind::Bool { "i1" } else { n.ret.reg() })),
        }
    }

    /// `a[i] += x`: a processor adds to the memory and says if the number fits, in
    /// one instruction. So the element is written before the test, and gets back
    /// what it had if it does not fit. False for anything else.
    fn add_there(&mut self, arr: &TExpr, idx: &TExpr, value: &TExpr) -> bool {
        let TKind::Bin(op @ (BinOp::Add | BinOp::Sub), l, r) = &value.kind else { return false };
        let TKind::Index(a, i) = &l.kind else { return false };
        if !self.opts.fast
            || !self.opts.overflow
            || value.ty != Ty::Int
            || !matches!(arr.ty, Ty::Array(_))
            || !same(a, arr)
            || !same(i, idx)
            || !only_reads(r)
            || self.fits(value)
        {
            return false;
        }
        // The place on the left comes first, and an error in it says so.
        self.expr(arr);
        self.expr(idx);
        let Some((p, _)) = self.addr(l) else { return false };
        let x = self.expr(r);
        let there = plain(*op);
        let tag = Self::tag(&Ty::Int);
        let old = self.load(&Ty::Int, &p, tag);
        let both = self.tmp(&format!("call {{i64, i1}} @llvm.s{there}.with.overflow.i64(i64 {old}, i64 {x})"));
        let new = self.tmp(&format!("extractvalue {{i64, i1}} {both}, 0"));
        let bad = self.tmp(&format!("extractvalue {{i64, i1}} {both}, 1"));
        self.store(&Ty::Int, &new, &p, tag);
        let (stop, fine) = (self.label("bad"), self.label("fits"));
        self.branch(&bad, &stop, &fine);
        self.open(&stop);
        let added = if *op == BinOp::Add { x } else { self.tmp(&format!("sub i64 0, {x}")) };
        let at = self.at(value.span);
        // LLVM makes one instruction of the rest only if nothing else needs `new`.
        self.line(&format!("call void @zs_fail_added(ptr {p}, i64 {added}, {at})"));
        self.line("unreachable");
        self.open(&fine);
        true
    }

    fn arith(&mut self, op: &str, a: &str, b: &str, span: Span) -> String {
        if !self.opts.overflow {
            return self.tmp(&format!("{op} i64 {a}, {b}"));
        }
        let p = self.tmp(&format!("call {{i64, i1}} @llvm.s{op}.with.overflow.i64(i64 {a}, i64 {b})"));
        let v = self.tmp(&format!("extractvalue {{i64, i1}} {p}, 0"));
        let o = self.tmp(&format!("extractvalue {{i64, i1}} {p}, 1"));
        let ok = self.tmp(&format!("xor i1 {o}, true"));
        let at = self.at(span);
        self.guard(&ok, &format!("@zs_fail_overflow({at})"));
        v
    }

    fn bin(&mut self, op: BinOp, l: &TExpr, r: &TExpr, span: Span) -> String {
        let a = self.expr(l);
        let b = self.expr(r);
        if let (BinOp::Add | BinOp::Sub | BinOp::Mul, Some(x), Some(y)) = (op, bounds::most(l), bounds::most(r))
            && (if op == BinOp::Mul { x.checked_mul(y) } else { x.checked_add(y) }).is_some_and(|n| n < sums::LARGEST)
        {
            return self.tmp(&format!("{} nsw i64 {a}, {b}", plain(op)));
        }
        if l.ty == Ty::Str && matches!(op, BinOp::Eq | BinOp::Ne) {
            return self.same_text(&a, &b, op == BinOp::Eq);
        }
        if l.ty == Ty::Str {
            let (pa, pb) = (self.spill(&a), self.spill(&b));
            let c = self.tmp(&format!("call i32 @zs_str_cmp(ptr {pa}, ptr {pb})"));
            return self.tmp(&format!("icmp {} i32 {c}, 0", int_cmp(op)));
        }
        if matches!(l.ty, Ty::Float | Ty::Float32 | Ty::Float32x8 | Ty::Floatx4) {
            let s = match op {
                BinOp::Add => "fadd",
                BinOp::Sub => "fsub",
                BinOp::Mul => "fmul",
                BinOp::Div => "fdiv",
                BinOp::Rem => "frem",
                BinOp::Eq => "fcmp oeq",
                BinOp::Ne => "fcmp une",
                BinOp::Lt => "fcmp olt",
                BinOp::Le => "fcmp ole",
                BinOp::Gt => "fcmp ogt",
                _ => "fcmp oge",
            };
            return self.tmp(&format!("{s} {} {a}, {b}", self.reg(&l.ty)));
        }
        let t = self.reg(&l.ty);
        match op {
            // With a number that cannot be negative on the right, WebAssembly
            // needs one comparison less.
            BinOp::Add if matches!(l.kind, TKind::Builtin(Builtin::Widen, _)) => self.arith("add", &b, &a, span),
            BinOp::Add => self.arith("add", &a, &b, span),
            BinOp::Sub => self.arith("sub", &a, &b, span),
            BinOp::Mul => self.arith("mul", &a, &b, span),
            BinOp::Div | BinOp::Rem => {
                let known = matches!(r.kind, TKind::Int(n) if n != 0 && n != -1);
                if !known {
                    let ok = self.tmp(&format!("icmp ne i64 {b}, 0"));
                    let at = self.at(span);
                    self.guard(&ok, &format!("@zs_fail_zero({at})"));
                    // The one quotient that does not fit stops the processor
                    // itself, so it is checked in every mode.
                    let x = self.tmp(&format!("icmp ne i64 {a}, {}", i64::MIN));
                    let y = self.tmp(&format!("icmp ne i64 {b}, -1"));
                    let ok = self.tmp(&format!("or i1 {x}, {y}"));
                    self.guard(&ok, &format!("@zs_fail_overflow({at})"));
                }
                if op == BinOp::Div {
                    return self.tmp(&format!("sdiv{} i64 {a}, {b}", self.without_rest(l, r)));
                }
                self.tmp(&format!("srem i64 {a}, {b}"))
            }
            BinOp::BitAnd => self.tmp(&format!("and i64 {a}, {b}")),
            BinOp::BitOr => self.tmp(&format!("or i64 {a}, {b}")),
            BinOp::BitXor => self.tmp(&format!("xor i64 {a}, {b}")),
            BinOp::Shl | BinOp::Shr => {
                // The processor's rule: the distance is taken modulo 64.
                let b = self.tmp(&format!("and i64 {b}, 63"));
                self.tmp(&format!("{} i64 {a}, {b}", if op == BinOp::Shl { "shl" } else { "ashr" }))
            }
            _ => self.tmp(&format!("icmp {} {t} {a}, {b}", int_cmp(op))),
        }
    }

    /// `(x >> n | x << 32 - n) & 0xffffffff`: one instruction for a number of 32
    /// bits. Any other number hardly ever comes here, so it takes a jump, and LLVM
    /// knows on the short way that `x` has no more bits.
    fn rotate(&mut self, x: &TExpr, n: &TExpr, all: &TExpr) -> String {
        // What can be wrong in the two distances is so in the order of the source.
        if let TKind::Bin(_, a, b) = &all.kind {
            for side in [a, b] {
                if let TKind::Bin(_, _, by) = &side.kind {
                    self.expr(by);
                }
            }
        }
        let out = self.slot("i64");
        let (whole, by) = (self.expr(x), self.expr(n));
        let a = self.tmp(&format!("icmp ult i64 {whole}, 4294967296"));
        let b = self.tmp(&format!("icmp ult i64 {by}, 32"));
        let small = self.tmp(&format!("and i1 {a}, {b}"));
        let (short, long, end) = (self.label("turns"), self.label("shifts"), self.label("end"));
        self.likely(&small, &short, &long);
        self.open(&short);
        let (x, n) = (self.tmp(&format!("trunc i64 {whole} to i32")), self.tmp(&format!("trunc i64 {by} to i32")));
        let turned = self.tmp(&format!("call i32 @llvm.fshr.i32(i32 {x}, i32 {x}, i32 {n})"));
        let turned = self.tmp(&format!("zext i32 {turned} to i64"));
        self.line(&format!("store i64 {turned}, ptr {out}"));
        self.jump(&end);
        self.open(&long);
        let other = self.expr(all);
        let other = self.tmp(&format!("and i64 {other}, 4294967295"));
        self.line(&format!("store i64 {other}, ptr {out}"));
        self.jump(&end);
        self.open(&end);
        self.tmp(&format!("load i64, ptr {out}"))
    }

    fn builtin(&mut self, b: Builtin, args: &[TExpr], e: &TExpr) -> String {
        use Builtin as B;
        let at = self.at(e.span);
        if b == B::Assert {
            let (good, bad) = (self.label("ok"), self.label("bad"));
            self.test(&args[0], &good, &bad);
            self.open(&bad);
            self.line(&format!("call void @zs_fail_assert({at})"));
            self.line("unreachable");
            self.open(&good);
            return String::new();
        }
        let v: Vec<String> = args.iter().map(|a| self.expr(a)).collect();
        let arena = self.arena();
        match b {
            B::Print => {
                for (i, (a, v)) in args.iter().zip(&v).enumerate() {
                    if i > 0 {
                        self.line("call void @zs_print_char(i32 32)");
                    }
                    self.print(a, v);
                }
                self.line("call void @zs_print_char(i32 10)");
                String::new()
            }
            B::Swap => {
                let Ty::Array(t) = &args[0].ty else { return String::new() };
                let p = self.elem(&v[0], &args[1], &v[1], t);
                let q = self.elem(&v[0], &args[2], &v[2], t);
                let (x, y) = (self.load(t, &p, Self::tag(t)), self.load(t, &q, Self::tag(t)));
                self.store(t, &y, &p, Self::tag(t));
                self.store(t, &x, &q, Self::tag(t));
                String::new()
            }
            B::Clock => self.tmp("call double @zs_clock()"),
            B::Assert => unreachable!("done before its argument"),
            B::Panic => {
                let p = self.spill(&v[0]);
                self.line(&format!("call void @zs_fail_user(ptr {p}, {at})"));
                self.line("unreachable");
                self.done = true;
                String::new()
            }
            B::Exit => {
                self.line(&format!("call void @zs_exit(i64 {}, {at})", v[0]));
                self.line("unreachable");
                self.done = true;
                String::new()
            }
            B::ArrayLen => self.header(&v[0], 1),
            B::Push | B::PushCopy => {
                let Ty::Array(t) = &args[0].ty else { return String::new() };
                let mut val = v[1].clone();
                if b == B::PushCopy {
                    let home = self.header(&v[0], 3);
                    val = self.copy(&val, &home);
                }
                let len = self.header(&v[0], 1);
                // A loop may have made the room before its first turn.
                if !self.is_right(e) {
                    let cap = self.header(&v[0], 2);
                    let full = self.tmp(&format!("icmp eq i64 {len}, {cap}"));
                    let (grow, put) = (self.label("grow"), self.label("push"));
                    self.branch(&full, &grow, &put);
                    self.open(&grow);
                    let size = self.size(t);
                    self.line(&format!("call void @zs_array_grow(ptr {}, i64 {size}) cold", v[0]));
                    self.jump(&put);
                    self.open(&put);
                }
                let p = self.elem_at(&v[0], &len, t);
                self.store(t, &val, &p, Self::tag(t));
                self.set_len(&v[0], &len, 1);
                String::new()
            }
            B::Append => {
                let bytes = Ty::Byte;
                let (len, more) = (self.header(&v[0], 1), self.tmp(&format!("extractvalue %str {}, 1", v[1])));
                let end = self.tmp(&format!("add nuw nsw i64 {len}, {more}"));
                let (look, grow, put) = (self.label("room"), self.label("grow"), self.label("put"));
                self.jump(&look);
                self.open(&look);
                let cap = self.header(&v[0], 2);
                let fits = self.tmp(&format!("icmp ule i64 {end}, {cap}"));
                self.branch(&fits, &put, &grow);
                self.open(&grow);
                self.line(&format!("call void @zs_array_grow(ptr {}, i64 1) cold", v[0]));
                self.jump(&look);
                self.open(&put);
                let to = self.elem_at(&v[0], &len, &bytes);
                let from = self.tmp(&format!("extractvalue %str {}, 0", v[1]));
                self.line(&format!("call void @llvm.memcpy.p0.p0.i64(ptr {to}, ptr {from}, i64 {more}, i1 false)"));
                self.set_len(&v[0], &end, 0);
                String::new()
            }
            B::AsText => {
                let (data, len) = (self.header(&v[0], 0), self.header(&v[0], 1));
                let s = self.tmp(&format!("insertvalue %str undef, ptr {data}, 0"));
                self.tmp(&format!("insertvalue %str {s}, i64 {len}, 1"))
            }
            B::Plain => {
                let len = self.tmp(&format!("extractvalue %str {}, 1", v[0]));
                let last = self.tmp(&format!("sub i64 {len}, 16"));
                let (start, end) = (
                    self.tmp(&format!("icmp sge i64 {}, 0", v[1])),
                    self.tmp(&format!("icmp sle i64 {}, {last}", v[1])),
                );
                let ok = self.tmp(&format!("and i1 {start}, {end}"));
                self.guard(&ok, &format!("@zs_fail_index(i64 {}, i64 {len}, {at})", v[1]));
                let d = self.tmp(&format!("extractvalue %str {}, 0", v[0]));
                let p = self.tmp(&format!("getelementptr inbounds i8, ptr {d}, i64 {}", v[1]));
                let bytes = self.tmp(&format!("load <16 x i8>, ptr {p}, align 1{}", Self::tag(&Ty::Byte)));
                let test = |c: &mut Self, how: &str, n: u8| {
                    let all = vec![format!("i8 {n}"); 16].join(", ");
                    c.tmp(&format!("icmp {how} <16 x i8> {bytes}, <{all}>"))
                };
                let found = [test(self, "eq", b'"'), test(self, "eq", b'\\'), test(self, "ult", b' ')];
                let any = found.into_iter().reduce(|a, b| self.tmp(&format!("or <16 x i1> {a}, {b}")));
                let bits = self.tmp(&format!("bitcast <16 x i1> {} to i16", any.unwrap_or_default()));
                let n = self.tmp(&format!("call i16 @llvm.cttz.i16(i16 {bits}, i1 false)"));
                self.tmp(&format!("zext i16 {n} to i64"))
            }
            B::Here => at["i64 ".len()..].to_string(),
            B::FailAt => {
                let p = self.spill(&v[0]);
                self.line(&format!("call void @zs_fail_text(ptr {p}, i64 {})", v[1]));
                self.line("unreachable");
                self.done = true;
                String::new()
            }
            B::SameArray => {
                let Ty::Array(t) = &args[0].ty else { return String::new() };
                let size = self.size(t);
                self.tmp(&format!("call i1 @zs_overlap(ptr {}, ptr {}, i64 {size})", v[0], v[1]))
            }
            B::SetLen => {
                let p = self.tmp(&format!("getelementptr %arr, ptr {}, i32 0, i32 1", v[0]));
                self.line(&format!("store i64 {}, ptr {p}{HDR}", v[1]));
                String::new()
            }
            B::Sort | B::SortBy => {
                let (Ty::Array(t), Some(Ty::Array(key))) = (&args[0].ty, args.last().map(|a| &a.ty)) else {
                    return "null".into();
                };
                let kind = key.kind();
                let (keys, size) = (v.last().cloned().unwrap_or_default(), self.size(t));
                self.tmp(&format!("call ptr @zs_sort(ptr {arena}, ptr {}, i64 {size}, ptr {keys}, i32 {kind})", v[0]))
            }
            B::HashLen => self.counter(&v[0], LIVE),
            B::HashHas => {
                let entry = self.find(&v[0], &args[0].ty, &v[1]);
                self.tmp(&format!("icmp ne ptr {entry}, null"))
            }
            B::HashDelete => {
                let entry = self.find(&v[0], &args[0].ty, &v[1]);
                self.line(&format!("call void @zs_hash_delete(ptr {}, ptr {entry})", v[0]));
                String::new()
            }
            B::HashGet => {
                let hash = &args[0].ty;
                let Ty::Hash(_, t) = hash else { return "undef".into() };
                // `h.get(k)` gives nil for a key that is not there.
                let wrap = args.len() == 2 && e.ty != **t;
                let out = self.slot(&self.mem(&e.ty));
                let other = v.get(2).map_or("zeroinitializer", |v| v);
                self.store(&e.ty, other, &out, "");
                let entry = self.look(&v[0], &args[0], &v[1], &args[1]);
                let there = self.tmp(&format!("icmp ne ptr {entry}, null"));
                let (found, end) = (self.label("found"), self.label("end"));
                self.branch(&there, &found, &end);
                self.open(&found);
                let p = self.entry_field(hash, &entry, 2);
                let mut x = self.load(t, &p, Self::tag(t));
                if wrap {
                    let vals = vec![(0, Ty::Bool, "true".into()), (1, (**t).clone(), x)];
                    x = self.insert("undef".into(), &e.ty, vals);
                }
                self.store(&e.ty, &x, &out, "");
                self.jump(&end);
                self.open(&end);
                self.load(&e.ty, &out, "")
            }
            B::HashKeys | B::HashValues => {
                let Ty::Array(t) = &e.ty else { return "null".into() };
                let (hash, field) = (&args[0].ty, if b == B::HashKeys { 1 } else { 2 });
                let (entry, size) = (self.entry(hash), self.entry_size(hash));
                let from = format!("ptrtoint (ptr getelementptr ({entry}, ptr null, i32 0, i32 {field}) to i64)");
                self.tmp(&format!(
                    "call ptr @zs_hash_list(ptr {arena}, ptr {}, i64 {size}, i64 {from}, i64 {})",
                    v[0],
                    self.size(t)
                ))
            }
            B::Pop => {
                let Ty::Array(t) = &args[0].ty else { return "undef".into() };
                let len = self.header(&v[0], 1);
                let ok = self.tmp(&format!("icmp ne i64 {len}, 0"));
                self.guard(&ok, &format!("@zs_fail_empty({at})"));
                self.set_len(&v[0], &len, -1);
                let i = self.tmp(&format!("sub i64 {len}, 1"));
                let p = self.elem_at(&v[0], &i, t);
                self.load(t, &p, Self::tag(t))
            }
            B::StrByteSize => self.tmp(&format!("extractvalue %str {}, 1", v[0])),
            B::StrLen => {
                let p = self.spill(&v[0]);
                self.tmp(&format!("call i64 @zs_str_chars(ptr {p})"))
            }
            B::StrByte => {
                let len = self.tmp(&format!("extractvalue %str {}, 1", v[0]));
                let ok = self.tmp(&format!("icmp ult i64 {}, {len}", v[1]));
                let at = self.at(args[1].span);
                self.guard(&ok, &format!("@zs_fail_index(i64 {}, i64 {len}, {at})", v[1]));
                let d = self.tmp(&format!("extractvalue %str {}, 0", v[0]));
                let p = self.tmp(&format!("getelementptr inbounds i8, ptr {d}, i64 {}", v[1]));
                let c = self.tmp(&format!("load i8, ptr {p}{}", Self::tag(&Ty::Byte)));
                self.tmp(&format!("zext i8 {c} to i64"))
            }
            B::StrByteSlice => {
                let (from, count) = (&v[1], &v[2]);
                let d = self.tmp(&format!("extractvalue %str {}, 0", v[0]));
                let len = self.tmp(&format!("extractvalue %str {}, 1", v[0]));
                let inside = self.tmp(&format!("icmp ule i64 {from}, {len}"));
                let some = self.tmp(&format!("icmp sge i64 {count}, 0"));
                let ok = self.tmp(&format!("and i1 {inside}, {some}"));
                self.guard(&ok, &format!("@zs_fail_slice(i64 {from}, i64 {len}, {at})"));
                let left = self.tmp(&format!("sub nuw nsw i64 {len}, {from}"));
                let less = self.tmp(&format!("icmp slt i64 {count}, {left}"));
                let n = self.tmp(&format!("select i1 {less}, i64 {count}, i64 {left}"));
                let p = self.tmp(&format!("getelementptr inbounds i8, ptr {d}, i64 {from}"));
                let s = self.tmp(&format!("insertvalue %str undef, ptr {p}, 0"));
                self.tmp(&format!("insertvalue %str {s}, i64 {n}, 1"))
            }
            B::StrBytes => {
                let p = self.spill(&v[0]);
                self.tmp(&format!("call ptr @zs_str_bytes(ptr {arena}, ptr {p})"))
            }
            B::BytesToStr => {
                let out = self.slot("%str");
                self.line(&format!("call void @zs_bytes_str(ptr {out}, ptr {arena}, ptr {})", v[0]));
                self.tmp(&format!("load %str, ptr {out}"))
            }
            B::Sqrt | B::Abs if args[0].ty != Ty::Int => {
                let f = if b == B::Sqrt { "sqrt" } else { "fabs" };
                let size = match args[0].ty {
                    Ty::Float32x8 => "v8f32",
                    Ty::Floatx4 => "v4f64",
                    Ty::Float32 => "f32",
                    _ => "f64",
                };
                let t = self.reg(&args[0].ty);
                self.tmp(&format!("call {t} @llvm.{f}.{size}({t} {})", v[0]))
            }
            B::Sqrt => unreachable!("the checker makes it a float"),
            B::Math(f) if maths::HERE.contains(f) && args[0].ty != Ty::Float => {
                let lanes = args[0].ty.lanes().map_or(1, |l| l.1);
                let t = self.reg(&args[0].ty);
                self.tmp(&format!("call {t} @math.{f}.{}({t} {})", maths::suffix(lanes), v[0]))
            }
            B::Math(f) => {
                let (t, bits, end) = if args[0].ty == Ty::Float { ("double", 64, "") } else { ("float", 32, "f") };
                let list = v.iter().map(|v| format!("{t} {v}")).collect::<Vec<_>>().join(", ");
                if KNOWN.contains(f) {
                    self.tmp(&format!("call {t} @llvm.{f}.f{bits}({list})"))
                } else {
                    self.tmp(&format!("call {t} @{f}{end}({list}) nounwind willreturn memory(none)"))
                }
            }
            // `x.pow(2)` is a product, and so are the others that are written.
            B::Power => match args[1].kind {
                TKind::Int(n @ 1..=62) => {
                    let (mut out, mut square): (Option<String>, String) = (None, v[0].clone());
                    for bit in 0..=n.ilog2() {
                        if bit > 0 {
                            square = self.arith("mul", &square, &square, e.span);
                        }
                        if n >> bit & 1 == 1 {
                            out = Some(match out {
                                Some(o) => self.arith("mul", &o, &square, e.span),
                                None => square.clone(),
                            });
                        }
                    }
                    out.unwrap_or_default()
                }
                _ => self.tmp(&format!(
                    "call i64 @zs_power(i64 {}, i64 {}, i1 zeroext {}, {at})",
                    v[0], v[1], self.opts.overflow
                )),
            },
            B::Abs => {
                if self.opts.overflow {
                    let ok = self.tmp(&format!("icmp ne i64 {}, {}", v[0], i64::MIN));
                    self.guard(&ok, &format!("@zs_fail_overflow({at})"));
                }
                self.tmp(&format!("call i64 @llvm.abs.i64(i64 {}, i1 false)", v[0]))
            }
            // The oldest processors have no instruction for these, only the one
            // that drops the decimals.
            B::Round => {
                // Just under 0.5, or the number before it would become 1.
                let (t, size, half) = match args[0].ty {
                    Ty::Float32 => ("float", "f32", "0x3FDFFFFFE0000000"),
                    _ => ("double", "f64", "0x3FDFFFFFFFFFFFFF"),
                };
                let by = self.tmp(&format!("call {t} @llvm.copysign.{size}({t} {half}, {t} {})", v[0]));
                let x = self.tmp(&format!("fadd {t} {}, {by}", v[0]));
                self.whole(&args[0].ty, &x)
            }
            // One instruction there. The oldest x86 processors do not have it.
            B::Floor | B::Ceil if self.opts.wasm || cfg!(target_arch = "aarch64") => {
                let (t, size) = if args[0].ty == Ty::Float32 { ("float", "f32") } else { ("double", "f64") };
                let name = if b == B::Floor { "floor" } else { "ceil" };
                let x = self.tmp(&format!("call {t} @llvm.{name}.{size}({t} {})", v[0]));
                self.whole(&args[0].ty, &x)
            }
            B::Floor | B::Ceil => {
                let (test, op) = if b == B::Floor { ("ogt", "ssub") } else { ("olt", "sadd") };
                let t = self.reg(&args[0].ty);
                let n = self.whole(&args[0].ty, &v[0]);
                let back = self.tmp(&format!("sitofp i64 {n} to {t}"));
                let far = self.tmp(&format!("fcmp {test} {t} {back}, {}", v[0]));
                let one = self.tmp(&format!("zext i1 {far} to i64"));
                self.tmp(&format!("call i64 @llvm.{op}.sat.i64(i64 {n}, i64 {one})"))
            }
            B::ToStr => {
                let v = &v[0];
                match args[0].ty {
                    Ty::Bool => {
                        self.tmp(&format!("select i1 {v}, %str {{ ptr @.true, i64 4 }}, %str {{ ptr @.false, i64 5 }}"))
                    }
                    Ty::Float | Ty::Float32 => {
                        let out = self.slot("%str");
                        let (f, t) = if args[0].ty == Ty::Float { ("float", "double") } else { ("float32", "float") };
                        self.line(&format!("call void @zs_{f}_str(ptr {out}, ptr {arena}, {t} {v})"));
                        self.tmp(&format!("load %str, ptr {out}"))
                    }
                    _ => {
                        let out = self.slot("%str");
                        self.line(&format!("call void @zs_int_str(ptr {out}, ptr {arena}, i64 {v})"));
                        self.tmp(&format!("load %str, ptr {out}"))
                    }
                }
            }
            B::IntToFloat => self.tmp(&format!("sitofp i64 {} to {}", v[0], self.reg(&e.ty))),
            B::ToFloat => self.resize(&args[0].ty, &e.ty, &v[0]),
            B::FloatToInt => self.whole(&args[0].ty, &v[0]),
            B::Recast => {
                let (Ty::Array(from), Ty::Array(to)) = (&args[0].ty, &e.ty) else { return "undef".into() };
                let (from, to) = (self.size(from), self.size(to));
                let args = format!("ptr {arena}, ptr {}, i64 {from}, i64 {to}, {at}", v[0]);
                self.tmp(&format!("call ptr @zs_array_recast({args})"))
            }
            B::Lanes => {
                let (t, count) = (self.reg(&e.ty), e.ty.lanes().map_or(0, |l| l.1));
                let lane = self.reg(&args[0].ty);
                if v.len() == count {
                    let one = |(all, i): (String, usize), x: &String| {
                        (self.tmp(&format!("insertelement {t} {all}, {lane} {x}, i64 {i}")), i + 1)
                    };
                    return v.iter().fold(("undef".to_string(), 0), one).0;
                }
                let first = self.tmp(&format!("insertelement {t} undef, {lane} {}, i64 0", v[0]));
                self.tmp(&format!("shufflevector {t} {first}, {t} undef, <{count} x i32> zeroinitializer"))
            }
            B::Lane => {
                let count = args[0].ty.lanes().map_or(0, |l| l.1) as i64;
                let i = match args[1].kind {
                    TKind::Int(i) if (0..count).contains(&i) => i.to_string(),
                    TKind::Int(i) if (-count..0).contains(&i) => (i + count).to_string(),
                    _ => {
                        let ok = self.tmp(&format!("icmp ult i64 {}, {count}", v[1]));
                        let at = self.at(args[1].span);
                        self.guard(&ok, &format!("@zs_fail_index(i64 {}, i64 {count}, {at})", v[1]));
                        v[1].clone()
                    }
                };
                self.tmp(&format!("extractelement {} {}, i64 {i}", self.reg(&args[0].ty), v[0]))
            }
            B::LanesSame => {
                let (t, count) = (self.reg(&args[0].ty), args[0].ty.lanes().map_or(0, |l| l.1));
                let same = self.tmp(&format!("fcmp oeq {t} {}, {}", v[0], v[1]));
                let bits = self.tmp(&format!("bitcast <{count} x i1> {same} to i{count}"));
                self.tmp(&format!("icmp eq i{count} {bits}, -1"))
            }
            // What a loop with `if x < best` finds, lane by lane.
            B::LanesLeast | B::LanesMost => {
                let (t, count) = (self.reg(&e.ty), e.ty.lanes().map_or(0, |l| l.1));
                let is = if b == B::LanesLeast { "olt" } else { "ogt" };
                let better = self.tmp(&format!("fcmp {is} {t} {}, {}", v[1], v[0]));
                self.tmp(&format!("select <{count} x i1> {better}, {t} {}, {t} {}", v[1], v[0]))
            }
            // In the order of the lanes, as in an array.
            B::LanesMin | B::LanesMax => {
                let (lane, count) = args[0].ty.lanes().unwrap_or((Ty::Float, 0));
                let (t, lane, is) =
                    (self.reg(&args[0].ty), self.reg(&lane), if b == B::LanesMin { "olt" } else { "ogt" });
                let mut best = self.tmp(&format!("extractelement {t} {}, i64 0", v[0]));
                for i in 1..count {
                    let x = self.tmp(&format!("extractelement {t} {}, i64 {i}", v[0]));
                    let better = self.tmp(&format!("fcmp {is} {lane} {x}, {best}"));
                    best = self.tmp(&format!("select i1 {better}, {lane} {x}, {lane} {best}"));
                }
                best
            }
            // Half with half, until one lane is left.
            B::LanesSum => {
                let mut count = args[0].ty.lanes().map_or(0, |l| l.1);
                let mut x = v[0].clone();
                if args[0].ty == Ty::Float32x8 {
                    x = self.tmp(&format!("fpext <{count} x float> {x} to <{count} x double>"));
                }
                while count > 1 {
                    let t = format!("<{count} x double>");
                    count /= 2;
                    let [low, high] = [0, count].map(|from| {
                        let list: Vec<String> = (from..from + count).map(|i| format!("i32 {i}")).collect();
                        self.tmp(&format!("shufflevector {t} {x}, {t} undef, <{count} x i32> <{}>", list.join(", ")))
                    });
                    x = self.tmp(&format!("fadd <{count} x double> {low}, {high}"));
                }
                self.tmp(&format!("extractelement <1 x double> {x}, i64 0"))
            }
            B::Load | B::Store => {
                let of = if b == B::Load { &e.ty } else { &args[2].ty };
                let (lane, count) = of.lanes().unwrap_or((Ty::Float, 0));
                let len = self.header(&v[0], 1);
                let room = self.tmp(&format!("call i64 @llvm.usub.sat.i64(i64 {len}, i64 {})", count - 1));
                let ok = self.tmp(&format!("icmp ult i64 {}, {room}", v[1]));
                let at = self.at(args[1].span);
                self.guard(&ok, &format!("@zs_fail_lanes(i64 {}, i64 {count}, i64 {len}, {at})", v[1]));
                let p = self.elem_at(&v[0], &v[1], &lane);
                if b == B::Load {
                    return self.load(of, &p, Self::tag(of));
                }
                self.store(of, &v[2], &p, Self::tag(of));
                String::new()
            }
            B::Min | B::Max => {
                let how = if b == B::Min { "min" } else { "max" };
                let name = match e.ty {
                    Ty::Int => "int",
                    Ty::Float32 => "float32",
                    _ => "float",
                };
                self.tmp(&format!("call {} @zs_{how}_{name}(ptr {})", self.reg(&e.ty), v[0]))
            }
            B::View => {
                let Ty::Array(t) = &e.ty else { return "undef".into() };
                let len = self.header(&v[0], 1);
                // A negative place counts from the end.
                let [from, to] = [&v[1], &v[2]].map(|at| {
                    let back = self.tmp(&format!("icmp slt i64 {at}, 0"));
                    let other = self.tmp(&format!("add i64 {at}, {len}"));
                    let at = self.tmp(&format!("select i1 {back}, i64 {other}, i64 {at}"));
                    let at = self.tmp(&format!("call i64 @llvm.smax.i64(i64 {at}, i64 0)"));
                    self.tmp(&format!("call i64 @llvm.smin.i64(i64 {at}, i64 {len})"))
                });
                let count = self.tmp(&format!("sub i64 {to}, {from}"));
                let count = self.tmp(&format!("call i64 @llvm.smax.i64(i64 {count}, i64 0)"));
                let first = self.elem_at(&v[0], &from, t);
                let view = self.slot("%arr");
                for (i, value) in [(0, format!("ptr {first}")), (1, format!("i64 {count}"))] {
                    let p = self.tmp(&format!("getelementptr %arr, ptr {view}, i32 0, i32 {i}"));
                    self.line(&format!("store {value}, ptr {p}{HDR}"));
                }
                view
            }
            B::Sum | B::Dot => {
                let Ty::Array(t) = &args[0].ty else { return "undef".into() };
                let check = format!(", i1 zeroext {}", self.opts.overflow);
                let (name, ret, check) = match **t {
                    Ty::Int => ("int", "i64", check.as_str()),
                    Ty::Byte => ("byte", "i64", ""),
                    Ty::Int8 => ("int8", "i64", ""),
                    Ty::Int16 => ("int16", "i64", ""),
                    Ty::Int32 => ("int32", "i64", if b == B::Dot { check.as_str() } else { "" }),
                    Ty::Float32 => ("float32", "double", ""),
                    Ty::Float16 => ("float16", "double", ""),
                    _ => ("float", "double", ""),
                };
                let call = if b == B::Dot {
                    format!("@zs_dot_{name}(ptr {}, ptr {}{check}, {at})", v[0], v[1])
                } else if check.is_empty() {
                    format!("@zs_sum_{name}(ptr {})", v[0])
                } else {
                    format!("@zs_sum_{name}(ptr {}{check}, {at})", v[0])
                };
                self.tmp(&format!("call {ret} {call}"))
            }
            B::Widen => {
                let how = if args[0].ty == Ty::Byte { "zext" } else { "sext" };
                self.tmp(&format!("{how} {} {} to i64", self.reg(&args[0].ty), v[0]))
            }
            B::Narrow => {
                let t = self.reg(&e.ty);
                let small = self.tmp(&format!("trunc i64 {} to {t}", v[0]));
                if e.ty != Ty::Byte && self.opts.overflow {
                    let back = self.tmp(&format!("sext {t} {small} to i64"));
                    let ok = self.tmp(&format!("icmp eq i64 {back}, {}", v[0]));
                    self.guard(&ok, &format!("@zs_fail_fit(i64 {}, i32 {}, {at})", v[0], &t[1..]));
                }
                small
            }
            B::Native(n) if n.name == natives::GPU[0].2.name && self.cards.is_empty() => "0".into(),
            B::Native(n) => self.native(n, args, &v, &at, &e.ty),
        }
    }

    /// A float in another size.
    fn resize(&mut self, from: &Ty, to: &Ty, v: &str) -> String {
        match (from, to) {
            (Ty::Float, Ty::Float32) => self.tmp(&format!("fptrunc double {v} to float")),
            (Ty::Float32, Ty::Float) => self.tmp(&format!("fpext float {v} to double")),
            (Ty::Float, Ty::Float16) => self.tmp(&format!("call i16 @half.of.double(double {v})")),
            (Ty::Float32, Ty::Float16) => self.tmp(&format!("call i16 @half.of.float(float {v})")),
            (Ty::Float16, Ty::Float32) => self.tmp(&format!("call float @half.to.float(i16 {v})")),
            (Ty::Float16, Ty::Float) => {
                let x = self.resize(from, &Ty::Float32, v);
                self.resize(&Ty::Float32, to, &x)
            }
            _ => v.to_string(),
        }
    }

    /// The whole number of a float. A float too large for it gives the largest one.
    fn whole(&mut self, ty: &Ty, x: &str) -> String {
        let (t, size) = if *ty == Ty::Float32 { ("float", "f32") } else { ("double", "f64") };
        self.tmp(&format!("call i64 @llvm.fptosi.sat.i64.{size}({t} {x})"))
    }

    fn set_len(&mut self, a: &str, len: &str, by: i64) {
        let n = self.tmp(&format!("add i64 {len}, {by}"));
        let p = self.tmp(&format!("getelementptr %arr, ptr {a}, i32 0, i32 1"));
        self.line(&format!("store i64 {n}, ptr {p}{HDR}"));
    }

    fn print(&mut self, a: &TExpr, v: &str) {
        match a.ty {
            Ty::Str => {
                let p = self.spill(v);
                self.line(&format!("call void @zs_print_str(ptr {p})"));
            }
            Ty::Float => self.line(&format!("call void @zs_print_float(double {v})")),
            Ty::Float32 => self.line(&format!("call void @zs_print_float32(float {v})")),
            Ty::Bool => {
                let s =
                    self.tmp(&format!("select i1 {v}, %str {{ ptr @.true, i64 4 }}, %str {{ ptr @.false, i64 5 }}"));
                let p = self.spill(&s);
                self.line(&format!("call void @zs_print_str(ptr {p})"));
            }
            _ => self.line(&format!("call void @zs_print_int(i64 {v})")),
        }
    }
}

/// How a small value is given to C: the rest of its register is filled, since
/// some systems ask for it. Others, as Linux on ARM, do not. So nothing is said
/// of the small values that come from C: what reads them fills the rest itself.
fn extended(t: &Ty) -> &'static str {
    match t {
        Ty::Bool | Ty::Byte => " zeroext",
        Ty::Int8 | Ty::Int16 => " signext",
        _ => "",
    }
}

/// The bits of the `Float16` that is the nearest to a number.
fn half(x: f64) -> u16 {
    let sign = if x.is_sign_negative() { 0x8000 } else { 0 };
    let x = x.abs();
    if x.is_nan() {
        return 0x7e00;
    }
    if x >= 65520.0 {
        return sign | 0x7c00;
    }
    // The smallest ones are 2^-24 apart, and the others have 11 bits.
    let power = ((x.to_bits() >> 52) as i32 - 1023).max(-14);
    let steps = x * 2f64.powi(10 - power); // exact
    let whole = steps.floor();
    let up = steps - whole > 0.5 || steps - whole == 0.5 && whole % 2.0 == 1.0;
    let bits = (((power + 14) as i64) << 10) + whole as i64 + i64::from(up);
    sign | bits as u16
}

/// Where a statement is, from the first thing it computes.
fn start(s: &TStmt) -> Option<Span> {
    Some(match s {
        TStmt::Set { value: e, .. }
        | TStmt::Store { arr: e, .. }
        | TStmt::Expr(e)
        | TStmt::If { cond: e, .. }
        | TStmt::While { cond: e, .. }
        | TStmt::ForRange { from: e, .. }
        | TStmt::ForEach { arr: e, .. }
        | TStmt::ForHash { hash: e, .. }
        | TStmt::Return(Some(e)) => e.span,
        TStmt::Parallel(p) => p.span,
        TStmt::Try(t) => t.span,
        TStmt::Arena(b) => return b.iter().find_map(start),
        TStmt::Return(None) | TStmt::Break | TStmt::Next => return None,
    })
}

/// Can it leave the turn of a loop before its end?
fn exits(b: &[TStmt]) -> bool {
    b.iter().any(|s| match s {
        TStmt::Return(_) | TStmt::Break | TStmt::Next => true,
        TStmt::If { then, els, .. } => exits(then) || exits(els),
        TStmt::Arena(b) => exits(b),
        TStmt::Try(t) => exits(&t.body) || exits(t.after()),
        _ => false,
    })
}

fn plain(op: BinOp) -> &'static str {
    match op {
        BinOp::Sub => "sub",
        BinOp::Mul => "mul",
        _ => "add",
    }
}

fn has_loop(b: &[TStmt]) -> bool {
    b.iter().any(|s| match s {
        TStmt::While { .. } | TStmt::ForRange { .. } | TStmt::ForEach { .. } | TStmt::ForHash { .. } => true,
        TStmt::If { then, els, .. } => has_loop(then) || has_loop(els),
        TStmt::Arena(b) => has_loop(b),
        TStmt::Try(t) => has_loop(&t.body) || has_loop(t.after()),
        _ => false,
    })
}

/// A number and by how much it turns to the right, in `(x >> n | x << 32 - n)`
/// with a mask of 32 bits. The two sides can be in any order.
fn rotation<'a>(l: &'a TExpr, mask: &TExpr) -> Option<(&'a TExpr, &'a TExpr)> {
    let TKind::Int(0xffff_ffff) = mask.kind else { return None };
    let TKind::Bin(BinOp::BitOr | BinOp::BitXor | BinOp::Add, a, b) = &l.kind else { return None };
    let (TKind::Bin(p, x, n), TKind::Bin(q, y, m)) = (&a.kind, &b.kind) else { return None };
    let (n, m) = match (p, q) {
        (BinOp::Shr, BinOp::Shl) => (n, m),
        (BinOp::Shl, BinOp::Shr) => (m, n),
        _ => return None,
    };
    let rest = |all: &TExpr, part: &TExpr| matches!(&all.kind, TKind::Bin(BinOp::Sub, w, k) if matches!(w.kind, TKind::Int(32)) && same(k, part));
    let whole = match (&n.kind, &m.kind) {
        (TKind::Int(a), TKind::Int(b)) => a + b == 32 && *a > 0 && *b > 0,
        _ => rest(m, n) || rest(n, m),
    };
    (whole && matches!(x.kind, TKind::Var(_)) && same(x, y)).then_some((x, n))
}

/// A hash, a key, and the pair or null.
type Looked = (TExpr, TExpr, String);

/// Does the new value of `h[k]` depend on the one that is there, and on nothing
/// that could change the hash or the key meanwhile?
fn looks_again(hash: &TExpr, key: &TExpr, value: &TExpr) -> bool {
    use Builtin as B;
    let (mut found, mut quiet) = (false, same(hash, hash) && same(key, key));
    walk_expr(value, &mut |n| match n {
        Node::Expr(e) => match &e.kind {
            TKind::Index(h, k) => found |= same(h, hash) && same(k, key),
            TKind::Builtin(B::HashGet, a) => found |= same(&a[0], hash) && same(&a[1], key),
            TKind::Builtin(B::HashDelete | B::Append | B::Push | B::PushCopy | B::Pop | B::SetLen | B::Swap, _) => {
                quiet = false
            }
            TKind::Call(..) | TKind::CallBlock(..) | TKind::Do(..) | TKind::Block(_) => quiet = false,
            _ => {}
        },
        _ => quiet = false,
    });
    found && quiet
}

/// Is this value known before the program runs?
/// An array gives a vector no more than the place of a float.
fn align(t: &Ty) -> Option<&'static str> {
    match t {
        Ty::Float32x8 => Some(", align 4"),
        Ty::Floatx4 => Some(", align 8"),
        _ => None,
    }
}

fn is_constant(e: &TExpr) -> bool {
    match &e.kind {
        TKind::Int(_) | TKind::Float(_) | TKind::Bool(_) | TKind::Str(_) => true,
        TKind::Struct(fields) => fields.iter().all(|(_, f)| is_constant(f)),
        _ => false,
    }
}

fn takes_block(f: &Func) -> bool {
    f.params.iter().any(|(_, t)| matches!(t, Ty::Fn(..)))
}

/// Does a value live at least as long as the array or hash it goes into?
fn outlives(v: &TExpr, home: &TExpr) -> bool {
    v.reg.hi <= home.reg.lo
}

/// Does this function end with a call to itself? LLVM then makes a loop of it,
/// which is better than copies.
fn loops(b: &[TStmt], me: usize) -> bool {
    let own = |e: &TExpr| matches!(e.kind, TKind::Call(f, _) if f == me);
    let last = b.len().saturating_sub(1);
    b.iter().enumerate().any(|(i, s)| match s {
        TStmt::Return(Some(e)) => own(e),
        TStmt::Expr(e) => i == last && own(e),
        TStmt::If { then, els, .. } => loops(then, me) || loops(els, me),
        TStmt::While { body, .. }
        | TStmt::ForRange { body, .. }
        | TStmt::ForEach { body, .. }
        | TStmt::ForHash { body, .. } => {
            matches!(body.last(), Some(TStmt::Return(Some(e))) if own(e))
        }
        _ => false,
    })
}

/// Does each call of this function end with an error?
fn only_fails(m: &Module, f: &Func) -> bool {
    fn returns(b: &[TStmt]) -> bool {
        b.iter().any(|s| match s {
            TStmt::Return(_) | TStmt::Try(_) => true,
            TStmt::If { then, els, .. } => returns(then) || returns(els),
            TStmt::Arena(body)
            | TStmt::While { body, .. }
            | TStmt::ForRange { body, .. }
            | TStmt::ForEach { body, .. }
            | TStmt::ForHash { body, .. } => returns(body),
            _ => false,
        })
    }
    let fails = match f.body.last() {
        Some(TStmt::Expr(e)) => match e.kind {
            TKind::Builtin(Builtin::Panic | Builtin::FailAt, _) => true,
            TKind::Call(g, _) => !f.recursive && only_fails(m, &m.fns[g]),
            _ => false,
        },
        _ => false,
    };
    fails && !returns(&f.body)
}

/// Is there a loop in it? One of a few turns, always the same, does not count:
/// LLVM unrolls it.
fn takes_time(b: &[TStmt]) -> bool {
    b.iter().any(|s| match s {
        TStmt::ForRange { from, to, body, .. } => match (&from.kind, &to.kind) {
            (TKind::Int(from), TKind::Int(to)) if to.saturating_sub(*from) <= 8 => takes_time(body),
            _ => true,
        },
        TStmt::While { .. } | TStmt::ForEach { .. } | TStmt::ForHash { .. } => true,
        TStmt::If { then, els, .. } => takes_time(then) || takes_time(els),
        TStmt::Arena(body) => takes_time(body),
        TStmt::Try(t) => takes_time(&t.body) || takes_time(t.after()),
        _ => false,
    })
}

/// How many times to copy a small recursive function into itself. LLVM never
/// does it, and in a function like `fib` most of the time goes into calls.
fn copies(body: &str, me: &str) -> usize {
    let (lines, calls) = (body.lines().count(), body.matches(me).count());
    let size = |n: u32| (0..=n).map(|i| lines * calls.pow(i)).sum::<usize>();
    if calls == 0 { 0 } else { (0..=2).rev().find(|&n| size(n) <= 300).unwrap_or(0) as usize }
}

fn int_cmp(op: BinOp) -> &'static str {
    match op {
        BinOp::Eq => "eq",
        BinOp::Ne => "ne",
        BinOp::Lt => "slt",
        BinOp::Le => "sle",
        BinOp::Gt => "sgt",
        _ => "sge",
    }
}
