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
    /// `Stack<Int>`: its name, and the types it is given.
    Of(String, Span, Vec<TypeExpr>, Span),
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
            | TypeExpr::Of(_, _, _, s)
            | TypeExpr::Fn(_, _, s) => *s,
        }
    }
}

/// What runs the turns of a loop.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum By {
    /// The core that comes to it, one after the other.
    One,
    /// All the cores: `parallel for`.
    Cores,
    /// The graphics card: `gpu for`.
    Card,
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
    /// `Stack<Int>`, before `.new`.
    Type(String, Vec<TypeExpr>),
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
    /// `x = if …`, `x = match …`: the last expression of the way it takes.
    Choice(Box<Stmt>),
}

/// What a value has to look like for an arm of a `match`.
#[derive(Debug, Clone)]
pub struct Pat {
    pub kind: PatKind,
    pub span: Span,
}

#[derive(Debug, Clone)]
pub enum PatKind {
    /// `_`
    Any,
    /// A new variable, which takes the value.
    Bind(String),
    Nil,
    /// A number, a text, `true` or `false`.
    Value(Expr),
    /// `Shape.Circle(r)`. Without parentheses it takes any value of the variant.
    Variant {
        owner: (String, Span),
        name: (String, Span),
        fields: Option<Vec<Pat>>,
    },
}

#[derive(Debug, Clone)]
pub struct Arm {
    /// One of them is enough: `0 | 7 => …`.
    pub pats: Vec<Pat>,
    pub guard: Option<Expr>,
    pub body: Vec<Stmt>,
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
    Match {
        on: Expr,
        arms: Vec<Arm>,
    },
    /// Statements with their own variables: what a `case` stands for.
    Group(Vec<Stmt>),
    While {
        cond: Expr,
        body: Vec<Stmt>,
    },
    ForRange {
        by: By,
        var: (String, Span),
        from: Expr,
        to: Expr,
        inclusive: bool,
        body: Vec<Stmt>,
    },
    ForEach {
        var: (String, Span),
        iter: Expr,
        body: Vec<Stmt>,
    },
    /// `xs.each do |x|`, `h.each do |k, v|`, and with `indexed`
    /// `xs.each_with_index do |x, i|`
    Each {
        /// The word `each` itself.
        at: Span,
        iter: Expr,
        indexed: bool,
        vars: Vec<(String, Span)>,
        body: Vec<Stmt>,
    },
    Arena(Vec<Stmt>),
    Try {
        body: Vec<Stmt>,
        catch: Option<Catch>,
        finally: Option<Vec<Stmt>>,
    },
    Return(Option<Expr>),
    /// The value of a block: its last expression, once the checker has found it.
    Give(Expr),
    Break,
    Next,
}

/// What runs after an error, and the name of its message.
pub type Catch = (Option<(String, Span)>, Vec<Stmt>);

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FnKind {
    Normal,
    /// Callable from C, and so from Soli.
    Export,
    /// Defined in C.
    Extern,
    /// What a library keeps from one call to the next: `keep NAME = …`. The body
    /// is one line, that declares a variable of this name.
    Keep,
}

/// The name of the function that makes what `name` keeps. No program has it.
pub fn maker(name: &str) -> String {
    format!("keep {name}")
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
    /// Declared with `pure`: the checker refuses external side effects.
    pub pure: bool,
    pub name: String,
    pub name_span: Span,
    /// The type it belongs to, for a method.
    pub owner: Option<(String, Span)>,
    /// The names of the types that a call decides: `<T>`.
    pub generics: Vec<(String, Span)>,
    /// How many of them, at the start, are those of its struct.
    pub outer: usize,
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
    pub generics: Vec<(String, Span)>,
    pub fields: Vec<Param>,
    /// It is an enum, and these are its variants with their fields.
    pub variants: Option<Vec<VariantDecl>>,
    pub span: Span,
}

#[derive(Debug, Clone)]
pub struct VariantDecl {
    pub name: String,
    pub name_span: Span,
    pub fields: Vec<Param>,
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
    /// What `test("…") do` holds, each with its name. Nothing calls them.
    pub tests: Vec<(String, FnDecl)>,
}

