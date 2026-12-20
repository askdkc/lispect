//! Collect signatures, then expand and type check every body, including dead branches.
use crate::ir::*;
use crate::macros::Template;
use crate::reader::{Datum, Form};
use std::collections::{HashMap, HashSet};

type Params = Vec<(String, Type)>;

struct Signature {
    id: usize,
    args: Params,
    ret: Type,
}

#[derive(Default)]
struct Checker<'a> {
    signatures: HashMap<&'a str, Signature>,
    macros: HashMap<&'a str, Template<'a>>,
    env: Params,
    next_id: usize,
    expansion_budget: usize,
    depth: usize,
}

pub fn identifier(form: &Form) -> Result<&str> {
    if let Some(s) = form.atom() {
        if s.starts_with(|c: char| c.is_ascii_alphabetic() || c == '_' || c == '@')
            && s.bytes()
                .all(|c| c.is_ascii_alphanumeric() || b"_+-*/!?<>=@".contains(&c))
            && !matches!(s, "nil" | "true" | "false" | "result")
        {
            return Ok(s);
        }
    }
    Err(form.error("expected an identifier (nil, true, false and result are reserved)"))
}

fn parse_type(form: &Form) -> Result<Type> {
    match form.atom() {
        Some("i64") => Ok(Type::I64),
        Some("bool") => Ok(Type::Bool),
        Some("str") => Ok(Type::Str),
        Some("list") => Ok(Type::List),
        Some("unit") => Ok(Type::Unit),
        _ => Err(form.error("expected type i64, bool, str, list or unit")),
    }
}

fn params(form: &Form) -> Result<Params> {
    let mut seen = HashSet::new();
    form.list()?
        .iter()
        .map(|param| {
            let [name, ty] = param.list()? else {
                return Err(param.error("expected (parameter type)"));
            };
            let name = identifier(name)?;
            if !seen.insert(name) {
                return Err(param.error("duplicate parameter"));
            }
            Ok((name.to_owned(), parse_type(ty)?))
        })
        .collect()
}

fn builtin(name: &str) -> bool {
    primitive(name).is_some()
        || matches!(
            name,
            "if" | "let"
                | "let*"
                | "progn"
                | "cond"
                | "when"
                | "unless"
                | "fold"
                | "quote"
                | "list"
                | "print"
                | "quasiquote"
                | "unquote"
                | "defun"
                | "defthm"
                | "defmacro"
                | "requires"
                | "ensures"
                | "decreases"
                | "invariant"
                | "implies"
                | "and"
                | "or"
                | "="
                | "/="
                | "+"
                | "-"
                | "*"
        )
}

pub fn check(forms: &[Form]) -> Result<Program> {
    let mut checker = Checker {
        expansion_budget: 100_000,
        ..Checker::default()
    };
    let mut seen = HashSet::new();
    for form in forms {
        if !matches!(form.head(), Some("defun" | "defthm" | "defmacro")) {
            continue;
        }
        let [def, name, rest @ ..] = form.list()? else {
            return Err(form.error("missing definition name"));
        };
        let name = identifier(name)?;
        if builtin(name) || !seen.insert(name) {
            return Err(form.error(format!("duplicate or built-in definition '{name}'")));
        }
        match def.atom() {
            Some("defun") => {
                let [args, ret, ..] = rest else {
                    return Err(
                        form.error("expected (defun name ((arg type) ...) return-type body...)")
                    );
                };
                let id = checker.signatures.len();
                checker.signatures.insert(
                    name,
                    Signature {
                        id,
                        args: params(args)?,
                        ret: parse_type(ret)?,
                    },
                );
            }
            Some("defmacro") => {
                checker.macros.insert(name, Template::parse(form)?);
            }
            _ => {}
        }
    }
    let mut program = Program::default();
    for form in forms {
        checker.env.clear();
        match form.head() {
            Some("defun") => program.functions.push(checker.function(form)?),
            Some("defthm") => program.theorems.push(checker.theorem(form)?),
            Some("defmacro") => {}
            _ => program.script.push(checker.expr(form)?),
        }
    }
    for theorem in &program.theorems {
        pure(&theorem.claim, Some(&program))?;
    }
    Ok(program)
}

