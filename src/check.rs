//! Names, types and lifetimes. Everything a program can get wrong before it
//! runs is reported here, with an edit that repairs it when there is one.

use std::collections::{BTreeSet, HashMap};

use crate::ast::*;
use crate::builtins;
use crate::diag::{Diag, Span};
use crate::ir::*;
use crate::source::Sources;
use crate::tests;
use crate::uses::{Kind, Uses};

#[cfg(test)]
pub use library::known;
pub use library::packed;

mod absent;
mod asserts;
mod attempt;
mod blocks;
mod choose;
mod generics;
mod json;
mod keeps;
mod kept;
mod lanes;
mod library;
mod methods;
mod notes;
mod numbers;
mod parallel;
mod show;
mod structs;
mod totals;

const BUILTINS: &[&str] = &[
    "fn",
    "print",
    "len",
    "swap",
    "clock",
    "assert",
    "throw",
    "int",
    "float",
    "exit",
    "input",
    "getenv",
    "hasenv",
    "mkdir_p",
    "assert_not",
    "assert_eq",
    "assert_ne",
    "assert_null",
    "assert_not_null",
    "assert_gt",
    "assert_lt",
    "assert_contains",
    "assert_hash_has_key",
    "assert_raises",
];
const TYPES: &[&str] = &[
    "Int",
    "Float",
    "Bool",
    "String",
    "Float32",
    "Byte",
    "Int8",
    "Int16",
    "Int32",
    "Float16",
    "Float32x8",
    "Floatx4",
    "Array",
    "Hash",
    "Fn",
    "Void",
];

pub fn check(src: &Sources, prog: &Program) -> Result<Module, Vec<Diag>> {
    checked(&mut checker(src, prog), prog, true)
}

/// The same without what the graphics card refuses, which comes from the code
/// that is made for it.
#[cfg(test)]
pub fn check_types(src: &Sources, prog: &Program) -> Result<Module, Vec<Diag>> {
    checked(&mut checker(src, prog), prog, false)
}

/// The same, with what each name stands for. A part of the program can be
/// missing.
pub fn look(src: &Sources, prog: &Program) -> (Uses, Result<Module, Vec<Diag>>) {
    let mut c = checker(src, prog);
    c.notes = Some(notes::Notes::default());
    c.note_declarations(prog);
    let module = checked(&mut c, prog, true);
    (c.notes.take().unwrap_or_default().done(), module)
}

fn checker<'a>(src: &'a Sources, prog: &'a Program) -> Checker<'a> {
    Checker {
        src,
        fns: &prog.fns,
        generics: HashMap::new(),
        decls: &prog.structs,
        made: HashMap::new(),
        unfilled: BTreeSet::new(),
        asked: None,
        wrong: HashMap::new(),
        endless: BTreeSet::new(),
        growing: Vec::new(),
        versions: Vec::new(),
        current: None,
        structs: Vec::new(),
        struct_names: Names::default(),
        sigs: Vec::new(),
        sig_names: Names::default(),
        methods: HashMap::new(),
        consts: HashMap::new(),
        diags: Vec::new(),
        vars: Vec::new(),
        scopes: Vec::new(),
        level: 1,
        loops: Vec::new(),
        ret: Ty::Void,
        ret_ok: false,
        in_test: false,
        pack: None,
        keeps: keeps::Keeps::default(),
        kept: kept::Keeping::default(),
        known: BTreeSet::new(),
        give: None,
        turn: None,
        notes: None,
        calls: Vec::new(),
        effects: Effects::default(),
    }
}

fn checked(c: &mut Checker, prog: &Program, card: bool) -> Result<Module, Vec<Diag>> {
    c.declare(prog);
    let mut first: HashMap<usize, Func> = HashMap::new();
    for i in c.makers() {
        let f = c.function(i, &prog.fns[i]);
        c.now_kept(i, f.keeps.last().map_or(Ty::Error, |(var, _)| f.vars[*var].ty.clone()));
        first.insert(i, f);
    }
    let mut fns = Vec::new();
    for (i, f) in prog.fns.iter().enumerate() {
        fns.push(first.remove(&i).unwrap_or_else(|| c.with_unknown(f, |c| c.function(i, f))));
    }
    let main = c.main(&prog.main);
    c.versions(&mut fns);
    c.check_keeps();
    c.check_kept(&fns);
    fns.push(main);
    c.too_many();
    if !c.diags.is_empty() {
        c.diags.sort_by_key(|d| d.span.start);
        return Err(std::mem::take(&mut c.diags));
    }
    spread_effects(&mut fns);
    find_recursion(&mut fns);
    let m = Module { structs: std::mem::take(&mut c.structs), fns };
    let mut errs = check_pure(&m);
    errs.extend(crate::writes::races(&m));
    if card {
        errs.extend(crate::card::refused(&m));
    }
    if errs.is_empty() {
        return Ok(m);
    }
    // The versions of a function have the same ones.
    errs.sort_by_key(|d| d.span.start);
    errs.dedup_by(|a, b| a.span == b.span && a.message == b.message);
    Err(errs)
}

/// Refuse external side effects and parameter/field mutations in any function declared `pure`.
fn check_pure(m: &Module) -> Vec<Diag> {
    let details = crate::writes::details(m);
    let mut seen = BTreeSet::new();
    let mut errs = Vec::new();
    for (i, f) in m.fns.iter().enumerate() {
        if !f.pure {
            continue;
        }
        let e = f.effects;
        let mut what = Vec::new();
        if e.prints {
            what.push("prints");
        }
        if e.reads_system {
            what.push("reads the system");
        }
        if e.changes_system {
            what.push("changes the system");
        }
        if e.keeps {
            what.push("uses `keep` state");
        }
        if e.calls_c {
            what.push("calls C (`extern`)");
        }
        let field_mut = f.method.as_ref().is_some_and(|me| !me.changes.is_empty());
        let written_at = details[i].iter().find_map(|d| match d {
            Some((span, false)) => Some(*span),
            _ => None,
        });
        let lost_info = details[i].iter().enumerate().find_map(|(p, d)| match d {
            Some((span, true)) => Some((*span, matches!(f.params[p].1, Ty::Array(_)))),
            _ => None,
        });
        if written_at.is_some() || field_mut {
            what.push("changes what it receives");
        }
        let name = f.made_from.map_or(f.name.as_str(), |orig| m.fns[orig].name.as_str());
        if !what.is_empty() {
            if seen.insert((f.head.start, f.head.end)) {
                let at = if what.len() == 1 && what[0] == "changes what it receives" {
                    written_at.unwrap_or(f.head)
                } else {
                    f.head
                };
                let msg = format!("`{name}` is marked `pure`, but it {}", what.join(", "));
                errs.push(Diag::new("E0218", at, msg).help("remove `pure`, or move the side effect to its caller"));
            }
        } else if let Some((at, is_array)) = lost_info
            && seen.insert((f.head.start, f.head.end))
        {
            let msg = format!("`{name}` is marked `pure`, and puts a received value where Zeus cannot follow it");
            let help = if is_array {
                "copy it with `.slice(0, x.length)` before storing it, or remove `pure`"
            } else {
                "copy it before storing it, or remove `pure`"
            };
            errs.push(Diag::new("E0218", at, msg).help(help));
        }
    }
    errs
}

/// A function has the effects of everything it calls.
fn spread_effects(fns: &mut [Func]) {
    loop {
        let mut changed = false;
        for i in 0..fns.len() {
            let mut e = fns[i].effects;
            for &j in &fns[i].calls {
                let o = fns[j].effects;
                e.prints |= o.prints;
                e.allocates |= o.allocates;
                e.calls_c |= o.calls_c;
                e.reads_system |= o.reads_system;
                e.changes_system |= o.changes_system;
                e.shortens |= o.shortens;
                e.keeps |= o.keeps;
            }
            changed |= e != fns[i].effects;
            fns[i].effects = e;
        }
        if !changed {
            return;
        }
    }
}

fn find_recursion(fns: &mut [Func]) {
    // Most functions cannot come back to themselves, and go first: those that only
    // call such functions.
    let mut may = vec![true; fns.len()];
    let mut more = true;
    while std::mem::take(&mut more) {
        // A function is often after those that it calls, or before.
        for i in (0..fns.len()).chain((0..fns.len()).rev()) {
            if may[i] && !fns[i].calls.iter().any(|&j| may[j]) {
                may[i] = false;
                more = true;
            }
        }
    }
    // The last function that looked at each one.
    let mut seen = vec![usize::MAX; fns.len()];
    for i in (0..fns.len()).filter(|&i| may[i]) {
        let mut next = fns[i].calls.clone();
        while let Some(j) = next.pop() {
            if may[j] && std::mem::replace(&mut seen[j], i) != i {
                next.extend(&fns[j].calls);
            }
        }
        fns[i].recursive = seen[i] == i;
    }
}

/// Is it only for the file that declares it?
fn is_private(name: &str, kind: FnKind) -> bool {
    match kind {
        FnKind::Normal => name.starts_with(['_', '(']),
        FnKind::Keep => name.starts_with(&maker("_")),
        _ => false,
    }
}

struct Sig {
    /// `Type.name` for a method, which no call to a function can write.
    name: String,
    /// Its name starts with `_`, and C does not know it.
    private: bool,
    params: Vec<(String, Ty)>,
    ret: Ty,
    name_span: Span,
    generic: bool,
    /// The type it is a method of.
    owner: Option<Ty>,
    /// The fields of its value that it may write.
    changes: BTreeSet<usize>,
    /// What it returns with these fields.
    packed: Ty,
}

enum Place {
    Var(usize, Vec<usize>, Ty),
    Elem(TExpr, TExpr, Vec<usize>, Ty),
    Bad,
}

/// Where the declarations of each name are in a list, in their order. A program of
/// 500,000 lines has too many of them to go through the list each time.
#[derive(Default)]
struct Names(HashMap<String, Vec<usize>>);

impl Names {
    fn add(&mut self, name: &str, at: usize) {
        match self.0.get_mut(name) {
            Some(all) => all.push(at),
            None => drop(self.0.insert(name.to_string(), vec![at])),
        }
    }
    fn of(&self, name: &str) -> &[usize] {
        self.0.get(name).map_or(&[], |all| all)
    }
}

struct Checker<'a> {
    src: &'a Sources,
    fns: &'a [FnDecl],
    /// The types behind the names of the current generic function.
    generics: HashMap<String, Ty>,
    versions: Vec<generics::Version>,
    /// The version being checked.
    current: Option<usize>,
    structs: Vec<Struct>,
    struct_names: Names,
    decls: &'a [StructDecl],
    /// The structs made for a use, such as `Stack<Int>`, by declaration and
    /// types.
    made: HashMap<(usize, Vec<Ty>), usize>,
    /// Those that have no fields yet.
    unfilled: BTreeSet<usize>,
    /// While the declarations are read: the structs that they use, and where.
    asked: Option<Vec<(usize, Span)>>,
    /// Why a struct does not work with its types.
    wrong: HashMap<usize, (String, String)>,
    /// The declarations that have no end, and those among them that grow.
    endless: BTreeSet<usize>,
    growing: Vec<usize>,
    sigs: Vec<Sig>,
    sig_names: Names,
    /// The methods of each type, as places in `sigs`.
    methods: HashMap<Ty, HashMap<String, usize>>,
    /// By name: two files can have a private one of the same name.
    consts: HashMap<String, Vec<(Span, TExpr)>>,
    diags: Vec<Diag>,
    // The function being checked.
    vars: Vec<Var>,
    scopes: Vec<HashMap<String, usize>>,
    level: usize,
    /// The loops around, and whether a `break` leaves them.
    loops: Vec<bool>,
    ret: Ty,
    ret_ok: bool,
    /// These are the lines of a test, which gives no value.
    in_test: bool,
    pack: Option<methods::Packed>,
    keeps: keeps::Keeps,
    kept: kept::Keeping,
    /// The variables of a type such as `Int?` that hold a value here.
    known: BTreeSet<usize>,
    /// Where the value of the block around goes.
    give: Option<blocks::Give>,
    /// How deep the parallel loop around is.
    turn: Option<usize>,
    /// What an editor asks. Nothing else needs it.
    notes: Option<notes::Notes>,
    calls: Vec<usize>,
    effects: Effects,
}

