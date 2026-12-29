//! The tree the parser builds: names and shapes, no types yet.

use crate::diag::Span;

#[derive(Debug, Clone)]
pub enum TypeExpr {
    Name(String, Span),
    Array(Box<TypeExpr>, Span),
    /// `T?`
    Opt(Box<TypeExpr>, Span),
    /// `Hash<K, V>`
    Hash(Box<TypeExpr>, Box<TypeExpr>, Span),
    /// `Fn(A, B) -> C`
    Fn(Vec<TypeExpr>, Box<TypeExpr>, Span),
}

impl TypeExpr {
    pub fn span(&self) -> Span {
        match self {
            TypeExpr::Name(_, s)
            | TypeExpr::Array(_, s)
            | TypeExpr::Opt(_, s)
            | TypeExpr::Hash(_, _, s)
            | TypeExpr::Fn(_, _, s) => *s,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BinOp {
    Add,
    Sub,
    Mul,
    Div,
    Rem,
    BitAnd,
    BitOr,
    BitXor,
    Shl,
    Shr,
    Eq,
    Ne,
    Lt,
    Le,
    Gt,
    Ge,
}

impl BinOp {
    pub fn is_compare(self) -> bool {
        matches!(self, BinOp::Eq | BinOp::Ne | BinOp::Lt | BinOp::Le | BinOp::Gt | BinOp::Ge)
    }
    pub fn is_bits(self) -> bool {
        matches!(self, BinOp::BitAnd | BinOp::BitOr | BinOp::BitXor | BinOp::Shl | BinOp::Shr)
    }
    pub fn text(self) -> &'static str {
        match self {
            BinOp::Add => "+",
            BinOp::Sub => "-",
            BinOp::Mul => "*",
            BinOp::Div => "/",
            BinOp::Rem => "%",
            BinOp::BitAnd => "&",
            BinOp::BitOr => "|",
            BinOp::BitXor => "^",
            BinOp::Shl => "<<",
            BinOp::Shr => ">>",
            BinOp::Eq => "==",
            BinOp::Ne => "!=",
            BinOp::Lt => "<",
            BinOp::Le => "<=",
            BinOp::Gt => ">",
            BinOp::Ge => ">=",
        }
    }
}

#[derive(Debug, Clone)]
pub struct Expr {
    pub kind: ExprKind,
    pub span: Span,
}

#[derive(Debug, Clone)]
pub struct Arg {
    pub name: Option<(String, Span)>,
    pub value: Expr,
}

#[derive(Debug, Clone)]
pub enum ExprKind {
    Int(i64),
    Float(f64),
    Bool(bool),
    Nil,
    Str(String),
    Interp(Vec<Expr>),
    Name(String),
    Bin(BinOp, Box<Expr>, Box<Expr>),
    And(Box<Expr>, Box<Expr>),
    Or(Box<Expr>, Box<Expr>),
    /// `a ?? b`
    OrElse(Box<Expr>, Box<Expr>),
    Not(Box<Expr>),
    Neg(Box<Expr>),
    Call {
        name: String,
        name_span: Span,
        args: Vec<Expr>,
    },
    /// `a.b`, `a.b(…)` and `Type.new(…)`.
    Method {
        recv: Box<Expr>,
        name: String,
        name_span: Span,
        args: Vec<Arg>,
    },
    Index(Box<Expr>, Box<Expr>),
    Array(Vec<Expr>),
    Hash(Vec<(Expr, Expr)>),
    /// `{ |x| … }`, `do |x| … end` or `fn(x) …`, always an argument.
    Block(Vec<(String, Span)>, Vec<Stmt>),
}

#[derive(Debug, Clone)]
pub struct Stmt {
    pub kind: StmtKind,
    pub span: Span,
}

#[derive(Debug, Clone)]
pub enum StmtKind {
    Let {
        name: String,
        name_span: Span,
        ty: Option<TypeExpr>,
        value: Expr,
    },
    Assign {
        target: Expr,
        op: Option<BinOp>,
        value: Expr,
    },
    Expr(Expr),
    If {
        cond: Expr,
        then: Vec<Stmt>,
        els: Vec<Stmt>,
    },
    While {
        cond: Expr,
        body: Vec<Stmt>,
    },
    ForRange {
        /// `parallel for`
        parallel: bool,
        var: String,
        from: Expr,
        to: Expr,
        inclusive: bool,
        body: Vec<Stmt>,
    },
    ForEach {
        var: String,
        iter: Expr,
        body: Vec<Stmt>,
    },
    /// `xs.each do |x|`, `h.each do |k, v|`, and with `indexed`
    /// `xs.each_with_index do |x, i|`
    Each {
        iter: Expr,
        indexed: bool,
        vars: Vec<(String, Span)>,
        body: Vec<Stmt>,
    },
    Arena(Vec<Stmt>),
    Return(Option<Expr>),
    /// The value of a block: its last expression, once the checker has found it.
    Give(Expr),
    Break,
    Next,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FnKind {
    Normal,
    /// Callable from C, and so from Soli.
    Export,
    /// Defined in C.
    Extern,
}

#[derive(Debug, Clone)]
pub struct Param {
    pub name: String,
    pub ty: TypeExpr,
    pub span: Span,
}

#[derive(Debug, Clone)]
pub struct FnDecl {
    pub kind: FnKind,
    pub name: String,
    pub name_span: Span,
    /// The type it belongs to, for a method.
    pub owner: Option<(String, Span)>,
    /// The names of the types that a call decides: `<T>`.
    pub generics: Vec<(String, Span)>,
    pub params: Vec<Param>,
    pub ret: Option<TypeExpr>,
    /// Its first line, from `def` to the type it returns.
    pub head: Span,
    pub body: Vec<Stmt>,
    pub span: Span,
}

#[derive(Debug, Clone)]
pub struct StructDecl {
    pub name: String,
    pub name_span: Span,
    pub fields: Vec<Param>,
    pub span: Span,
}

#[derive(Debug, Clone)]
pub struct ConstDecl {
    pub name: String,
    pub name_span: Span,
    pub value: Expr,
}

#[derive(Debug, Default)]
pub struct Program {
    /// The paths, as they are written.
    pub imports: Vec<(String, Span)>,
    pub fns: Vec<FnDecl>,
    pub structs: Vec<StructDecl>,
    pub consts: Vec<ConstDecl>,
    pub main: Vec<Stmt>,
}

/// What `visit` meets.
pub enum Part<'a> {
    /// What an assignment changes.
    Target(&'a Expr),
    Expr(&'a Expr),
}

/// Goes through statements and everything inside them.
pub fn visit<'a>(body: &'a [Stmt], see: &mut dyn FnMut(Part<'a>)) {
    for s in body {
        match &s.kind {
            StmtKind::Let { value: e, .. } | StmtKind::Expr(e) | StmtKind::Give(e) | StmtKind::Return(Some(e)) => {
                visit_expr(e, see);
            }
            StmtKind::Assign { target, value, .. } => {
                see(Part::Target(target));
                visit_expr(target, see);
                visit_expr(value, see);
            }
            StmtKind::If { cond, then, els } => {
                visit_expr(cond, see);
                visit(then, see);
                visit(els, see);
            }
            StmtKind::While { cond: e, body }
            | StmtKind::ForEach { iter: e, body, .. }
            | StmtKind::Each { iter: e, body, .. } => {
                visit_expr(e, see);
                visit(body, see);
            }
            StmtKind::ForRange { from, to, body, .. } => {
                visit_expr(from, see);
                visit_expr(to, see);
                visit(body, see);
            }
            StmtKind::Arena(body) => visit(body, see),
            StmtKind::Return(None) | StmtKind::Break | StmtKind::Next => {}
        }
    }
}

pub fn visit_expr<'a>(e: &'a Expr, see: &mut dyn FnMut(Part<'a>)) {
    see(Part::Expr(e));
    match &e.kind {
        ExprKind::Int(_) | ExprKind::Float(_) | ExprKind::Bool(_) | ExprKind::Str(_) => {}
        ExprKind::Nil | ExprKind::Name(_) => {}
        ExprKind::Not(a) | ExprKind::Neg(a) => visit_expr(a, see),
        ExprKind::Bin(_, a, b)
        | ExprKind::And(a, b)
        | ExprKind::Or(a, b)
        | ExprKind::Index(a, b)
        | ExprKind::OrElse(a, b) => {
            visit_expr(a, see);
            visit_expr(b, see);
        }
        ExprKind::Interp(items) | ExprKind::Array(items) | ExprKind::Call { args: items, .. } => {
            items.iter().for_each(|e| visit_expr(e, see));
        }
        ExprKind::Hash(items) => items.iter().for_each(|(k, v)| {
            visit_expr(k, see);
            visit_expr(v, see);
        }),
        ExprKind::Method { recv, args, .. } => {
            visit_expr(recv, see);
            args.iter().for_each(|a| visit_expr(&a.value, see));
        }
        ExprKind::Block(_, body) => visit(body, see),
    }
}
