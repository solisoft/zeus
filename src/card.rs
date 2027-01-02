//! `gpu for`: the turns of a loop as a program for the graphics card, in WGSL.
//!
//! A card computes with `Float32`, whole numbers of 32 bits and `Bool`. An `Int`
//! is one of those there. What does not fit, an index past the end or a `throw`
//! only raises a flag: the cores then run the loop again from the start, and
//! give the true answer or the true error. So the card never has to explain
//! anything.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::fmt::Write;

use crate::around::{Around, Sum};
use crate::ast::BinOp;
use crate::diag::{Diag, Span};
use crate::even;
use crate::grids::{self, Grid, What};
use crate::ir::*;
use crate::spirv;
use crate::sums;
use crate::tiles::{self, Tiles};

/// An array that the turns use.
pub struct Shared {
    /// Its variable, in the function that has the loop.
    pub var: usize,
    pub item: Ty,
    pub reads: bool,
    pub writes: bool,
    /// How many elements of its own each turn writes, whatever happens. When the
    /// turns have all of them, what was in there does not matter.
    pub whole: usize,
    /// Its numbers of 8 bits are read by four, those of 16 bits by two, and those
    /// of 8 bits are written by four.
    fours: bool,
    twos: bool,
    words: bool,
}

impl Shared {
    pub fn used(&self) -> bool {
        self.reads || self.writes
    }
    /// The same array, before a loop does anything with it.
    fn unused(&self) -> Shared {
        Shared {
            var: self.var,
            item: self.item.clone(),
            reads: false,
            writes: false,
            whole: 0,
            fours: false,
            twos: false,
            words: false,
        }
    }
}

/// A loop for the card. The code finds its numbers in `u`: where the turns
/// start, how many there are, how wide a row of them is, the same for the loop
/// inside when it runs `across`, then the `scalars`, then the length of each
/// array. For tables, those are their rows, and the third number says how many
/// tables there are.
pub struct Kernel {
    pub code: String,
    /// The same for a card that reads and writes numbers of 16 bits in its memory,
    /// when an array has some.
    pub halves: Option<String>,
    /// And for one that multiplies matrices: at least 16 rows and columns, by groups
    /// of `LANES` turns, no more and no less.
    pub grid: Option<String>,
    pub scalars: Vec<Scalar>,
    pub arrays: Vec<Shared>,
    pub across: Option<Across>,
    /// Nothing in the code can fail if this is good, and the cores look at it
    /// before. The program then has no need to wait for the card.
    pub check: Option<Check>,
}

/// What has to be right at the first turn of a loop and at the last one: it is
/// then right for all of them.
pub struct Check {
    pub var: usize,
    /// The variables that a turn sets once.
    pub once: Vec<(usize, TExpr)>,
    /// These fit in 32 bits.
    pub all: Vec<TExpr>,
    /// Those are places of these arrays.
    pub places: Vec<(usize, TExpr)>,
    pub inner: Vec<Within>,
}

/// A loop inside, and how many turns it may have.
pub struct Within {
    pub from: TExpr,
    pub to: TExpr,
    pub inclusive: bool,
    pub most: i64,
    pub check: Check,
}

/// A number from outside: a variable, or a field of one.
#[derive(Clone, PartialEq)]
pub struct Scalar {
    pub var: usize,
    pub path: Vec<usize>,
    pub ty: Ty,
}

impl Scalar {
    fn name(&self) -> String {
        self.path.iter().fold(format!("v{}", self.var), |name, n| format!("{name}_{n}"))
    }
}

/// The loop inside a turn whose turns run at the same time too, by tiles of
/// `size` by `size`. With `rows`, the turns are tables of so many rows.
pub struct Across {
    pub rows: Option<Ends>,
    pub columns: Ends,
    pub size: usize,
}

pub struct Ends {
    pub from: TExpr,
    pub to: TExpr,
    pub inclusive: bool,
}

const NUMBERS: &str = "the graphics card has arrays of numbers only";

/// The smallest number of 32 bits, which WGSL has no literal for.
const LEAST: &str = "i32(-2147483648)";

impl Kernel {
    /// The arrays that the card receives: of the others, it only has the length.
    pub fn given(&self) -> impl Iterator<Item = &Shared> {
        self.arrays.iter().filter(|a| a.used())
    }
}

/// How many turns a group has. A card runs a group together.
pub const GROUP: usize = 64;
/// The same number, in rows and columns.
pub const SIDE: usize = 8;
/// The side of a tile: four by four sums, and what they add, fit in the
/// registers of any card.
const TILE: usize = 4;
/// How many turns of a card multiply matrices together, and how many of these a
/// group has: two by two, which are as many rows and columns as a group of tiles.
const LANES: usize = 32;
const GRIDS: usize = 2;

/// The errors of the loops that a card cannot run.
pub fn refused(m: &Module) -> Vec<Diag> {
    let mut out = Vec::new();
    for f in m.fns.iter().filter(|f| !f.generic) {
        walk(&f.body, &mut |n| {
            if let Node::Parallel(p) = n
                && p.card
            {
                out.extend(kernel(m, f, p).err().into_iter().flatten());
            }
        });
    }
    out
}

/// Where these loops are: the function and the variable that counts.
pub fn all(m: &Module) -> Vec<(usize, usize)> {
    let mut out = Vec::new();
    for (i, f) in m.fns.iter().enumerate().filter(|(_, f)| !f.generic) {
        walk(&f.body, &mut |n| {
            if let Node::Parallel(p) = n
                && p.card
            {
                out.push((i, p.var));
            }
        });
    }
    out
}

/// A loop as the program has it: its code, how many numbers `u` has, the side of
/// its tiles or 0, and which of its arrays it writes.
pub struct Ready<T> {
    pub code: T,
    pub words: usize,
    pub tile: usize,
    pub sure: bool,
    pub writes: Vec<bool>,
    pub at: Span,
}

/// In the order of `all`, then those of `small`.
fn ready<T>(m: &Module, code: impl Fn(&Kernel) -> T) -> Vec<Ready<T>> {
    let (mut out, mut small) = (Vec::new(), Vec::new());
    for f in m.fns.iter().filter(|f| !f.generic) {
        walk(&f.body, &mut |n| {
            let Node::Parallel(p) = n else { return };
            let Some(Ok(k)) = p.card.then(|| kernel(m, f, p)) else { return };
            let one = |k: &Kernel| Ready {
                code: code(k),
                words: 5 + k.scalars.len() + k.arrays.len(),
                tile: k.across.as_ref().map_or(0, |a| a.size),
                sure: k.check.is_some(),
                writes: k.given().map(|a| a.writes).collect(),
                at: p.span,
            };
            small.extend(without_tiles(m, f, p, &k).map(|k| one(&k)));
            out.push(one(&k));
        });
    }
    out.extend(small);
    out
}

/// For each loop, the number of the one that does the same without tiles, or 0.
pub fn small(m: &Module) -> Vec<usize> {
    let all = all(m);
    let mut next = all.len();
    let mut out = Vec::new();
    for f in m.fns.iter().filter(|f| !f.generic) {
        walk(&f.body, &mut |n| {
            let Node::Parallel(p) = n else { return };
            let Some(Ok(k)) = p.card.then(|| kernel(m, f, p)) else { return };
            let other = without_tiles(m, f, p, &k).is_some();
            out.push(if other { next } else { 0 });
            next += other as usize;
        });
    }
    out
}

/// The same loop with a turn of the card for each of its own, or for each row of
/// its tables. Few tiles would leave most of the card without work.
fn without_tiles(m: &Module, f: &Func, p: &Parallel, k: &Kernel) -> Option<Kernel> {
    let tiles = k.across.as_ref().is_some_and(|a| a.size > 1);
    let other = tiles.then(|| write(m, f, p, k.check.is_some(), Some(k)))?.ok()?;
    // It gets the same numbers and the same arrays.
    let same = other.scalars == k.scalars
        && other.check.is_some() == k.check.is_some()
        && other.arrays.len() == k.arrays.len()
        && other.arrays.iter().zip(&k.arrays).all(|(a, b)| (a.var, a.used(), a.writes) == (b.var, b.used(), b.writes));
    same.then_some(other)
}

/// The loops for JavaScript.
pub fn list(m: &Module) -> String {
    let all = ready(m, |k| k.code.replace('\\', "\\\\").replace('`', "\\`").replace("${", "\\${"));
    let all = all.iter().map(|k| {
        let (code, words, tile, sure) = (&k.code, k.words, k.tile, k.sure);
        format!("\n  {{ words: {words}, tile: {tile}, sure: {sure}, writes: {:?}, code: `\n{code}` }},", k.writes)
    });
    format!("[{}\n]", all.collect::<String>())
}

/// The loops as text, for the comparison with the compiler in Zeus.
#[cfg(test)]
pub fn text(m: &Module) -> String {
    use crate::itself::typed::{expr, numbers, ty};
    fn ends(e: &Ends) -> String {
        format!("from{} to{} {}\n", expr(&e.from), expr(&e.to), e.inclusive)
    }
    fn nest(c: &Check, deep: usize) -> String {
        let before = "  ".repeat(deep);
        let mut out = format!("{before}check {}\n", c.var);
        c.once.iter().for_each(|(v, e)| out += &format!("{before}once {v}{}\n", expr(e)));
        c.all.iter().for_each(|e| out += &format!("{before}all{}\n", expr(e)));
        c.places.iter().for_each(|(v, e)| out += &format!("{before}place {v}{}\n", expr(e)));
        for i in &c.inner {
            let (from, to) = (expr(&i.from), expr(&i.to));
            out += &format!("{before}most {} from{from} to{to} {}\n{}", i.most, i.inclusive, nest(&i.check, deep + 1));
        }
        out
    }
    let mut out = String::from("loops\n");
    for (i, f) in m.fns.iter().enumerate().filter(|(_, f)| !f.generic) {
        walk(&f.body, &mut |n| {
            let Node::Parallel(p) = n else { return };
            let Some(Ok(k)) = p.card.then(|| kernel(m, f, p)) else { return };
            out += &format!("== loop {i} {}\n", p.var);
            k.scalars.iter().for_each(|x| out += &format!("scalar {} [{}] {}\n", x.var, numbers(&x.path), ty(&x.ty)));
            for a in &k.arrays {
                out += &format!("array {} {} {} {} {}\n", a.var, ty(&a.item), a.reads, a.writes, a.whole);
            }
            if let Some(a) = &k.across {
                out += &format!("tiles of {}\n", a.size);
                out += &(a.rows.iter().chain([&a.columns]).map(ends).collect::<String>());
            }
            out += &k.check.as_ref().map_or(String::new(), |c| nest(c, 0));
            let other = |code: &Option<String>| code.clone().unwrap_or_default();
            out += &format!("{}== halves\n{}== grid\n{}", k.code, other(&k.halves), other(&k.grid));
        });
    }
    out += &format!("== small {}\n{}\n", numbers(&small(m)), list(m));
    for k in binaries(m) {
        for words in [k.code.code, k.code.plain, k.code.halves, k.code.grid] {
            out += &format!("words {}\n", words.iter().map(|w| w.to_string()).collect::<Vec<_>>().join(" "));
        }
    }
    out
}

/// The loops for Vulkan. The cores run one without code.
pub fn binaries(m: &Module) -> Vec<Ready<Binary>> {
    let other = |code: &Option<String>| code.as_ref().and_then(|code| spirv::words(code).ok()).unwrap_or_default();
    ready(m, |k| {
        let plain = WITHOUT_FOURS.iter().fold(k.code.clone(), |code, (from, to)| code.replace(from, to));
        let same = plain == k.code;
        Binary {
            code: spirv::words(&k.code).unwrap_or_default(),
            plain: if same { Vec::new() } else { spirv::words(&plain).unwrap_or_default() },
            halves: other(&k.halves),
            grid: other(&k.grid),
        }
    })
}

/// A loop for Vulkan.
pub struct Binary {
    pub code: Vec<u32>,
    /// The same without the instructions that some cards do not have, if it has any.
    pub plain: Vec<u32>,
    /// With numbers of 16 bits as they are, if it has some, and the one that
    /// multiplies matrices, if that is what it does.
    pub halves: Vec<u32>,
    pub grid: Vec<u32>,
}

pub fn kernel(m: &Module, f: &Func, p: &Parallel) -> Result<Kernel, Vec<Diag>> {
    match write(m, f, p, true, None) {
        Ok(k) if k.check.is_some() => Ok(k),
        _ => write(m, f, p, false, None),
    }
}