impl Checker<'_> {
    // ---- small helpers ------------------------------------------------------

    fn err(&mut self, d: Diag) {
        self.diags.push(d);
    }
    fn name(&self, t: &Ty) -> String {
        let name = ty_name(&self.structs, t);
        // A type that a call will decide has a name in the source.
        match self.generics.iter().next() {
            Some((n, Ty::Error)) if self.generics.len() == 1 => name.replace(UNKNOWN, n),
            _ => name.replace(UNKNOWN, "?"),
        }
    }
    fn text(&self, s: Span) -> &str {
        self.src.slice(s)
    }
    fn bad(&self, span: Span) -> TExpr {
        TExpr { kind: TKind::Error, ty: Ty::Error, reg: Region::NONE, span }
    }

    /// Does a value of this type point at memory?
    fn refs(&self, t: &Ty) -> bool {
        match t {
            Ty::Str | Ty::Array(_) | Ty::Hash(..) => true,
            Ty::Struct(i) => self.structs[*i].fields.iter().any(|(_, t)| self.refs(t)),
            Ty::Opt(t) => self.refs(t),
            _ => false,
        }
    }
    /// Can a reference be stored through a value of this type?
    fn holds_refs(&self, t: &Ty) -> bool {
        match t {
            Ty::Array(t) => self.refs(t),
            Ty::Hash(k, v) => self.refs(k) || self.refs(v),
            Ty::Struct(i) => self.structs[*i].fields.iter().any(|(_, t)| self.holds_refs(t)),
            Ty::Opt(t) => self.holds_refs(t),
            _ => false,
        }
    }
    /// A typed expression, whose region is cut down to what its type can reach.
    fn mk(&self, kind: TKind, ty: Ty, reg: Region, span: Span) -> TExpr {
        let hi = if self.refs(&ty) { reg.hi } else { 0 };
        let lo = if self.holds_refs(&ty) { reg.lo } else { usize::MAX };
        TExpr { kind, ty, reg: Region { lo, hi }, span }
    }
    fn plain(&self, kind: TKind, ty: Ty, span: Span) -> TExpr {
        TExpr { kind, ty, reg: Region::NONE, span }
    }
    fn fresh(&self) -> Region {
        Region { lo: self.level, hi: self.level }
    }

    fn lookup(&self, name: &str) -> Option<usize> {
        self.scopes.iter().rev().find_map(|s| s.get(name).copied())
    }
    fn new_var(&mut self, name: &str, ty: Ty, reg: Region, set_by: SetBy) -> usize {
        self.vars.push(Var { name: name.to_string(), ty, reg, set_by, at: Span::default() });
        self.vars.len() - 1
    }
    /// `at` is where the program gives it this name.
    fn bind(&mut self, name: &str, at: Span, ty: Ty, reg: Region, set_by: SetBy) -> usize {
        let v = self.new_var(name, ty, reg, set_by);
        self.vars[v].at = at;
        self.note_variable(v, at);
        if let Some(s) = self.scopes.last_mut() {
            s.insert(name.to_string(), v);
        }
        v
    }
    fn read(&self, v: usize, span: Span) -> TExpr {
        self.note_variable(v, span);
        let Var { ty, reg, .. } = &self.vars[v];
        // Only nil so far, but a loop may come back here with an array.
        let lo = if reg.lo == usize::MAX { 0 } else { reg.lo };
        self.mk(TKind::Var(v), ty.clone(), Region { lo, ..*reg }, span)
    }

    // ---- names of other files -----------------------------------------------

    /// Can the code at `from` use what is declared at `decl`?
    fn sees(&self, from: Span, decl: Span, private: bool) -> bool {
        let (a, b) = (self.src.file(from.start), self.src.file(decl.start));
        a == b || !private && self.src.files[a].imports.contains(&b)
    }
    fn add_struct(&mut self, s: Struct) -> usize {
        self.struct_names.add(&s.name, self.structs.len());
        self.structs.push(s);
        self.structs.len() - 1
    }
    fn add_sig(&mut self, s: Sig) -> usize {
        self.sig_names.add(&s.name, self.sigs.len());
        self.sigs.push(s);
        self.sigs.len() - 1
    }
    /// The functions of this name, in any file.
    fn sigs_named(&self, name: &str) -> impl Iterator<Item = &Sig> {
        self.sig_names.of(name).iter().map(|f| &self.sigs[*f])
    }
    fn constant(&self, name: &str, from: Span) -> Option<&TExpr> {
        let private = name.starts_with('_');
        let (decl, e) = self.consts.get(name)?.iter().find(|(decl, _)| self.sees(from, *decl, private))?;
        self.note(from, name, Kind::Constant, *decl);
        Some(e)
    }
    fn struct_named(&self, name: &str, from: Span) -> Option<usize> {
        let s = *self.struct_names.of(name).iter().find(|s| self.sees(from, self.structs[**s].span, false))?;
        self.note_struct(s, from);
        Some(s)
    }
    /// Reports a name that exists, but not for the file that uses it.
    fn out_of_sight(&mut self, name: &str, from: Span, decl: Span, private: bool) {
        let (a, b) = (self.src.file(from.start), self.src.file(decl.start));
        let file = &self.src.files[b].path;
        self.err(if private {
            Diag::new("E0201", from, format!("`{name}` is private to {file}"))
                .help("a name that starts with `_` is only for the file that declares it")
        } else {
            Diag::new("E0201", from, format!("`{name}` is in {file}, which this file does not import"))
                .help(format!("add `import \"{}\"`", self.src.route(a, b)))
        });
    }
    /// Reports a second declaration of a name.
    fn twice(&mut self, what: String, at: Span, first: Span) {
        let (file, line, _) = self.src.at(first.start);
        let first = format!("the other one is at {}:{line}", file.path);
        self.err(Diag::new("E0207", at, what).help(first));
    }

    // ---- declarations -------------------------------------------------------

    /// The constants, each after those that its value uses.
    fn constants<'p>(&mut self, all: &'p [ConstDecl]) -> Vec<&'p ConstDecl> {
        let named: Vec<(&str, Span, &Expr)> = all.iter().map(|c| (c.name.as_str(), c.name_span, &c.value)).collect();
        let mut out = Vec::new();
        for next in self.in_order(&named) {
            match next {
                Ok(i) => out.push(&all[i]),
                Err(i) => self.keep_constant(&all[i], self.bad(all[i].value.span)),
            }
        }
        out
    }

    /// Names with their values, each after those that its value uses. Reports
    /// those that need themselves, as errors here.
    fn in_order(&mut self, all: &[(&str, Span, &Expr)]) -> Vec<Result<usize, usize>> {
        let mut named: HashMap<&str, Vec<usize>> = HashMap::new();
        for (i, (name, ..)) in all.iter().enumerate() {
            named.entry(name).or_default().push(i);
        }
        let mut waits: Vec<BTreeSet<usize>> = Vec::new();
        for (_, _, value) in all {
            let mut uses = BTreeSet::new();
            visit_expr(value, &mut |part| {
                if let Part::Expr(Expr { kind: ExprKind::Name(n), span }) = part {
                    let here = |i: &&usize| self.sees(*span, all[**i].1, n.starts_with('_'));
                    uses.extend(named.get(n.as_str()).into_iter().flatten().find(here));
                }
            });
            waits.push(uses);
        }
        let mut used: Vec<Vec<usize>> = vec![Vec::new(); all.len()];
        for (i, uses) in waits.iter().enumerate() {
            uses.iter().for_each(|u| used[*u].push(i));
        }
        let mut left: BTreeSet<usize> = (0..all.len()).collect();
        let mut ready: BTreeSet<usize> = left.iter().copied().filter(|i| waits[*i].is_empty()).collect();
        let mut out = Vec::new();
        while let Some(&first) = left.first() {
            let next = ready.pop_first();
            let i = next.unwrap_or_else(|| {
                // Each one waits for another: that leads to one that waits for itself.
                let i = left.iter().fold(first, |i, _| *waits[i].first().expect("it waits"));
                let msg = format!("the value of `{}` needs itself", all[i].0);
                self.err(Diag::new("E0210", all[i].2.span, msg));
                i
            });
            left.remove(&i);
            out.push(next.ok_or(i));
            for u in &used[i] {
                waits[*u].remove(&i);
                if waits[*u].is_empty() && left.contains(u) {
                    ready.insert(*u);
                }
            }
        }
        out
    }

    fn keep_constant(&mut self, c: &ConstDecl, value: TExpr) {
        let here = self.src.file(c.name_span.start);
        let same = self.consts.entry(c.name.clone()).or_default();
        let seen = |s: &Span| !c.name.starts_with('_') || self.src.file(s.start) == here;
        let first = same.iter().map(|(s, _)| *s).find(seen);
        same.push((c.name_span, value));
        if let Some(first) = first {
            self.twice(format!("`{}` is declared twice", c.name), c.name_span, first);
        }
    }

    fn declare(&mut self, prog: &Program) {
        for s in &prog.structs {
            if TYPES.contains(&s.name.as_str()) {
                self.err(Diag::new("E0207", s.name_span, format!("the type `{}` already exists", s.name)));
            } else if let Some(first) = self.struct_names.of(&s.name).first().map(|o| self.structs[*o].span) {
                self.twice(format!("the type `{}` already exists", s.name), s.name_span, first);
            } else if !s.name.starts_with(|c: char| c.is_ascii_uppercase()) {
                let what = if s.variants.is_some() { "an enum" } else { "a struct" };
                let msg = format!("the name of {what} starts with a capital letter");
                self.err(Diag::new("E0207", s.name_span, msg));
            }
            // The types of `struct Stack<T>` are not known in its declaration.
            let (name, generics) = (s.name.clone(), s.generics.iter().map(|(n, _)| n.clone()).collect::<Vec<_>>());
            let (open, types) = (!generics.is_empty(), vec![Ty::Error; generics.len()]);
            let of = open.then_some((self.structs.len(), types));
            self.add_struct(Struct { name, generics, of, open, span: s.span, ..Struct::default() });
        }
        self.fill_structs();
        for c in self.constants(&prog.consts) {
            let e = self.expr(&c.value, None);
            let known = compute(&e);
            match known {
                Err(Some(why)) => self.err(Diag::new("E0210", c.value.span, why)),
                Err(None) if e.ty != Ty::Error => {
                    let d = Diag::new("E0210", c.value.span, "a constant is a literal, or arithmetic on literals");
                    self.err(d.help("use a function for a value computed while the program runs"));
                }
                _ => {}
            }
            let value = match known {
                Ok(kind) => TExpr { kind, ..e },
                Err(_) => self.bad(e.span),
            };
            self.keep_constant(c, value);
        }
        for f in &prog.fns {
            self.generic_names(f);
            let (params, ret) = self.with_unknown(f, |c| c.shape(f));
            let owner = self.owner(f);
            let private = is_private(&f.name, f.kind);
            let here = self.src.file(f.name_span.start);
            let name = f.owner.as_ref().map_or(f.name.clone(), |(owner, _)| format!("{owner}.{}", f.name));
            let clash = |s: &&Sig| !(private && s.private && self.src.file(s.name_span.start) != here);
            let first = self.sigs_named(&name).find(clash).map(|s| s.name_span);
            if let Some(owner) = &owner
                && self.method_name(f, owner)
            {
                self.methods.entry(owner.clone()).or_default().entry(f.name.clone()).or_insert(self.sigs.len());
            }
            if f.owner.is_none() && BUILTINS.contains(&f.name.as_str()) {
                self.err(Diag::new("E0207", f.name_span, format!("`{}` is built in", f.name)));
            } else if let Some(first) = first {
                let what = if f.kind == FnKind::Keep { "declared" } else { "defined" };
                self.twice(format!("`{}` is {what} twice", self.text(f.name_span)), f.name_span, first);
            }
            let of_c = matches!(f.kind, FnKind::Export | FnKind::Extern);
            if of_c && f.name.ends_with('?') {
                self.err(Diag::new("E0207", f.name_span, "a name in C cannot have a `?`"));
            }
            if f.kind == FnKind::Export && matches!(f.name.as_str(), "error" | "free") {
                self.err(Diag::new("E0207", f.name_span, format!("every library already exports `{}`", f.name)));
            }
            if of_c {
                self.c_types(f, &params, &ret);
            }
            let (generic, name_span) = (!f.generics.is_empty(), f.name_span);
            let (changes, packed) = (BTreeSet::new(), ret.clone());
            self.add_sig(Sig { name, private, params, ret, name_span, generic, owner, changes, packed });
        }
        self.changes(&prog.fns);
        for i in 0..self.sigs.len() {
            let s = &self.sigs[i];
            if !s.changes.is_empty() {
                let (owner, changes, name, ret) = (s.owner.clone(), s.changes.clone(), s.name.clone(), s.ret.clone());
                self.sigs[i].packed = self.packed(owner.as_ref(), &changes, &name, &ret, self.sigs[i].name_span);
            }
        }
    }

    /// The types that can cross to C.
    fn c_types(&mut self, f: &FnDecl, params: &[(String, Ty)], ret: &Ty) {
        let scalar = |t: &Ty| t.is_number() && *t != Ty::Float16 || matches!(t, Ty::Bool | Ty::Error);
        let export = f.kind == FnKind::Export;
        for (p, (_, t)) in f.params.iter().zip(params) {
            let ok = scalar(t) || export && (*t == Ty::Str || matches!(t, Ty::Array(t) if scalar(t)));
            if !ok {
                let what = if export { "numbers, Bool, String and arrays of numbers" } else { "numbers and Bool" };
                let msg = format!("`{}` cannot cross to C", self.name(t));
                let help = match t {
                    Ty::Float16 => "C has no type for it everywhere: take a `Float32`".to_string(),
                    Ty::Array(t) if **t == Ty::Float16 => {
                        "C has no type for its items everywhere: take a `Float32[]`".to_string()
                    }
                    _ => format!("the types allowed here are {what}"),
                };
                self.err(Diag::new("E0211", p.ty.span(), msg).help(help));
            }
        }
        let ok =
            scalar(ret) || *ret == Ty::Void || export && (*ret == Ty::Str || matches!(ret, Ty::Array(t) if scalar(t)));
        if let (false, Some(t)) = (ok, &f.ret) {
            let msg = format!("`{}` cannot be returned to C", self.name(ret));
            let what = if export { "a number, a Bool, a String or an array of numbers" } else { "a number or a Bool" };
            self.err(Diag::new("E0211", t.span(), msg).help(format!("a function can return {what} here")));
        }
    }

    fn ty(&mut self, t: &TypeExpr) -> Ty {
        match t {
            TypeExpr::Array(t, _) => Ty::Array(Box::new(self.ty(t))),
            TypeExpr::Opt(t, _) => Ty::opt(self.ty(t)),
            TypeExpr::Fn(_, _, span) => {
                let msg = "a block is not a value: only the parameter of a function can have this type";
                self.err(Diag::new("E0201", *span, msg));
                Ty::Error
            }
            TypeExpr::Hash(k, v, span) => {
                self.known_type("Hash", Span::new(span.start, span.start + 4));
                let key = self.ty(k);
                self.key_type(&key, k.span());
                Ty::Hash(Box::new(key), Box::new(self.ty(v)))
            }
            TypeExpr::Of(n, at, types, span) => self.applied(n, *at, types, *span),
            TypeExpr::Name(n, span) => match self.known_type(n, *span) {
                "Int" => Ty::Int,
                "Float" => Ty::Float,
                "Float32" => Ty::Float32,
                "Bool" => Ty::Bool,
                "Byte" => Ty::Byte,
                "Int8" => Ty::Int8,
                "Int16" => Ty::Int16,
                "Int32" => Ty::Int32,
                "Float16" => Ty::Float16,
                "Float32x8" => Ty::Float32x8,
                "Floatx4" => Ty::Floatx4,
                "String" => Ty::Str,
                "Hash" => {
                    let msg = "a hash says the types of its keys and of its values";
                    self.err(Diag::new("E0201", *span, msg).help("write it as `Hash<String, Int>`"));
                    Ty::Error
                }
                _ => {
                    if let Some(t) = self.generics.get(n) {
                        let t = t.clone();
                        self.note_named(n, *span);
                        return t;
                    }
                    if let Some(i) = self.struct_named(n, *span) {
                        if self.structs[i].generics.is_empty() {
                            return Ty::Struct(i);
                        }
                        self.no_types(i, *span);
                        return Ty::Error;
                    }
                    self.no_type(n, &TYPES[..12], *span);
                    Ty::Error
                }
            },
        }
    }

    fn no_type(&mut self, name: &str, others: &[&str], span: Span) {
        self.offer_types(name, span);
        if let Some(s) = self.struct_names.of(name).first() {
            return self.out_of_sight(name, span, self.structs[*s].span, false);
        }
        let written = |s: &&Struct| !s.name.contains(['.', '<']) && self.sees(span, s.span, false);
        let seen = self.structs.iter().filter(written).map(|s| s.name.clone());
        let near = nearest(name, others.iter().map(|s| s.to_string()).chain(seen));
        self.unknown("E0201", span, format!("there is no type `{name}`"), near);
    }

    fn key_type(&mut self, t: &Ty, span: Span) {
        if !matches!(t, Ty::Int | Ty::Str | Ty::Error) {
            let msg = format!("{} cannot be a key", self.name(t));
            self.err(Diag::new("E0202", span, msg).help("a key is an Int or a String"));
        }
    }

    fn unknown(&mut self, code: &'static str, span: Span, msg: String, near: Option<String>) {
        let mut d = Diag::new(code, span, msg);
        if let Some(n) = near {
            d = d.help(format!("did you mean `{n}`?")).fix(span, n, false);
        }
        self.err(d);
    }

    fn enter(&mut self, ret: Ty, ret_ok: bool) {
        self.vars.clear();
        self.known.clear();
        self.scopes = vec![HashMap::new()];
        self.level = 1;
        self.loops.clear();
        self.ret = ret;
        self.ret_ok = ret_ok;
        self.calls.clear();
        self.effects = Effects::default();
    }

    fn function(&mut self, i: usize, f: &FnDecl) -> Func {
        let (params, ret) = (self.sigs[i].params.clone(), self.sigs[i].ret.clone());
        self.enter(ret.clone(), true);
        self.in_test = tests::is_test(&f.name);
        for (p, (name, ty)) in f.params.iter().zip(&params) {
            if self.lookup(name).is_some() {
                self.err(Diag::new("E0207", p.span, format!("the parameter `{name}` is declared twice")));
            }
            let block = matches!(ty, Ty::Fn(..));
            self.effects.runs_block |= block;
            let set_by = if block { SetBy::Loop } else { SetBy::Caller };
            self.bind(name, p.span, ty.clone(), Region { lo: 0, hi: 1 }, set_by);
        }
        self.receive(i);
        self.keeps.here = Some(i);
        self.bind_kept(f);
        // One of the compiler has no error to find before a call decides its types.
        let later = self.current.is_none() && self.is_own(f.span);
        let mut src = if later { Vec::new() } else { f.body.clone() };
        if ret != Ty::Void {
            return_last(&mut src);
        }
        let mut body = self.block(&src);
        self.pack_at_end(&mut body, f.span);
        if !later && f.kind != FnKind::Extern && ret != Ty::Void && ret != Ty::Error && !returns(&body) {
            let msg = format!("`{}` can end without returning its {}", f.name, self.name(&ret));
            self.err(
                Diag::new("E0205", self.sigs[i].name_span, msg)
                    .help("every path must end with a value: an `if` needs an `else`, or put the value after it"),
            );
        }
        self.effects.calls_c |= f.kind == FnKind::Extern;
        let mut params = params;
        let (owner, gives) = (self.sigs[i].owner.clone(), self.sigs[i].packed.clone());
        let changes = self.sigs[i].changes.iter().filter_map(|c| match &owner {
            Some(Ty::Struct(s)) => Some(self.structs[*s].fields[*c].0.clone()),
            _ => None,
        });
        let method = owner.as_ref().map(|_| Method { changes: changes.collect(), ret });
        params.extend(owner.map(|t| ("self".to_string(), t)));
        let name = self.sigs[i].name.clone();
        let mut keeps = std::mem::take(&mut self.kept.here);
        if f.kind == FnKind::Keep {
            // Its own is the last variable: the value may have others, in blocks.
            keeps.extend(body.iter().filter_map(|s| match s {
                TStmt::Set { var, .. } => Some((*var, i)),
                _ => None,
            }));
        }
        let mut out = self.leave(&name, f.kind, params, gives, body, f.span);
        out.pure = f.pure;
        out.keeps = keeps;
        out.method = method;
        out.generic = self.sigs[i].generic;
        out.head = f.head;
        out
    }

    fn main(&mut self, stmts: &[Stmt]) -> Func {
        self.enter(Ty::Void, false);
        self.in_test = false;
        self.pack = None;
        self.keeps.here = None;
        self.kept.host = false;
        let body = self.block(stmts);
        let span = stmts.first().map_or(Span::default(), |s| s.span);
        self.leave("main", FnKind::Normal, Vec::new(), Ty::Void, body, span)
    }

    fn leave(
        &mut self,
        name: &str,
        kind: FnKind,
        params: Vec<(String, Ty)>,
        ret: Ty,
        body: Vec<TStmt>,
        span: Span,
    ) -> Func {
        self.calls.sort_unstable();
        self.calls.dedup();
        self.note_types();
        let file = self.src.file(span.start);
        let private = is_private(name, kind) && !name.starts_with('(') && file > 0;
        Func {
            name: name.to_string(),
            // A test has its title between quotes.
            symbol: if private { format!("{file}.{name}") } else { name.replace('\\', "\\5C").replace('"', "\\22") },
            kind,
            pure: false,
            keeps: Vec::new(),
            generic: false,
            made_from: None,
            method: None,
            params,
            ret,
            vars: std::mem::take(&mut self.vars),
            body,
            calls: std::mem::take(&mut self.calls),
            recursive: false,
            effects: self.effects,
            span,
            head: span,
        }
    }

    // ---- statements ---------------------------------------------------------

    fn block(&mut self, stmts: &[Stmt]) -> Vec<TStmt> {
        self.scopes.push(HashMap::new());
        let mut out = Vec::new();
        for s in stmts {
            self.stmt(s, &mut out);
        }
        self.scopes.pop();
        out
    }

    /// The body of a loop. What it learns ends with it.
    fn body(&mut self, stmts: &[Stmt]) -> Vec<TStmt> {
        self.forget(stmts);
        self.loops.push(false);
        let b = self.knowing(BTreeSet::new(), |c| c.block(stmts));
        self.loops.pop();
        b
    }

    fn cond(&mut self, e: &Expr) -> TExpr {
        let t = self.expr(e, Some(&Ty::Bool));
        self.want_bool(t)
    }

    fn want_bool(&mut self, t: TExpr) -> TExpr {
        let t = self.present(t);
        if !matches!(t.ty, Ty::Bool | Ty::Error) {
            let msg = format!("a condition is a Bool, and this is {}", self.name(&t.ty));
            self.err(Diag::new("E0202", t.span, msg).help("compare it, as in `n != 0` or `xs.length > 0`"));
            return self.bad(t.span);
        }
        t
    }

    fn stmt(&mut self, s: &Stmt, out: &mut Vec<TStmt>) {
        match &s.kind {
            StmtKind::Let { name, name_span, ty, value } => {
                let ty = ty.as_ref().map(|t| self.ty(t));
                if self.lookup(name).is_some() {
                    self.err(
                        Diag::new("E0207", *name_span, format!("`{name}` already exists here"))
                            .help("drop `let` to assign it, or choose another name"),
                    );
                    return;
                }
                let value = self.value(value, ty.as_ref());
                let there = !matches!(value.ty, Ty::Opt(_));
                let value = match &ty {
                    Some(t) => self.coerce(value, t),
                    None => value,
                };
                out.push(self.declare_var((name, *name_span), value, there));
            }
            StmtKind::Assign { target, op, value } => self.assign(target, *op, value, out),
            StmtKind::Expr(e) => {
                let t = self.expr(e, None);
                let runs = matches!(t.kind, TKind::Call(..) | TKind::CallBlock(..) | TKind::Builtin(..) | TKind::Error);
                let asserts = matches!(&e.kind, ExprKind::Call { name, .. } if asserts::is_assert(name));
                let runs = runs || asserts || self.changes_something(&t) || self.is_own(e.span);
                if !runs {
                    let mut d = Diag::new("E0208", e.span, "this value is never used");
                    d = d.help(if self.in_test {
                        "say what it must be: `assert_eq(value, …)`"
                    } else if self.ret_ok && self.ret == Ty::Void {
                        "to return it, declare the function's type: `def name(…) -> Type`"
                    } else {
                        "assign it, or remove the line"
                    });
                    self.err(d);
                }
                out.push(TStmt::Expr(t));
            }
            StmtKind::If { cond, then, els } => {
                let cond = self.cond(cond);
                let (then, els) = self.branches(&cond, then, els);
                out.push(TStmt::If { cond, then, els });
            }
            StmtKind::Match { on, arms } => self.matching(on, arms, s.span, out),
            StmtKind::Group(body) => {
                let body = self.block(body);
                out.extend(body);
            }
            StmtKind::While { cond, body } => {
                // The condition is read again after each turn.
                self.forget(std::slice::from_ref(s));
                let cond = self.cond(cond);
                let (yes, no) = self.facts(&cond);
                self.loops.push(false);
                let body = self.knowing(yes, |c| c.block(body));
                let breaks = self.loops.pop() == Some(true);
                if !breaks {
                    self.known.extend(no);
                }
                out.push(TStmt::While { cond, body, breaks });
            }
            StmtKind::ForRange { by, var, from, to, inclusive, body } => {
                let from = self.typed(from, &Ty::Int);
                let to = self.typed(to, &Ty::Int);
                if *by != By::One {
                    let header = Span::new(s.span.start, to.span.end.max(s.span.start));
                    return self.parallel(*by, (&var.0, var.1), (from, to, *inclusive), body, header, out);
                }
                self.scopes.push(HashMap::new());
                let var = self.bind(&var.0, var.1, Ty::Int, Region::NONE, SetBy::Loop);
                let body = self.body(body);
                self.scopes.pop();
                out.push(TStmt::ForRange { var, from, to, inclusive: *inclusive, body });
            }
            StmtKind::ForEach { var, iter, body } => {
                let over = self.expr(iter, None);
                let over = self.present(over);
                if !matches!(over.ty, Ty::Array(_) | Ty::Hash(..) | Ty::Str | Ty::Error) {
                    let msg = format!(
                        "`for` goes over a range, an array, a hash or a String, and this is {}",
                        self.name(&over.ty)
                    );
                    let d = Diag::new("E0202", iter.span, msg).help("a range is written `0...n`");
                    self.err(self.say_json(d, &over.ty));
                }
                let stmt = self.each(over, std::slice::from_ref(var), false, body);
                out.push(stmt);
            }
            StmtKind::Each { at, iter, indexed, vars, body } => {
                let over = self.expr(iter, None);
                let over = self.present(over);
                let name = if *indexed { "each_with_index" } else { "each" };
                self.note_method(&over.ty, *at, name);
                let shape = match &over.ty {
                    Ty::Array(_) if *indexed => Some(("an array", 2, "`|x, i|`")),
                    Ty::Array(_) => Some(("an array", 1, "`|x|`")),
                    Ty::Hash(..) if !indexed => Some(("a hash", 2, "`|key, value|`")),
                    Ty::Error => None,
                    t => {
                        let msg = format!("{} has no method `{name}`", self.name(t));
                        let who = if *indexed { "arrays have it" } else { "arrays and hashes have it" };
                        self.err(Diag::new("E0204", iter.span, msg).help(who));
                        None
                    }
                };
                if let Some((what, n, shape)) = shape
                    && vars.len() != n
                {
                    let msg =
                        format!("the block of `{name}` takes {n} variable{} for {what}", if n == 1 { "" } else { "s" });
                    let at = vars.first().map_or(s.span, |v| v.1);
                    self.err(Diag::new("E0203", at, msg).help(format!("write it as {shape}")));
                }
                self.no_return(body);
                let stmt = self.each(over, vars, *indexed, body);
                self.only_first_items(stmt, out);
            }
            StmtKind::Arena(body) => {
                self.level += 1;
                let body = self.block(body);
                self.level -= 1;
                out.push(TStmt::Arena(body));
            }
            StmtKind::Try { .. } => {
                let t = self.attempt(s);
                out.push(t);
            }
            StmtKind::Return(e) => {
                if !self.ret_ok {
                    self.err(Diag::new("E0206", s.span, "`return` is only for functions"));
                    return;
                }
                let ret = self.ret.clone();
                let value = match e {
                    None if ret == Ty::Void || ret == Ty::Error => None,
                    None => {
                        let msg = format!("this function returns {}", self.name(&ret));
                        self.err(Diag::new("E0202", s.span, msg));
                        None
                    }
                    Some(e) if ret == Ty::Void => {
                        self.expr(e, None);
                        self.err(
                            Diag::new("E0202", e.span, "this function has no return type")
                                .help("declare it: `def name(…) -> Type`"),
                        );
                        None
                    }
                    Some(e) => {
                        let t = self.typed(e, &ret);
                        if t.reg.hi > 1 {
                            self.err(
                                Diag::new("E0301", e.span, "this value is freed when its `arena` ends, before the caller gets it")
                                    .help("build what you return outside the `arena` block, and keep only the scratch work inside"),
                            );
                        }
                        Some(t)
                    }
                };
                out.push(TStmt::Return(self.pack(value, s.span)));
            }
            StmtKind::Give(e) => self.give(e, out),
            StmtKind::Break | StmtKind::Next => {
                let stop = matches!(s.kind, StmtKind::Break);
                if let Some(broken) = self.loops.last_mut() {
                    *broken |= stop;
                } else {
                    let word = if stop { "break" } else { "next" };
                    let mut d = Diag::new("E0206", s.span, format!("`{word}` is only for loops"));
                    if matches!(self.give, Some(blocks::Give::Var { .. } | blocks::Give::Caller { .. })) {
                        d = d.help("this block gives a value each time it runs: use `if` and `else`, or a loop");
                    }
                    self.err(d);
                }
                out.push(if stop { TStmt::Break } else { TStmt::Next });
            }
        }
    }

    /// A loop over an array, over the keys of a hash and maybe their values, or
    /// over the characters of a text.
    fn each(&mut self, over: TExpr, vars: &[(String, Span)], indexed: bool, body: &[Stmt]) -> TStmt {
        self.scopes.push(HashMap::new());
        let (first, second) = match &over.ty {
            Ty::Array(t) => ((**t).clone(), if indexed { Ty::Int } else { Ty::Error }),
            Ty::Hash(k, v) => ((**k).clone(), (**v).clone()),
            Ty::Str => (Ty::Str, Ty::Error),
            _ => (Ty::Error, Ty::Error),
        };
        let mut types = [first, second].into_iter();
        let mut bound = Vec::new();
        for (name, at) in vars {
            bound.push(self.bind(name, *at, types.next().unwrap_or(Ty::Error), over.reg, SetBy::Loop));
        }
        let first = bound.first().copied().unwrap_or(0);
        let body = self.body(body);
        self.scopes.pop();
        match &over.ty {
            Ty::Hash(..) => TStmt::ForHash { key: first, value: bound.get(1).copied(), hash: over, body },
            _ => TStmt::ForEach { var: first, index: bound.get(1).copied(), arr: over, body },
        }
    }

    /// `there` says that the value is not nil, whatever its type.
    fn declare_var(&mut self, (name, at): (&str, Span), value: TExpr, there: bool) -> TStmt {
        // It may later hold anything made at this depth, so `hi` is the depth
        // and not the lifetime of its first value.
        let reg = Region { lo: value.reg.lo, hi: self.level };
        let var = self.bind(name, at, value.ty.clone(), reg, SetBy::Program);
        self.now_holds(var, there);
        TStmt::Set { var, path: Vec::new(), value }
    }

    fn assign(&mut self, target: &Expr, op: Option<BinOp>, value: &Expr, out: &mut Vec<TStmt>) {
        if let ExprKind::Name(n) = &target.kind
            && self.lookup(n).is_none()
            && self.constant(n, target.span).is_none()
            && !self.is_kept(n, target.span)
        {
            if op.is_some() {
                self.undefined(n, target.span);
                return;
            }
            let v = self.value(value, None);
            out.push(self.declare_var((n, target.span), v, false));
            return;
        }
        if matches!(&target.kind, ExprKind::Name(n) if n == "self") && self.lookup("self").is_some() {
            let me = self.lookup("self").map(|v| self.vars[v].ty.clone());
            let of_enum = me.is_some_and(|t| self.is_enum(&t).is_some());
            let d = Diag::new("E0207", target.span, "`self` cannot be replaced");
            return self.err(d.help(if of_enum {
                "return the new value, and assign it where you call the method: `x = x.next`"
            } else {
                "assign its fields: `@x = …`"
            }));
        }
        let place = self.place(target);
        let (mut place, ty) = match place {
            Place::Bad => {
                self.expr(value, None);
                return;
            }
            Place::Var(_, _, ref t) | Place::Elem(_, _, _, ref t) => {
                let t = t.clone();
                (place, t)
            }
        };
        let value = match op {
            None => self.value(value, Some(&ty)),
            Some(op) => {
                self.once(&mut place, out);
                let mut now = self.read_place(&place, target.span);
                if matches!(&place, Place::Var(v, path, _) if path.is_empty() && self.known.contains(v)) {
                    now = self.inner(now);
                }
                let rhs = self.expr(value, None);
                self.bin(op, now, rhs, target.span.to(value.span))
            }
        };
        let value = match (&value.ty, &ty, &target.kind) {
            (Ty::Float | Ty::Float32, Ty::Int, ExprKind::Name(n)) => {
                let msg = format!("`{n}` is an Int, and this is a Float");
                self.err(
                    Diag::new("E0202", value.span, msg)
                        .help(format!("start `{n}` as a Float, as in `{n} = 0.0`, or convert with `.to_i`")),
                );
                return;
            }
            _ => value,
        };
        let there = !matches!(value.ty, Ty::Opt(_));
        let value = self.coerce(value, &ty);
        match place {
            Place::Var(var, path, _) => {
                self.fits_var(var, &value);
                if path.is_empty() {
                    self.now_holds(var, there);
                }
                out.push(TStmt::Set { var, path, value });
            }
            Place::Elem(arr, idx, path, _) => {
                let added = matches!(arr.ty, Ty::Hash(..)) && path.is_empty();
                self.effects.allocates |= added;
                // A hash copies a text that would not live as long as it does.
                if !(added && value.ty == Ty::Str) {
                    self.fits_array(&arr, &value, None);
                }
                out.push(TStmt::Store { arr, idx, path, value, known: false });
            }
            Place::Bad => {}
        }
    }

    /// `a[f()] += 1` runs `f` once: names the array and the index.
    fn once(&mut self, place: &mut Place, out: &mut Vec<TStmt>) {
        if let Place::Elem(arr, idx, _, _) = place {
            for e in [arr, idx] {
                if !matches!(e.kind, TKind::Var(_) | TKind::Int(_)) {
                    let value = std::mem::replace(e, self.bad(e.span));
                    *e = self.hold(value, out);
                }
            }
        }
    }

    /// Goes to the value of a variable that is known not to be nil.
    fn open(&self, place: &mut Place) {
        if let Place::Var(v, path, t) = place
            && let (true, true, Ty::Opt(inner)) = (path.is_empty(), self.known.contains(v), t.clone())
        {
            path.push(1);
            *t = *inner;
        }
    }

    /// The place of a value when only a part of it changes. In a parameter, the
    /// change would be lost at the end of the function.
    pub fn part_of(&mut self, e: &Expr) -> Place {
        if let ExprKind::Name(n) = &e.kind
            && let Some(v) = self.lookup(n)
            && self.vars[v].set_by == SetBy::Caller
            && let Ty::Struct(s) = match &self.vars[v].ty {
                Ty::Opt(t) => t,
                t => t,
            }
        {
            let msg = format!("`{n}` is a copy, so the caller would not see this change");
            let help = format!(
                "write a method of `{}`, which changes the value it is called on, or change a variable: `copy = {n}`",
                self.structs[*s].name
            );
            self.err(Diag::new("E0207", e.span, msg).help(help));
            return Place::Bad;
        }
        self.place(e)
    }

    fn place(&mut self, e: &Expr) -> Place {
        match &e.kind {
            ExprKind::Name(n) => {
                let Some(v) = self.lookup(n) else {
                    if self.constant(n, e.span).is_some() {
                        self.err(Diag::new("E0207", e.span, format!("`{n}` is a constant")));
                    } else {
                        self.undefined(n, e.span);
                    }
                    return Place::Bad;
                };
                if self.vars[v].set_by == SetBy::Pattern {
                    let d = Diag::new("E0207", e.span, format!("`{n}` is set by its pattern"));
                    self.err(d.help("it is a copy of what the value holds: copy it to another variable"));
                    return Place::Bad;
                }
                if self.vars[v].set_by == SetBy::Loop {
                    if matches!(self.vars[v].ty, Ty::Fn(..)) {
                        self.err(Diag::new("E0207", e.span, format!("`{n}` is a block, and cannot be assigned")));
                        return Place::Bad;
                    }
                    let d = Diag::new("E0207", e.span, format!("`{n}` is set by its loop"));
                    self.err(d.help(if matches!(self.vars[v].ty, Ty::Struct(_)) {
                        "it is a copy of the element: to change the array, go through its indexes and use `xs[i]`"
                    } else {
                        "copy it to another variable, or use `while`"
                    }));
                    return Place::Bad;
                }
                self.note_variable(v, e.span);
                Place::Var(v, Vec::new(), self.vars[v].ty.clone())
            }
            ExprKind::Index(a, i) => {
                let arr = self.expr(a, None);
                let arr = self.present(arr);
                let idx = self.index(&arr, i);
                match arr.ty.clone() {
                    Ty::Array(t) | Ty::Hash(_, t) => Place::Elem(arr, idx, Vec::new(), *t),
                    Ty::Error => Place::Bad,
                    t => {
                        let msg = format!("{} cannot be changed by index", self.name(&t));
                        let mut d = Diag::new("E0202", a.span, msg);
                        if t.lanes().is_some() {
                            d = d.help("make another one with `new`, or change the array that it comes from");
                        }
                        self.err(d);
                        Place::Bad
                    }
                }
            }
            ExprKind::Method { recv, name, name_span, args } if args.is_empty() => {
                let mut base = self.part_of(recv);
                // The value of a variable that is not nil, or an error.
                self.open(&mut base);
                if let Place::Var(_, _, Ty::Opt(_)) | Place::Elem(_, _, _, Ty::Opt(_)) = &base {
                    let e = self.read_place(&base, recv.span);
                    self.present(e);
                    return Place::Bad;
                }
                let ty = match &base {
                    Place::Bad => return Place::Bad,
                    Place::Var(_, _, t) | Place::Elem(_, _, _, t) => t.clone(),
                };
                let Some((i, t)) = self.field(&ty, name, *name_span) else { return Place::Bad };
                match base {
                    Place::Var(v, mut p, _) => {
                        p.push(i);
                        Place::Var(v, p, t)
                    }
                    Place::Elem(a, x, mut p, _) => {
                        p.push(i);
                        Place::Elem(a, x, p, t)
                    }
                    Place::Bad => Place::Bad,
                }
            }
            _ => {
                self.err(Diag::new("E0207", e.span, "this cannot be assigned"));
                Place::Bad
            }
        }
    }

    /// What goes between the brackets: a key for a hash.
    fn index(&mut self, over: &TExpr, i: &Expr) -> TExpr {
        match &over.ty {
            Ty::Hash(k, _) => self.typed(i, k),
            Ty::Error => self.value(i, None),
            _ => self.typed(i, &Ty::Int),
        }
    }

    fn read_place(&self, p: &Place, span: Span) -> TExpr {
        let (mut e, path) = match p {
            Place::Var(v, path, _) => (self.read(*v, span), path),
            Place::Elem(a, i, path, _) => {
                let (Ty::Array(t) | Ty::Hash(_, t)) = &a.ty else { return self.bad(span) };
                (self.mk(TKind::Index(Box::new(a.clone()), Box::new(i.clone())), (**t).clone(), a.reg, span), path)
            }
            Place::Bad => return self.bad(span),
        };
        for &i in path {
            if matches!(e.ty, Ty::Opt(_)) {
                e = self.inner(e);
                continue;
            }
            let Ty::Struct(s) = e.ty else { return self.bad(span) };
            let (ty, reg) = (self.structs[s].fields[i].1.clone(), e.reg);
            e = self.mk(TKind::Field(Box::new(e), i), ty, reg, span);
        }
        e
    }

    // ---- lifetimes ----------------------------------------------------------

    fn fits_var(&mut self, var: usize, v: &TExpr) {
        // The first array of a variable that started with nil.
        if self.vars[var].reg.lo == usize::MAX {
            self.vars[var].reg.lo = v.reg.lo;
        }
        let to = &self.vars[var];
        let name = to.name.clone();
        if v.reg.hi > to.reg.hi && to.reg.hi == 0 {
            let msg = format!("this value ends with the call, and the library keeps `{name}`");
            let help =
                "its `keep` line makes all the memory that it has: change its numbers, and the items of its arrays";
            self.err(Diag::new("E0301", v.span, msg).help(help));
        } else if v.reg.hi > to.reg.hi {
            self.err(
                Diag::new(
                    "E0301",
                    v.span,
                    format!("this value is freed when its `arena` ends, and `{name}` outlives it"),
                )
                .help(format!("create the value before the `arena` block, or declare `{name}` inside it")),
            );
        } else if self.holds_refs(&v.ty) && v.reg.lo < to.reg.lo {
            self.err(
                Diag::new(
                    "E0302",
                    v.span,
                    format!("`{name}` would then hold an array that lives longer than its first one"),
                )
                .help("use a new variable for this value"),
            );
        }
    }

    /// A reference stored in an array must live as long as the array may.
    fn fits_array(&mut self, arr: &TExpr, v: &TExpr, push: Option<Span>) {
        let slots = self.holds_refs(&v.ty);
        if !self.refs(&v.ty) || v.reg.hi <= arr.reg.lo && (!slots || v.reg.lo >= arr.reg.lo) {
            return;
        }
        if self.callers_check(arr, v, push) {
            return;
        }
        let what = self.text(arr.span);
        let what = if what.len() < 40 && !what.contains('\n') { format!("`{what}`") } else { "it".into() };
        let kept = self.kept.host && arr.reg.lo == 0;
        let msg = if kept {
            format!("the library keeps {what}, and this value ends with the call")
        } else if arr.reg.lo == 0 {
            format!("{what} belongs to the caller, and may live longer than this value")
        } else {
            format!("this value may be freed before {what}, which would still point at it")
        };
        let mut d = Diag::new("E0302", v.span, msg);
        d = match push {
            Some(span) if v.ty == Ty::Str => {
                d.help("`push_copy` copies the string to where the array lives").fix(span, "push_copy", true)
            }
            _ if self.turn.is_some_and(|l| v.reg.hi >= l && arr.reg.lo < l) => {
                d.help("what a turn builds is freed with it: it can leave numbers, Bool, and structs of them")
            }
            _ if kept => d.help("it can take numbers, Bool, and structs of them"),
            _ if arr.reg.lo == 0 && v.reg.hi <= 1 => d.help("do it before or after the `arena`"),
            _ if matches!(arr.ty, Ty::Hash(..)) => d.help("create both in the same `arena`"),
            _ => d.help("create both in the same `arena`; to exchange two elements, use `swap(xs, i, j)`"),
        };
        self.err(d);
    }

    // ---- expressions --------------------------------------------------------

    /// An expression that has to be a value of a known type.
    fn typed(&mut self, e: &Expr, want: &Ty) -> TExpr {
        let t = self.value(e, Some(want));
        self.coerce(t, want)
    }

    /// An expression that has to be a value.
    fn value(&mut self, e: &Expr, want: Option<&Ty>) -> TExpr {
        let t = self.expr(e, want);
        if matches!(t.ty, Ty::Fn(..)) {
            let msg = "a block is not a value";
            self.err(Diag::new("E0202", e.span, msg).help("call it, or give it to a function that takes one"));
            return self.bad(e.span);
        }
        if t.ty == Ty::Void {
            let mut d = Diag::new("E0202", e.span, "this returns nothing, and a value is needed here");
            let method = matches!(&t.kind, TKind::Do(_, v) if matches!(v.kind, TKind::Nothing));
            if method || matches!(t.kind, TKind::Call(..)) {
                d = d.help("declare what the function returns: `def name(…) -> Type`");
            }
            self.err(d);
            return self.bad(e.span);
        }
        t
    }

    /// Is it the same type, as far as anyone knows?
    fn same(&self, a: &Ty, b: &Ty) -> bool {
        match (a, b) {
            (Ty::Error, _) | (_, Ty::Error) => true,
            (Ty::Array(a), Ty::Array(b)) | (Ty::Opt(a), Ty::Opt(b)) => self.same(a, b),
            (Ty::Hash(k, v), Ty::Hash(l, w)) => self.same(k, l) && self.same(v, w),
            (Ty::Fn(a, r), Ty::Fn(b, s)) => {
                a.len() == b.len() && a.iter().zip(b).all(|(a, b)| self.same(a, b)) && self.same(r, s)
            }
            (Ty::Struct(a), Ty::Struct(b)) if self.structs[*a].open || self.structs[*b].open => {
                match (&self.structs[*a].of, &self.structs[*b].of) {
                    (Some((a, own)), Some((b, other))) => a == b && own.iter().zip(other).all(|(a, b)| self.same(a, b)),
                    _ => a == b,
                }
            }
            _ => a == b,
        }
    }

    fn coerce(&mut self, e: TExpr, want: &Ty) -> TExpr {
        if self.same(&e.ty, want) {
            return e;
        }
        let span = e.span;
        if let Ty::Opt(t) = want {
            let name = self.name(want);
            if let Ty::Opt(_) = e.ty {
                let msg = format!("{name} is needed here, and this is {}", self.name(&e.ty));
                self.err(Diag::new("E0202", span, msg));
                return self.bad(span);
            }
            let e = self.coerce(e, t);
            return if e.ty == Ty::Error { e } else { self.some(e) };
        }
        let e = self.present(e);
        if e.ty == Ty::Error {
            return e;
        }
        let conv = |c: &Self, b, e: TExpr, t| c.plain(TKind::Builtin(b, vec![e]), t, span);
        match (&e, &e.ty, want) {
            // A number that is written, or computed from some that are.
            (_, Ty::Int, _)
                if want.is_float()
                    && let Some(TKind::Int(v)) = fold(&e) =>
            {
                return self.plain(TKind::Float(v as f64), want.clone(), span);
            }
            (_, Ty::Float, Ty::Float32 | Ty::Float16) if let Some(TKind::Float(v)) = fold(&e) => {
                return self.plain(TKind::Float(v), want.clone(), span);
            }
            (_, Ty::Int, _)
                if let Some((low, high)) = want.ends()
                    && let Some(TKind::Int(v)) = fold(&e) =>
            {
                if (low..=high).contains(&v) {
                    return self.plain(TKind::Int(v), want.clone(), span);
                }
                let name = self.name(want);
                let msg = format!("{v} does not fit in {name}, which goes from {low} to {high}");
                self.err(Diag::new("E0202", span, msg));
                return self.bad(span);
            }
            (_, Ty::Int, Ty::Float | Ty::Float32) => return conv(self, Builtin::IntToFloat, e, want.clone()),
            (_, Ty::Float32, Ty::Float) => return conv(self, Builtin::ToFloat, e, Ty::Float),
            (_, Ty::Float16, Ty::Float | Ty::Float32) => return conv(self, Builtin::ToFloat, e, want.clone()),
            _ if e.ty.wide() == Some(Ty::Int) => {
                // One that holds all the numbers of the other.
                let fits = |a: (i64, i64), b: (i64, i64)| b.0 <= a.0 && a.1 <= b.1;
                let inside = e.ty.ends().zip(want.ends()).is_some_and(|(a, b)| fits(a, b));
                if inside || matches!(want, Ty::Int | Ty::Float | Ty::Float32) {
                    let i = conv(self, Builtin::Widen, e, Ty::Int);
                    return match want {
                        Ty::Int => i,
                        Ty::Float | Ty::Float32 => conv(self, Builtin::IntToFloat, i, want.clone()),
                        _ => conv(self, Builtin::Narrow, i, want.clone()),
                    };
                }
            }
            _ => {}
        }
        let msg = format!("{} is needed here, and this is {}", self.name(want), self.name(&e.ty));
        let mut d = self.say_json(Diag::new("E0202", span, msg), &e.ty);
        let how = match (&e.ty, want) {
            (Ty::Float | Ty::Float32 | Ty::Float16, Ty::Int) => Some((".to_i", "`.to_i` drops the decimals")),
            (Ty::Float, Ty::Float32) => Some((".to_f32", "`.to_f32` keeps about 7 digits")),
            (t, Ty::Float16) if t.is_number() => Some((".to_f16", "`.to_f16` keeps about 3 digits")),
            (t, Ty::Byte) if t.is_whole() => Some((".to_byte", "`.to_byte` keeps the low 8 bits")),
            (t, Ty::Int8) if t.is_whole() => Some((".to_i8", "`.to_i8` stops the program if the number does not fit")),
            (t, Ty::Int16) if t.is_whole() => {
                Some((".to_i16", "`.to_i16` stops the program if the number does not fit"))
            }
            (t, Ty::Int32) if t.is_whole() => {
                Some((".to_i32", "`.to_i32` stops the program if the number does not fit"))
            }
            (t, Ty::Str) if t.is_number() || *t == Ty::Bool => Some((".to_s", "`.to_s` writes it as text")),
            _ => None,
        };
        if let (Ty::Str, Ty::Int | Ty::Float) = (&e.ty, want) {
            let how = if *want == Ty::Int { "int" } else { "float" };
            let zero = if *want == Ty::Int { "to_i" } else { "to_f" };
            let help = format!("`{how}(…)` reads a number and fails if there is none, and `.{zero}` then gives 0");
            d = d.help(help).fix(span, format!("{how}({})", self.text(span)), false);
        }
        if let (true, Some(_)) = (e.ty.is_number(), want.lanes()) {
            let new = format!("{}.new({})", self.name(want).trim_matches('`'), self.text(span));
            d = d.help(format!("`{new}` puts the number in every lane")).fix(span, new, false);
        }
        if let Some((method, help)) = how {
            let text = self.text(span);
            let simple =
                !matches!(e.kind, TKind::Bin(..) | TKind::Neg(_) | TKind::And(..) | TKind::Or(..) | TKind::Not(_))
                    || text.starts_with('(') && text.ends_with(')');
            let between = |l: &TExpr, r: &TExpr| self.text(Span::new(l.span.end, r.span.start)).trim();
            let new = match &e.kind {
                // `b += 1` is one expression to the checker, and a statement in the source.
                TKind::Bin(_, l, r) if e.ty != Ty::Bool && between(l, r).ends_with('=') => {
                    let op = between(l, r).trim_end_matches('=');
                    let (l, r) = (self.text(l.span), self.text(r.span));
                    let r = if r.contains(' ') { format!("({r})") } else { r.to_string() };
                    format!("{l} = ({l} {op} {r}){method}")
                }
                _ if simple => format!("{text}{method}"),
                _ => format!("({text}){method}"),
            };
            d = d.help(help).fix(span, new, false);
        }
        self.err(d);
        self.bad(span)
    }

    fn undefined(&mut self, n: &str, span: Span) {
        self.offer_values(n, span);
        if n == "self" {
            let msg = "`self` and `@` are for the methods of a struct";
            return self.err(Diag::new("E0201", span, msg));
        }
        if let Some(v) = self.lookup("self")
            && let Ty::Struct(s) = self.vars[v].ty
            && self.structs[s].fields.iter().any(|(f, _)| f == n)
        {
            let msg = format!("there is no variable `{n}` here");
            let d = Diag::new("E0201", span, msg).help(format!("the field is `@{n}`"));
            return self.err(d.fix(span, format!("@{n}"), true));
        }
        if self.own_method(n) {
            self.method_named(n, span);
            return;
        }
        if let Some((decl, _)) = self.consts.get(n).and_then(|c| c.first()) {
            return self.out_of_sight(n, span, *decl, n.starts_with('_'));
        }
        if self.not_seen(n, span) {
            return;
        }
        let consts = self.consts.keys().filter(|c| self.constant(c, span).is_some()).cloned();
        let kept = self.kept_names(span).into_iter().map(|(name, ..)| name);
        let near = nearest(n, self.scopes.iter().flat_map(|s| s.keys().cloned()).chain(consts).chain(kept));
        let called = |s: &Sig| self.sees(span, s.name_span, s.private);
        if BUILTINS.contains(&n) || near.is_none() && self.sigs_named(n).any(called) {
            self.err(Diag::new("E0201", span, format!("`{n}` is a function")).help(format!("call it: `{n}(…)`")));
            return;
        }
        let d = format!("there is no variable `{n}` here");
        if near.is_none() && self.vars.iter().any(|v| v.name == n) {
            self.err(
                Diag::new("E0201", span, d)
                    .help("it was created inside a block that has ended: create it before the block"),
            );
            return;
        }
        self.unknown("E0201", span, d, near);
    }

    fn field(&mut self, ty: &Ty, name: &str, span: Span) -> Option<(usize, Ty)> {
        let Ty::Struct(s) = ty else {
            if *ty != Ty::Error {
                let msg = format!("{} has no field `{name}`", self.name(ty));
                self.err(Diag::new("E0204", span, msg));
            }
            return None;
        };
        if self.is_enum(ty).is_some() {
            self.no_enum_field(*s, name, span);
            return None;
        }
        let st = &self.structs[*s];
        if let Some(i) = st.fields.iter().position(|(n, _)| n == name) {
            self.note_field(*s, i, span);
            return Some((i, st.fields[i].1.clone()));
        }
        let methods = self.methods.get(&Ty::Struct(self.origin(*s)));
        if methods.is_some_and(|m| m.contains_key(name)) {
            let msg = format!("`{name}` is a method of {}, and cannot be assigned", st.name);
            self.err(Diag::new("E0207", span, msg));
            return None;
        }
        let names = st.fields.iter().map(|(n, _)| n).chain(methods.into_iter().flat_map(|m| m.keys()));
        let near = nearest(name, names.cloned());
        let what = if methods.is_some() { "field or method" } else { "field" };
        let msg = format!("{} has no {what} `{name}`", st.name);
        self.unknown("E0204", span, msg, near);
        None
    }

    fn expr(&mut self, e: &Expr, want: Option<&Ty>) -> TExpr {
        let span = e.span;
        // Only these care whether nil is accepted.
        let want = match (&e.kind, want) {
            (ExprKind::Nil | ExprKind::OrElse(..) | ExprKind::Choice(_), _) => want,
            // `null` is one of the values that it reads.
            (ExprKind::Method { recv, .. }, _) if self.is_json(recv) => want,
            (_, Some(Ty::Opt(t))) => Some(&**t),
            _ => want,
        };
        match &e.kind {
            ExprKind::Nil => self.nil_for(want, span),
            ExprKind::OrElse(a, b) => self.or_else(a, b, want, span),
            ExprKind::Choice(s) => self.choice(s, want, span),
            ExprKind::Int(v) => self.plain(TKind::Int(*v), Ty::Int, span),
            ExprKind::Float(v) => self.plain(TKind::Float(*v), Ty::Float, span),
            ExprKind::Bool(v) => self.plain(TKind::Bool(*v), Ty::Bool, span),
            ExprKind::Str(s) => self.mk(TKind::Str(s.clone()), Ty::Str, Region { lo: 0, hi: 0 }, span),
            ExprKind::Interp(parts) => {
                let mut out = Vec::new();
                for p in parts {
                    let v = self.value(p, None);
                    out.push(self.text_of(v));
                }
                self.effects.allocates = true;
                self.mk(TKind::Concat(out), Ty::Str, self.fresh(), span)
            }
            ExprKind::Type(..) => {
                self.err(Diag::new("E0201", span, "a type is not a value"));
                self.bad(span)
            }
            ExprKind::Name(n) => {
                if let Some(v) = self.lookup(n) {
                    let whole = self.read(v, span);
                    return if self.known.contains(&v) { self.inner(whole) } else { whole };
                }
                if let Some(c) = self.constant(n, span) {
                    return TExpr { span, ..c.clone() };
                }
                self.undefined(n, span);
                self.bad(span)
            }
            ExprKind::Bin(op @ (BinOp::Eq | BinOp::Ne), x, nil)
            | ExprKind::Bin(op @ (BinOp::Eq | BinOp::Ne), nil, x)
                if matches!(nil.kind, ExprKind::Nil) =>
            {
                self.nil_test(x, *op == BinOp::Eq, span)
            }
            ExprKind::Bin(op, l, r) => {
                let l = self.value(l, None);
                // `tree == Tree.Leaf`, `xs == []`: the left side tells the type.
                let like = Some(l.ty.clone()).filter(|t| matches!(t, Ty::Struct(_) | Ty::Array(_) | Ty::Hash(..)));
                let r = self.value(r, like.as_ref());
                let some = |e: &TExpr| matches!(e.ty, Ty::Opt(_));
                if matches!(op, BinOp::Eq | BinOp::Ne) && (some(&l) || some(&r)) {
                    return self.same_or_nil(*op, l, r, span);
                }
                self.bin(*op, l, r, span)
            }
            ExprKind::And(l, r) => {
                let l = self.cond(l);
                let r = self.knowing(self.facts(&l).0, |c| c.cond(r));
                self.plain(TKind::And(Box::new(l), Box::new(r)), Ty::Bool, span)
            }
            ExprKind::Or(l, r) => {
                let l = self.cond(l);
                let r = self.knowing(self.facts(&l).1, |c| c.cond(r));
                self.plain(TKind::Or(Box::new(l), Box::new(r)), Ty::Bool, span)
            }
            ExprKind::Not(x) => {
                let x = self.cond(x);
                self.plain(TKind::Not(Box::new(x)), Ty::Bool, span)
            }
            ExprKind::Neg(x) => {
                let x = self.value(x, None);
                let x = self.present(x);
                let x = self.wide(x);
                match (&x.kind, &x.ty) {
                    (TKind::Int(v), _) => self.plain(TKind::Int(v.wrapping_neg()), Ty::Int, span),
                    (TKind::Float(v), _) => self.plain(TKind::Float(-v), Ty::Float, span),
                    (_, Ty::Int | Ty::Float | Ty::Float32 | Ty::Float32x8 | Ty::Floatx4) => {
                        let ty = x.ty.clone();
                        self.plain(TKind::Neg(Box::new(x)), ty, span)
                    }
                    (_, Ty::Error) => x,
                    _ => {
                        let msg = format!("`-` needs a number, and this is {}", self.name(&x.ty));
                        self.err(Diag::new("E0202", span, msg));
                        self.bad(span)
                    }
                }
            }
            ExprKind::Index(a, i) => {
                let arr = self.value(a, None);
                let arr = self.present(arr);
                let idx = self.index(&arr, i);
                match arr.ty.clone() {
                    Ty::Array(t) | Ty::Hash(_, t) => {
                        let reg = arr.reg;
                        self.mk(TKind::Index(Box::new(arr), Box::new(idx)), *t, reg, span)
                    }
                    Ty::Error => arr,
                    t if t.lanes().is_some() => self.lane(arr, idx, span),
                    t => {
                        let mut d = Diag::new("E0202", span, format!("{} has no `[]`", self.name(&t)));
                        if t == Ty::Str {
                            d = d.help(
                                "`for c in s` goes over the characters, and `s.substring(i, i + 1)` is one of them",
                            );
                        }
                        d = self.say_json(d, &t);
                        self.err(d);
                        self.bad(span)
                    }
                }
            }
            ExprKind::Array(items) => self.array(items, want, span),
            ExprKind::Hash(items) => self.hash(items, want, span),
            ExprKind::Block(..) => {
                let msg = blocks::STRAY;
                let help = "a function takes one with a parameter such as `f: Fn(Int) -> Int`";
                self.err(Diag::new("E0203", span, msg).help(help));
                self.bad(span)
            }
            ExprKind::Call { name, name_span, args } => {
                let before = self.diags.len();
                let call = self.call(name, *name_span, args, span);
                self.block_too(before);
                call
            }
            ExprKind::Method { recv, name, name_span, args } => {
                let before = self.diags.len();
                let call = self.method(recv, name, *name_span, args, want, span);
                self.block_too(before);
                call
            }
        }
    }

    fn array(&mut self, items: &[Expr], want: Option<&Ty>, span: Span) -> TExpr {
        self.effects.allocates = true;
        let unknown = want == Some(&Ty::Error);
        let want = match want {
            Some(Ty::Array(t)) => Some((**t).clone()),
            _ => None,
        };
        let out: Vec<TExpr> = items.iter().map(|e| self.value(e, want.as_ref())).collect();
        let Some((elem, out)) = self.alike(want, out) else {
            // A type that is unknown was reported already.
            if unknown {
                return self.bad(span);
            }
            self.err(
                Diag::new("E0212", span, "an empty array needs a type")
                    .help(self.as_declared("write it as `let xs: Int[] = []`, with the type it will hold")),
            );
            return self.bad(span);
        };
        let reg = out.iter().fold(self.fresh(), |r, e| r.join(e.reg));
        self.mk(TKind::Array(out), Ty::Array(Box::new(elem)), reg, span)
    }

    fn hash(&mut self, items: &[(Expr, Expr)], want: Option<&Ty>, span: Span) -> TExpr {
        self.effects.allocates = true;
        let unknown = want == Some(&Ty::Error);
        let (want_key, want_value) = match want {
            Some(Ty::Hash(k, v)) => (Some((**k).clone()), Some((**v).clone())),
            _ => (None, None),
        };
        let (mut keys, mut values) = (Vec::new(), Vec::new());
        for (k, v) in items {
            keys.push(self.value(k, want_key.as_ref()));
            values.push(self.value(v, want_value.as_ref()));
        }
        let (Some((key, keys)), Some((value, values))) = (self.alike(want_key, keys), self.alike(want_value, values))
        else {
            // A type that is unknown was reported already.
            if unknown {
                return self.bad(span);
            }
            self.err(
                Diag::new("E0212", span, "an empty hash needs a type")
                    .help(self.as_declared("write it as `let h: Hash<String, Int> = {}`, with the types it will hold")),
            );
            return self.bad(span);
        };
        if want.is_none() {
            self.key_type(&key, items[0].0.span);
        }
        let reg = keys.iter().chain(&values).fold(self.fresh(), |r, e| r.join(e.reg));
        let pairs = keys.into_iter().zip(values).collect();
        self.mk(TKind::Hash(pairs), Ty::Hash(Box::new(key), Box::new(value)), reg, span)
    }

    /// The type shared by the items of an array: the one that is expected, or
    /// the one of the first item. `None` when nothing says it.
    fn alike(&mut self, want: Option<Ty>, items: Vec<TExpr>) -> Option<(Ty, Vec<TExpr>)> {
        let elem = match want {
            Some(t) => t,
            None => {
                let first = items.first()?.ty.clone();
                if items.iter().all(|e| e.ty.is_number()) { self.widest(&items) } else { first }
            }
        };
        let items = items.into_iter().map(|e| self.coerce(e, &elem)).collect();
        Some((elem, items))
    }

    /// The type for all these numbers. One that is written takes the type of its
    /// neighbours.
    fn widest(&self, items: &[TExpr]) -> Ty {
        let literal = |e: &TExpr| matches!(e.kind, TKind::Int(_)) || literal_float(e);
        let mut types: Vec<&Ty> = items.iter().filter(|e| !literal(e)).map(|e| &e.ty).collect();
        types.dedup();
        let decimals = items.iter().any(literal_float);
        let fits = |e: &TExpr, t: &Ty| match (&e.kind, t.ends()) {
            (TKind::Int(v), Some((low, high))) => (low..=high).contains(v),
            _ => true,
        };
        match types[..] {
            [] => {
                if decimals {
                    Ty::Float
                } else {
                    Ty::Int
                }
            }
            [t] if (!decimals || t.is_float()) && items.iter().all(|e| fits(e, t)) => t.clone(),
            _ if types.contains(&&Ty::Float) || !types.iter().any(|t| t.is_float()) && decimals => Ty::Float,
            _ if types.iter().any(|t| t.is_float()) => Ty::Float32,
            _ => Ty::Int,
        }
    }

    /// The same number, in a type to compute with.
    fn wide(&mut self, e: TExpr) -> TExpr {
        match e.ty.wide() {
            Some(t) => self.coerce(e, &t),
            None => e,
        }
    }

    fn bin(&mut self, op: BinOp, l: TExpr, r: TExpr, span: Span) -> TExpr {
        let (l, r) = (self.present(l), self.present(r));
        if l.ty == Ty::Error || r.ty == Ty::Error {
            return self.bad(span);
        }
        if l.ty.lanes().is_some() || r.ty.lanes().is_some() {
            return self.lanes_bin(op, l, r, span);
        }
        if op == BinOp::Add && l.ty == Ty::Str && r.ty == Ty::Str {
            self.effects.allocates = true;
            return self.mk(TKind::Concat(vec![l, r]), Ty::Str, self.fresh(), span);
        }
        if let Some(e) = self.library_bin(op, &l, &r, span) {
            return e;
        }
        if let (Ty::Struct(s), true) = (&l.ty, l.ty == r.ty && matches!(op, BinOp::Eq | BinOp::Ne)) {
            return self.same_fields(*s, op, l, r, span);
        }
        if matches!(l.ty, Ty::Array(_) | Ty::Hash(..)) && matches!(op, BinOp::Eq | BinOp::Ne) && self.same(&l.ty, &r.ty)
        {
            return self.same_items(op, l, r, span);
        }
        let (mut l, mut r) = (self.wide(l), self.wide(r));
        // A literal, or arithmetic on literals, takes the type of the other side.
        let to = match (&l.ty, &r.ty) {
            (Ty::Int, Ty::Float | Ty::Float32) => Some(r.ty.clone()),
            (Ty::Float | Ty::Float32, Ty::Int) => Some(l.ty.clone()),
            (Ty::Float32, Ty::Float) => Some(if literal_float(&r) { Ty::Float32 } else { Ty::Float }),
            (Ty::Float, Ty::Float32) => Some(if literal_float(&l) { Ty::Float32 } else { Ty::Float }),
            _ => None,
        };
        if let Some(t) = to {
            for side in [&mut l, &mut r] {
                if t == Ty::Float32 && literal_float(side) {
                    side.kind = fold(side).unwrap_or(TKind::Error);
                }
                *side = self.coerce(side.clone(), &t);
            }
        }
        let ok = l.ty == r.ty
            && match op {
                _ if op.is_bits() => l.ty == Ty::Int,
                BinOp::Eq | BinOp::Ne => matches!(l.ty, Ty::Int | Ty::Float | Ty::Float32 | Ty::Bool | Ty::Str),
                _ if op.is_compare() => matches!(l.ty, Ty::Int | Ty::Float | Ty::Float32 | Ty::Str),
                _ => matches!(l.ty, Ty::Int | Ty::Float | Ty::Float32),
            };
        if !ok {
            let msg = format!("`{}` does not go with {} and {}", op.text(), self.name(&l.ty), self.name(&r.ty));
            let mut d = self.say_json(self.say_json(Diag::new("E0202", span, msg), &l.ty), &r.ty);
            if op == BinOp::Add && (l.ty == Ty::Str || r.ty == Ty::Str) {
                d = d.help("put the value in the text: \"total: #{n}\"");
            }
            self.err(d);
            return self.bad(span);
        }
        let ty = if op.is_compare() { Ty::Bool } else { l.ty.clone() };
        self.plain(TKind::Bin(op, Box::new(l), Box::new(r)), ty, span)
    }

    fn count(&mut self, what: &str, want: usize, got: usize, span: Span) -> bool {
        if want != got {
            let s = if want == 1 { "" } else { "s" };
            self.err(Diag::new("E0203", span, format!("{what} takes {want} argument{s}, and got {got}")));
        }
        want == got
    }

    fn no_function(&mut self, name: &str, at: Span) {
        self.offer_values(name, at);
        if self.method_named(name, at) {
            return;
        }
        let seen = |s: &Sig| self.sees(at, s.name_span, s.private);
        let decl = self.sigs_named(name).next().map(|s| (s.name_span, s.private));
        let names = self.sigs.iter().filter(|s| s.owner.is_none() && seen(s)).map(|s| s.name.clone());
        let near = nearest(name, names.chain(BUILTINS.iter().map(|s| s.to_string())));
        match decl {
            Some((decl, private)) => self.out_of_sight(name, at, decl, private),
            None if matches!(name, "min" | "max") => {
                let msg = format!("there is no function `{name}`");
                self.err(Diag::new("E0201", at, msg).help(format!("write `[a, b].{name}`, which makes no array")));
            }
            None if matches!(name, "test" | "it" | "describe") => {
                let msg = format!("`{name}` stands at the top level of a file, and only `zeus test` runs it");
                self.err(Diag::new("E0201", at, msg).help("a function shared by tests is a `def` that they call"));
            }
            None => {
                let near = if matches!(name, "puts" | "println") { Some("print".into()) } else { near };
                self.unknown("E0201", at, format!("there is no function `{name}`"), near)
            }
        }
    }

    fn call(&mut self, name: &str, name_span: Span, args: &[Expr], span: Span) -> TExpr {
        if let Some(v) = self.lookup(name)
            && let Ty::Fn(params, ret) = self.vars[v].ty.clone()
        {
            self.note_variable(v, name_span);
            return self.call_block(name, v, &params, *ret, args, span);
        }
        self.note_known(name_span, name, builtins::FUNCTIONS);
        if asserts::is_assert(name) {
            return self.assertion(name, args, span);
        }
        if BUILTINS.contains(&name) {
            return self.builtin_call(name, args, span);
        }
        let seen = |s: &Sig| self.sees(name_span, s.name_span, s.private);
        let Some(f) = self.sig_names.of(name).iter().copied().find(|f| seen(&self.sigs[*f])) else {
            for a in args {
                self.expr(a, None);
            }
            // Zeus had it until 0.8.
            if let ("panic", [message]) = (name, args) {
                let d = Diag::new("E0201", span, "there is no function `panic`: an error is thrown");
                let with = format!("throw {}", self.text(message.span));
                self.err(d.help("write `throw` before the text, without parentheses").fix(span, with, true));
            } else {
                self.no_function(name, name_span);
            }
            return self.bad(span);
        };
        self.note(name_span, name, Kind::Function, self.sigs[f].name_span);
        self.call_function(f, name, &args.iter().collect::<Vec<_>>(), None, span)
    }

    fn builtin_call(&mut self, name: &str, args: &[Expr], span: Span) -> TExpr {
        let mut out = Vec::new();
        for a in args {
            let value = self.value(a, None);
            out.push(self.present(value));
        }
        let (b, ty) = match name {
            "print" => {
                self.effects.prints = true;
                // Numbers and texts are printed as they are.
                for a in &mut out {
                    *a = match a.ty {
                        Ty::Array(_) | Ty::Hash(..) | Ty::Struct(_) | Ty::Float32x8 | Ty::Floatx4 => {
                            self.text_of(a.clone())
                        }
                        _ => self.wide(a.clone()),
                    };
                }
                (Builtin::Print, Ty::Void)
            }
            "len" => {
                if !self.count("`len`", 1, out.len(), span) {
                    return self.bad(span);
                }
                let recv = out.remove(0);
                return self.length(recv, span);
            }
            "swap" => {
                if !self.count("`swap`", 3, out.len(), span) {
                    return self.bad(span);
                }
                if !matches!(out[0].ty, Ty::Array(_) | Ty::Error) {
                    self.err(Diag::new(
                        "E0202",
                        out[0].span,
                        "`swap` exchanges two elements of an array: `swap(xs, i, j)`",
                    ));
                    return self.bad(span);
                }
                for i in [2, 1] {
                    let e = out.remove(i);
                    let e = self.coerce(e, &Ty::Int);
                    out.insert(i, e);
                }
                (Builtin::Swap, Ty::Void)
            }
            "clock" => {
                if !self.count("`clock`", 0, out.len(), span) {
                    return self.bad(span);
                }
                self.effects.reads_system = true;
                (Builtin::Clock, Ty::Float)
            }
            "exit" => {
                if !self.count("`exit`", 1, out.len(), span) {
                    return self.bad(span);
                }
                self.effects.changes_system = true;
                let code = out.remove(0);
                out.push(self.coerce(code, &Ty::Int));
                (Builtin::Exit, Ty::Void)
            }
            "input" | "getenv" | "hasenv" | "mkdir_p" => return self.system_call(name, out, span),
            "int" | "float" => {
                if !self.count(&format!("`{name}`"), 1, out.len(), span) {
                    return self.bad(span);
                }
                let x = out.remove(0);
                return self.number_of(name, x, span);
            }
            // `throw`, which the parser gives as a call.
            _ => {
                let m = out.remove(0);
                out.push(self.coerce(m, &Ty::Str));
                (Builtin::Panic, Ty::Void)
            }
        };
        self.plain(TKind::Builtin(b, out), ty, span)
    }

    fn length(&mut self, recv: TExpr, span: Span) -> TExpr {
        let b = match recv.ty {
            Ty::Array(_) => Builtin::ArrayLen,
            Ty::Hash(..) => Builtin::HashLen,
            Ty::Str => Builtin::StrLen,
            Ty::Error => return recv,
            _ => {
                let msg = format!("{} has no length", self.name(&recv.ty));
                self.err(Diag::new("E0204", span, msg));
                return self.bad(span);
            }
        };
        self.plain(TKind::Builtin(b, vec![recv]), Ty::Int, span)
    }

    fn method(
        &mut self,
        recv: &Expr,
        name: &str,
        name_span: Span,
        args: &[Arg],
        hint: Option<&Ty>,
        span: Span,
    ) -> TExpr {
        if let ExprKind::Type(n, types) = &recv.kind {
            let at = Span::new(recv.span.start, recv.span.start + n.len());
            return match self.applied(n, at, types, recv.span) {
                Ty::Struct(s) => self.construct_in(s, (name, name_span), args, span),
                _ => {
                    args.iter().for_each(|a| drop(self.expr(&a.value, None)));
                    self.bad(span)
                }
            };
        }
        if let ExprKind::Name(n) = &recv.kind {
            let is_type = n.starts_with(|c: char| c.is_ascii_uppercase());
            if is_type && self.lookup(n).is_none() && self.constant(n, recv.span).is_none() {
                return self.construct((n, recv.span), (name, name_span), args, hint, span);
            }
        }
        if name == "nil?" {
            self.note_known(name_span, name, builtins::ABSENT);
            self.count("`nil?`", 0, args.len(), span);
            return self.nil_test(recv, true, span);
        }
        if let ("min" | "max", ExprKind::Array(items)) = (name, &recv.kind)
            && !items.is_empty()
        {
            self.note_known(name_span, name, builtins::ARRAY);
            return self.extreme_of(items, (name, name_span), args, span);
        }
        let before = self.effects.allocates;
        let r = self.value(recv, None);
        self.note_method(&r.ty, name_span, name);
        if name == "inspect" && self.method_of(&r.ty, name).is_none() {
            self.count("`inspect`", 0, args.len(), span);
            return TExpr { span, ..self.inspected(r) };
        }
        self.offer_members(&r.ty, name);
        let r = self.present(r);
        let r = self.wide(r);
        if r.ty == Ty::Error {
            for a in args {
                self.expr(&a.value, None);
            }
            return self.bad(span);
        }
        if let Ty::Struct(s) = r.ty {
            let of_enum = self.is_enum(&r.ty).is_some();
            if of_enum && name == "variant" {
                self.count("`variant`", 0, args.len(), span);
                return self.variant_name(s, r, span);
            }
            if name == "with" && !of_enum {
                self.note_arguments(s, name, args);
                let fields = self.fields(s, args, true, span);
                let (ty, reg) = (r.ty.clone(), fields.iter().fold(r.reg, |g, (_, e)| g.join(e.reg)));
                return self.mk(TKind::With(Box::new(r), fields), ty, reg, span);
            }
            if let Some(f) = self.method_of(&r.ty, name) {
                self.note(name_span, name, Kind::Method, self.sigs[f].name_span);
                return self.call_method(f, (recv, r), (name, name_span), args, span);
            }
            if name == "to_s" && !self.structs[s].fields.iter().any(|(f, _)| f == name) {
                self.count("`to_s`", 0, args.len(), span);
                return TExpr { span, ..self.text_of(r) };
            }
            let Some((i, t)) = self.field(&r.ty.clone(), name, name_span) else { return self.bad(span) };
            if !args.is_empty() {
                self.err(Diag::new("E0203", span, format!("`{name}` is a field, and takes no arguments")));
            }
            let reg = r.reg;
            return self.mk(TKind::Field(Box::new(r), i), t, reg, span);
        }
        if let Ty::Array(t) = &r.ty
            && (blocks::METHODS.contains(&name)
                || name == "count" && matches!(args, [Arg { value: Expr { kind: ExprKind::Block(..), .. }, .. }]))
        {
            let t = (**t).clone();
            return self.array_block(r, t, (name, name_span), args, hint, span);
        }
        if let Some(Arg { name: Some((_, s)), .. }) = args.iter().find(|a| a.name.is_some()) {
            self.err(Diag::new("E0101", *s, "only `Struct.new` and `with` take named arguments"));
        }
        let r = if matches!(name, "min" | "max") { self.in_place(vec![r], before).remove(0) } else { r };
        let r = match self.library(r, (name, name_span), args, span) {
            Ok(e) => return e,
            Err(r) => r,
        };
        // What an empty array or hash given as an argument is for.
        let want = |i: usize| match (&r.ty, name, i) {
            (Ty::Array(t), "push", 0) | (Ty::Hash(_, t), "get", 1) => Some((**t).clone()),
            _ => None,
        };
        let mut a: Vec<TExpr> = args.iter().enumerate().map(|(i, x)| self.value(&x.value, want(i).as_ref())).collect();
        use Builtin as B;
        let (b, params, ret): (B, Vec<Ty>, Ty) = match (&r.ty, name) {
            (Ty::Array(_) | Ty::Hash(..) | Ty::Str, "length") => {
                self.count("`length`", 0, a.len(), span);
                return self.length(r, span);
            }
            (Ty::Array(t), "push") => (B::Push, vec![(**t).clone()], Ty::Void),
            (Ty::Array(t), "push_copy") if **t == Ty::Str => (B::PushCopy, vec![Ty::Str], Ty::Void),
            (Ty::Array(t), "pop") => (B::Pop, vec![], (**t).clone()),
            (Ty::Array(t), "sort") if self.has_order(t) => (B::Sort, vec![], r.ty.clone()),
            (Ty::Array(t), "sort") => {
                let msg = format!("{} has no order", self.name(t));
                let help = "say what to compare: `xs.sort_by { |x| … }`";
                self.err(Diag::new("E0202", span, msg).help(help));
                return self.bad(span);
            }
            (Ty::Array(t), "to_s") if **t == Ty::Byte => (B::BytesToStr, vec![], Ty::Str),
            (Ty::Str, "bytesize") => (B::StrByteSize, vec![], Ty::Int),
            (Ty::Str, "byte") => (B::StrByte, vec![Ty::Int], Ty::Int),
            (Ty::Str, "byteslice") => (B::StrByteSlice, vec![Ty::Int, Ty::Int], Ty::Str),
            (Ty::Str, "bytes") => (B::StrBytes, vec![], Ty::Array(Box::new(Ty::Byte))),
            (Ty::Hash(k, v), "get") if a.len() == 1 => (B::HashGet, vec![(**k).clone()], Ty::opt((**v).clone())),
            (Ty::Hash(k, v), "get") => (B::HashGet, vec![(**k).clone(), (**v).clone()], (**v).clone()),
            (Ty::Hash(k, _), "has_key") => (B::HashHas, vec![(**k).clone()], Ty::Bool),
            (Ty::Hash(k, _), "delete") => (B::HashDelete, vec![(**k).clone()], Ty::Void),
            (Ty::Hash(k, _), "keys") => (B::HashKeys, vec![], Ty::Array(k.clone())),
            (Ty::Hash(_, v), "values") => (B::HashValues, vec![], Ty::Array(v.clone())),
            (Ty::Array(t), "sum") if t.is_number() => (B::Sum, vec![], if t.is_whole() { Ty::Int } else { Ty::Float }),
            (Ty::Array(t), "dot") if t.is_number() => {
                (B::Dot, vec![r.ty.clone()], if t.is_whole() { Ty::Int } else { Ty::Float })
            }
            (Ty::Array(t), "to_bytes") if t.is_number() && **t != Ty::Byte => {
                self.count("`to_bytes`", 0, a.len(), span);
                return self.recast(r, Ty::Byte, before, span);
            }
            (Ty::Array(t), "load") if let Some(v) = t.vector() => (B::Load, vec![Ty::Int], v),
            (Ty::Array(t), "store") if let Some(v) = t.vector() => (B::Store, vec![Ty::Int, v], Ty::Void),
            (t, "sum") if t.lanes().is_some() => (B::LanesSum, vec![], Ty::Float),
            (t, "min") if let Some((lane, _)) = t.lanes() => (B::LanesMin, vec![], lane),
            (t, "max") if let Some((lane, _)) = t.lanes() => (B::LanesMax, vec![], lane),
            (t, "abs") if t.lanes().is_some() => (B::Abs, vec![], t.clone()),
            (t, "sqrt") if t.lanes().is_some() => (B::Sqrt, vec![], t.clone()),
            (t, "to_a") if t.lanes().is_some() => {
                self.count("`to_a`", 0, a.len(), span);
                return self.lanes_array(r, span);
            }
            (t, "to_s") if !matches!(t, Ty::Opt(_)) => {
                self.count("`to_s`", 0, a.len(), span);
                let mut s = self.text_of(r);
                s.span = span;
                return s;
            }
            (Ty::Float, "to_f32") if !matches!(r.kind, TKind::Float(_)) => (B::ToFloat, vec![], Ty::Float32),
            (Ty::Float | Ty::Float32, "to_f16") if !matches!(r.kind, TKind::Float(_)) => {
                (B::ToFloat, vec![], Ty::Float16)
            }
            (Ty::Int | Ty::Float | Ty::Float32, "to_f16") => {
                self.count("`to_f16`", 0, a.len(), span);
                let r = if matches!(r.kind, TKind::Int(_)) { r } else { self.coerce(r, &Ty::Float) };
                if matches!(r.kind, TKind::Int(_) | TKind::Float(_)) {
                    return TExpr { span, ..self.coerce(r, &Ty::Float16) };
                }
                return self.plain(TKind::Builtin(B::ToFloat, vec![r]), Ty::Float16, span);
            }
            (Ty::Int | Ty::Float | Ty::Float32, "to_f32") => {
                self.count("`to_f32`", 0, a.len(), span);
                return TExpr { span, ..self.coerce(r, &Ty::Float32) };
            }
            (Ty::Int | Ty::Float | Ty::Float32, "to_f") => {
                self.count("`to_f`", 0, a.len(), span);
                return TExpr { span, ..self.coerce(r, &Ty::Float) };
            }
            (Ty::Int, "to_i" | "floor" | "ceil" | "round") => {
                self.count(&format!("`{name}`"), 0, a.len(), span);
                return TExpr { span, ..self.coerce(r, &Ty::Int) };
            }
            (Ty::Float | Ty::Float32, "to_i") => (B::FloatToInt, vec![], Ty::Int),
            (Ty::Float | Ty::Float32, "floor") => (B::Floor, vec![], Ty::Int),
            (Ty::Float | Ty::Float32, "ceil") => (B::Ceil, vec![], Ty::Int),
            (Ty::Float | Ty::Float32, "round") => (B::Round, vec![], Ty::Int),
            (Ty::Int, "to_byte") => (B::Narrow, vec![], Ty::Byte),
            (Ty::Int, "to_i8") => (B::Narrow, vec![], Ty::Int8),
            (Ty::Int, "to_i16") => (B::Narrow, vec![], Ty::Int16),
            (Ty::Int, "to_i32") => (B::Narrow, vec![], Ty::Int32),
            (Ty::Float32, "sqrt") => (B::Sqrt, vec![], Ty::Float32),
            (Ty::Int | Ty::Float | Ty::Float32, "abs") => (B::Abs, vec![], r.ty.clone()),
            (Ty::Int | Ty::Float, "sqrt") => (B::Sqrt, vec![], Ty::Float),
            (Ty::Array(_) | Ty::Hash(..), "each" | "each_with_index") => {
                self.err(match args.last().map(|a| &a.value.kind) {
                    Some(ExprKind::Block(..)) => Diag::new("E0202", span, format!("`{name}` gives no value"))
                        .help("put it on a line of its own, or use `map` to make an array"),
                    _ => Diag::new("E0203", name_span, format!("`{name}` takes a block"))
                        .help(format!("write it as `xs.{name} {{ |x| … }}`")),
                });
                return self.bad(span);
            }
            (t, _) => {
                // The type of a generic function decides whether it has it.
                if matches!(t, Ty::Array(t) if **t == Ty::Error) && ["sum", "dot", "to_s"].contains(&name) {
                    return self.bad(span);
                }
                let all = library::known(t);
                let near = library::meant(name, &all);
                let msg = format!("{} has no method `{name}`", self.name(t));
                let mut d = Diag::new("E0204", name_span, msg).help(format!("it has {}", all.join(", ")));
                if let Some(new) = self.in_maths(t, r.span, name, args.is_empty()) {
                    d = d.fix(span, new, true);
                } else if let Some(n) = near {
                    d = d.fix(name_span, n, false);
                }
                self.err(d);
                return self.bad(span);
            }
        };
        if !self.count(&format!("`{name}`"), params.len(), a.len(), span) {
            return self.bad(span);
        }
        a = a.into_iter().zip(&params).map(|(e, t)| self.coerce(e, t)).collect();
        if matches!(b, B::Sum | B::Dot) {
            a.insert(0, r);
            let a = self.in_place(a, before);
            return self.plain(TKind::Builtin(b, a), ret, span);
        }
        let r = if b == B::Sqrt { self.coerce(r, &ret) } else { r };
        if b == B::Push {
            self.fits_array(&r, &a[0], Some(name_span));
        }
        self.effects.shortens |= b == B::Pop;
        self.effects.allocates |=
            matches!(b, B::Push | B::PushCopy | B::BytesToStr | B::StrBytes | B::HashKeys | B::HashValues | B::Sort);
        let reg = match b {
            B::Pop | B::StrByteSlice => r.reg,
            B::HashGet => a.get(1).map_or(r.reg, |other| r.reg.join(other.reg)),
            B::HashKeys | B::HashValues | B::Sort => r.reg.join(self.fresh()),
            _ => self.fresh(),
        };
        a.insert(0, r);
        self.mk(TKind::Builtin(b, a), ret, reg, span)
    }

    fn construct(
        &mut self,
        (ty, ty_span): (&str, Span),
        (method, method_span): (&str, Span),
        args: &[Arg],
        hint: Option<&Ty>,
        span: Span,
    ) -> TExpr {
        if ty == "Hash" {
            let help = "write `let h: Hash<String, Int> = {}`";
            self.err(Diag::new("E0204", method_span, "a hash is made with braces").help(help));
            return self.bad(span);
        }
        let known = self.struct_named(ty, ty_span);
        self.offer_made(ty, known, method);
        if known.is_none() {
            self.known_type(ty, ty_span);
            self.note_known(method_span, method, builtins::of_name(ty));
        }
        if known.is_none() && ty == "Math" {
            return self.maths((method, method_span), args, span);
        }
        if let (None, Some(t)) = (known, library::packed(ty)) {
            return self.numbers_in(t, (method, method_span), args, span);
        }
        if let (None, "Float32x8" | "Floatx4") = (known, ty) {
            let t = if ty == "Floatx4" { Ty::Floatx4 } else { Ty::Float32x8 };
            return self.new_lanes(t, (method, method_span), args, span);
        }
        if known.is_none() && matches!(ty, "File" | "System" | "GPU") {
            return self.system(ty, (method, method_span), args, span);
        }
        if known.is_none() && ty == "JSON" {
            return self.json((method, method_span), args, hint, span);
        }
        if known.is_none() && ty != "Array" {
            self.no_type(ty, &["Array", "File", "Float32x8", "Floatx4", "GPU", "JSON", "Math", "System"], ty_span);
            return self.bad(span);
        }
        if let Some(s) = known {
            return match hint {
                _ if self.structs[s].generics.is_empty() => self.construct_in(s, (method, method_span), args, span),
                // `let s: Stack<Int> = Stack.new(items: [])`
                Some(Ty::Struct(h)) if self.origin(*h) == s => self.construct_in(*h, (method, method_span), args, span),
                _ => self.infer(s, (method, method_span), args, span),
            };
        }
        if method != "new" {
            self.err(Diag::new("E0204", method_span, "`Array` only has `new`"));
            return self.bad(span);
        }
        if !self.count("`Array.new`", 2, args.len(), span) {
            return self.bad(span);
        }
        self.effects.allocates = true;
        let n = self.typed(&args[0].value, &Ty::Int);
        // `let b: Byte[] = Array.new(n, 0)`: the declared type says what 0 is.
        let of = match hint {
            Some(Ty::Array(t)) if t.is_number() || matches!(**t, Ty::Opt(_)) => Some(&**t),
            _ => None,
        };
        let v = self.value(&args[1].value, of);
        let v = if let Some(t) = of { self.coerce(v, t) } else { v };
        if v.ty == Ty::Error {
            return v;
        }
        if matches!(v.ty, Ty::Array(_)) {
            self.err(
                Diag::new("E0202", v.span, "every element would be this same array")
                    .help("start with `let rows: Int[][] = []` and push a new array for each row"),
            );
            return self.bad(span);
        }
        let (t, reg) = (Ty::Array(Box::new(v.ty.clone())), self.fresh().join(v.reg));
        self.mk(TKind::ArrayFill(Box::new(n), Box::new(v)), t, reg, span)
    }

    /// `Point.new(…)` or `Shape.Circle(…)`, for a struct whose types are known.
    fn construct_in(&mut self, s: usize, (method, at): (&str, Span), args: &[Arg], span: Span) -> TExpr {
        if self.is_enum(&Ty::Struct(s)).is_some() {
            return self.variant(s, (method, at), args, span);
        }
        if method != "new" {
            return self.only_new(s, method, at, span);
        }
        self.note_known(at, method, builtins::MADE);
        self.note_arguments(s, method, args);
        let given = self.fields(s, args, false, span);
        self.build(s, method, given, span)
    }

    /// The arguments of `new` (all fields) or `with` (some, by name).
    fn fields(&mut self, s: usize, args: &[Arg], partial: bool, span: Span) -> Vec<(usize, TExpr)> {
        let (all, what) = (self.structs[s].fields.clone(), format!("`{}.new`", self.structs[s].name));
        self.given(&all, &what, args, partial, span)
    }

    /// The values given for the fields `all` of `what`.
    fn given(
        &mut self,
        all: &[(String, Ty)],
        what: &str,
        args: &[Arg],
        partial: bool,
        span: Span,
    ) -> Vec<(usize, TExpr)> {
        let before = self.diags.len();
        let names: Vec<&str> = all.iter().map(|(n, _)| n.as_str()).collect();
        let slots = self.slots(&names, what, args, partial);
        let unknown = self.diags.len() > before;
        let mut out: Vec<(usize, TExpr)> = Vec::new();
        for (a, slot) in args.iter().zip(slots) {
            if let Some(i) = slot {
                out.push((i, self.typed(&a.value, &all[i].1)));
            }
        }
        if !partial && !unknown {
            self.missing(all, what, args.len(), &mut out, span);
        }
        out
    }
}

