//! The typed tree: what the checker proves and the code generator trusts.

use crate::ast::{BinOp, FnKind};
use crate::diag::Span;
use crate::natives::Native;

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub enum Ty {
    Int,
    Float,
    /// A `Float` of 32 bits: half the memory, twice as many in one instruction.
    Float32,
    Bool,
    /// Storage for one byte. It widens to `Int`, and all arithmetic is on `Int`.
    Byte,
    /// The same with a sign, on 8, 16 and 32 bits.
    Int8,
    Int16,
    Int32,
    /// Storage for half a `Float32`, which it widens to.
    Float16,
    /// Vectors: 8 floats of 32 bits, and 4 of 64 bits.
    Float32x8,
    Floatx4,
    Str,
    Void,
    Array(Box<Ty>),
    /// Keys are `Int` or `Str`.
    Hash(Box<Ty>, Box<Ty>),
    Struct(usize),
    /// A value, or nil.
    Opt(Box<Ty>),
    /// A block, which only a parameter can hold: what it takes, what it gives.
    Fn(Vec<Ty>, Box<Ty>),
    /// Already reported: agrees with everything, so that one mistake is one error.
    Error,
}

impl Ty {
    /// `t?`. One that already accepts nil stays as it is.
    pub fn opt(t: Ty) -> Ty {
        if matches!(t, Ty::Opt(_)) { t } else { Ty::Opt(Box::new(t)) }
    }
    /// The type to compute with, for one that only stores.
    pub fn wide(&self) -> Option<Ty> {
        match self {
            Ty::Byte | Ty::Int8 | Ty::Int16 | Ty::Int32 => Some(Ty::Int),
            Ty::Float16 => Some(Ty::Float32),
            _ => None,
        }
    }
    /// What a vector is made of, and how many times.
    pub fn lanes(&self) -> Option<(Ty, usize)> {
        match self {
            Ty::Float32x8 => Some((Ty::Float32, 8)),
            Ty::Floatx4 => Some((Ty::Float, 4)),
            _ => None,
        }
    }
    /// The vector of these floats.
    pub fn vector(&self) -> Option<Ty> {
        match self {
            Ty::Float32 => Some(Ty::Float32x8),
            Ty::Float => Some(Ty::Floatx4),
            _ => None,
        }
    }
    pub fn is_whole(&self) -> bool {
        matches!(self, Ty::Int | Ty::Byte | Ty::Int8 | Ty::Int16 | Ty::Int32)
    }
    pub fn is_float(&self) -> bool {
        matches!(self, Ty::Float | Ty::Float32 | Ty::Float16)
    }
    pub fn is_number(&self) -> bool {
        self.is_whole() || self.is_float()
    }
    /// The lowest and the highest number that fits.
    pub fn ends(&self) -> Option<(i64, i64)> {
        match self {
            Ty::Byte => Some((0, 255)),
            Ty::Int8 => Some((i8::MIN.into(), i8::MAX.into())),
            Ty::Int16 => Some((i16::MIN.into(), i16::MAX.into())),
            Ty::Int32 => Some((i32::MIN.into(), i32::MAX.into())),
            _ => None,
        }
    }
    /// How the runtime calls the type of the items of an array: see `KIND_INT`.
    pub fn kind(&self) -> i64 {
        match self {
            Ty::Int => 0,
            Ty::Float => 1,
            Ty::Float32 => 2,
            Ty::Byte => 3,
            Ty::Str => 4,
            Ty::Bool => 5,
            Ty::Int8 => 6,
            Ty::Int16 => 7,
            Ty::Int32 => 8,
            Ty::Float16 => 9,
            _ => -1,
        }
    }
}

/// Where the memory behind a value may live, as arena depths: 0 is the program
/// itself (string literals), 1 is the caller's arena, 2 and up are the `arena`
/// blocks around the code.
///
/// `hi` is the shortest-lived memory the value may reach, so it bounds where
/// the value may go. `lo` is the longest-lived array it may reach that can hold
/// references: a reference may be stored through the value only if it lives at
/// least that long. Parameters have `lo` 0, since only the caller knows.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Region {
    pub lo: usize,
    pub hi: usize,
}

impl Region {
    pub const NONE: Region = Region { lo: usize::MAX, hi: 0 };
    pub fn join(self, o: Region) -> Region {
        Region { lo: self.lo.min(o.lo), hi: self.hi.max(o.hi) }
    }
}