/// With `ahead`, what the turns have to check is for the cores, before the loop.
/// With `like`, it gets the same numbers and arrays as this one, and has no tiles.
fn write(m: &Module, f: &Func, p: &Parallel, ahead: bool, like: Option<&Kernel>) -> Result<Kernel, Vec<Diag>> {
    let mut s = Shader {
        m,
        errors: Vec::new(),
        scalars: like.map_or(Vec::new(), |k| k.scalars.clone()),
        arrays: like.map_or(Vec::new(), |k| k.arrays.iter().map(Shared::unused).collect()),
        structs: Vec::new(),
        fns: Vec::new(),
        sure: HashSet::new(),
        inside: HashSet::new(),
        seen: HashMap::new(),
        ahead,
    };
    let mut main = Body::new(f, HashMap::new());
    main.outside = Some(&p.turns.own);
    let turn = p.part.unwrap_or(p.var);
    main.total = p.part.is_some();
    let lines = turns_of(turn, &p.turns.body).unwrap_or_default();
    let mut check = None;
    if ahead && !main.total {
        let nest = s.nest(Steps::new(turn, lines), lines, DEEP);
        s.trust(&nest);
        check = nest.check();
    }
    // There is a turn, and the program stopped before if one of these is 0.
    let mut some: Vec<&TExpr> = p.wide.iter().collect();
    for guard in &p.guards {
        if let TStmt::If { cond: TExpr { kind: TKind::Bin(BinOp::Eq, e, zero), .. }, .. } = guard
            && matches!(zero.kind, TKind::Int(0))
        {
            some.push(e);
        }
    }
    let mut tiles = if main.total { None } else { tiles::find(turn, &p.turns.own, &some, lines) };
    // Three loops, when the last two are worth tiles: the card runs all the
    // tables of the first one together.
    let mut deep = None;
    if like.is_some()
        && let Some(t) = &mut tiles
    {
        t.shared = None;
    }
    if like.is_none()
        && matches!(p.from.kind, TKind::Int(0))
        && let Some(t) = &tiles
        && let Some(inside) = t.inside(&p.turns.own, &some)
    {
        deep = tiles.replace(inside);
    }
    let mut grid = None;
    let start = match &mut tiles {
        None => {
            let line = format!("{} = u.start + i32(turn);", main.var(turn));
            s.lines(&mut main, lines);
            s.filled(lines);
            line
        }
        Some(t) => {
            let shared = t.shared.take();
            main.tile = shared.as_ref().map(|s| Tile { on: s.on.clone(), at: (0, 0), loads: HashMap::new() });
            let mut start = Vec::new();
            if deep.is_some() {
                start.push(format!("{} = deep;", main.var(turn)));
            }
            let table = deep.as_ref().map(|_| turn);
            let turn = deep.as_ref().map_or(turn, |d| d.var);
            let first = deep.as_ref().map_or(&[][..], |d| d.before);
            for d in 0..if main.tile.is_some() { TILE } else { 1 } {
                if let Some(tile) = &mut main.tile {
                    tile.at = (d, d);
                }
                let (row, column) = (main.var(turn), main.var(t.var));
                start.push(format!("{row} = u.start + min(row + {d}, i32(u.turns) - 1);"));
                start.push(format!("{column} = u.start2 + min(column + {d}, i32(u.turns2) - 1);"));
            }
            match shared {
                None => [first, t.before, t.body].iter().for_each(|lines| s.lines(&mut main, lines)),
                Some(shared) => {
                    grid = grids::find(&shared, first.iter().chain(t.before))
                        .map(|g| (g, (table, turn, t.var), shared.then));
                    s.tile(&mut main, first);
                    s.tile(&mut main, t.before);
                    s.tile(&mut main, shared.first);
                    s.one_by_one(&mut main, (turn, t.var), &[first, t.before, shared.first], shared.then);
                }
            }
            s.filled(t.body);
            start.join("\n  ")
        }
    };
    if !s.errors.is_empty() {
        return Err(s.errors);
    }
    let mut given =
        String::from("struct U {\n  start: i32,\n  turns: u32,\n  wide: u32,\n  start2: i32,\n  turns2: u32,\n");
    for x in &s.scalars {
        let kind = if matches!(x.ty, Ty::Float32 | Ty::Float16) { "f32" } else { "i32" };
        let _ = writeln!(given, "  {}: {kind},", x.name());
    }
    for i in 0..s.arrays.len() {
        let _ = writeln!(given, "  len{i}: u32,");
    }
    given += "}\n@group(0) @binding(0) var<uniform> u: U;\n@group(0) @binding(1) var<storage, read_write> flag: atomic<u32>;\n";
    let mut code = given.clone();
    for (n, (i, a)) in s.arrays.iter().enumerate().filter(|(_, a)| a.used()).enumerate() {
        code += &access(i, a, n + 2, false);
    }
    let after = code.len();
    code += HELP;
    if s.arrays.iter().any(|a| a.fours) {
        code += FOURS;
    }
    for (_, text) in &s.structs {
        code += text;
    }
    for (_, text) in &s.fns {
        code += text;
    }
    let size = if main.tile.is_some() { TILE } else { 1 };
    let (group, head) = match tiles {
        None => (GROUP.to_string(), "let turn = id.y * u.wide + id.x;\n  if (turn >= u.turns) { return; }".to_string()),
        Some(_) => (
            format!("{SIDE}, {SIDE}"),
            format!(
                "{} * {size};\n  let column = i32(id.x) * {size};\n  \
                 if (row >= i32(u.turns) || column >= i32(u.turns2)) {{ return; }}",
                if deep.is_some() {
                    let tiles = SIDE * size;
                    format!(
                        "let high = (u.turns + {}u) / {tiles}u * {SIDE}u;\n  let deep = i32(id.y / high);\n  \
                         let row = i32(id.y % high)",
                        tiles - 1
                    )
                } else {
                    "let row = i32(id.y)".into()
                }
            ),
        ),
    };
    let _ = write!(
        code,
        "@compute @workgroup_size({group})\nfn main(@builtin(global_invocation_id) id: vec3u) {{\n  {head}\n{}  {start}\n",
        main.vars(&s)
    );
    let _ = write!(code, "  loop {{\n{}    break;\n  }}\n", main.text);
    code = read_once(code);
    check = check.filter(|_| !can_fail(&code) && even::is_even(m, lines));
    if check.is_none() {
        code += "  if (bad) { atomicStore(&flag, 1u); }\n";
    }
    code += "}\n";
    // The same lines, on arrays that have their numbers of 16 bits as they are.
    let mut other = given;
    for (n, (i, a)) in s.arrays.iter().enumerate().filter(|(_, a)| a.used()).enumerate() {
        other += &access(i, a, n + 2, true);
    }
    let main = code[after..].find("@compute").map_or(code.len(), |at| after + at);
    let halves = s.arrays.iter().any(|a| a.used() && a.item == Ty::Float16).then(|| other.clone() + &code[after..]);
    let grid = grid.filter(|_| check.is_some() && size == TILE).and_then(|(grid, vars, then)| {
        s.grid(f, p, &grid, vars, then).map(|lines| other + &code[after..main] + &lines)
    });
    let one = |t: Tiles| Ends { from: t.from.clone(), to: t.to.clone(), inclusive: t.inclusive };
    let across = tiles.map(|t| Across { rows: deep.map(one), columns: one(t), size });
    Ok(Kernel { code, halves, grid, scalars: s.scalars, arrays: s.arrays, across, check })
}

/// The numbers of the loop, at the start of `main`: a card reads them each time
/// they are used.
fn read_once(code: String) -> String {
    let (before, main) = code.split_at(code.find("\nfn main(").unwrap_or(code.len()));
    let (head, body) = main.split_at(main.find("{\n").map_or(main.len(), |i| i + 2));
    let mut names = BTreeSet::new();
    let mut out = String::new();
    let mut last = ' ';
    let mut left = body;
    while let Some(c) = left.chars().next() {
        if let Some(name) = left.strip_prefix("u.").filter(|_| !last.is_alphanumeric() && last != '_') {
            let name = &name[..name.find(|c: char| !c.is_alphanumeric() && c != '_').unwrap_or(name.len())];
            names.insert(name);
            let _ = write!(out, "u_{name}");
            left = &left[2 + name.len()..];
            last = '_';
        } else {
            out.push(c);
            last = c;
            left = &left[c.len_utf8()..];
        }
    }
    let first: String = names.iter().map(|name| format!("  let u_{name} = u.{name};\n")).collect();
    format!("{before}{head}{first}{out}")
}

/// Does the code come to `fail` in some way?
fn can_fail(code: &str) -> bool {
    let all: HashMap<&str, &str> = code.split("fn ").skip(1).filter_map(|f| f.split_once('(')).collect();
    let (mut left, mut seen) = (vec!["main"], HashSet::new());
    while let Some(name) = left.pop() {
        if name == "fail" {
            return true;
        }
        let Some(body) = all.get(name).filter(|_| seen.insert(name)) else { continue };
        let calls = body.match_indices('(').map(|(at, _)| &body[..at]);
        left.extend(calls.map(|before| {
            let from = before.rfind(|c: char| !c.is_alphanumeric() && c != '_').map_or(0, |i| i + 1);
            &before[from..]
        }));
    }
    false
}

/// Can this line end the turn?
fn leaves(line: &TStmt) -> bool {
    match line {
        TStmt::Next => true,
        TStmt::If { then, els, .. } => then.iter().chain(els).any(leaves),
        TStmt::Arena(body) => body.iter().any(leaves),
        // A `next` in there is for the loop inside.
        _ => false,
    }
}

/// What a turn does.
fn turns_of(turn: usize, lines: &[TStmt]) -> Option<&[TStmt]> {
    lines.iter().find_map(|s| match s {
        TStmt::ForRange { var, body, .. } if *var == turn => Some(&body[..]),
        TStmt::ForRange { body, .. } => turns_of(turn, body),
        _ => None,
    })
}

/// The arithmetic of whole numbers, where what does not fit is `bad`. A `while`
/// that turns more than 20 million times goes to the cores: a system resets a card
/// that does not answer, and the screen with it.
const HELP: &str = "var<private> bad: bool;
var<private> times: i32;
fn fail() { bad = true; }
fn endless() -> bool { times++; if (times > 20000000) { fail(); } return bad; }
fn add(a: i32, b: i32) -> i32 { let r = a + b; if (((a ^ r) & (b ^ r)) < 0) { fail(); } return r; }
fn sub(a: i32, b: i32) -> i32 { let r = a - b; if (((a ^ b) & (a ^ r)) < 0) { fail(); } return r; }
fn mul(a: i32, b: i32) -> i32 { if (abs(f32(a) * f32(b)) > 2147482600.0) { fail(); } return a * b; }
fn div(a: i32, b: i32) -> i32 { if (b == 0 || (b == -1 && a == i32(-2147483648))) { fail(); return 0; } return a / b; }
fn rem(a: i32, b: i32) -> i32 { if (b == 0 || (b == -1 && a == i32(-2147483648))) { fail(); return 0; } return a % b; }
fn shl(a: i32, b: i32) -> i32 { let n = u32(b & 63); if (n > 31) { if (a != 0) { fail(); } return 0; } let r = a << n; if ((r >> n) != a) { fail(); } return r; }
fn shr(a: i32, b: i32) -> i32 { return a >> min(u32(b & 63), 31u); }
fn size(a: i32) -> i32 { if (a == i32(-2147483648)) { fail(); } return abs(a); }
fn within(a: i32, low: i32, high: i32) -> i32 { if (a < low || a > high) { fail(); } return a; }
fn whole(x: f32) -> i32 { if (!(abs(x) < 2147483500.0)) { fail(); return 0; } return i32(x); }
fn near(x: f32) -> i32 { return i32(x + select(-0.49999997, 0.49999997, x >= 0.0)); }
fn nearest(x: f32) -> i32 { return whole(x + select(-0.49999997, 0.49999997, x >= 0.0)); }
fn power(x: f32, y: f32) -> f32 { if (x < 0.0) { fail(); return 0.0; } return pow(x, y); }
";

/// Four products of two numbers of 8 bits, and their sum.
const FOURS: &str = "fn dot4(a: u32, b: u32) -> i32 { return dot4I8Packed(a, b); }
fn udot4(a: u32, b: u32) -> i32 { return i32(dot4U8Packed(a, b)); }
";
/// The same for the cards that do not have them.
pub const WITHOUT_FOURS: [(&str, &str); 2] = [
    (
        "dot4I8Packed(a, b)",
        "extractBits(bitcast<i32>(a), 0u, 8u) * extractBits(bitcast<i32>(b), 0u, 8u) + \
         extractBits(bitcast<i32>(a), 8u, 8u) * extractBits(bitcast<i32>(b), 8u, 8u) + \
         extractBits(bitcast<i32>(a), 16u, 8u) * extractBits(bitcast<i32>(b), 16u, 8u) + \
         extractBits(bitcast<i32>(a), 24u, 8u) * extractBits(bitcast<i32>(b), 24u, 8u)",
    ),
    (
        "dot4U8Packed(a, b)",
        "(a & 255u) * (b & 255u) + ((a >> 8u) & 255u) * ((b >> 8u) & 255u) + \
         ((a >> 16u) & 255u) * ((b >> 16u) & 255u) + (a >> 24u) * (b >> 24u)",
    ),
];

/// The declaration of an array, and how to read and write an element. The card
/// has words of 32 bits: the small numbers share them.
/// With `halves`, those of 16 bits are in the memory as they are.
fn access(i: usize, a: &Shared, binding: usize, halves: bool) -> String {
    let small = |bits: u32| (32 / bits, bits, if bits == 8 { "0xffu" } else { "0xffffu" });
    let (kind, value, per) = match a.item {
        Ty::Float32 => ("f32", "f32", None),
        Ty::Int32 => ("i32", "i32", None),
        Ty::Int => ("vec2u", "i32", None),
        Ty::Int16 => ("u32", "i32", Some(small(16))),
        Ty::Float16 if halves => ("f16", "f32", None),
        Ty::Float16 => ("u32", "f32", Some(small(16))),
        Ty::Bool => ("u32", "bool", Some(small(8))),
        _ => ("u32", "i32", Some(small(8))),
    };
    let shared = per.is_some() && a.writes;
    let kind = if shared { "atomic<u32>".into() } else { kind.to_string() };
    let how = if a.writes { "read_write" } else { "read" };
    let mut out = format!("@group(0) @binding({binding}) var<storage, {how}> a{i}: array<{kind}>;\n");
    let past = |back: &str| format!("if (u32(i) >= u.len{i}) {{ fail(); return{back}; }}");
    if a.reads {
        let zero = match value {
            "bool" => " false",
            "f32" => " 0.0",
            _ => " 0",
        };
        let get = match per {
            Some((count, bits, _)) => {
                let word = format!("a{i}[u32(i) / {count}u]");
                let word = if shared { format!("atomicLoad(&{word})") } else { word };
                let at = format!("(u32(i) % {count}u) * {bits}u");
                match a.item {
                    Ty::Bool => format!("return extractBits({word}, {at}, 8u) != 0u;"),
                    Ty::Byte => format!("return i32(extractBits({word}, {at}, 8u));"),
                    Ty::Float16 => format!("return unpack2x16float(extractBits({word}, {at}, 16u)).x;"),
                    _ => format!("return extractBits(bitcast<i32>({word}), {at}, {bits}u);"),
                }
            }
            None if a.item == Ty::Int => format!(
                "let w = a{i}[i]; let n = bitcast<i32>(w.x); if (bitcast<i32>(w.y) != (n >> 31u)) {{ fail(); }} return n;"
            ),
            None if a.item == Ty::Float16 => format!("return f32(a{i}[i]);"),
            None => format!("return a{i}[i];"),
        };
        let _ = writeln!(out, "fn at{i}(i: i32) -> {value} {{ {get} }}");
        if a.fours {
            let word = format!("a{i}[u32(i) / 4u]");
            let word = if shared { format!("atomicLoad(&{word})") } else { word };
            let _ = writeln!(out, "fn four{i}(i: i32) -> u32 {{ return {word}; }}");
        }
        if a.twos {
            // The element that comes `k` after an even one.
            let word = format!("a{i}[u32(i) / 2u + k / 2u]");
            let word = if shared { format!("atomicLoad(&{word})") } else { word };
            let get = match a.item {
                Ty::Float16 if halves => format!("return f32(a{i}[u32(i) + k]);"),
                Ty::Float16 => format!("let w = unpack2x16float({word}); return select(w.x, w.y, k % 2u == 1u);"),
                _ => format!("return extractBits(bitcast<i32>({word}), k % 2u * 16u, 16u);"),
            };
            let _ = writeln!(out, "fn two{i}(i: i32, k: u32) -> {value} {{ {get} }}");
        }
        let _ = writeln!(out, "fn get{i}(i: i32) -> {value} {{ {} return at{i}(i); }}", past(zero));
    }
    if a.writes {
        let set = match per {
            Some((count, bits, mask)) => {
                let bitsof = match a.item {
                    Ty::Bool => "select(0u, 1u, x)".to_string(),
                    Ty::Float16 => "(pack2x16float(vec2f(x, 0.0)) & 0xffffu)".into(),
                    _ => format!("(bitcast<u32>(x) & {mask})"),
                };
                format!(
                    "let s = (u32(i) % {count}u) * {bits}u; let w = u32(i) / {count}u; \
                     atomicAnd(&a{i}[w], ~({mask} << s)); atomicOr(&a{i}[w], {bitsof} << s);"
                )
            }
            None if a.item == Ty::Int => format!("a{i}[i] = vec2u(bitcast<u32>(x), bitcast<u32>(x >> 31u));"),
            None if a.item == Ty::Float16 => format!("a{i}[i] = f16(x);"),
            None => format!("a{i}[i] = x;"),
        };
        let _ = writeln!(out, "fn put{i}(i: i32, x: {value}) {{ {set} }}");
        let _ = writeln!(out, "fn set{i}(i: i32, x: {value}) {{ {} put{i}(i, x); }}", past(""));
        if a.words {
            let part = |x: &str, at: u32| format!("(bitcast<u32>({x}) & 0xffu) << {at}u");
            let all = [part("x", 0), part("y", 8), part("z", 16), part("w", 24)].map(|x| format!("({x})")).join(" | ");
            let _ = writeln!(
                out,
                "fn word{i}(i: i32, x: i32, y: i32, z: i32, w: i32) {{ atomicStore(&a{i}[u32(i) / 4u], {all}); }}"
            );
        }
    }
    out
}

/// A function as it is written: which it is, and the arrays that it is given.
type Made = (usize, Vec<Option<usize>>);

