#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Span {
    pub line: usize,
    pub col: usize,
}

#[derive(Debug, Clone)]
pub struct Error {
    pub span: Span,
    pub code: &'static str,
    pub message: String,
}
impl Error {
    pub fn new(span: Span, code: &'static str, message: impl Into<String>) -> Self {
        Self {
            span,
            code,
            message: message.into(),
        }
    }
}
pub type Result<T> = std::result::Result<T, Error>;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Type {
    I64,
    Bool,
    Str,
    List,
    Unit,
}
impl Type {
    pub fn name(self) -> &'static str {
        match self {
            Self::I64 => "i64",
            Self::Bool => "bool",
            Self::Str => "str",
            Self::List => "list",
            Self::Unit => "unit",
        }
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Op {
    Add,
    Sub,
    Mul,
    Neg,
    Div,
    Rem,
    Eq,
    Lt,
    Le,
    Gt,
    Ge,
    Not,
    And,
    Or,
    BitAnd,
    BitOr,
    BitXor,
    Shl,
    Shr,
    Cons,
    Car,
    Cdr,
    Endp,
    Length,
    Print,
    Assert,
    Argc,
    ArgInt,
    ArgIntOr,
}

#[derive(Debug, Clone)]
pub struct Expr {
    pub kind: Kind,
    pub ty: Type,
    pub span: Span,
}

#[derive(Debug, Clone)]
pub enum Kind {
    Int(i64),
    Bool(bool),
    Str(String),
    Nil,
    Unit,
    Var(String),
    Call(usize, Vec<Expr>),
    Prim(Op, Vec<Expr>),
    If(Box<Expr>, Box<Expr>, Box<Expr>),
    Let(String, Box<Expr>, Box<Expr>),
    Seq(Vec<Expr>),
    Fold {
        index: String,
        start: Box<Expr>,
        end: Box<Expr>,
        acc: String,
        init: Box<Expr>,
        body: Box<Expr>,
    },
}

#[derive(Debug, Clone)]
pub struct Function {
    pub name: String,
    pub span: Span,
    pub params: Vec<(String, Type)>,
    pub ret: Type,
    pub requires: Option<Expr>,
    pub ensures: Option<Expr>,
    pub decreases: Option<Expr>,
    pub body: Expr,
}

#[derive(Debug, Clone)]
pub struct Theorem {
    pub claim: Expr,
}

#[derive(Debug, Clone, Default)]
pub struct Program {
    pub functions: Vec<Function>,
    pub theorems: Vec<Theorem>,
    pub script: Vec<Expr>,
}