#[derive(Debug, Clone)]
pub struct TExpr {
    pub kind: TKind,
    pub ty: Ty,
    pub reg: Region,
    pub span: Span,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Builtin {
    Print,
    Swap,
    Clock,
    Assert,
    Panic,
    /// Ends the program.
    Exit,
    ArrayLen,
    Push,
    PushCopy,
    /// Adds the bytes of a text to an array of them. This one and the four after
    /// it are for the functions of the compiler that are written in Zeus.
    Append,
    /// The text that the bytes of an array are, without a copy: nothing changes
    /// the array after that.
    AsText,
    /// How many of the 16 bytes of a text from an index stand for themselves
    /// between the quotes of a JSON text.
    Plain,
    /// Where the program is, as a number, and an error at such a place.
    Here,
    FailAt,
    Pop,
    StrLen,
    StrByteSize,
    StrByte,
    StrByteSlice,
    StrBytes,
    BytesToStr,
    Sqrt,
    Abs,
    Floor,
    Ceil,
    Round,
    ToStr,
    IntToFloat,
    FloatToInt,
    /// From any float to the one the expression has.
    ToFloat,
    Sum,
    Dot,
    /// The lowest and the highest number of an array that is not empty.
    Min,
    Max,
    /// A vector from one number for all its lanes, or from one for each.
    Lanes,
    /// One of them.
    Lane,
    LanesSum,
    LanesMin,
    LanesMax,
    LanesSame,
    /// The lowest and the highest of two vectors, lane by lane.
    LanesLeast,
    LanesMost,
    /// A vector from the elements of an array that start at an index, and back.
    Load,
    Store,
    /// The same memory as numbers of another type, in a new array.
    Recast,
    /// `xs.slice(from, to)`, for a builtin that only reads it now: the elements
    /// stay where they are.
    View,
    HashLen,
    HashGet,
    HashHas,
    HashDelete,
    HashKeys,
    HashValues,
    /// A whole number to `Int`.
    Widen,
    /// From an `Int`. Only `Byte` takes those that do not fit: it keeps their low bits.
    Narrow,
    Sort,
    /// The items of an array in the order of the keys of another.
    SortBy,
    /// Cuts an array that was made longer than what went in it.
    SetLen,
    /// Do two arrays share memory? They are the same one, or a host gave two
    /// parts of one.
    SameArray,
    /// A function of C on floats, of 64 or of 32 bits: `sin`, `pow`.
    Math(&'static &'static str),
    /// A whole number to a whole power.
    Power,
    Native(&'static Native),
}

#[derive(Debug, Clone)]
pub enum TKind {
    Int(i64),
    Float(f64),
    Bool(bool),
    Str(String),
    Concat(Vec<TExpr>),
    Var(usize),
    Bin(BinOp, Box<TExpr>, Box<TExpr>),
    And(Box<TExpr>, Box<TExpr>),
    Or(Box<TExpr>, Box<TExpr>),
    Not(Box<TExpr>),
    Neg(Box<TExpr>),
    Call(usize, Vec<TExpr>),
    Builtin(Builtin, Vec<TExpr>),
    /// An element of an array, or the value of a key.
    Index(Box<TExpr>, Box<TExpr>),
    Field(Box<TExpr>, usize),
    Array(Vec<TExpr>),
    ArrayFill(Box<TExpr>, Box<TExpr>),
    /// An array whose items are not set yet.
    ArrayRoom(Box<TExpr>),
    Hash(Vec<(TExpr, TExpr)>),
    /// Fields in the order they were written, which is the order they run in.
    Struct(Vec<(usize, TExpr)>),
    With(Box<TExpr>, Vec<(usize, TExpr)>),
    /// Statements to run first, for the value after them.
    Do(Vec<TStmt>, Box<TExpr>),
    Block(Box<Block>),
    /// What a method that gives no value leaves after its changes.
    Nothing,
    /// Calls the block that a parameter holds.
    CallBlock(Box<TExpr>, Vec<TExpr>),
    Error,
}

/// A loop whose turns run on several cores.
#[derive(Debug, Clone)]
pub struct Parallel {
    /// `gpu for`: the graphics card runs them, when there is one.
    pub card: bool,
    /// The number of the turn.
    pub var: usize,
    /// The loop has totals, and this is the number of the part of its turns
    /// that each core takes.
    pub part: Option<usize>,
    pub from: TExpr,
    pub to: TExpr,
    pub inclusive: bool,
    /// The turns are those of `0...wide`, or some of them.
    pub wide: Option<TExpr>,
    /// Stop the program when two arrays that have to differ are the same one.
    pub guards: Vec<TStmt>,
    /// Runs the turns from its first parameter to its second one.
    pub turns: Block,
    pub span: Span,
}

/// A `try` with a `catch`, or with a `finally`. One with both is two of them.
#[derive(Debug, Clone)]
pub struct Try {
    pub body: Vec<TStmt>,
    /// The variables that only the body uses.
    pub own: Vec<usize>,
    pub then: After,
    pub span: Span,
}

#[derive(Debug, Clone)]
pub enum After {
    /// After an error, whose message goes in the variable.
    Catch(Option<usize>, Vec<TStmt>),
    /// In any case, before what the body wanted to do: go on, leave, or fail.
    Finally(Vec<TStmt>),
}

impl Try {
    pub fn after(&self) -> &[TStmt] {
        match &self.then {
            After::Catch(_, b) | After::Finally(b) => b,
        }
    }
}

/// A block given to a function. Its body uses the variables around it.
#[derive(Debug, Clone)]
pub struct Block {
    pub params: Vec<usize>,
    /// The variables it creates, its parameters included.
    pub own: std::ops::Range<usize>,
    pub body: Vec<TStmt>,
    pub ret: Ty,
}

#[derive(Debug, Clone)]
pub enum TStmt {
    /// Writes a variable, or a field inside one.
    Set {
        var: usize,
        path: Vec<usize>,
        value: TExpr,
    },
    /// Writes an element of an array or the value of a key, or a field inside one.
    Store {
        arr: TExpr,
        idx: TExpr,
        path: Vec<usize>,
        value: TExpr,
        /// The element exists: there is nothing to check.
        known: bool,
    },
    Expr(TExpr),
    If {
        cond: TExpr,
        then: Vec<TStmt>,
        els: Vec<TStmt>,
    },
    While {
        cond: TExpr,
        body: Vec<TStmt>,
        /// A `break` leaves it.
        breaks: bool,
    },
    ForRange {
        var: usize,
        from: TExpr,
        to: TExpr,
        inclusive: bool,
        body: Vec<TStmt>,
    },
    Parallel(Box<Parallel>),
    ForEach {
        var: usize,
        /// Counts from 0, and has the number of turns after the loop.
        index: Option<usize>,
        arr: TExpr,
        body: Vec<TStmt>,
    },
    ForHash {
        key: usize,
        value: Option<usize>,
        hash: TExpr,
        body: Vec<TStmt>,
    },
    Arena(Vec<TStmt>),
    Try(Box<Try>),
    Return(Option<TExpr>),
    Break,
    Next,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Effects {
    pub prints: bool,
    pub allocates: bool,
    pub calls_c: bool,
    /// It reads files or the environment.
    pub reads_system: bool,
    /// It changes files, reads the input or ends the program.
    pub changes_system: bool,
    /// It takes elements out of an array.
    pub shortens: bool,
    /// It uses what the library keeps.
    pub keeps: bool,
    /// It runs a block that it is given, whose own effects count for the caller.
    pub runs_block: bool,
}

#[derive(Debug, Clone)]
pub struct Var {
    pub name: String,
    pub ty: Ty,
    pub reg: Region,
    pub set_by: SetBy,
    /// Its name where it is declared. Empty for one that the compiler makes.
    pub at: Span,
}

/// Only the program can assign a variable: the others are set for it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SetBy {
    Program,
    /// It starts with a copy of what the caller gives, and the program can
    /// assign it, but not its fields.
    Caller,
    Loop,
    Pattern,
}

#[derive(Debug, Clone)]
pub struct Func {
    pub name: String,
    /// Its name in the IR: two files can have a private function of one name.
    pub symbol: String,
    pub kind: FnKind,
    /// Declared with `pure`: external side effects are refused.
    pub pure: bool,
    /// The variables that the library keeps from one call to the next, and the
    /// function that makes each. They come after the parameters.
    pub keeps: Vec<(usize, usize)>,
    /// It has types that a call decides. Only the versions made for the calls
    /// are compiled, and `made_from` tells which function they come from.
    pub generic: bool,
    pub made_from: Option<usize>,
    pub method: Option<Method>,
    /// The value that a method runs on comes last.
    pub params: Vec<(String, Ty)>,
    pub ret: Ty,
    pub vars: Vec<Var>,
    pub body: Vec<TStmt>,
    pub calls: Vec<usize>,
    /// It can be running more than once at the same time: it calls itself, or
    /// something that calls it back.
    pub recursive: bool,
    pub effects: Effects,
    pub span: Span,
    /// Its first line.
    pub head: Span,
}

#[derive(Debug, Clone)]
pub struct Method {
    /// The fields that it may write. It returns them before its own value.
    pub changes: Vec<String>,
    /// The type it was declared with.
    pub ret: Ty,
}

#[derive(Debug, Clone, Default)]
pub struct Struct {
    pub name: String,
    /// The names of the types that it leaves open, as `T` in `struct Stack<T>`.
    /// Each use with other types is a struct of its own.
    pub generics: Vec<String>,
    /// Which struct it was made from, and with which types.
    pub of: Option<(usize, Vec<Ty>)>,
    /// One of these types is not known: only a function that is not compiled
    /// uses it.
    pub open: bool,
    pub fields: Vec<(String, Ty)>,
    /// It is an enum: its first field is the number of the variant.
    pub variants: Vec<Variant>,
    pub span: Span,
}

#[derive(Debug, Clone)]
pub struct Variant {
    pub name: String,
    pub fields: Vec<(String, Ty)>,
    /// The field of the struct where each one is.
    pub slots: Vec<usize>,
}

#[derive(Debug, Default)]
pub struct Module {
    pub structs: Vec<Struct>,
    /// The declared functions, then the file's own statements as the last one.
    pub fns: Vec<Func>,
}

impl Module {
    pub fn ty_name(&self, t: &Ty) -> String {
        ty_name(&self.structs, t)
    }
    pub fn signature(&self, f: &Func) -> String {
        let given = f.params.len() - f.method.is_some() as usize;
        let params: Vec<String> = f.params[..given].iter().map(|(n, t)| format!("{n}: {}", self.ty_name(t))).collect();
        let ret = f.method.as_ref().map_or(&f.ret, |m| &m.ret);
        let lead = match f.kind {
            FnKind::Normal => "",
            FnKind::Export => "export ",
            FnKind::Extern => "extern ",
            FnKind::Keep => {
                let ty = f.keeps.last().map_or(&Ty::Error, |(var, _)| &f.vars[*var].ty);
                return format!("{}: {}", f.name, self.ty_name(ty));
            }
        };
        let ret = if *ret == Ty::Void { String::new() } else { format!(" -> {}", self.ty_name(ret)) };
        format!("{lead}def {}({}){ret}", f.name, params.join(", "))
    }
}

/// Stands for a type that nobody knows yet, and is in no name.
pub const UNKNOWN: &str = "\0";

pub fn ty_name(structs: &[Struct], t: &Ty) -> String {
    match t {
        Ty::Int => "Int".into(),
        Ty::Float => "Float".into(),
        Ty::Float32 => "Float32".into(),
        Ty::Bool => "Bool".into(),
        Ty::Byte => "Byte".into(),
        Ty::Int8 => "Int8".into(),
        Ty::Int16 => "Int16".into(),
        Ty::Int32 => "Int32".into(),
        Ty::Float16 => "Float16".into(),
        Ty::Float32x8 => "Float32x8".into(),
        Ty::Floatx4 => "Floatx4".into(),
        Ty::Str => "String".into(),
        Ty::Void => "nothing".into(),
        Ty::Array(t) => format!("{}[]", ty_name(structs, t)),
        Ty::Hash(k, v) => format!("Hash<{}, {}>", ty_name(structs, k), ty_name(structs, v)),
        Ty::Struct(i) if !structs[*i].generics.is_empty() => {
            format!("{}<{}>", structs[*i].name, structs[*i].generics.join(", "))
        }
        Ty::Struct(i) => structs[*i].name.clone(),
        Ty::Opt(t) => format!("{}?", ty_name(structs, t)),
        Ty::Fn(params, ret) => {
            let params: Vec<String> = params.iter().map(|t| ty_name(structs, t)).collect();
            let ret = if **ret == Ty::Void { "Void".into() } else { ty_name(structs, ret) };
            format!("Fn({}) -> {ret}", params.join(", "))
        }
        Ty::Error => UNKNOWN.into(),
    }
}

/// What `walk` meets.
pub enum Node<'a> {
    Expr(&'a TExpr),
    /// A variable that a statement writes, and where.
    Sets(usize, Span),
    /// The new value of a whole variable.
    Value(usize, &'a TExpr),
    /// A loop with this counter goes from a number to the one before another.
    Counts(usize, &'a TExpr, &'a TExpr),
    /// An element that a statement writes: the array and the index.
    Store(&'a TExpr, &'a TExpr),
    /// A variable that takes the elements of an array, or the values of a hash.
    Each(usize, &'a TExpr),
    Parallel(&'a Parallel),
    Try(&'a Try),
}

/// Goes through statements and everything inside them.
pub fn walk<'a>(b: &'a [TStmt], see: &mut dyn FnMut(Node<'a>)) {
    for s in b {
        match s {
            TStmt::Set { var, path, value } => {
                see(Node::Sets(*var, value.span));
                if path.is_empty() {
                    see(Node::Value(*var, value));
                }
                walk_expr(value, see);
            }
            TStmt::Store { arr, idx, value, .. } => {
                see(Node::Store(arr, idx));
                [arr, idx, value].into_iter().for_each(|e| walk_expr(e, see));
            }
            TStmt::Parallel(p) => {
                see(Node::Parallel(p));
                walk_expr(&p.from, see);
                walk_expr(&p.to, see);
                walk(&p.guards, see);
                walk(&p.turns.body, see);
            }
            TStmt::Expr(e) | TStmt::Return(Some(e)) => walk_expr(e, see),
            TStmt::If { cond, then, els } => {
                walk_expr(cond, see);
                walk(then, see);
                walk(els, see);
            }
            TStmt::While { cond, body, .. } => {
                walk_expr(cond, see);
                walk(body, see);
            }
            TStmt::ForRange { var, from, to, inclusive, body } => {
                see(Node::Sets(*var, from.span));
                if !inclusive {
                    see(Node::Counts(*var, from, to));
                }
                walk_expr(from, see);
                walk_expr(to, see);
                walk(body, see);
            }
            TStmt::ForEach { var, index, arr, body } => {
                [Some(*var), *index].into_iter().flatten().for_each(|v| see(Node::Sets(v, arr.span)));
                see(Node::Each(*var, arr));
                walk_expr(arr, see);
                walk(body, see);
            }
            TStmt::ForHash { key, value, hash, body } => {
                [Some(*key), *value].into_iter().flatten().for_each(|v| see(Node::Sets(v, hash.span)));
                see(Node::Each(value.unwrap_or(*key), hash));
                walk_expr(hash, see);
                walk(body, see);
            }
            TStmt::Arena(body) => walk(body, see),
            TStmt::Try(t) => {
                see(Node::Try(t));
                walk(&t.body, see);
                if let After::Catch(Some(v), _) = t.then {
                    see(Node::Sets(v, t.span));
                }
                walk(t.after(), see);
            }
            TStmt::Return(None) | TStmt::Break | TStmt::Next => {}
        }
    }
}

/// Does computing `e` leave everything as it was? Not every answer is known: no
/// is always right.
pub fn only_reads(e: &TExpr) -> bool {
    let mut quiet = true;
    walk_expr(e, &mut |n| {
        quiet &= matches!(n, Node::Expr(e) if matches!(
            e.kind,
            TKind::Int(_)
                | TKind::Float(_)
                | TKind::Var(_)
                | TKind::Bin(..)
                | TKind::Neg(_)
                | TKind::Field(..)
                | TKind::Index(..)
                | TKind::Builtin(Builtin::ArrayLen | Builtin::View | Builtin::Widen, _)
        ));
    });
    quiet
}

pub fn walk_expr<'a>(e: &'a TExpr, see: &mut dyn FnMut(Node<'a>)) {
    see(Node::Expr(e));
    match &e.kind {
        TKind::Bin(_, a, b) | TKind::And(a, b) | TKind::Or(a, b) | TKind::Index(a, b) | TKind::ArrayFill(a, b) => {
            walk_expr(a, see);
            walk_expr(b, see);
        }
        TKind::Not(a) | TKind::Neg(a) | TKind::Field(a, _) | TKind::ArrayRoom(a) => walk_expr(a, see),
        TKind::Concat(items) | TKind::Array(items) | TKind::Call(_, items) | TKind::Builtin(_, items) => {
            items.iter().for_each(|e| walk_expr(e, see));
        }
        TKind::CallBlock(f, items) => {
            walk_expr(f, see);
            items.iter().for_each(|e| walk_expr(e, see));
        }
        TKind::Hash(items) => items.iter().for_each(|(k, v)| {
            walk_expr(k, see);
            walk_expr(v, see);
        }),
        TKind::Struct(fields) => fields.iter().for_each(|(_, e)| walk_expr(e, see)),
        TKind::With(base, fields) => {
            walk_expr(base, see);
            fields.iter().for_each(|(_, e)| walk_expr(e, see));
        }
        TKind::Do(first, e) => {
            walk(first, see);
            walk_expr(e, see);
        }
        TKind::Block(b) => walk(&b.body, see),
        TKind::Int(_) | TKind::Float(_) | TKind::Bool(_) | TKind::Str(_) | TKind::Var(_) => {}
        TKind::Nothing | TKind::Error => {}
    }
}