struct Shader<'a> {
    m: &'a Module,
    errors: Vec<Diag>,
    scalars: Vec<Scalar>,
    arrays: Vec<Shared>,
    structs: Vec<(usize, String)>,
    fns: Vec<(Made, String)>,
    /// The additions and products that were checked before their loop.
    sure: HashSet<*const TExpr>,
    /// The places in arrays that were too.
    inside: HashSet<*const TExpr>,
    /// The loops that the cores looked at before the first turn, by what a turn
    /// does, and how many turns they may have.
    seen: HashMap<*const TStmt, i64>,
    ahead: bool,
}

struct Tile {
    on: HashMap<usize, tiles::On>,
    /// The row and the column that are being written.
    at: (usize, usize),
    /// The elements that this line has read, by the code that reads them.
    loads: HashMap<String, String>,
}

/// The code of the loop, or of a function that it calls.
struct Body<'a> {
    f: &'a Func,
    text: String,
    depth: usize,
    count: usize,
    /// The arrays among its variables, by their number on the card.
    arrays: HashMap<usize, usize>,
    /// The variables of the loop: the others come from outside.
    outside: Option<&'a std::ops::Range<usize>>,
    used: BTreeMap<String, usize>,
    /// The lanes of a tile, when the lines are written for all of them.
    tile: Option<Tile>,
    /// How many loops are around, inside the turn.
    loops: usize,
    /// It is a part of a total, and these are the totals of a smallest or a
    /// largest number.
    total: bool,
    firsts: Vec<usize>,
    /// The turn that is being written among several at once, and the elements of 16
    /// bits that all of them read from an even place on.
    run: Option<(u32, HashSet<*const TExpr>)>,
    /// What stands for some variables, in the checks before a loop.
    once: HashMap<String, String>,
    /// These checks are being written.
    checks: bool,
    around: Around,
    /// The variables that the function sets once, and to what.
    ones: HashMap<usize, &'a TExpr>,
    /// The lines of this block that come before this one.
    here: &'a [TStmt],
}

/// How a loop is written: its variable, what counts, the first number, the last
/// one, and how the two are compared.
struct Turns<'a, 'b> {
    var: usize,
    v: &'b str,
    i: &'b str,
    first: &'b str,
    last: &'b str,
    test: &'b str,
    /// The two numbers, when the program has them.
    known: Option<(i64, i64)>,
    body: &'a [TStmt],
    /// What comes before the loop.
    here: &'a [TStmt],
}

/// When a card can write a tile of a product of matrices at once, the value of each
/// number, and the lines that write them.
type Whole<'a> = (String, &'a TExpr, Vec<String>);

/// The names of what a product of matrices goes through: the first row and the
/// first column of a group, the turn of the loop that adds, the first one and how
/// many there are.
struct Spots<'b> {
    row: &'b str,
    column: &'b str,
    counter: &'b str,
    first: &'b str,
    count: &'b str,
}

/// What the turns of a loop do not have to check, once it is good at both ends.
struct Nest<'a> {
    steps: Steps<'a>,
    /// Whole numbers that go by equal steps.
    all: Vec<&'a TExpr>,
    /// Elements: the array, the index, and what stands for the place.
    places: Vec<(&'a TExpr, &'a TExpr, *const TExpr)>,
    inner: Vec<Inside<'a>>,
}

/// A loop inside: from where to where, is the end one of its turns, how many it
/// may have, and what each one does.
struct Inside<'a> {
    from: &'a TExpr,
    to: &'a TExpr,
    inclusive: bool,
    most: i64,
    body: &'a [TStmt],
    nest: Nest<'a>,
}

impl Nest<'_> {
    fn is_empty(&self) -> bool {
        self.all.is_empty() && self.places.is_empty() && self.inner.is_empty()
    }

    fn check(&self) -> Option<Check> {
        let inner = self.inner.iter().map(|i| {
            let (from, to) = (i.from.clone(), i.to.clone());
            Some(Within { from, to, inclusive: i.inclusive, most: i.most, check: i.nest.check()? })
        });
        let places = self.places.iter().map(|(arr, idx, _)| match arr.kind {
            TKind::Var(v) => Some((v, (*idx).clone())),
            _ => None,
        });
        Some(Check {
            var: self.steps.var,
            once: self.steps.once.iter().map(|(v, e)| (*v, (*e).clone())).collect(),
            all: self.all.iter().map(|e| (*e).clone()).collect(),
            places: places.collect::<Option<_>>()?,
            inner: inner.collect::<Option<_>>()?,
        })
    }
}

/// How many loops, one in the other, the cores look at before the first turn.
const DEEP: usize = 4;

/// See `Shader::fours`.
type Fours<'a> = (usize, &'static str, &'static str, [(usize, &'a TExpr); 2]);

impl<'a> Body<'a> {
    fn new(f: &'a Func, arrays: HashMap<usize, usize>) -> Body<'a> {
        Body {
            f,
            text: String::new(),
            depth: 2,
            count: 0,
            arrays,
            outside: None,
            used: BTreeMap::new(),
            tile: None,
            loops: 0,
            total: false,
            firsts: Vec::new(),
            run: None,
            once: HashMap::new(),
            checks: false,
            around: Around::default(),
            ones: ones(f),
            here: &[],
        }
    }
    fn line(&mut self, s: &str) {
        let _ = writeln!(self.text, "{}{s}", "  ".repeat(self.depth));
    }
    /// Keeps a value, for what comes after.
    fn keep(&mut self, value: &str) -> String {
        self.count += 1;
        let name = format!("t{}", self.count);
        self.line(&format!("let {name} = {value};"));
        name
    }
    /// A tile reads once what several of its lanes need.
    fn load(&mut self, read: String) -> String {
        let Some(tile) = &self.tile else { return read };
        if let Some(known) = tile.loads.get(&read) {
            return known.clone();
        }
        let name = self.keep(&read);
        self.tile.iter_mut().for_each(|t| drop(t.loads.insert(read.clone(), name.clone())));
        name
    }
    /// The name of a variable. In a tile, one that depends on the row or on the
    /// column has a name for each.
    fn var(&mut self, v: usize) -> String {
        let mut name = format!("v{v}");
        if let Some(t) = &self.tile {
            let on = t.on.get(&v).copied().unwrap_or_default();
            if on.0 {
                let _ = write!(name, "_r{}", t.at.0);
            }
            if on.1 {
                let _ = write!(name, "_c{}", t.at.1);
            }
        }
        if let Some(x) = self.once.get(&name) {
            return x.clone();
        }
        self.used.insert(name.clone(), v);
        name
    }
    /// The lanes that give a value of their own to a variable, or to a number.
    fn lanes_of(&self, v: usize) -> Vec<(usize, usize)> {
        let on = self.tile.as_ref().map(|t| t.on.get(&v).copied().unwrap_or_default());
        lanes(on.unwrap_or_default())
    }
    fn lanes(&self, e: &TExpr) -> Vec<(usize, usize)> {
        lanes(self.tile.as_ref().map(|t| tiles::depends(e, &t.on)).unwrap_or_default())
    }
    fn stand(&mut self, at: (usize, usize)) {
        if let Some(t) = &mut self.tile {
            t.at = at;
        }
    }
    /// Its variables: each has the same place wherever it is set.
    fn vars(&self, s: &Shader) -> String {
        self.used.iter().map(|(name, v)| format!("  var {name}: {};\n", s.name(&self.f.vars[*v].ty))).collect()
    }
}

impl<'a> Shader<'a> {
    fn no(&mut self, at: Span, msg: impl Into<String>, help: impl Into<String>) -> String {
        // One mistake is often in several expressions, one inside the other.
        if self.errors.len() < 10 && !self.errors.iter().any(|d| d.span.start <= at.end && at.start <= d.span.end) {
            self.errors.push(Diag::new("E0217", at, msg).help(help));
        }
        "0".into()
    }

    /// The type of a value there.
    fn name(&self, t: &Ty) -> String {
        match t {
            Ty::Float32 | Ty::Float16 => "f32".into(),
            Ty::Bool => "bool".into(),
            Ty::Struct(i) => format!("S{i}"),
            _ => "i32".into(),
        }
    }

    /// Says no to what a card does not have, and writes the structs that it needs.
    fn has(&mut self, t: &Ty, at: Span) -> bool {
        let help = match t {
            Ty::Float32 | Ty::Float16 | Ty::Bool | Ty::Int | Ty::Byte | Ty::Int8 | Ty::Int16 | Ty::Int32 => {
                return true;
            }
            Ty::Void | Ty::Error => return true,
            Ty::Float => "it computes on 32 bits: make each number a `Float32` first, as in `i.to_f32 * 0.5`",
            Ty::Struct(i) => {
                if self.structs.iter().any(|(n, _)| n == i) {
                    return true;
                }
                let fields = self.m.structs[*i].fields.clone();
                if fields.iter().all(|(_, t)| !matches!(t, Ty::Array(_)) && self.has(t, at)) {
                    let list: String =
                        fields.iter().enumerate().map(|(n, (_, t))| format!(" f{n}: {},", self.name(t))).collect();
                    self.structs.push((*i, format!("struct S{i} {{{list} }}\n")));
                    return true;
                }
                "a struct there has numbers and `Bool` only"
            }
            Ty::Float32x8 | Ty::Floatx4 => "write the loop with single numbers: the card runs many turns at once",
            Ty::Array(_) => "a turn uses arrays from outside, and makes none",
            _ => "a turn works on numbers: do the rest after the loop",
        };
        let what = self.m.ty_name(t);
        self.no(at, format!("the graphics card has no `{what}`"), help);
        false
    }

    /// The number of an array on the card.
    fn array(&mut self, b: &Body, e: &TExpr) -> Option<usize> {
        let TKind::Var(v) = e.kind else {
            self.no(
                e.span,
                "a loop on the graphics card uses its arrays by their names",
                "give the array a name before the loop",
            );
            return None;
        };
        let Ty::Array(item) = &e.ty else { return None };
        Some(match b.arrays.get(&v) {
            Some(i) => *i,
            None if b.outside.is_some_and(|own| !own.contains(&v)) => {
                match self.arrays.iter().position(|a| a.var == v) {
                    Some(i) => i,
                    None => {
                        if let Ty::Struct(_) = **item {
                            self.no(e.span, NUMBERS, "use one array for each field");
                            return None;
                        }
                        if !self.has(item, e.span) {
                            return None;
                        }
                        self.arrays.push(Shared {
                            var: v,
                            item: (**item).clone(),
                            reads: false,
                            writes: false,
                            whole: 0,
                            fours: false,
                            twos: false,
                            words: false,
                        });
                        self.arrays.len() - 1
                    }
                }
            }
            None => {
                self.has(&e.ty, e.span);
                return None;
            }
        })
    }

    /// The index of an element. A negative literal counts from the end.
    fn index(&mut self, b: &mut Body<'a>, arr: &'a TExpr, idx: &'a TExpr) -> String {
        match (&idx.kind, self.array(b, arr)) {
            (TKind::Int(n @ ..0), Some(a)) => format!("(i32(u.len{a}) - {})", n.unsigned_abs()),
            _ => self.expr(b, idx),
        }
    }

    /// `xs[i]`
    fn element(&mut self, b: &mut Body, arr: &TExpr, i: &str, sure: bool) -> String {
        let Some(a) = self.array(b, arr) else { return "0".into() };
        self.arrays[a].reads = true;
        let read = if sure { format!("at{a}({i})") } else { format!("get{a}({i})") };
        b.load(read)
    }

    /// The elements that each turn of a loop uses, at an index that goes by
    /// equal steps: the array, the index and what stands for the place.
    fn each_turn(&self, steps: &Steps, body: &'a [TStmt]) -> Vec<(&'a TExpr, &'a TExpr, *const TExpr)> {
        let mut out = Vec::new();
        always(body, &mut |arr, idx, place| {
            let last = matches!(idx.kind, TKind::Int(n) if n < 0);
            if matches!(&arr.kind, TKind::Var(v) if !steps.set.contains_key(v))
                && !last
                && steps.moves(idx).is_some()
                && !self.inside.contains(&place)
            {
                out.push((arr, idx, place));
            }
        });
        out
    }

    /// The whole numbers of a loop that go by equal steps, such as `i * n + k`,
    /// or that do not change. Each is the largest one of its kind.
    fn even(&self, steps: &Steps, body: &'a [TStmt]) -> Vec<&'a TExpr> {
        let mut out: Vec<&'a TExpr> = Vec::new();
        let mut inside: HashSet<*const TExpr> = HashSet::new();
        // What is around comes before what is inside.
        walk(body, &mut |n| {
            let Node::Expr(e) = n else { return };
            let (TKind::Bin(_, l, r), Some(_)) = (&e.kind, steps.moves(e)) else { return };
            for x in [l, r] {
                inside.insert(&raw const **x);
            }
            let known = |e: *const TExpr| self.sure.contains(&e);
            if !inside.contains(&(e as *const TExpr)) && !known(e) {
                out.push(e);
            }
        });
        out
    }
    /// What a loop can check before its first turn, with the loops that each of
    /// its turns has: those between two numbers that it does not change.
    fn nest(&self, steps: Steps<'a>, body: &'a [TStmt], deep: usize) -> Nest<'a> {
        let mut nest =
            Nest { all: self.even(&steps, body), places: self.each_turn(&steps, body), inner: Vec::new(), steps };
        for (here, s) in always_loops(body).into_iter().filter(|_| deep > 0) {
            let TStmt::ForRange { var, from, to, inclusive, body } = s else { continue };
            if ![from, to].iter().all(|e| nest.steps.moves(e) == Some(false)) {
                continue;
            }
            let mut inner = self.nest(nest.steps.with(*var, body), body, deep - 1);
            inner.all.retain(|e| nest.steps.moves(e).is_none());
            if self.ahead || !inner.is_empty() {
                let most = most_turns(here, body).unwrap_or(i32::MAX as i64);
                nest.inner.push(Inside { from, to, inclusive: *inclusive, most, body, nest: inner });
            }
        }
        nest
    }

    /// They fit in 32 bits all along if they do at both ends of the loop. Gives
    /// those that the loop does not have to check.
    fn check_ends(&mut self, b: &mut Body<'a>, nest: &Nest<'a>, turns: (&str, &str, bool)) -> Vec<*const TExpr> {
        let (first, last, inclusive) = turns;
        b.line(&format!("if ({first} {} {last}) {{", if inclusive { "<=" } else { "<" }));
        b.depth += 1;
        self.check(b, nest, turns);
        b.depth -= 1;
        b.line("}");
        self.trust(nest)
    }

    /// What the code has no need to check from here on.
    fn trust(&mut self, nest: &Nest<'a>) -> Vec<*const TExpr> {
        let mut new: Vec<*const TExpr> = Vec::new();
        for e in &nest.all {
            walk_expr(e, &mut |n| {
                if let Node::Expr(e) = n
                    && self.sure.insert(e)
                {
                    new.push(e);
                }
            });
        }
        for (_, _, place) in &nest.places {
            self.inside.insert(*place);
            new.push(*place);
        }
        for i in &nest.inner {
            if self.ahead {
                self.seen.insert(i.body.as_ptr(), i.most);
            }
            new.extend(self.trust(&i.nest));
        }
        new
    }