/// The last expression of a function is what it returns, as in Soli.
fn return_last(stmts: &mut [Stmt]) {
    end_with(stmts, &|e| StmtKind::Return(Some(e)));
}

/// Turns the last expression into another statement, in each branch.
fn end_with(stmts: &mut [Stmt], make: &dyn Fn(Expr) -> StmtKind) {
    let Some(last) = stmts.last_mut() else { return };
    match &mut last.kind {
        StmtKind::Expr(e) if !diverges(e) => last.kind = make(e.clone()),
        StmtKind::If { then, els, .. } => {
            end_with(then, make);
            end_with(els, make);
        }
        StmtKind::Match { arms, .. } => arms.iter_mut().for_each(|a| end_with(&mut a.body, make)),
        StmtKind::Arena(b) | StmtKind::Group(b) => end_with(b, make),
        StmtKind::Try { body, catch, .. } => {
            end_with(body, make);
            if let Some((_, b)) = catch {
                end_with(b, make);
            }
        }
        _ => {}
    }
}

fn diverges(e: &Expr) -> bool {
    matches!(&e.kind, ExprKind::Call { name, .. } if name == "throw" || name == "exit")
}

fn returns(b: &[TStmt]) -> bool {
    always(b, &|s| matches!(s, TStmt::Return(_)))
}