// Theorems may use pure functions transitively. Contracts are deliberately
// total expressions so that checking a precondition never requires a proof.
fn pure(root: &Expr, program: Option<&Program>) -> Result<()> {
    let mut stack = vec![root];
    let mut seen = HashSet::new();
    while let Some(expr) = stack.pop() {
        let invalid = || {
            Error::new(
                expr.span,
                "E_EFFECT",
                if program.is_some() {
                    "a theorem must be pure"
                } else {
                    "contracts require total expressions without calls, loops or effects"
                },
            )
        };
        match &expr.kind {
            Kind::Prim(Op::Print | Op::Assert | Op::Argc | Op::ArgInt | Op::ArgIntOr, _) => {
                return Err(invalid())
            }
            Kind::Prim(Op::Div | Op::Rem | Op::Cons | Op::Car | Op::Cdr, _)
                if program.is_none() =>
            {
                return Err(invalid())
            }
            Kind::Call(id, args) => {
                let p = program.ok_or_else(invalid)?;
                if seen.insert(*id) {
                    stack.push(&p.functions[*id].body);
                }
                stack.extend(args);
            }
            Kind::Fold {
                start,
                end,
                init,
                body,
                ..
            } => {
                if program.is_none() {
                    return Err(invalid());
                }
                stack.extend([start.as_ref(), end, init, body]);
            }
            Kind::Prim(_, args) | Kind::Seq(args) => stack.extend(args),
            Kind::Let(_, a, b) => stack.extend([a.as_ref(), b]),
            Kind::If(a, b, c) => stack.extend([a.as_ref(), b, c]),
            _ => {}
        }
    }
    Ok(())
}

fn expect(expr: Expr, expected: Type) -> Result<Expr> {
    if expr.ty != expected {
        return Err(Error::new(
            expr.span,
            "E_TYPE",
            format!("expected {}, got {}", expected.name(), expr.ty.name()),
        ));
    }
    Ok(expr)
}

fn arity(form: &Form, count: usize, got: usize) -> Error {
    Error::new(
        form.span,
        "E_ARITY",
        format!(
            "'{}' expects {count} arguments, got {got}",
            form.head().unwrap_or("?")
        ),
    )
}

fn prim(op: Op, args: Vec<Expr>, ty: Type, span: Span) -> Expr {
    Expr {
        kind: Kind::Prim(op, args),
        ty,
        span,
    }
}
fn branch(test: Expr, yes: Expr, no: Expr, span: Span) -> Result<Expr> {
    let ty = yes.ty;
    Ok(Expr {
        kind: Kind::If(
            Box::new(expect(test, Type::Bool)?),
            Box::new(yes),
            Box::new(expect(no, ty)?),
        ),
        ty,
        span,
    })
}
fn bind(name: String, value: Expr, body: Expr, span: Span) -> Expr {
    Expr {
        ty: body.ty,
        kind: Kind::Let(name, Box::new(value), Box::new(body)),
        span,
    }
}
fn literal_int(form: &Form) -> Result<Expr> {
    let value = form
        .atom()
        .and_then(|s| s.parse::<i64>().ok())
        .ok_or_else(|| form.error("expected a signed 64-bit decimal integer"))?;
    Ok(Expr {
        kind: Kind::Int(value),
        ty: Type::I64,
        span: form.span,
    })
}