    /// What a turn computes once, for what comes before the first one.
    fn stand_once(&mut self, b: &mut Body<'a>, once: &[(usize, &'a TExpr)]) {
        for (v, value) in once {
            for lane in b.lanes_of(*v) {
                b.stand(lane);
                let name = b.var(*v);
                let x = self.expr(b, value);
                let x = b.keep(&x);
                b.once.insert(name, x);
            }
        }
    }

    /// The checks at both ends of a loop that has a turn, and at both ends of
    /// those inside each time.
    fn check(&mut self, b: &mut Body<'a>, nest: &Nest<'a>, (first, last, inclusive): (&str, &str, bool)) {
        let last = if inclusive { last.to_string() } else { format!("{last} - 1") };
        let before = (b.once.clone(), std::mem::replace(&mut b.checks, true));
        for end in [first.to_string(), last] {
            b.once.clone_from(&before.0);
            let v = b.var(nest.steps.var);
            b.line(&format!("{v} = {end};"));
            self.stand_once(b, &nest.steps.once);
            let mut seen = HashSet::new();
            for e in &nest.all {
                for lane in b.lanes(e) {
                    b.stand(lane);
                    let x = self.expr(b, e);
                    if seen.insert(x.clone()) {
                        b.line(&format!("_ = {x};"));
                    }
                }
            }
            for (arr, idx, _) in &nest.places {
                let Some(a) = self.array(b, arr) else { continue };
                for lane in b.lanes(idx) {
                    b.stand(lane);
                    let x = format!("u32({}) >= u.len{a}", self.expr(b, idx));
                    if seen.insert(x.clone()) {
                        b.line(&format!("if ({x}) {{ fail(); }}"));
                    }
                }
            }
            for Inside { from, to, inclusive, nest: inner, .. } in &nest.inner {
                let [first, last] = [from, to].map(|e| {
                    let x = self.expr(b, e);
                    b.keep(&x)
                });
                b.line(&format!("if ({first} {} {last}) {{", if *inclusive { "<=" } else { "<" }));
                b.depth += 1;
                self.check(b, inner, (&first, &last, *inclusive));
                b.depth -= 1;
                b.line("}");
            }
        }
        (b.once, b.checks) = before;
    }

    /// Writes the loop `s`, after what its turns would compute again each time.
    fn around(&mut self, b: &mut Body<'a>, s: &'a TStmt, write: impl FnOnce(&mut Self, &mut Body<'a>)) {
        let mut sets = HashSet::new();
        walk(std::slice::from_ref(s), &mut |n| {
            if let Node::Sets(v, _) = n {
                sets.insert(v);
            }
        });
        let before = std::mem::take(&mut b.text);
        b.around.enter(sets);
        write(self, b);
        let inside = std::mem::replace(&mut b.text, before);
        for (name, value) in b.around.leave() {
            b.line(&format!("let {name} = {value};"));
        }
        b.text += &inside;
    }

    /// A whole number that needs no check, as a sum of products of variables.
    fn sum(&mut self, b: &mut Body<'a>, e: &'a TExpr) -> Option<Sum> {
        if e.ty != Ty::Int {
            return None;
        }
        if let Some((var, path)) = from_outside(b, e) {
            return Some(b.around.name(None, self.given(var, path, &e.ty)));
        }
        match &e.kind {
            TKind::Int(n) => i32::try_from(*n).ok().map(Sum::number),
            TKind::Var(v) => {
                let name = b.var(*v);
                Some(b.around.name(Some(*v), name))
            }
            TKind::Bin(op @ (BinOp::Add | BinOp::Sub | BinOp::Mul), l, r) => {
                let (l, r) = (self.sum(b, l)?, self.sum(b, r)?);
                match op {
                    BinOp::Mul => l.times(&r),
                    _ => Some(l.plus(r, if *op == BinOp::Add { 1 } else { -1 })),
                }
            }
            _ => None,
        }
    }

    /// The turns of a loop, one after the other.
    fn count(&mut self, b: &mut Body<'a>, t: &Turns<'a, '_>) {
        let Turns { v, i, first, last, .. } = *t;
        if self.by_words(b, t) {
            return;
        }
        let steps: &[u32] = match cost(t.body).filter(|_| t.test == "<" && t.known.is_none() && reads(t.body)) {
            // The memory of a card gives 64 or 128 bytes at a time. When thousands
            // of turns each take four numbers of theirs, it can have to give the
            // same ones again: the others needed the room in between.
            Some(0..=28) if b.tile.is_none() => &[16, 4],
            // A card reads four elements that follow as fast as one, and the
            // drivers put such reads together.
            Some(0..=80) => &[4],
            _ => &[],
        };
        if !steps.is_empty() {
            // Several turns at once, then those that are left.
            b.count += 1;
            let n = format!("n{}", b.count);
            b.line(&format!("let {n} = select(0u, u32({last}) - u32({first}), {first} < {last});"));
            let twos = self.twos(b, t);
            let even = (!twos.is_empty()).then(|| self.even_places(b, t, &twos));
            let outer = b.run.take();
            let mut start = "0u".to_string();
            for many in steps.iter().copied().chain([1]) {
                let end = if many > 1 { format!("({n} & {}u)", !(many - 1)) } else { n.clone() };
                let ways = match &even {
                    Some(even) if many > 1 => vec![(format!("if ({even}) {{"), true), ("} else {".into(), false)],
                    _ => vec![(String::new(), false)],
                };
                let apart = ways.len() > 1;
                for (head, by_two) in ways {
                    if apart {
                        b.line(&head);
                    }
                    b.line(&format!("for (var {i} = {start}; {i} < {end}; {i} = {i} + {many}u) {{"));
                    b.depth += 1;
                    for turn in 0..many {
                        b.line(&format!("{v} = {first} + i32({i} + {turn}u);"));
                        b.run = by_two.then(|| (turn, twos.clone()));
                        self.turn(b, t.body);
                    }
                    b.run = None;
                    b.depth -= 1;
                    b.line("}");
                }
                if apart {
                    b.line("}");
                }
                start = end;
            }
            b.run = outer;
            return;
        }
        b.line(&format!("for (var {i} = {first}; {i} {} {last}; {i}++) {{", t.test));
        b.depth += 1;
        b.line(&format!("{} = {i};", t.v));
        if t.test == "<=" && !self.seen.contains_key(&t.body.as_ptr()) {
            // The one after the last may not exist.
            b.line(&format!("if ({i} == 2147483647) {{ fail(); break; }}"));
        }
        self.turn(b, t.body);
        b.depth -= 1;
        b.line("}");
    }

    /// The elements of 16 bits that a loop reads from one to the next. A word of the
    /// card has two of them.
    fn twos(&mut self, b: &mut Body<'a>, t: &Turns<'a, '_>) -> HashSet<*const TExpr> {
        let steps = Steps::new(t.var, t.body);
        let mut all = Vec::new();
        walk(t.body, &mut |n| {
            if let Node::Expr(e) = n
                && let TKind::Index(arr, idx) = &e.kind
                && matches!(&arr.ty, Ty::Array(t) if matches!(**t, Ty::Float16 | Ty::Int16))
                && self.inside.contains(&(e as *const TExpr))
                && steps.by_one(idx)
            {
                all.push((&**arr, e as *const TExpr));
            }
        });
        let mut found = HashSet::new();
        for (arr, e) in all {
            if let Some(a) = self.array(b, arr) {
                self.arrays[a].twos = true;
                found.insert(e);
            }
        }
        found
    }

    /// Do all these start at an even place? What says it in the code.
    fn even_places(&mut self, b: &mut Body<'a>, t: &Turns<'a, '_>, twos: &HashSet<*const TExpr>) -> String {
        let mut all = Vec::new();
        walk(t.body, &mut |n| {
            if let Node::Expr(e) = n
                && let TKind::Index(_, idx) = &e.kind
                && twos.contains(&(e as *const TExpr))
            {
                all.push(&**idx);
            }
        });
        b.line(&format!("{} = {};", t.v, t.first));
        // As in the checks before a loop: no turn has set its variables yet.
        let before = (b.once.clone(), std::mem::replace(&mut b.checks, true));
        self.stand_once(b, &Steps::new(t.var, t.body).once);
        let mut at = BTreeSet::new();
        for idx in all {
            for lane in b.lanes(idx) {
                b.stand(lane);
                at.insert(self.expr(b, idx));
            }
        }
        (b.once, b.checks) = before;
        let at: Vec<String> = at.into_iter().collect();
        b.keep(&format!("(({}) & 1) == 0", at.join(" | ")))
    }

    /// A loop that fills whole words with numbers of 8 bits: it writes four of them
    /// at once. One by one, each has to spare the others of its word.
    fn by_words(&mut self, b: &mut Body<'a>, t: &Turns<'a, '_>) -> bool {
        let Some((first, last)) = t.known.filter(|(first, last)| first % 4 == 0 && last > first && last % 4 == 0)
        else {
            return false;
        };
        let Some((TStmt::Store { arr, idx, path, value, .. }, before)) = t.body.split_last() else { return false };
        let small = matches!(&arr.ty, Ty::Array(t) if matches!(**t, Ty::Int8 | Ty::Byte));
        let plain = before.iter().all(|s| matches!(s, TStmt::Set { .. }));
        if t.test != "<" || !small || !plain || !path.is_empty() || b.tile.is_some() {
            return false;
        }
        let steps = Steps::new(t.var, t.body);
        let whole = by_four(idx, &|v| if v == t.var { Some(true) } else { None }, &b.ones);
        if !whole || !steps.by_one(idx) || !self.inside.contains(&(arr as *const TExpr)) {
            return false;
        }
        // What it reads of the same array would come from before the four.
        let mut used = Vec::new();
        let mut see = |n: Node<'a>| {
            if let Node::Expr(e) = n
                && let Ty::Array(_) = e.ty
            {
                used.push(e);
            }
        };
        walk(before, &mut see);
        walk_expr(idx, &mut see);
        walk_expr(value, &mut see);
        let Some(a) = self.array(b, arr) else { return false };
        if used.into_iter().any(|e| self.array(b, e) == Some(a)) {
            return false;
        }
        self.arrays[a].writes = true;
        self.arrays[a].words = true;
        let Turns { v, i, .. } = *t;
        b.line(&format!("for (var {i} = {first}; {i} < {last}; {i} = {i} + 4) {{"));
        b.depth += 1;
        let mut place = String::new();
        let mut parts = Vec::new();
        for turn in 0..4 {
            b.line(&format!("{v} = {i} + {turn};"));
            self.turns(b, before);
            if turn == 0 {
                let at = self.expr(b, idx);
                place = b.keep(&at);
            }
            let x = self.expr(b, value);
            parts.push(b.keep(&x));
        }
        b.line(&format!("word{a}({place}, {});", parts.join(", ")));
        b.depth -= 1;
        b.line("}");
        true
    }

    /// One turn of a loop inside, for each lane of a tile.
    fn turn(&mut self, b: &mut Body<'a>, body: &'a [TStmt]) {
        if b.tile.is_some() { self.tile(b, body) } else { self.turns(b, body) }
    }

    /// The totals of small numbers that a loop computes, and nothing else.
    fn totals(&self, body: &'a [TStmt]) -> Vec<sums::Total> {
        let mut sure = self.sure.clone();
        walk(body, &mut |n| {
            if let Node::Expr(e) = n
                && let TKind::Index(_, idx) = &e.kind
                && self.inside.contains(&(e as *const TExpr))
            {
                sure.insert(&raw const **idx);
            }
        });
        let found = sums::find(body, &sure);
        if found.iter().all(|t| t.most <= sums::SMALL) { found } else { Vec::new() }
    }

    /// A loop with such totals, in parts: before each one, it checks that there is
    /// room for all that the part can add, and then no addition checks it.
    fn add_up(&mut self, b: &mut Body<'a>, var: usize, t: &Turns<'a, '_>, totals: &[sums::Total]) {
        let Turns { v, first, last, .. } = *t;
        let most = totals.iter().map(|t| t.most).max().unwrap_or(1);
        let part = ((1 << 26) / most) & !3;
        b.count += 1;
        let k = b.count;
        let seen = self.seen.get(&t.body.as_ptr()).copied();
        if t.test == "<=" && seen.is_none() {
            // The one after the last may not exist.
            b.line(&format!("if ({last} == 2147483647) {{ fail(); }}"));
        }
        let more = if t.test == "<=" { " + 1" } else { "" };
        b.line(&format!("let all{k} = select(0, {last} - {first}{more}, {first} {} {last});", t.test));
        if seen.is_none() && t.known.is_none() {
            b.line(&format!("if (all{k} < 0) {{ fail(); }}"));
        }
        // With numbers in the program, there is often one part.
        let turns = t.known.map(|(first, last)| last.saturating_sub(first).saturating_add(1));
        // All that the loop adds has room, from what the totals start with.
        let all_fit = turns.or(seen).zip(most_turns(t.here, t.body)).is_some_and(|(n, most)| n <= most);
        let alone = all_fit || turns.is_some_and(|n| n <= part as i64);
        let from = if alone {
            b.line("if (true) {");
            first.to_string()
        } else {
            b.line(&format!("for (var p{k} = 0; p{k} < all{k} && !bad; p{k} = p{k} + min(all{k} - p{k}, {part})) {{"));
            format!("({first} + p{k})")
        };
        b.depth += 1;
        let n = if alone { format!("all{k}") } else { b.keep(&format!("min(all{k} - p{k}, {part})")) };
        for total in totals.iter().filter(|_| !all_fit) {
            for lane in b.lanes_of(total.var) {
                b.stand(lane);
                let sum = b.var(total.var);
                b.line(&format!("if (u32(abs({sum})) + u32({n}) * {}u > 2147483647u) {{ fail(); }}", total.most));
            }
        }
        let mut plain = Vec::new();
        for s in t.body {
            if let TStmt::Set { var, value, .. } = s
                && totals.iter().any(|t| t.var == *var)
            {
                plain.push(&raw const *value);
            }
        }
        self.sure.extend(&plain);
        let mut done = "0".to_string();
        if let Some((total, sign, how, [x, y])) = self.fours(b, var, t.body) {
            // The words of the two arrays go together, when both start with one.
            done = format!("d{k}");
            b.line(&format!("var {done} = 0;"));
            b.line(&format!("{v} = {from};"));
            let mut at = BTreeSet::new();
            let whole = t.known.is_some_and(|(first, _)| first % 4 == 0);
            for (_, idx) in [x, y] {
                if by_four(idx, &|v| if v == var { Some(whole) } else { None }, &b.ones) {
                    continue;
                }
                for lane in b.lanes(idx) {
                    b.stand(lane);
                    at.insert(self.expr(b, idx));
                }
            }
            let at: Vec<String> = at.into_iter().collect();
            let test = if at.is_empty() { "true".to_string() } else { format!("(({}) & 3) == 0", at.join(" | ")) };
            b.line(&format!("if ({test}) {{"));
            b.depth += 1;
            b.line(&format!("{done} = {n} - ({n} & 3);"));
            b.line(&format!("for (var k{k} = 0; k{k} < {n} - 3; k{k} = k{k} + 4) {{"));
            b.depth += 1;
            b.line(&format!("{v} = {from} + k{k};"));
            b.tile.iter_mut().for_each(|t| t.loads.clear());
            for lane in b.lanes_of(total) {
                b.stand(lane);
                let words = [x, y].map(|(a, idx)| {
                    self.arrays[a].fours = true;
                    let i = self.expr(b, idx);
                    b.load(format!("four{a}({i})"))
                });
                let sum = b.var(total);
                b.line(&format!("{sum} = {sum} {sign} {how}({}, {});", words[0], words[1]));
            }
            b.tile.iter_mut().for_each(|t| t.loads.clear());
            b.depth -= 1;
            b.line("}");
            b.depth -= 1;
            b.line("}");
        }
        b.line(&format!("for (var i{k} = {done}; i{k} < {n}; i{k}++) {{"));
        b.depth += 1;
        b.line(&format!("{v} = {from} + i{k};"));
        self.turn(b, t.body);
        b.depth -= 1;
        b.line("}");
        for e in &plain {
            self.sure.remove(e);
        }
        b.depth -= 1;
        b.line("}");
    }

    /// `total += xs[i] * ys[i]`, where both have numbers of 8 bits and go from one
    /// to the next: a card has an instruction for four of them. Gives the total,
    /// the sign, the name of what multiplies, and the two arrays with the index.
    fn fours(&mut self, b: &Body<'a>, var: usize, body: &'a [TStmt]) -> Option<Fours<'a>> {
        let [TStmt::Set { var: total, value, .. }] = body else { return None };
        let TKind::Bin(op @ (BinOp::Add | BinOp::Sub), l, r) = &value.kind else { return None };
        let added = if matches!(l.kind, TKind::Var(v) if v == *total) { r } else { l };
        let TKind::Bin(BinOp::Mul, x, y) = &added.kind else { return None };
        let steps = Steps::new(var, body);
        let inside = &self.inside;
        let of = |e: &'a TExpr| {
            let e = if let TKind::Builtin(Builtin::Widen, of) = &e.kind { &of[0] } else { e };
            let TKind::Index(arr, idx) = &e.kind else { return None };
            (inside.contains(&(e as *const TExpr)) && steps.by_one(idx)).then_some((&**arr, &**idx, &e.ty))
        };
        let (x, y) = (of(x)?, of(y)?);
        let how = match (x.2, y.2) {
            (Ty::Int8, Ty::Int8) => "dot4",
            (Ty::Byte, Ty::Byte) => "udot4",
            _ => return None,
        };
        let sign = if *op == BinOp::Add { "+" } else { "-" };
        Some((*total, sign, how, [(self.array(b, x.0)?, x.1), (self.array(b, y.0)?, y.1)]))
    }

    /// The values of some expressions, computed in this order.
    fn list(&mut self, b: &mut Body<'a>, all: &[&'a TExpr]) -> Vec<String> {
        let mut out: Vec<String> = Vec::new();
        for e in all {
            let before = b.text.len();
            let value = self.expr(b, e);
            if b.text.len() > before && b.tile.is_none() {
                // It has statements: what comes before them is computed before.
                let after = b.text.split_off(before);
                for x in &mut out {
                    *x = b.keep(x);
                }
                b.text += &after;
            }
            out.push(value);
        }
        out
    }

    /// The lines for all the lanes of a tile: each line for one lane after the
    /// other, or once when it gives the same to all of them.
    fn tile(&mut self, b: &mut Body<'a>, lines: &'a [TStmt]) {
        for (i, s) in lines.iter().enumerate() {
            b.here = &lines[..i];
            b.tile.iter_mut().for_each(|t| t.loads.clear());
            match s {
                TStmt::Set { var, .. } => {
                    for lane in b.lanes_of(*var) {
                        b.stand(lane);
                        self.line(b, s);
                    }
                }
                _ => self.line(b, s),
            }
        }
        b.tile.iter_mut().for_each(|t| t.loads.clear());
    }

    /// The last lines of a tile, in a loop on its lanes. Each one starts with
    /// what the lines `before` left it.
    fn one_by_one(&mut self, b: &mut Body<'a>, turns: (usize, usize), before: &[&'a [TStmt]], lines: &'a [TStmt]) {
        let (mut set, mut used) = (HashSet::new(), BTreeSet::new());
        for lines in before {
            walk(lines, &mut |n| {
                if let Node::Sets(v, _) = n {
                    set.insert(v);
                }
            });
        }
        walk(lines, &mut |n| {
            if let Node::Sets(v, _) | Node::Expr(&TExpr { kind: TKind::Var(v), .. }) = n
                && set.contains(&v)
            {
                used.insert(v);
            }
        });
        let mut start = Vec::new();
        for v in used {
            let mut names = Vec::new();
            for lane in b.lanes_of(v) {
                b.stand(lane);
                names.push(b.var(v));
            }
            let ty = self.name(&b.f.vars[v].ty);
            b.line(&format!("var l{v} = array<{ty}, {}>({});", names.len(), names.join(", ")));
            let on = b.tile.as_ref().and_then(|t| t.on.get(&v)).copied().unwrap_or_default();
            let lane = match on {
                (true, true) => "lane".into(),
                (true, false) => format!("lane / {TILE}"),
                (false, true) => format!("lane % {TILE}"),
                (false, false) => "0".into(),
            };
            start.push(format!("v{v} = l{v}[{lane}];"));
        }
        let tile = b.tile.take();
        let (row, column) = (b.var(turns.0), b.var(turns.1));
        // A card writes four elements that follow as fast as one. So a whole tile
        // has code of its own, without a test before each lane, and goes along the
        // elements that follow.
        let down = lines.iter().any(|s| match s {
            TStmt::Store { idx, .. } => Steps::new(turns.0, lines).by_one(idx),
            _ => false,
        });
        let whole = format!("row + {TILE} <= i32(u.turns) && column + {TILE} <= i32(u.turns2)");
        for (head, test) in [(format!("if ({whole}) {{"), false), ("} else {".into(), true)] {
            b.line(&head);
            b.depth += 1;
            b.line(&format!("for (var n = 0; n < {}; n++) {{", TILE * TILE));
            b.depth += 1;
            let turned = format!("n / {TILE} + n % {TILE} * {TILE}");
            b.line(&format!("let lane = {};", if down { &turned } else { "n" }));
            b.line(&format!("let r = row + lane / {TILE};"));
            b.line(&format!("let c = column + lane % {TILE};"));
            if test {
                b.line("if (r >= i32(u.turns) || c >= i32(u.turns2)) { continue; }");
            }
            b.line(&format!("{row} = u.start + r;"));
            b.line(&format!("{column} = u.start2 + c;"));
            start.iter().for_each(|line| b.line(line));
            // A `next` leaves it.
            b.line("loop {");
            self.block(b, lines);
            b.line("  break;");
            b.line("}");
            b.depth -= 1;
            b.line("}");
            b.depth -= 1;
        }
        b.line("}");
        b.tile = tile;
    }

    /// The loop on tiles, for a card that multiplies matrices: the lines of `main`,
    /// for the turns of a group that compute two of them by two.
    fn grid(
        &mut self,
        f: &'a Func,
        p: &'a Parallel,
        g: &Grid<'a>,
        vars: (Option<usize>, usize, usize),
        then: &'a [TStmt],
    ) -> Option<String> {
        let mut b = Body::new(f, HashMap::new());
        b.outside = Some(&p.turns.own);
        b.depth = 1;
        let (deep, row, column) = (vars.0.map(|v| b.var(v)), b.var(vars.1), b.var(vars.2));
        if let Some(deep) = deep {
            b.line(&format!("{deep} = deep;"));
        }
        let start = self.expr(&mut b, g.start);
        let all = || (0..GRIDS).flat_map(|r| (0..GRIDS).map(move |c| (r, c)));
        for (r, c) in all() {
            b.line(&format!("var g{r}{c} = sums_f32({start});"));
        }
        // A card may refuse what is after the end of an array: the last matrix
        // begins before its place, and has what another one has too.
        for (name, from, turns) in [("r", "row", "u.turns"), ("c", "column", "u.turns2")] {
            for k in 0..GRIDS {
                let side = grids::SIDE;
                b.line(&format!("let {name}{k} = min({from} + {}, i32({turns}) - {side});", k * side));
            }
        }
        b.line(&format!("{row} = u.start + row;"));
        b.line(&format!("{column} = u.start2 + column;"));
        let v = self.list(&mut b, &[g.turns.from, g.turns.to]);
        let first = b.keep(&v[0]);
        let count = b.keep(&format!("{} - {first}{}", v[1], if g.turns.inclusive { " + 1" } else { "" }));
        let counter = b.var(g.turns.var);
        let places = Spots { row: &row, column: &column, counter: &counter, first: &first, count: &count };
        let shares = match &g.what {
            What::Halves(..) => self.halves(&mut b, g, vars, &places)?,
            What::Bytes(..) => self.bytes(&mut b, g, vars, &places)?,
        };
        // Which of the sums does a turn have?
        for i in 0..256 / LANES {
            b.line(&format!("spots[lane + {0}] = lane + {0};", i * LANES));
        }
        b.line("barrier();");
        b.line("var at = load_sums_i32(&spots[0], 16, 1);");
        let sum = b.var(g.sum);
        let whole = self.whole(&mut b, g, (vars.1, vars.2), (&row, &column), then);
        if let Some((tests, value, stores)) = &whole {
            // A tile that has its own places: the card writes it at once.
            b.line(&format!("if ({tests}) {{"));
            b.depth += 1;
            let (last, before) = then.split_last()?;
            for ((r, c), i) in all().flat_map(|at| (0..256 / LANES).map(move |i| (at, i))) {
                b.line("{");
                b.depth += 1;
                b.line(&format!("let n = at[{i}];"));
                b.line(&format!("{row} = u.start + r{r} + (n >> 4u);"));
                b.line(&format!("{column} = u.start2 + c{c} + (n & 15);"));
                b.line(&format!("{sum} = g{r}{c}[{i}];"));
                self.names(&mut b, g, std::slice::from_ref(last));
                self.names(&mut b, g, before);
                self.block(&mut b, before);
                let x = self.expr(&mut b, value);
                b.line(&format!("g{r}{c}[{i}] = {x};"));
                b.depth -= 1;
                b.line("}");
            }
            stores.iter().for_each(|line| b.line(line));
            b.depth -= 1;
            b.line("} else {");
            b.depth += 1;
        }
        for ((r, c), i) in all().flat_map(|at| (0..256 / LANES).map(move |i| (at, i))) {
            b.line("{");
            b.depth += 1;
            b.line(&format!("let n = at[{i}];"));
            b.line(&format!("let r = r{r} + (n >> 4u);"));
            b.line(&format!("let c = c{c} + (n & 15);"));
            let own = [r, c].map(|k| k * grids::SIDE);
            b.line(&format!("if (r >= row + {} && c >= column + {}) {{", own[0], own[1]));
            b.depth += 1;
            b.line(&format!("{row} = u.start + r;"));
            b.line(&format!("{column} = u.start2 + c;"));
            b.line(&format!("{sum} = g{r}{c}[{i}];"));
            self.names(&mut b, g, then);
            // A `next` leaves it.
            b.line("loop {");
            self.block(&mut b, then);
            b.line("  break;");
            b.line("}");
            b.depth -= 1;
            b.line("}");
            b.depth -= 1;
            b.line("}");
        }
        if whole.is_some() {
            b.depth -= 1;
            b.line("}");
        }
        let side = GRIDS * grids::SIDE;
        let which = match vars.0 {
            Some(_) => format!(
                "let high = (u.turns + {}u) / {side}u;\n  let deep = i32(id.y / high);\n  let row = i32(id.y % high) * {side};",
                side - 1
            ),
            None => format!("let row = i32(id.y) * {side};"),
        };
        Some(read_once(format!(
            "var<workgroup> spots: array<i32, 256>;\n{shares}\n@compute @workgroup_size({LANES})\n\
             fn main(@builtin(global_invocation_id) id: vec3u) {{\n  let lane = i32(id.x % {LANES}u);\n  {which}\n  \
             let column = i32(id.x / {LANES}u) * {side};\n  \
             if (row >= i32(u.turns) || column >= i32(u.turns2)) {{ return; }}\n{}{}}}\n",
            b.vars(self),
            b.text
        )))
    }

    /// When the last line writes one number for each row and column, and those of a
    /// row or of a column follow each other.
    fn whole(
        &mut self,
        b: &mut Body<'a>,
        g: &Grid<'a>,
        (row, column): (usize, usize),
        at: (&str, &str),
        then: &'a [TStmt],
    ) -> Option<Whole<'a>> {
        fn plain(lines: &[TStmt]) -> bool {
            lines.iter().all(|s| match s {
                TStmt::Set { .. } => true,
                TStmt::If { then, els, .. } => plain(then) && plain(els),
                _ => false,
            })
        }
        let (TStmt::Store { arr, idx, path, value, .. }, before) = then.split_last()? else { return None };
        let small = match &arr.ty {
            Ty::Array(t) if **t == Ty::Float16 => true,
            Ty::Array(t) if **t == Ty::Float32 => false,
            _ => return None,
        };
        // The place only depends on the row and the column.
        let mut own = HashSet::new();
        walk(before, &mut |n| {
            if let Node::Sets(v, _) = n {
                own.insert(v);
            }
        });
        let mut free = true;
        walk_expr(idx, &mut |n| {
            if let Node::Expr(TExpr { kind: TKind::Var(v), .. }) = n {
                free &= !own.contains(v);
            }
        });
        let down = match (g.step(idx, row), g.step(idx, column)) {
            (Some(1), _) => true,
            (_, Some(1)) => false,
            _ => return None,
        };
        if !plain(before) || !path.is_empty() || !free || !self.inside.contains(&(arr as *const TExpr)) {
            return None;
        }
        let a = self.array(b, arr)?;
        let base = [(at.0, "u.start + r0"), (at.1, "u.start2 + c0")];
        let mut place = |s: &mut Self, more: [&str; 2]| {
            let vars = [0, 1].map(|i| (base[i].0, format!("{}{}", base[i].1, more[i])));
            s.there(b, g, idx, &vars)
        };
        let first = place(self, ["", ""]);
        let next = [place(self, [" + 1", ""]), place(self, ["", " + 1"])];
        let next = next.map(|x| format!("({x} - {first})"));
        let far = &next[down as usize];
        let rest = if small { 7 } else { 3 };
        let side = grids::SIDE;
        let test = format!(
            "r{0} == row + {1} && c{0} == column + {1} && ({far} & {rest}) == 0 && ({first} & {rest}) == 0",
            GRIDS - 1,
            (GRIDS - 1) * side
        );
        let kind = if small { "sums_f16" } else { "sums_f32" };
        let stores = (0..GRIDS).flat_map(|r| (0..GRIDS).map(move |c| (r, c))).map(|(r, c)| {
            let from = format!("{first} + {} * {} + {} * {}", r * side, next[0], c * side, next[1]);
            format!("store_sums(&a{a}[{from}], {far}, {}, {kind}(g{r}{c}));", !down as u32)
        });
        let stores = stores.collect();
        Some((test, value, stores))
    }

    /// The names that these lines need, before them.
    fn names(&mut self, b: &mut Body<'a>, g: &Grid<'a>, lines: &[TStmt]) {
        let mut wanted = HashSet::new();
        walk(lines, &mut |n| {
            if let Node::Expr(TExpr { kind: TKind::Var(v), .. }) = n {
                wanted.insert(*v);
            }
        });
        self.wanted(b, g, wanted);
    }
    fn wanted(&mut self, b: &mut Body<'a>, g: &Grid<'a>, mut wanted: HashSet<usize>) {
        let more = if let What::Bytes(x) = &g.what { &x.names[..] } else { &[] };
        let mut lines = Vec::new();
        for s in g.names.iter().chain(more).rev() {
            if let TStmt::Set { var, value, .. } = s
                && wanted.contains(var)
            {
                walk_expr(value, &mut |n| {
                    if let Node::Expr(TExpr { kind: TKind::Var(v), .. }) = n {
                        wanted.insert(*v);
                    }
                });
                lines.push(*s);
            }
        }
        lines.into_iter().rev().for_each(|s| self.line(b, s));
    }

    /// The value of `e` when its variables are those.
    fn there(&mut self, b: &mut Body<'a>, g: &Grid<'a>, e: &'a TExpr, vars: &[(&str, String)]) -> String {
        for (name, value) in vars {
            b.line(&format!("{name} = {value};"));
        }
        let mut wanted = HashSet::new();
        walk_expr(e, &mut |n| {
            if let Node::Expr(TExpr { kind: TKind::Var(v), .. }) = n {
                wanted.insert(*v);
            }
        });
        self.wanted(b, g, wanted);
        let x = self.expr(b, e);
        b.keep(&x)
    }

    /// Sums of products of two numbers of 16 bits, 16 turns of the loop at a time.
    /// The card reads them where they are when they follow each other. If not, and
    /// for the last turns, the group first puts them in order in its own memory.
    fn halves(
        &mut self,
        b: &mut Body<'a>,
        g: &Grid<'a>,
        (_, row, column): (Option<usize>, usize, usize),
        at: &Spots,
    ) -> Option<String> {
        let What::Halves(left, right) = g.what else { return None };
        let mut tests = vec![format!("n + 16 <= {}", at.count)];
        let mut loads = Vec::new();
        let base = [(at.row, "u.start + row"), (at.column, "u.start2 + column"), (at.counter, at.first)];
        let base = base.map(|(name, value)| (name, value.to_string()));
        for (name, e, var, across) in [("left", left, row, at.row), ("right", right, column, at.column)] {
            let place = match &e.kind {
                TKind::Index(arr, idx) if self.inside.contains(&(e as *const TExpr)) => Some((arr, idx)),
                _ => None,
            };
            let along = place.and_then(|(_, idx)| match (g.step(idx, g.turns.var), g.step(idx, var)) {
                (Some(1), _) => Some(true),
                (_, Some(1)) => Some(false),
                _ => None,
            });
            let (Some((arr, idx)), Some(along)) = (place, along) else {
                tests = vec!["false".into()];
                continue;
            };
            let a = self.array(b, arr)?;
            let start = self.there(b, g, idx, &base);
            let mut step = |s: &mut Self, name: &str, from: &str| {
                let mut other = base.clone();
                other.iter_mut().filter(|(n, _)| *n == name).for_each(|(_, v)| *v = format!("{from} + 1"));
                let next = s.there(b, g, idx, &other);
                b.keep(&format!("{next} - {start}"))
            };
            let turn = step(self, at.counter, at.first);
            let next = step(self, across, if name == "left" { "u.start + row" } else { "u.start2 + column" });
            // The numbers that follow are on a row of the left side when they are
            // for the turns of the loop, and in a column of the right side.
            let rows = (name == "left") == along;
            let far = if along { &next } else { &turn };
            tests.push(format!("({far} & 7) == 0"));
            let (spot, from) = if name == "left" { ("r", "row") } else { ("c", "column") };
            for k in 0..GRIDS {
                let first = b.keep(&format!("{start} + ({spot}{k} - {from}) * {next}"));
                tests.push(format!("({first} & 7) == 0"));
                loads
                    .push(format!("{name}{k} = load_{name}_f16(&a{a}[{first} + n * {turn}], {far}, {});", rows as u32));
            }
        }
        b.line(&format!("for (var n = 0; n < {}; n = n + 16) {{", at.count));
        b.depth += 1;
        for name in ["left", "right"] {
            (0..GRIDS).for_each(|k| b.line(&format!("var {name}{k}: {name}_f16;")));
        }
        b.line(&format!("if ({}) {{", tests.join(" && ")));
        b.depth += 1;
        loads.iter().for_each(|line| b.line(line));
        b.depth -= 1;
        b.line("} else {");
        b.depth += 1;
        b.line("barrier();");
        b.line(&format!("for (var m = lane; m < {}; m = m + {LANES}) {{", GRIDS * 256));
        b.depth += 1;
        for (i, e, across, start) in
            [(0, left, at.row, "u.start + select(r0, r1"), (1, right, at.column, "u.start2 + select(c0, c1")]
        {
            b.line(&format!("var x{i} = 0.0;"));
            b.line(&format!("if (m % 16 < {} - n) {{", at.count));
            b.depth += 1;
            let vars = [
                (across, format!("{start}, m >= 256) + m / 16 % 16")),
                (at.counter, format!("{} + n + m % 16", at.first)),
            ];
            let x = self.there(b, g, e, &vars);
            b.line(&format!("x{i} = {x};"));
            b.depth -= 1;
            b.line("}");
            b.line(&format!("sides[m + {}] = f16(x{i});", i * GRIDS * 256));
        }
        b.depth -= 1;
        b.line("}");
        b.line("barrier();");
        for (i, name) in ["left", "right"].iter().enumerate() {
            for k in 0..GRIDS {
                let from = (i * GRIDS + k) * 256;
                b.line(&format!("{name}{k} = load_{name}_f16(&sides[{from}], 16, {});", 1 - i));
            }
        }
        b.depth -= 1;
        b.line("}");
        for r in 0..GRIDS {
            for c in 0..GRIDS {
                b.line(&format!("g{r}{c} = add_products(left{r}, right{c}, g{r}{c});"));
            }
        }
        b.depth -= 1;
        b.line("}");
        Some(format!("var<workgroup> sides: array<f16, {}>;", 2 * GRIDS * 256))
    }

    /// Sums of products of numbers of 8 bits, by blocks that have scales. A group
    /// reads the scales of some blocks at a time.
    fn bytes(
        &mut self,
        b: &mut Body<'a>,
        g: &Grid<'a>,
        (_, row, column): (Option<usize>, usize, usize),
        at: &Spots,
    ) -> Option<String> {
        const BLOCKS: usize = 8;
        const AHEAD: usize = 4;
        let What::Bytes(x) = &g.what else { return None };
        let rows = GRIDS * grids::SIDE;
        // Where the numbers of a side are, by four, and how much further those of
        // the next row or column and of the next block are.
        let inner = b.var(x.var);
        let base = [
            (at.row, "u.start + row".to_string()),
            (at.column, "u.start2 + column".to_string()),
            (at.counter, at.first.to_string()),
            (&inner[..], "0".to_string()),
        ];
        let mut loads = Vec::new();
        for (name, e, var, across) in [("left", x.row, row, at.row), ("right", x.column, column, at.column)] {
            let TKind::Index(arr, idx) = &e.kind else { return None };
            let a = self.array(b, arr)?;
            let good = self.inside.contains(&(e as *const TExpr)) && !self.arrays[a].writes;
            if !good || g.step(idx, x.var) != Some(1) || !g.even(idx, x.var) || g.step(idx, var) == Some(0) {
                return None;
            }
            let first = self.there(b, g, idx, &base);
            let mut step = |s: &mut Self, of: &str| {
                let mut other = base.clone();
                other.iter_mut().filter(|(n, _)| *n == of).for_each(|(_, v)| *v += " + 1");
                let next = s.there(b, g, idx, &other);
                b.keep(&format!("({next} - {first}) / 4"))
            };
            let (far, block) = (step(self, across), step(self, at.counter));
            let (spot, from) = if name == "left" { ("r", "row") } else { ("c", "column") };
            let starts: Vec<String> =
                (0..GRIDS).map(|k| b.keep(&format!("{first} / 4 + ({spot}{k} - {from}) * {far}"))).collect();
            loads.push((name, a, starts, far, block));
        }
        let sides = [
            ("by_row", &x.by_row, at.row, "u.start + select(r0, r1"),
            ("by_column", &x.by_column, at.column, "u.start2 + select(c0, c1"),
        ];
        let all = || (0..GRIDS).flat_map(|r| (0..GRIDS).map(move |c| (r, c)));
        // The memory is slow to answer: a turn asks for the numbers of several blocks,
        // then works on them.
        for ahead in [AHEAD, 1] {
            let first = if ahead > 1 { "0".into() } else { format!("{} / {AHEAD} * {AHEAD}", at.count) };
            b.line(&format!("for (var n = {first}; n + {ahead} <= {}; n = n + {ahead}) {{", at.count));
            b.depth += 1;
            b.line(&format!("if (n % {BLOCKS} == 0) {{"));
            b.depth += 1;
            b.line("barrier();");
            // Some of these may come after the last block: nothing uses them.
            for (name, all, across, start) in &sides {
                for k in (0..BLOCKS).filter(|_| !all.is_empty()) {
                    let vars = [
                        (*across, format!("{start}, lane >= 16) + lane % 16")),
                        (at.counter, format!("{} + n + {k}", at.first)),
                    ];
                    let value: Vec<String> = all.iter().map(|e| self.there(b, g, e, &vars)).collect();
                    b.line(&format!("{name}[lane + {}] = {};", k * rows, value.join(" * ")));
                }
            }
            b.line("barrier();");
            b.depth -= 1;
            b.line("}");
            let parts = x.count / grids::SIDE;
            for (k, part) in (0..ahead).flat_map(|k| (0..parts).map(move |part| (k, part))) {
                for (name, a, starts, far, block) in &loads {
                    for (i, start) in starts.iter().enumerate() {
                        let from = format!("{start} + (n + {k}) * {block} + {}", part * grids::SIDE / 4);
                        let rows = (*name == "left") as u32;
                        b.line(&format!("let {name}{i}_{k}_{part} = load_{name}_i8(&a{a}[{from}], {far}, {rows});"));
                    }
                }
            }
            for k in 0..ahead {
                // The scale of a row is the same for all its columns.
                for (side, (name, all, ..)) in sides.iter().enumerate() {
                    for i in (0..GRIDS).filter(|_| !all.is_empty()) {
                        let from = format!("(n + {k}) % {BLOCKS} * {rows} + {}", i * grids::SIDE);
                        b.line(&format!("let {name}{i}_{k} = load_sums_f32(&{name}[{from}], 0, {side});"));
                    }
                }
                for (r, c) in all() {
                    b.line(&format!("var p{r}{c}_{k} = sums_i32(0);"));
                    for part in 0..parts {
                        let product = format!("add_products(left{r}_{k}_{part}, right{c}_{k}_{part}, p{r}{c}_{k})");
                        b.line(&format!("p{r}{c}_{k} = {product};"));
                    }
                    let by = [(0, r), (1, c)].into_iter().filter(|(side, _)| !sides[*side].1.is_empty());
                    let by: String = by.map(|(side, i)| format!(" * {}{i}_{k}", sides[side].0)).collect();
                    b.line(&format!("g{r}{c} = g{r}{c} + sums_f32(p{r}{c}_{k}){by};"));
                }
            }
            b.depth -= 1;
            b.line("}");
        }
        let size = BLOCKS * rows;
        Some(format!("var<workgroup> by_row: array<f32, {size}>;\nvar<workgroup> by_column: array<f32, {size}>;"))
    }

    /// How many elements of each array does a turn write, whatever happens?
    fn filled(&mut self, lines: &[TStmt]) {
        let values = tiles::Values::new(lines);
        let mut places: HashMap<usize, Vec<&TExpr>> = HashMap::new();
        for line in lines.iter().take_while(|line| !leaves(line)) {
            if let TStmt::Store { arr: TExpr { kind: TKind::Var(v), .. }, idx, path, .. } = line
                && path.is_empty()
            {
                places.entry(*v).or_default().push(idx);
            }
        }
        for a in self.arrays.iter_mut().filter(|a| !a.reads) {
            a.whole = places.get(&a.var).map_or(0, |all| values.filled(all));
        }
    }

    fn turns(&mut self, b: &mut Body<'a>, body: &'a [TStmt]) {
        b.loops += 1;
        self.lines(b, body);
        b.loops -= 1;
    }

    fn block(&mut self, b: &mut Body<'a>, body: &'a [TStmt]) {
        b.depth += 1;
        self.lines(b, body);
        b.depth -= 1;
    }

    fn lines(&mut self, b: &mut Body<'a>, body: &'a [TStmt]) {
        for (i, s) in body.iter().enumerate() {
            b.here = &body[..i];
            self.line(b, s);
        }
    }

    fn line(&mut self, b: &mut Body<'a>, s: &'a TStmt) {
        match s {
            // The largest total starts from the smallest number. One that is still
            // there at the end has seen no turn: the cores know what to do.
            TStmt::Set { var, value: TExpr { kind: TKind::Int(n @ (i64::MIN | i64::MAX)), .. }, .. } if b.total => {
                let v = b.var(*var);
                b.firsts.push(*var);
                b.line(&format!("{v} = {};", if *n < 0 { LEAST } else { "2147483647" }));
            }
            // Another name for an array, that the compiler gives to go through it.
            TStmt::Set { var, value, .. }
                if matches!(value.ty, Ty::Array(_)) && b.f.vars[*var].set_by == SetBy::Loop =>
            {
                if let Some(i) = self.array(b, value) {
                    b.arrays.insert(*var, i);
                }
            }
            TStmt::Set { var, path, value } => {
                let x = self.expr(b, value);
                if self.has(&b.f.vars[*var].ty.clone(), value.span) {
                    let v = b.var(*var);
                    b.line(&format!("{v}{} = {x};", fields(path)));
                }
            }
            TStmt::Store { arr, idx, path, value, .. } => {
                if !path.is_empty() {
                    self.no(arr.span, NUMBERS, "use one array for each field");
                    return;
                }
                let Some(i) = self.array(b, arr) else { return };
                self.arrays[i].writes = true;
                let mut v = self.list(b, &[idx, value]);
                if let TKind::Int(..0) = idx.kind {
                    v[0] = self.index(b, arr, idx);
                }
                if let TKind::Var(from) = value.kind
                    && b.firsts.contains(&from)
                {
                    b.line(&format!("if (v{from} == {LEAST} || v{from} == 2147483647) {{ fail(); }}"));
                }
                let how = if self.inside.contains(&(arr as *const TExpr)) { "put" } else { "set" };
                b.line(&format!("{how}{i}({}, {});", v[0], v[1]));
            }
            TStmt::Expr(e) => {
                if let TKind::Nothing = e.kind {
                    return;
                }
                let x = self.expr(b, e);
                if e.ty == Ty::Void {
                    if !x.is_empty() {
                        b.line(&format!("{x};"));
                    }
                } else {
                    b.line(&format!("_ = {x};"));
                }
            }
            TStmt::If { cond, then, els } => {
                let x = self.expr(b, cond);
                b.line(&format!("if ({x}) {{"));
                self.block(b, then);
                if !els.is_empty() {
                    b.line("} else {");
                    self.block(b, els);
                }
                b.line("}");
            }
            TStmt::While { cond, body, .. } => {
                self.around(b, s, |s, b| {
                    b.line("loop {");
                    b.depth += 1;
                    b.line("if (bad || endless()) { break; }");
                    let x = s.expr(b, cond);
                    b.line(&format!("if (!{x}) {{ break; }}"));
                    s.turns(b, body);
                    b.depth -= 1;
                    b.line("}");
                });
            }
            TStmt::ForRange { var, from, to, inclusive, body } => {
                let here = b.here;
                let v = self.list(b, &[from, to]);
                let last = b.keep(&v[1]);
                let v = (b.var(*var), v);
                let test = if *inclusive { "<=" } else { "<" };
                b.count += 1;
                let i = format!("i{}", b.count);
                let nest = self.nest(Steps::new(*var, body), body, 1);
                let first = if nest.is_empty() { v.1[0].clone() } else { b.keep(&v.1[0]) };
                let mut checked = Vec::new();
                if !nest.is_empty() {
                    checked = self.check_ends(b, &nest, (&first, &last, *inclusive));
                }
                let known = match (&from.kind, &to.kind) {
                    (TKind::Int(from), TKind::Int(to)) => Some((*from, *to)),
                    _ => None,
                };
                let turns = Turns { var: *var, v: &v.0, i: &i, first: &first, last: &last, test, known, body, here };
                let totals = self.totals(body);
                self.around(b, s, |s, b| match totals.is_empty() {
                    true => s.count(b, &turns),
                    false => s.add_up(b, *var, &turns, &totals),
                });
                // A function can be written again, for other arrays.
                checked.iter().for_each(|e| {
                    self.sure.remove(e);
                    self.inside.remove(e);
                });
            }
            TStmt::ForEach { var, index, arr, body } if matches!(arr.ty, Ty::Array(_)) => {
                let Some(a) = self.array(b, arr) else { return };
                let own = b.f.vars[*var].ty.clone();
                if !self.has(&own, arr.span) {
                    return;
                }
                b.var(*var);
                b.count += 1;
                let i = format!("i{}", b.count);
                if let Some(n) = index {
                    b.var(*n);
                }
                self.around(b, s, |s, b| {
                    b.line(&format!("for (var {i} = 0; {i} < i32(u.len{a}); {i}++) {{"));
                    b.depth += 1;
                    let x = s.element(b, arr, &i, true);
                    b.line(&format!("v{var} = {x};"));
                    if let Some(n) = index {
                        b.line(&format!("v{n} = {i};"));
                    }
                    s.turns(b, body);
                    b.depth -= 1;
                    b.line("}");
                });
            }
            TStmt::Arena(body) => self.lines(b, body),
            TStmt::Return(Some(e)) => {
                let x = self.expr(b, e);
                b.line(&format!("return {x};"));
            }
            TStmt::Return(None) => b.line("return;"),
            TStmt::Break => b.line("break;"),
            // A turn is a loop that runs once.
            TStmt::Next => b.line(if b.loops == 0 { "break;" } else { "continue;" }),
            TStmt::ForEach { arr, .. } | TStmt::ForHash { hash: arr, .. } => {
                self.has(&arr.ty.clone(), arr.span);
            }
            TStmt::Parallel(p) => {
                self.no(p.span, "a turn on the graphics card runs in order", "use `for` for the loop inside");
            }
            TStmt::Try(t) => {
                self.no(t.span, "a turn on the graphics card cannot catch an error", "put the `try` around the loop");
            }
        }
    }

    /// A value from outside. The numbers of a struct come one by one.
    fn given(&mut self, var: usize, path: Vec<usize>, ty: &Ty) -> String {
        if let Ty::Struct(i) = ty {
            let fields = self.m.structs[*i].fields.iter().enumerate();
            let list: Vec<String> = fields.map(|(n, (_, t))| self.given(var, [&path[..], &[n]].concat(), t)).collect();
            return format!("{}({})", self.name(ty), list.join(", "));
        }
        let x = Scalar { var, path, ty: ty.clone() };
        let name = format!("u.{}", x.name());
        if !self.scalars.contains(&x) {
            self.scalars.push(x);
        }
        if *ty == Ty::Bool { format!("({name} != 0)") } else { name }
    }

    fn expr(&mut self, b: &mut Body<'a>, e: &'a TExpr) -> String {
        if !matches!(e.ty, Ty::Array(_)) && !self.has(&e.ty, e.span) {
            return "0".into();
        }
        if let Some((var, path)) = from_outside(b, e) {
            return self.given(var, path, &e.ty);
        }
        match &e.kind {
            TKind::Int(n) => match i32::try_from(*n) {
                Ok(i32::MIN) => LEAST.into(),
                Ok(n) => format!("{n}"),
                Err(_) => {
                    self.no(e.span, "this number does not fit in 32 bits", "the graphics card has no larger `Int`")
                }
            },
            TKind::Float(x) => {
                let x = *x as f32;
                if x.is_finite() { format!("{x:?}f") } else { format!("bitcast<f32>({}u + u.turns * 0u)", x.to_bits()) }
            }
            TKind::Bool(x) => x.to_string(),
            TKind::Var(v) => b.var(*v),
            TKind::Bin(op, l, r) => {
                if self.sure.contains(&(e as *const TExpr))
                    && !b.checks
                    && !b.around.is_empty()
                    && let Some(sum) = self.sum(b, e)
                {
                    return b.around.write(sum);
                }
                let v = self.list(b, &[l, r]);
                let simple = match (op, &r.kind) {
                    (BinOp::Div | BinOp::Rem, TKind::Int(n)) => !matches!(n, 0 | -1),
                    _ => {
                        self.sure.contains(&(e as *const TExpr))
                            || sums::most(e).is_some_and(|most| most <= i32::MAX as u64)
                    }
                };
                self.bin(*op, simple || l.ty != Ty::Int, &v[0], &v[1])
            }
            TKind::And(l, r) | TKind::Or(l, r) => {
                let and = matches!(e.kind, TKind::And(..));
                let first = self.expr(b, l);
                let before = b.text.len();
                b.depth += 1;
                let second = self.expr(b, r);
                b.depth -= 1;
                if b.text.len() == before {
                    return format!("({first} {} {second})", if and { "&&" } else { "||" });
                }
                // The second one has statements, for when it counts.
                let inside = b.text.split_off(before);
                b.count += 1;
                let name = format!("t{}", b.count);
                b.line(&format!("var {name} = {first};"));
                b.line(&format!("if ({}{name}) {{", if and { "" } else { "!" }));
                b.text += &inside;
                b.line(&format!("  {name} = {second};"));
                b.line("}");
                name
            }
            TKind::Not(x) => format!("(!{})", self.expr(b, x)),
            TKind::Neg(x) => {
                let v = self.expr(b, x);
                if x.ty == Ty::Int && !self.sure.contains(&(e as *const TExpr)) {
                    format!("sub(0, {v})")
                } else {
                    format!("(-{v})")
                }
            }
            TKind::Index(arr, idx) if matches!(arr.ty, Ty::Array(_)) => {
                let i = self.index(b, arr, idx);
                if let Some((turn, twos)) = &b.run
                    && twos.contains(&(e as *const TExpr))
                    && let Some(a) = self.array(b, arr)
                {
                    let read = format!("two{a}(({i}) - {turn}, {turn}u)");
                    self.arrays[a].reads = true;
                    return b.load(read);
                }
                let sure = self.inside.contains(&(e as *const TExpr));
                self.element(b, arr, &i, sure)
            }
            TKind::Field(x, n) => format!("{}.f{n}", self.expr(b, x)),
            TKind::Struct(given) => {
                let v = self.list(b, &given.iter().map(|(_, e)| e).collect::<Vec<_>>());
                let mut v: Vec<(usize, String)> = given.iter().map(|(n, _)| *n).zip(v).collect();
                v.sort_by_key(|(n, _)| *n);
                let list = v.into_iter().map(|(_, x)| x).collect::<Vec<_>>().join(", ");
                format!("{}({list})", self.name(&e.ty))
            }
            TKind::With(x, given) => {
                let all: Vec<&TExpr> = std::iter::once(&**x).chain(given.iter().map(|(_, e)| e)).collect();
                let v = self.list(b, &all);
                b.count += 1;
                let name = format!("t{}", b.count);
                b.line(&format!("var {name} = {};", v[0]));
                for ((n, _), x) in given.iter().zip(&v[1..]) {
                    b.line(&format!("{name}.f{n} = {x};"));
                }
                name
            }
            TKind::Do(first, value) => {
                self.lines(b, first);
                if let TKind::Nothing = value.kind { String::new() } else { self.expr(b, value) }
            }
            TKind::Call(g, args) => self.call(b, *g, args, e.span),
            TKind::Builtin(what, args) => self.builtin(b, *what, args, e),
            TKind::Nothing | TKind::Error => String::new(),
            TKind::Array(_) | TKind::ArrayFill(..) | TKind::ArrayRoom(_) => {
                self.has(&e.ty, e.span);
                "0".into()
            }
            _ => self.no(
                e.span,
                "the graphics card cannot do this",
                "a turn works on numbers: do the rest after the loop",
            ),
        }
    }

    /// `simple` when the result always fits.
    fn bin(&mut self, op: BinOp, simple: bool, a: &str, b: &str) -> String {
        let (sign, call) = match op {
            BinOp::Add => ("+", "add"),
            BinOp::Sub => ("-", "sub"),
            BinOp::Mul => ("*", "mul"),
            BinOp::Div => ("/", "div"),
            BinOp::Rem => ("%", "rem"),
            BinOp::Shl => ("", "shl"),
            BinOp::Shr => ("", "shr"),
            BinOp::BitAnd => ("&", ""),
            BinOp::BitOr => ("|", ""),
            BinOp::BitXor => ("^", ""),
            BinOp::Eq => ("==", ""),
            BinOp::Ne => ("!=", ""),
            BinOp::Lt => ("<", ""),
            BinOp::Le => ("<=", ""),
            BinOp::Gt => (">", ""),
            BinOp::Ge => (">=", ""),
        };
        if !sign.is_empty() && simple || call.is_empty() {
            format!("({a} {sign} {b})")
        } else {
            format!("{call}({a}, {b})")
        }
    }

    fn call(&mut self, b: &mut Body<'a>, g: usize, args: &'a [TExpr], at: Span) -> String {
        let f = &self.m.fns[g];
        if f.recursive {
            let msg = format!("the graphics card cannot run `{}`, which calls itself", f.name);
            return self.no(at, msg, "write it with a loop");
        }
        let mut shares = false;
        walk(&f.body, &mut |n| shares |= matches!(n, Node::Parallel(_)));
        if shares {
            let msg =
                format!("`{}` shares a loop between cores, and a turn on the graphics card runs in order", f.name);
            return self.no(at, msg, "give it a plain `for`");
        }
        let mut arrays = Vec::new();
        let mut plain = Vec::new();
        for a in args {
            if let Ty::Array(_) = a.ty {
                let Some(n) = self.array(b, a) else { return "0".into() };
                arrays.push(Some(n));
            } else {
                arrays.push(None);
                plain.push(a);
            }
        }
        let v = self.list(b, &plain);
        let key = (g, arrays);
        let n = match self.fns.iter().position(|(k, _)| *k == key) {
            Some(n) => n,
            None => {
                let mut inner = Body::new(f, HashMap::new());
                inner.arrays = key.1.iter().enumerate().filter_map(|(i, a)| Some((i, (*a)?))).collect();
                inner.depth = 1;
                let mut head = Vec::new();
                for (i, (_, t)) in f.params.iter().enumerate().filter(|(_, (_, t))| !matches!(t, Ty::Array(_))) {
                    if !self.has(t, at) {
                        return "0".into();
                    }
                    head.push(format!("p{i}: {}", self.name(t)));
                    inner.line(&format!("v{i} = p{i};"));
                    inner.var(i);
                }
                let before = self.errors.len();
                self.lines(&mut inner, &f.body);
                if self.errors.len() > before {
                    // The error is far from the loop.
                    for d in &mut self.errors[before..] {
                        d.message += &format!(", and a `gpu for` calls `{}`", f.name);
                    }
                    return "0".into();
                }
                let back = if f.ret == Ty::Void { String::new() } else { format!(" -> {}", self.name(&f.ret)) };
                if f.ret != Ty::Void && !matches!(f.body.last(), Some(TStmt::Return(_))) {
                    inner.line(&format!("return {}();", self.name(&f.ret)));
                }
                // Those that it calls came before it.
                let text = format!(
                    "fn f{}({}){back} {{\n{}{}}}\n",
                    self.fns.len(),
                    head.join(", "),
                    inner.vars(self),
                    inner.text
                );
                self.fns.push((key, text));
                self.fns.len() - 1
            }
        };
        format!("f{n}({})", v.join(", "))
    }

    fn builtin(&mut self, b: &mut Body<'a>, what: Builtin, args: &'a [TExpr], e: &'a TExpr) -> String {
        use Builtin as B;
        match what {
            B::ArrayLen => return self.array(b, &args[0]).map_or("0".into(), |a| format!("i32(u.len{a})")),
            // `[a, b].min` makes no array there.
            B::Min | B::Max => {
                if let TKind::Array(items) = &args[0].kind {
                    let v = self.list(b, &items.iter().collect::<Vec<_>>());
                    let is = if what == B::Min { "<" } else { ">" };
                    let mut best = v[0].clone();
                    for x in &v[1..] {
                        let (a, x) = (b.keep(&best), b.keep(x));
                        best = format!("select({a}, {x}, {x} {is} {a})");
                    }
                    return best;
                }
            }
            B::Panic => return "fail()".into(),
            B::Assert => {
                let x = self.expr(b, &args[0]);
                b.line(&format!("if (!{x}) {{ fail(); }}"));
                return String::new();
            }
            _ => {}
        }
        let known = matches!(
            what,
            B::Sqrt
                | B::Abs
                | B::Floor
                | B::Ceil
                | B::Round
                | B::IntToFloat
                | B::FloatToInt
                | B::ToFloat
                | B::Widen
                | B::Narrow
                | B::Math(_)
                | B::Power
        );
        if !known {
            return self.no(
                e.span,
                "the graphics card cannot do this",
                "a turn works on numbers: do the rest after the loop",
            );
        }
        let v = self.list(b, &args.iter().collect::<Vec<_>>());
        let of = &args[0].ty;
        // From a number that is never large, the whole one always has room.
        let (low, high) = bounds(&args[0], &HashMap::new()).unwrap_or((f64::MIN, f64::MAX));
        let fits = |least: i64, most: i64| low >= least as f64 && high <= most as f64;
        let small = fits(-(1 << 30), 1 << 30);
        match what {
            B::Floor if small => format!("i32(floor({}))", v[0]),
            B::Ceil if small => format!("i32(ceil({}))", v[0]),
            B::Round if small => format!("near({})", v[0]),
            B::FloatToInt if small => format!("i32({})", v[0]),
            B::Sqrt => format!("sqrt({})", v[0]),
            B::Abs if of.is_whole() => format!("size({})", v[0]),
            B::Abs => format!("abs({})", v[0]),
            B::Floor => format!("whole(floor({}))", v[0]),
            B::Ceil => format!("whole(ceil({}))", v[0]),
            B::Round => format!("nearest({})", v[0]),
            B::FloatToInt => format!("whole({})", v[0]),
            B::IntToFloat => format!("f32({})", v[0]),
            B::ToFloat if e.ty == Ty::Float16 => format!("quantizeToF16({})", v[0]),
            B::ToFloat | B::Widen => v[0].clone(),
            B::Narrow => match e.ty.ends() {
                Some((0, _)) => format!("({} & 255)", v[0]),
                Some((low, high)) if e.ty != Ty::Int32 && !fits(low, high) => {
                    format!("within({}, {low}, {high})", v[0])
                }
                _ => v[0].clone(),
            },
            B::Power => match args[1].kind {
                TKind::Int(n @ 1..=31) => {
                    let x = b.keep(&v[0]);
                    (1..n).fold(x.clone(), |all, _| format!("mul({all}, {x})"))
                }
                _ => self.no(e.span, "the graphics card cannot do this", "multiply in a loop"),
            },
            B::Math(f) => match *f {
                "sin" | "cos" | "tan" | "asin" | "acos" | "atan" | "sinh" | "cosh" | "tanh" | "exp" | "log"
                | "log2" => {
                    format!("{f}({})", v[0])
                }
                "log10" => format!("(log({}) * 0.4342945)", v[0]),
                "atan2" => format!("atan2({}, {})", v[0], v[1]),
                "hypot" => format!("length(vec2f({}, {}))", v[0], v[1]),
                "pow" => format!("power({}, {})", v[0], v[1]),
                _ => self.no(e.span, format!("the graphics card has no `{f}`"), "compute it from `exp` and `log`"),
            },
            _ => "0".into(),
        }
    }
}