/// Are they the same type? One that is unknown is like all the others.
/// Does every way through these statements meet one that is an `end`?
fn always(b: &[TStmt], end: &dyn Fn(&TStmt) -> bool) -> bool {
    b.iter().any(|s| match s {
        s if end(s) => true,
        TStmt::Expr(e) => matches!(e.kind, TKind::Builtin(Builtin::Panic, _)),
        TStmt::If { then, els, .. } => always(then, end) && always(els, end),
        TStmt::Arena(b) => always(b, end),
        TStmt::Try(t) => match &t.then {
            After::Catch(_, b) => always(&t.body, end) && always(b, end),
            After::Finally(b) => always(&t.body, end) || always(b, end),
        },
        TStmt::While { cond, breaks, .. } => matches!(cond.kind, TKind::Bool(true)) && !breaks,
        _ => false,
    })
}

/// Is it a `Float` whose value is known here?
fn literal_float(e: &TExpr) -> bool {
    e.ty == Ty::Float && matches!(fold(e), Some(TKind::Float(_)))
}

fn fold(e: &TExpr) -> Option<TKind> {
    compute(e).ok()
}

/// The same. When every part is known, and the result is not a number, says why.
fn compute(e: &TExpr) -> Result<TKind, Option<&'static str>> {
    const LARGE: Option<&str> = Some("the value of this constant does not fit in an Int");
    const ZERO: Option<&str> = Some("the value of this constant is divided by zero");
    match &e.kind {
        TKind::Int(_) | TKind::Float(_) | TKind::Bool(_) | TKind::Str(_) => Ok(e.kind.clone()),
        TKind::Builtin(Builtin::IntToFloat, a) => match compute(&a[0])? {
            TKind::Int(v) => Ok(TKind::Float(v as f64)),
            _ => Err(None),
        },
        TKind::Bin(op, l, r) => match (compute(l)?, compute(r)?) {
            (TKind::Int(a), TKind::Int(b)) => Ok(TKind::Int(match op {
                BinOp::Add => a.checked_add(b).ok_or(LARGE)?,
                BinOp::Sub => a.checked_sub(b).ok_or(LARGE)?,
                BinOp::Mul => a.checked_mul(b).ok_or(LARGE)?,
                BinOp::Div | BinOp::Rem if b == 0 => return Err(ZERO),
                BinOp::Div => a.checked_div(b).ok_or(LARGE)?,
                BinOp::Rem => a.checked_rem(b).ok_or(LARGE)?,
                // The 6 low bits of the count, as in the program that runs.
                BinOp::Shl => a << (b & 63),
                BinOp::Shr => a >> (b & 63),
                BinOp::BitOr => a | b,
                BinOp::BitAnd => a & b,
                BinOp::BitXor => a ^ b,
                _ => return Err(None),
            })),
            (TKind::Float(a), TKind::Float(b)) => Ok(TKind::Float(match op {
                BinOp::Add => a + b,
                BinOp::Sub => a - b,
                BinOp::Mul => a * b,
                BinOp::Div => a / b,
                BinOp::Rem => a % b,
                _ => return Err(None),
            })),
            _ => Err(None),
        },
        _ => Err(None),
    }
}

/// The closest name, if it is close enough to be a slip of the hand.
fn nearest(n: &str, names: impl Iterator<Item = String>) -> Option<String> {
    let limit = if n.chars().count() <= 3 { 1 } else { 2 };
    names
        .filter(|c| c != n && !c.is_empty())
        .map(|c| (distance(n, &c), c))
        .filter(|(d, _)| *d <= limit)
        .min()
        .map(|(_, c)| c)
}

fn distance(a: &str, b: &str) -> usize {
    let b: Vec<char> = b.chars().collect();
    let mut row: Vec<usize> = (0..=b.len()).collect();
    for (i, x) in a.chars().enumerate() {
        let mut diag = row[0];
        row[0] = i + 1;
        for (j, y) in b.iter().enumerate() {
            let next = (diag + (x != *y) as usize).min(row[j] + 1).min(row[j + 1] + 1);
            diag = row[j + 1];
            row[j + 1] = next;
        }
    }
    row[b.len()]
}