impl Checker<'_> {
    fn contract(&mut self, clause: &Form, ty: Type) -> Result<Expr> {
        let [_, f] = clause.list()? else {
            return Err(clause.error("expected a single contract expression"));
        };
        let expr = expect(self.expr(f)?, ty)?;
        pure(&expr, None)?;
        Ok(expr)
    }

    fn function(&mut self, form: &Form) -> Result<Function> {
        let items = form.list()?;
        let name = identifier(&items[1])?;
        let sig = &self.signatures[name];
        let ret = sig.ret;
        self.env.clone_from(&sig.args);
        let mut requires = None;
        let mut ensures = None;
        let mut decreases = None;
        let mut rest = &items[4..];
        while let Some(clause) = rest.first() {
            match clause.head() {
                Some("requires") if requires.is_none() => {
                    requires = Some(self.contract(clause, Type::Bool)?)
                }
                Some("ensures") if ensures.is_none() => {
                    self.env.push(("result".into(), ret));
                    ensures = Some(self.contract(clause, Type::Bool)?);
                    self.env.pop();
                }
                Some("decreases") if decreases.is_none() => {
                    decreases = Some(self.contract(clause, Type::I64)?)
                }
                Some("requires" | "ensures" | "decreases") => {
                    return Err(clause.error("duplicate contract clause"))
                }
                _ => break,
            }
            rest = &rest[1..];
        }
        let body = expect(self.body(rest, form.span)?, ret)?;
        Ok(Function {
            name: name.to_owned(),
            span: form.span,
            params: std::mem::take(&mut self.env),
            ret,
            requires,
            ensures,
            decreases,
            body,
        })
    }

    fn theorem(&mut self, form: &Form) -> Result<Theorem> {
        let [_, _, args, rest @ ..] = form.list()? else {
            return Err(form.error("expected theorem name, parameters and claim"));
        };
        self.env = params(args)?;
        let (_requires, claim) = match rest {
            [req, claim] if req.head() == Some("requires") => {
                (Some(self.contract(req, Type::Bool)?), claim)
            }
            [claim] => (None, claim),
            _ => {
                return Err(form.error("expected (defthm name (params...) [(requires test)] claim)"))
            }
        };
        let claim = expect(self.expr(claim)?, Type::Bool)?;
        Ok(Theorem { claim })
    }

    fn body(&mut self, forms: &[Form], span: Span) -> Result<Expr> {
        match forms {
            [] => Err(Error::new(span, "E_SYNTAX", "missing body expression")),
            [one] => self.expr(one),
            _ => {
                let seq = self.args(forms)?;
                Ok(Expr {
                    ty: seq.last().unwrap().ty,
                    kind: Kind::Seq(seq),
                    span,
                })
            }
        }
    }

    fn args(&mut self, forms: &[Form]) -> Result<Vec<Expr>> {
        forms.iter().map(|f| self.expr(f)).collect()
    }

    fn expr(&mut self, form: &Form) -> Result<Expr> {
        if self.depth >= 128 {
            return Err(Error::new(
                form.span,
                "E_LIMIT",
                "expression nesting exceeds 128",
            ));
        }
        self.depth += 1;
        let expr = self.inner(form)?;
        self.depth -= 1;
        Ok(expr)
    }

    fn inner(&mut self, form: &Form) -> Result<Expr> {
        let span = form.span;
        let (kind, ty) = match &form.data {
            Datum::String(s) => (Kind::Str(s.clone()), Type::Str),
            Datum::Atom(s) => match s.as_str() {
                "true" | "false" => (Kind::Bool(s == "true"), Type::Bool),
                "nil" => (Kind::Nil, Type::List),
                _ if s.starts_with(|c: char| c.is_ascii_digit() || c == '-' || c == '+') => {
                    return literal_int(form)
                }
                _ => {
                    let ty = self
                        .env
                        .iter()
                        .rev()
                        .find(|(name, _)| name == s)
                        .map(|(_, ty)| *ty)
                        .ok_or_else(|| {
                            Error::new(span, "E_NAME", format!("unbound variable '{s}'"))
                        })?;
                    (Kind::Var(s.clone()), ty)
                }
            },
            Datum::List(items) if items.is_empty() => (Kind::Nil, Type::List),
            Datum::List(items) => {
                let name = form
                    .head()
                    .ok_or_else(|| form.error("expected a function or special form name"))?;
                return self.call(form, name, &items[1..]);
            }
        };
        Ok(Expr { kind, ty, span })
    }

    fn call(&mut self, form: &Form, name: &str, args: &[Form]) -> Result<Expr> {
        use Type::*;
        let span = form.span;
        let unit = || Expr {
            kind: Kind::Unit,
            ty: Unit,
            span,
        };
        if let Some(m) = self.macros.get(name) {
            self.next_id += 1;
            let expanded = m.apply(args, span, self.next_id, &mut self.expansion_budget)?;
            return self.expr(&expanded);
        }
        match name {
            "let" | "let*" => self.bindings(form, args, name == "let*"),
            "fold" => self.fold(form, args),
            "progn" if args.is_empty() => Ok(unit()),
            "progn" => self.body(args, span),
            "if" => {
                let [test, yes, no] = args else {
                    return Err(arity(form, 3, args.len()));
                };
                branch(self.expr(test)?, self.expr(yes)?, self.expr(no)?, span)
            }
            "when" | "unless" => {
                let [test, rest @ ..] = args else {
                    return Err(form.error("missing condition and body"));
                };
                let c = self.expr(test)?;
                // Preserve a tail call when the body already returns unit.
                let mut body = self.body(rest, span)?;
                if body.ty != Unit {
                    body = Expr {
                        kind: Kind::Seq(vec![body, unit()]),
                        ty: Unit,
                        span,
                    };
                }
                if name == "when" {
                    branch(c, body, unit(), span)
                } else {
                    branch(c, unit(), body, span)
                }
            }
            "cond" => {
                let Some((last, clauses)) = args.split_last() else {
                    return Err(form.error("missing cond clauses"));
                };
                if last.head() != Some("else") {
                    return Err(last.error("cond requires a final (else ...) clause"));
                }
                self.charge(form, clauses.len())?;
                let mut tail = self.body(&last.list()?[1..], last.span)?;
                for clause in clauses.iter().rev() {
                    let [test, rest @ ..] = clause.list()? else {
                        return Err(clause.error("expected (condition body...)"));
                    };
                    tail = branch(
                        self.expr(test)?,
                        self.body(rest, clause.span)?,
                        tail,
                        clause.span,
                    )?;
                }
                self.depth -= clauses.len();
                Ok(tail)
            }
            "list" | "quote" => {
                let items = if name == "quote" {
                    let [value] = args else {
                        return Err(arity(form, 1, args.len()));
                    };
                    value.list()?
                } else {
                    args
                };
                self.charge(form, items.len())?;
                let mut tail = Expr {
                    kind: Kind::Nil,
                    ty: List,
                    span,
                };
                for item in items.iter().rev() {
                    let x = if name == "quote" {
                        literal_int(item)?
                    } else {
                        expect(self.expr(item)?, I64)?
                    };
                    tail = prim(Op::Cons, vec![x, tail], List, span);
                }
                self.depth -= items.len();
                Ok(tail)
            }
            "implies" => {
                let [a, b] = args else {
                    return Err(arity(form, 2, args.len()));
                };
                branch(
                    self.expr(a)?,
                    self.expr(b)?,
                    Expr {
                        kind: Kind::Bool(true),
                        ty: Bool,
                        span,
                    },
                    span,
                )
            }
            "and" | "or" | "+" | "*" => {
                let (op, ty, identity) = match name {
                    "+" => (Op::Add, I64, Kind::Int(0)),
                    "*" => (Op::Mul, I64, Kind::Int(1)),
                    "and" => (Op::And, Bool, Kind::Bool(true)),
                    _ => (Op::Or, Bool, Kind::Bool(false)),
                };
                self.charge(form, args.len().saturating_sub(1))?;
                let mut tail = None;
                for arg in args.iter().rev() {
                    let x = expect(self.expr(arg)?, ty)?;
                    tail = Some(match tail {
                        None => x,
                        Some(y) => prim(op, vec![x, y], ty, span),
                    });
                }
                self.depth -= args.len().saturating_sub(1);
                Ok(tail.unwrap_or(Expr {
                    kind: identity,
                    ty,
                    span,
                }))
            }
            "=" | "/=" => {
                let [a, b] = args else {
                    return Err(arity(form, 2, args.len()));
                };
                let x = self.expr(a)?;
                if !matches!(x.ty, I64 | Bool | Str) {
                    return Err(Error::new(
                        a.span,
                        "E_TYPE",
                        "equality requires i64, bool or str",
                    ));
                }
                let y = expect(self.expr(b)?, x.ty)?;
                let eq = prim(Op::Eq, vec![x, y], Bool, span);
                Ok(if name == "=" {
                    eq
                } else {
                    prim(Op::Not, vec![eq], Bool, span)
                })
            }
            "-" => {
                let op = match args.len() {
                    1 => Op::Neg,
                    2 => Op::Sub,
                    _ => {
                        return Err(Error::new(
                            span,
                            "E_ARITY",
                            "'-' expects one or two arguments",
                        ))
                    }
                };
                Ok(prim(
                    op,
                    self.typed_args(form, args, &[I64; 2][..args.len()])?,
                    I64,
                    span,
                ))
            }
            "print" => {
                let [value] = args else {
                    return Err(arity(form, 1, args.len()));
                };
                Ok(prim(Op::Print, vec![self.expr(value)?], Unit, span))
            }
            _ => {
                if let Some((op, types, ret)) = primitive(name) {
                    return Ok(prim(op, self.typed_args(form, args, types)?, ret, span));
                }
                let sig = self.signatures.get(name).ok_or_else(|| {
                    Error::new(span, "E_NAME", format!("unknown operator '{name}'"))
                })?;
                let (id, ty) = (sig.id, sig.ret);
                let types: Vec<_> = sig.args.iter().map(|(_, ty)| *ty).collect();
                let args = self.typed_args(form, args, &types)?;
                Ok(Expr {
                    kind: Kind::Call(id, args),
                    ty,
                    span,
                })
            }
        }
    }

    fn typed_args(&mut self, form: &Form, args: &[Form], types: &[Type]) -> Result<Vec<Expr>> {
        if args.len() != types.len() {
            return Err(arity(form, types.len(), args.len()));
        }
        args.iter()
            .zip(types)
            .map(|(arg, ty)| expect(self.expr(arg)?, *ty))
            .collect()
    }

    // Limit the depth of the lowered tree as well as the input form, including
    // syntactic sugar which turns a flat sequence into a chain of expressions.
    fn charge(&mut self, form: &Form, n: usize) -> Result<()> {
        self.depth += n;
        if self.depth >= 128 {
            return Err(Error::new(
                form.span,
                "E_LIMIT",
                "lowered expression nesting exceeds 128",
            ));
        }
        Ok(())
    }

    fn bindings(&mut self, form: &Form, args: &[Form], sequential: bool) -> Result<Expr> {
        let [bindings, rest @ ..] = args else {
            return Err(form.error("expected bindings and body"));
        };
        let bindings = bindings.list()?;
        let parallel = !sequential && bindings.len() > 1;
        let cost = bindings.len() * if parallel { 2 } else { 1 };
        self.charge(form, cost)?;
        let base = self.env.len();
        let mut names = HashSet::new();
        let mut values = Vec::new();
        let mut aliases = Vec::new();
        for pair in bindings {
            let [var, init] = pair.list()? else {
                return Err(pair.error("expected (name value)"));
            };
            let name = identifier(var)?;
            if !sequential && !names.insert(name) {
                return Err(var.error("duplicate parallel binding"));
            }
            let expr = self.expr(init)?;
            if parallel {
                // Evaluate all initializers in the outer scope before introducing
                // user names. These temporary identifiers cannot be read from source.
                self.next_id += 1;
                let tmp = format!("#{}", self.next_id);
                aliases.push((
                    name.to_owned(),
                    Expr {
                        kind: Kind::Var(tmp.clone()),
                        ty: expr.ty,
                        span: var.span,
                    },
                ));
                values.push((tmp, expr));
            } else {
                self.env.push((name.to_owned(), expr.ty));
                values.push((name.to_owned(), expr));
            }
        }
        self.env
            .extend(aliases.iter().map(|(s, e)| (s.clone(), e.ty)));
        let mut body = self.body(rest, form.span)?;
        self.env.truncate(base);
        self.depth -= cost;
        for (name, expr) in values.into_iter().chain(aliases).rev() {
            body = bind(name, expr, body, form.span);
        }
        Ok(body)
    }

    fn fold(&mut self, form: &Form, args: &[Form]) -> Result<Expr> {
        let [range, seed, rest @ ..] = args else {
            return Err(form.error("expected (fold (index start end) (acc init) body...)"));
        };
        let [i, start, end] = range.list()? else {
            return Err(range.error("expected (index start end)"));
        };
        let [a, init] = seed.list()? else {
            return Err(seed.error("expected (acc init)"));
        };
        let index = identifier(i)?.to_owned();
        let acc = identifier(a)?.to_owned();
        if index == acc {
            return Err(a.error("fold accumulator must differ from index"));
        }
        let start = Box::new(expect(self.expr(start)?, Type::I64)?);
        let end = Box::new(expect(self.expr(end)?, Type::I64)?);
        let init = Box::new(self.expr(init)?);
        let ty = init.ty;
        self.env
            .extend([(index.clone(), Type::I64), (acc.clone(), ty)]);
        let (_invariant, rest) = match rest {
            [clause, rest @ ..] if clause.head() == Some("invariant") => {
                (Some(Box::new(self.contract(clause, Type::Bool)?)), rest)
            }
            _ => (None, rest),
        };
        let body = Box::new(expect(self.body(rest, form.span)?, ty)?);
        self.env.truncate(self.env.len() - 2);
        Ok(Expr {
            kind: Kind::Fold {
                index,
                start,
                end,
                acc,
                init,
                body,
            },
            ty,
            span: form.span,
        })
    }
}