/// The elements that a loop uses in each of its turns, whatever the values: the
/// array, the index, and what stands for the place.
fn always<'a>(lines: &'a [TStmt], see: &mut dyn FnMut(&'a TExpr, &'a TExpr, *const TExpr)) {
    fn value<'a>(e: &'a TExpr, see: &mut dyn FnMut(&'a TExpr, &'a TExpr, *const TExpr)) {
        // The second part of an `and` is not always there, nor what is in an `if`.
        let mut maybe: HashSet<*const TExpr> = HashSet::new();
        let mut skip = |n: Node| {
            if let Node::Expr(e) = n {
                maybe.insert(e);
            }
        };
        walk_expr(e, &mut |n| match n {
            Node::Expr(TExpr { kind: TKind::And(_, x) | TKind::Or(_, x), .. }) => walk_expr(x, &mut skip),
            Node::Expr(TExpr { kind: TKind::Do(lines, _), .. }) => sometimes(lines, &mut skip),
            _ => {}
        });
        walk_expr(e, &mut |n| {
            if let Node::Expr(e) = n
                && let TKind::Index(arr, idx) = &e.kind
                && !maybe.contains(&(e as *const TExpr))
            {
                see(arr, idx, e);
            }
        });
    }
    for s in lines {
        match s {
            TStmt::Set { value: e, .. } | TStmt::Expr(e) => {
                if jumps(e) {
                    return;
                }
                value(e, see);
            }
            TStmt::Store { arr, idx, value: e, path, .. } => {
                if jumps(idx) || jumps(e) {
                    return;
                }
                value(idx, see);
                value(e, see);
                if path.is_empty() {
                    see(arr, idx, &raw const *arr);
                }
            }
            TStmt::ForRange { from, to, body, .. } => {
                value(from, see);
                value(to, see);
                if returns(body) {
                    return;
                }
            }
            TStmt::If { cond, then, els } => {
                if jumps(cond) {
                    return;
                }
                value(cond, see);
                if [then, els].iter().any(|b| b.iter().any(ends)) {
                    return;
                }
            }
            _ => return,
        }
    }
}

