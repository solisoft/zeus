//! The typed tree: what the checker proves and the code generator trusts.

use crate::ast::{BinOp, FnKind};
use crate::diag::Span;

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub enum Ty {
    Int,
    Float,
    /// A `Float` of 32 bits: half the memory, twice as many in one instruction.
    Float32,
    Bool,
    /// Storage for one byte. It widens to `Int`, and all arithmetic is on `Int`.
    Byte,
    Str,
    Void,
    Array(Box<Ty>),
    /// Keys are `Int` or `Str`.
    Hash(Box<Ty>, Box<Ty>),
    Struct(usize),
    /// Already reported: agrees with everything, so that one mistake is one error.
    Error,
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
    ArrayLen,
    Push,
    PushCopy,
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
    HashLen,
    HashGet,
    HashHas,
    HashDelete,
    HashKeys,
    HashValues,
    ByteToInt,
    IntToByte,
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
    Hash(Vec<(TExpr, TExpr)>),
    /// Fields in the order they were written, which is the order they run in.
    Struct(Vec<(usize, TExpr)>),
    With(Box<TExpr>, Vec<(usize, TExpr)>),
    Error,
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
    },
    ForRange {
        var: usize,
        from: TExpr,
        to: TExpr,
        inclusive: bool,
        body: Vec<TStmt>,
    },
    ForEach {
        var: usize,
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
    Return(Option<TExpr>),
    Break,
    Next,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Effects {
    pub prints: bool,
    pub allocates: bool,
    pub calls_c: bool,
}

#[derive(Debug, Clone)]
pub struct Var {
    pub name: String,
    pub ty: Ty,
    pub reg: Region,
    pub assignable: bool,
}

#[derive(Debug, Clone)]
pub struct Func {
    pub name: String,
    /// Its name in the IR: two files can have a private function of one name.
    pub symbol: String,
    pub kind: FnKind,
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
}

#[derive(Debug, Clone)]
pub struct Struct {
    pub name: String,
    pub fields: Vec<(String, Ty)>,
    pub span: Span,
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
        let params: Vec<String> = f.params.iter().map(|(n, t)| format!("{n}: {}", self.ty_name(t))).collect();
        let lead = match f.kind {
            FnKind::Normal => "",
            FnKind::Export => "export ",
            FnKind::Extern => "extern ",
        };
        let ret = if f.ret == Ty::Void { String::new() } else { format!(" -> {}", self.ty_name(&f.ret)) };
        format!("{lead}def {}({}){ret}", f.name, params.join(", "))
    }
}

pub fn ty_name(structs: &[Struct], t: &Ty) -> String {
    match t {
        Ty::Int => "Int".into(),
        Ty::Float => "Float".into(),
        Ty::Float32 => "Float32".into(),
        Ty::Bool => "Bool".into(),
        Ty::Byte => "Byte".into(),
        Ty::Str => "String".into(),
        Ty::Void => "nothing".into(),
        Ty::Array(t) => format!("{}[]", ty_name(structs, t)),
        Ty::Hash(k, v) => format!("Hash<{}, {}>", ty_name(structs, k), ty_name(structs, v)),
        Ty::Struct(i) => structs[*i].name.clone(),
        Ty::Error => "?".into(),
    }
}