/// What `visit` meets.
pub enum Part<'a> {
    Stmt(&'a Stmt),
    /// What an assignment changes.
    Target(&'a Expr),
    Expr(&'a Expr),
}

/// Goes through statements and everything inside them.
pub fn visit<'a>(body: &'a [Stmt], see: &mut dyn FnMut(Part<'a>)) {
    for s in body {
        see(Part::Stmt(s));
        if let StmtKind::Assign { target, .. } = &s.kind {
            see(Part::Target(target));
        }
        s.exprs().into_iter().for_each(|e| visit_expr(e, see));
        s.bodies().into_iter().for_each(|b| visit(b, see));
    }
}

pub fn visit_expr<'a>(e: &'a Expr, see: &mut dyn FnMut(Part<'a>)) {
    see(Part::Expr(e));
    match &e.kind {
        ExprKind::Block(_, body) => visit(body, see),
        ExprKind::Choice(s) => visit(std::slice::from_ref(s), see),
        _ => e.parts().into_iter().for_each(|e| visit_expr(e, see)),
    }
}

impl Stmt {
    /// The expressions that belong to it, and not to a statement inside it.
    fn exprs(&self) -> Vec<&Expr> {
        match &self.kind {
            StmtKind::Let { value: e, .. }
            | StmtKind::Expr(e)
            | StmtKind::Give(e)
            | StmtKind::Return(Some(e))
            | StmtKind::If { cond: e, .. }
            | StmtKind::While { cond: e, .. }
            | StmtKind::ForEach { iter: e, .. }
            | StmtKind::Each { iter: e, .. } => vec![e],
            StmtKind::Assign { target: a, value: b, .. } | StmtKind::ForRange { from: a, to: b, .. } => vec![a, b],
            StmtKind::Match { on, arms } => {
                [on].into_iter().chain(arms.iter().filter_map(|a| a.guard.as_ref())).collect()
            }
            StmtKind::Return(None) | StmtKind::Break | StmtKind::Next => Vec::new(),
            StmtKind::Arena(_) | StmtKind::Group(_) | StmtKind::Try { .. } => Vec::new(),
        }
    }

    pub fn bodies(&self) -> Vec<&[Stmt]> {
        match &self.kind {
            StmtKind::If { then, els, .. } => vec![then, els],
            StmtKind::Match { arms, .. } => arms.iter().map(|a| a.body.as_slice()).collect(),
            StmtKind::While { body, .. }
            | StmtKind::ForRange { body, .. }
            | StmtKind::ForEach { body, .. }
            | StmtKind::Each { body, .. }
            | StmtKind::Arena(body)
            | StmtKind::Group(body) => vec![body],
            StmtKind::Try { body, catch, finally } => {
                let catch = catch.iter().map(|(_, b)| b);
                [body].into_iter().chain(catch).chain(finally).map(Vec::as_slice).collect()
            }
            _ => Vec::new(),
        }
    }

    /// The `if`, the `match` and the `try` that give a value in it.
    pub fn choices(&self) -> Vec<&Stmt> {
        let mut out = Vec::new();
        let mut next = self.exprs();
        while let Some(e) = next.pop() {
            match &e.kind {
                ExprKind::Choice(s) => out.push(&**s),
                _ => next.extend(e.parts()),
            }
        }
        out
    }
}

impl Expr {
    /// The expressions just inside it. The statements of a block are not.
    fn parts(&self) -> Vec<&Expr> {
        match &self.kind {
            ExprKind::Int(_) | ExprKind::Float(_) | ExprKind::Bool(_) | ExprKind::Str(_) => Vec::new(),
            ExprKind::Nil | ExprKind::Name(_) | ExprKind::Type(..) => Vec::new(),
            ExprKind::Block(..) | ExprKind::Choice(_) => Vec::new(),
            ExprKind::Not(a) | ExprKind::Neg(a) => vec![a],
            ExprKind::Bin(_, a, b)
            | ExprKind::And(a, b)
            | ExprKind::Or(a, b)
            | ExprKind::Index(a, b)
            | ExprKind::OrElse(a, b) => vec![a, b],
            ExprKind::Interp(items) | ExprKind::Array(items) | ExprKind::Call { args: items, .. } => {
                items.iter().collect()
            }
            ExprKind::Hash(items) => items.iter().flat_map(|(k, v)| [k, v]).collect(),
            ExprKind::Method { recv, args, .. } => [&**recv].into_iter().chain(args.iter().map(|a| &a.value)).collect(),
        }
    }
}