/// Do these lines read an array?
fn reads(lines: &[TStmt]) -> bool {
    let mut reads = false;
    walk(lines, &mut |n| reads |= matches!(n, Node::Expr(TExpr { kind: TKind::Index(..), .. })));
    reads
}

/// About how many instructions these lines are, with all the turns of their loops.
/// None for lines that have a call or a long loop, or that leave the turn.
fn cost(lines: &[TStmt]) -> Option<usize> {
    let value = |e: &TExpr| {
        let mut all = Some(0);
        walk_expr(e, &mut |n| {
            if let Node::Expr(e) = n {
                all = match &e.kind {
                    TKind::Call(..) => None,
                    TKind::Do(lines, _) => all.zip(cost(lines)).map(|(a, b)| a + b),
                    _ => all.map(|n| n + 1),
                };
            }
        });
        all
    };
    lines.iter().try_fold(0, |sum, s| {
        let more = match s {
            TStmt::Set { value: e, .. } | TStmt::Expr(e) => value(e)?,
            TStmt::Store { idx, value: e, .. } => value(idx)? + value(e)?,
            TStmt::If { cond, then, els } => value(cond)? + cost(then)? + cost(els)?,
            TStmt::ForRange { from, to, inclusive: false, body, .. } => match (&from.kind, &to.kind) {
                (TKind::Int(from), TKind::Int(to)) if (1..=4).contains(&(to - from)) => {
                    cost(body)? * (to - from) as usize
                }
                _ => return None,
            },
            TStmt::Arena(body) => cost(body)?,
            _ => return None,
        };
        Some(sum + more)
    })
}