fn primitive(name: &str) -> Option<(Op, &'static [Type], Type)> {
    use Op::*;
    use Type::*;
    Some(match name {
        "/" => (Div, &[I64, I64], I64),
        "rem" => (Rem, &[I64, I64], I64),
        "<" => (Lt, &[I64, I64], Bool),
        "<=" => (Le, &[I64, I64], Bool),
        ">" => (Gt, &[I64, I64], Bool),
        ">=" => (Ge, &[I64, I64], Bool),
        "not" => (Not, &[Bool], Bool),
        "logand" => (BitAnd, &[I64, I64], I64),
        "logior" => (BitOr, &[I64, I64], I64),
        "logxor" => (BitXor, &[I64, I64], I64),
        "shl" => (Shl, &[I64, I64], I64),
        "shr" => (Shr, &[I64, I64], I64),
        "cons" => (Cons, &[I64, List], List),
        "car" => (Car, &[List], I64),
        "cdr" => (Cdr, &[List], List),
        "endp" => (Endp, &[List], Bool),
        "length" => (Length, &[List], I64),
        "assert" => (Assert, &[Bool], Unit),
        "argc" => (Argc, &[], I64),
        "arg-int" => (ArgInt, &[I64], I64),
        "arg-int-or" => (ArgIntOr, &[I64, I64], I64),
        _ => return None,
    })
}