/// Shows what these lines only compute in some turns.
fn sometimes<'a>(lines: &'a [TStmt], see: &mut dyn FnMut(Node<'a>)) {
    for s in lines {
        match s {
            TStmt::If { then, els, .. } => [then, els].iter().for_each(|lines| walk(lines, see)),
            TStmt::ForRange { body, .. } | TStmt::ForEach { body, .. } | TStmt::While { body, .. } => walk(body, see),
            TStmt::Arena(body) => sometimes(body, see),
            _ => {}
        }
    }
}

/// Can computing this end the turn of the loop around it, or the function?
fn jumps(e: &TExpr) -> bool {
    let mut any = false;
    walk_expr(e, &mut |n| {
        if let Node::Expr(TExpr { kind: TKind::Do(lines, _), .. }) = n {
            any |= lines.iter().any(ends);
        }
    });
    any
}

/// Two numbers that this one always stays between, when the program says so. It is
/// then never the one that is not a number. `known` has those of some variables.
fn bounds(e: &TExpr, known: &HashMap<usize, Option<Bounds>>) -> Option<Bounds> {
    let of = |e: &TExpr| bounds(e, known);
    let found = match &e.kind {
        TKind::Int(n) => Some((*n as f64, *n as f64)),
        TKind::Float(x) if x.is_finite() => Some((*x, *x)),
        TKind::Var(v) => known.get(v).copied().flatten(),
        TKind::Do(lines, value) => best_of(lines, value, known),
        TKind::Builtin(Builtin::Round | Builtin::Floor | Builtin::Ceil | Builtin::FloatToInt, args) => {
            of(&args[0]).map(|(low, high)| (low.floor(), high.ceil()))
        }
        TKind::Builtin(Builtin::Widen | Builtin::IntToFloat | Builtin::ToFloat, args) => of(&args[0]),
        _ => None,
    };
    found.or_else(|| e.ty.ends().map(|(low, high)| (low as f64, high as f64)))
}
type Bounds = (f64, f64);

/// `[a, b].max` keeps `a`, then `b` if it is larger. So it is `a` when `b` is not
/// a number, and not the other way.
fn best_of(lines: &[TStmt], value: &TExpr, known: &HashMap<usize, Option<Bounds>>) -> Option<Bounds> {
    let mut known = known.clone();
    for s in lines {
        let (var, now) = match s {
            TStmt::Set { var, path, value } if path.is_empty() => (*var, bounds(value, &known)),
            TStmt::If { cond: TExpr { kind: TKind::Bin(op, l, r), .. }, then, els } if els.is_empty() => {
                let ([TStmt::Set { var, path, value }], TKind::Var(best)) = (&then[..], &r.kind) else { return None };
                let same = matches!((&l.kind, &value.kind), (TKind::Var(a), TKind::Var(b)) if a == b);
                if !same || var != best || !path.is_empty() {
                    return None;
                }
                let (low, high) = known.get(var).copied().flatten()?;
                let (least, most) = bounds(value, &known).unwrap_or((f64::NEG_INFINITY, f64::INFINITY));
                let now = match op {
                    BinOp::Gt => (low, high.max(most)),
                    BinOp::Lt => (low.min(least), high),
                    _ => return None,
                };
                (*var, Some(now))
            }
            _ => return None,
        };
        known.insert(var, now);
    }
    bounds(value, &known)
}

/// How many turns a loop may have for its totals of small numbers to fit in 32
/// bits, from what they start with before it. `None` when that is not known.
fn most_turns(here: &[TStmt], body: &[TStmt]) -> Option<i64> {
    let mut sure = HashSet::new();
    walk(body, &mut |n| {
        if let Node::Expr(e) = n {
            sure.insert(&raw const *e);
        }
    });
    // Is it a number that the lines before the loop give?
    let start = |var: usize| {
        for s in here.iter().rev() {
            match s {
                TStmt::Set { var: v, path, value: TExpr { kind: TKind::Int(n), .. } }
                    if *v == var && path.is_empty() =>
                {
                    return Some(n.unsigned_abs());
                }
                _ => {
                    let mut sets = false;
                    walk(std::slice::from_ref(s), &mut |n| sets |= matches!(n, Node::Sets(v, _) if v == var));
                    if sets {
                        return None;
                    }
                }
            }
        }
        None
    };
    let all = sums::find(body, &sure);
    all.iter().try_fold(i32::MAX as i64, |least, t| {
        let room = (i32::MAX as u64).checked_sub(start(t.var)?)?;
        Some(least.min((room / t.most) as i64))
    })
}

/// The variables that a function sets once, and to what.
fn ones(f: &Func) -> HashMap<usize, &TExpr> {
    let (mut sets, mut values) = (HashMap::new(), HashMap::new());
    walk(&f.body, &mut |n| match n {
        Node::Sets(v, _) => *sets.entry(v).or_insert(0) += 1,
        Node::Value(v, e) => drop(values.insert(v, e)),
        _ => {}
    });
    values.retain(|v, _| *v >= f.params.len() && sets[v] == 1);
    values
}

/// Is this number always a multiple of 4? `known` answers for some variables.
fn by_four(e: &TExpr, known: &dyn Fn(usize) -> Option<bool>, ones: &HashMap<usize, &TExpr>) -> bool {
    let four = |e: &TExpr| by_four(e, known, ones);
    match &e.kind {
        TKind::Int(n) => n % 4 == 0,
        TKind::Var(v) => known(*v).unwrap_or_else(|| ones.get(v).is_some_and(|e| four(e))),
        TKind::Bin(BinOp::Mul, l, r) => four(l) || four(r),
        TKind::Bin(BinOp::Add | BinOp::Sub, l, r) => four(l) && four(r),
        _ => false,
    }
}

/// The loops that each turn of the one around them runs.
/// Each one with the lines before it.
fn always_loops(lines: &[TStmt]) -> Vec<(&[TStmt], &TStmt)> {
    let mut out = Vec::new();
    for (i, s) in lines.iter().enumerate() {
        match s {
            TStmt::Set { value: e, .. } | TStmt::Expr(e) if !jumps(e) => {}
            TStmt::Store { idx, value, .. } if !jumps(idx) && !jumps(value) => {}
            TStmt::ForRange { body, .. } if !returns(body) => out.push((&lines[..i], s)),
            TStmt::If { then, els, .. } if ![then, els].iter().any(|b| b.iter().any(ends)) => {}
            _ => break,
        }
    }
    out
}

/// Can this line end the turn of the loop around it, or the function?
fn ends(line: &TStmt) -> bool {
    match line {
        TStmt::Break | TStmt::Next | TStmt::Return(_) => true,
        TStmt::If { then, els, .. } => then.iter().chain(els).any(ends),
        TStmt::Arena(body) => body.iter().any(ends),
        TStmt::ForRange { body, .. } | TStmt::ForEach { body, .. } | TStmt::While { body, .. } => returns(body),
        _ => false,
    }
}
fn returns(lines: &[TStmt]) -> bool {
    lines.iter().any(|s| match s {
        TStmt::Return(_) => true,
        TStmt::If { then, els, .. } => returns(then) || returns(els),
        TStmt::Arena(body) => returns(body),
        TStmt::ForRange { body, .. } | TStmt::ForEach { body, .. } | TStmt::While { body, .. } => returns(body),
        _ => false,
    })
}

/// The variable from outside that this reads, or the field of one.
fn from_outside(b: &Body, e: &TExpr) -> Option<(usize, Vec<usize>)> {
    match &e.kind {
        TKind::Var(v) => b.outside.is_some_and(|own| !own.contains(v)).then(|| (*v, Vec::new())),
        TKind::Field(x, n) => {
            let (v, mut path) = from_outside(b, x)?;
            path.push(*n);
            Some((v, path))
        }
        _ => None,
    }
}

/// The whole numbers of a loop that go by equal steps when its variable counts.
struct Steps<'a> {
    var: usize,
    /// How many times the loop sets each variable.
    set: HashMap<usize, usize>,
    /// What a turn computes once, before it uses it: does it move?
    known: HashMap<usize, bool>,
    once: Vec<(usize, &'a TExpr)>,
}

impl<'a> Steps<'a> {
    fn new(var: usize, body: &'a [TStmt]) -> Steps<'a> {
        let mut set: HashMap<usize, usize> = HashMap::new();
        walk(body, &mut |n| {
            if let Node::Sets(v, _) = n {
                *set.entry(v).or_default() += 1;
            }
        });
        Steps { var, set, known: HashMap::new(), once: Vec::new() }.known(body)
    }

    /// The same with a loop inside, where `var` counts too.
    fn with(&self, var: usize, body: &'a [TStmt]) -> Steps<'a> {
        let (mut set, mut known) = (self.set.clone(), self.known.clone());
        if !set.contains_key(&self.var) {
            known.insert(self.var, true);
        }
        if set.get(&var) == Some(&1) {
            set.remove(&var);
        }
        Steps { var, set, known, once: Vec::new() }.known(body)
    }

    fn known(self, body: &'a [TStmt]) -> Steps<'a> {
        let mut steps = self;
        let mut read = HashSet::new();
        for line in body {
            walk(std::slice::from_ref(line), &mut |n| {
                if let Node::Expr(TExpr { kind: TKind::Var(v), .. }) = n {
                    read.insert(*v);
                }
            });
            if let TStmt::Set { var, path, value } = line
                && path.is_empty()
                && steps.set[var] == 1
                && !read.contains(var)
                && let Some(moves) = steps.moves(value)
            {
                steps.known.insert(*var, moves);
                steps.once.push((*var, value));
            }
        }
        steps
    }

    /// Does it go from a number to the next one?
    fn by_one(&self, e: &TExpr) -> bool {
        let stays = |e: &TExpr| self.moves(e) == Some(false);
        match &e.kind {
            TKind::Var(v) => *v == self.var,
            TKind::Bin(BinOp::Add, l, r) => self.by_one(l) && stays(r) || stays(l) && self.by_one(r),
            TKind::Bin(BinOp::Sub, l, r) => self.by_one(l) && stays(r),
            _ => false,
        }
    }

    /// Not when it changes in another way: with a variable that the loop sets.
    fn moves(&self, e: &TExpr) -> Option<bool> {
        if e.ty != Ty::Int {
            return None;
        }
        let same = |v: &usize| !self.set.contains_key(v);
        match &e.kind {
            TKind::Int(n) => i32::try_from(*n).ok().map(|_| false),
            TKind::Var(v) if *v == self.var => same(v).then_some(true),
            // The variable of the loop around is known, unless it is set.
            TKind::Var(v) => self.known.get(v).copied().or(same(v).then_some(false)),
            TKind::Builtin(Builtin::ArrayLen, of) => matches!(&of[0].kind, TKind::Var(v) if same(v)).then_some(false),
            TKind::Field(x, _) => matches!(&x.kind, TKind::Var(v) if same(v)).then_some(false),
            TKind::Bin(op @ (BinOp::Add | BinOp::Sub | BinOp::Mul), l, r) => match (self.moves(l)?, self.moves(r)?) {
                (true, true) if *op == BinOp::Mul => None,
                (l, r) => Some(l || r),
            },
            // `0...n / 4` is a loop on blocks of 4.
            TKind::Bin(BinOp::Div, l, by) if matches!(by.kind, TKind::Int(1..)) => self.moves(l).filter(|moves| !moves),
            _ => None,
        }
    }
}

fn lanes(on: tiles::On) -> Vec<(usize, usize)> {
    let count = |on: bool| if on { TILE } else { 1 };
    (0..count(on.0)).flat_map(|r| (0..count(on.1)).map(move |c| (r, c))).collect()
}

fn fields(path: &[usize]) -> String {
    path.iter().map(|n| format!(".f{n}")).collect()
}
