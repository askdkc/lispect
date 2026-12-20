//! Infer missing defun annotations, then hand ordinary typed forms to the
//! existing checker. Never run an argument to discover its type.
use crate::ir::{Error, Result, Span};
use crate::reader::{Datum, Form};
use crate::{check, hosted, macros::Template};
use std::collections::{HashMap, HashSet};

type Env = Vec<(String, Ty)>;

#[derive(Clone, Copy, Debug, Eq, PartialEq, Hash)]
enum Ty {
    Named(&'static str),
    Var(usize),
    Function(usize),
}
use Ty::{Named, Var};
const INT: Ty = Named("i64");
const BOOL: Ty = Named("bool");
const STR: Ty = Named("str");
const LIST: Ty = Named("list");
const UNIT: Ty = Named("unit");

#[derive(Clone)]
struct Signature {
    name: String,
    params: Vec<Ty>,
    ret: Ty,
}

#[derive(Default)]
struct Inference<'a> {
    links: Vec<Ty>,
    functions: Vec<Signature>,
    definitions: HashMap<&'a str, &'a Form>,
    macros: HashMap<&'a str, Template<'a>>,
    active: HashMap<String, Signature>,
    concrete: HashMap<String, Signature>,
    instances: HashMap<(String, Vec<Ty>), Signature>,
    output: Vec<(Form, Signature, bool)>,
    next_id: usize,
    budget: usize,
    depth: usize,
}

fn atom(text: impl Into<String>, span: Span) -> Form {
    Form {
        data: Datum::Atom(text.into()),
        span,
    }
}

fn items(form: &mut Form) -> Result<&mut Vec<Form>> {
    let Datum::List(xs) = &mut form.data else {
        return Err(Error::new(form.span, "E_SYNTAX", "expected a list"));
    };
    Ok(xs)
}

fn annotation(form: &Form) -> bool {
    matches!(
        form.atom(),
        Some("i64" | "str" | "bool" | "unit" | "list" | "node")
    ) || form.head() == Some("fn")
}

fn shorthand(form: &Form) -> bool {
    if form.head() != Some("defun") {
        return false;
    }
    let Ok([_, _, params, ret, ..]) = form.list() else {
        return false;
    };
    !annotation(ret)
        || params
            .list()
            .is_ok_and(|args| args.iter().any(|arg| arg.atom().is_some()))
}

fn mismatch(span: Span, msg: impl Into<String>) -> Error {
    Error::new(span, "E_TYPE", msg)
}

fn arity(span: Span, name: &str, expected: usize, got: usize) -> Error {
    Error::new(
        span,
        "E_ARITY",
        format!("'{name}' expects {expected} arguments, got {got}"),
    )
}

impl Inference<'_> {
    fn fresh(&mut self) -> Ty {
        let ty = Var(self.links.len());
        self.links.push(ty);
        ty
    }

    fn resolve(&self, mut ty: Ty) -> Ty {
        while let Var(i) = ty {
            if self.links[i] == ty {
                break;
            }
            ty = self.links[i];
        }
        ty
    }

    fn text(&self, ty: Ty) -> String {
        match self.resolve(ty) {
            Named(name) => name.into(),
            Var(i) => format!("?{}", i + 1),
            Ty::Function(i) => {
                let f = &self.functions[i];
                let args = f
                    .params
                    .iter()
                    .map(|&ty| self.text(ty))
                    .collect::<Vec<_>>()
                    .join(" ");
                format!("(fn ({args}) {})", self.text(f.ret))
            }
        }
    }

    fn unify(&mut self, expected: Ty, actual: Ty, span: Span) -> Result<()> {
        match (self.resolve(expected), self.resolve(actual)) {
            (a, b) if a == b => {}
            (Var(i), ty) | (ty, Var(i)) => self.links[i] = ty,
            (a, b) if self.text(a) == self.text(b) => {}
            (a, b) => {
                return Err(mismatch(
                    span,
                    format!("expected {}, got {}", self.text(a), self.text(b)),
                ))
            }
        }
        Ok(())
    }

    fn function_type(&mut self, sig: Signature) -> Ty {
        self.functions.push(sig);
        Ty::Function(self.functions.len() - 1)
    }

    fn parse_type(&mut self, form: &Form) -> Result<Ty> {
        if let Ok([op, params, ret]) = form.list() {
            if op.atom() == Some("fn") {
                let params = params
                    .list()?
                    .iter()
                    .map(|f| self.parse_type(f))
                    .collect::<Result<_>>()?;
                let ret = self.parse_type(ret)?;
                return Ok(self.function_type(Signature {
                    name: "funcall".into(),
                    params,
                    ret,
                }));
            }
        }
        ["i64", "bool", "str", "list", "unit", "node"]
            .into_iter()
            .find(|&s| form.atom() == Some(s))
            .map(Named)
            .ok_or_else(|| form.error("expected a type"))
    }

    fn parameters(&mut self, form: &Form) -> Result<Env> {
        let mut names = HashSet::new();
        let mut env = Vec::new();
        for p in form.list()? {
            let (name, ty) = if p.atom().is_some() {
                (check::identifier(p)?, self.fresh())
            } else {
                let [name, ty] = p.list()? else {
                    return Err(p.error("expected a name or (name type)"));
                };
                (check::identifier(name)?, self.parse_type(ty)?)
            };
            if !names.insert(name) {
                return Err(p.error("duplicate parameter"));
            }
            env.push((name.to_owned(), ty));
        }
        Ok(env)
    }

    fn constrain(&mut self, sig: &Signature, args: &[Ty], span: Span) -> Result<Ty> {
        if args.len() != sig.params.len() {
            return Err(arity(span, &sig.name, sig.params.len(), args.len()));
        }
        for (&param, &arg) in sig.params.iter().zip(args) {
            self.unify(param, arg, span)?;
        }
        Ok(sig.ret)
    }

    // A recursive edge shares the active signature. Other calls to a generic
    // definition get fresh variables, so (id 1) and (id true) can coexist.
    fn instantiate(&mut self, name: &str, actual: Option<&[Ty]>, span: Span) -> Result<Signature> {
        if let Some(sig) = self
            .active
            .get(name)
            .or_else(|| self.concrete.get(name))
            .cloned()
        {
            if let Some(args) = actual {
                self.constrain(&sig, args, span)?;
            }
            return Ok(sig);
        }
        let key = actual.map(|args| {
            (
                name.to_owned(),
                args.iter().map(|&t| self.resolve(t)).collect::<Vec<_>>(),
            )
        });
        if let Some(sig) = key.as_ref().and_then(|k| self.instances.get(k)) {
            return Ok(sig.clone());
        }
        let mut form = (*self.definitions[name]).clone();
        let parts = items(&mut form)?;
        let [_, label, params, body @ ..] = parts.as_mut_slice() else {
            return Err(form.error("expected function name, parameters and body"));
        };
        let mut env = self.parameters(params)?;
        let (ret, body) = match body {
            [ret, body @ ..]
                if annotation(ret)
                    && (!body.is_empty()
                        || !env.iter().any(|(n, _)| Some(n.as_str()) == ret.atom())) =>
            {
                (self.parse_type(ret)?, body)
            }
            _ => (self.fresh(), body),
        };
        let mut emitted = name.to_owned();
        if actual.is_some() {
            loop {
                self.next_id += 1;
                emitted = format!("{name}-repl-{}", self.next_id);
                if !self.definitions.contains_key(emitted.as_str())
                    && !self.macros.contains_key(emitted.as_str())
                {
                    break;
                }
            }
            *label = atom(&emitted, label.span);
        }
        let sig = Signature {
            name: emitted,
            params: env.iter().map(|p| p.1).collect(),
            ret,
        };
        if let Some(args) = actual {
            if args.len() != sig.params.len() {
                return Err(arity(span, name, sig.params.len(), args.len()));
            }
            self.constrain(&sig, args, span)?;
        }
        self.active.insert(name.to_owned(), sig.clone());
        let mut rest = body;
        while let Some(clause) = rest.first() {
            let ty = match clause.head() {
                Some("requires" | "ensures") => BOOL,
                Some("decreases") => INT,
                Some("emits") => STR,
                _ => break,
            };
            let (clause, tail) = rest.split_first_mut().unwrap();
            let base = env.len();
            if clause.head() == Some("ensures") {
                env.push(("result".into(), ret));
            }
            let [_, expr] = items(clause)?.as_mut_slice() else {
                return Err(clause.error("expected one contract expression"));
            };
            self.expect(expr, &mut env, ty)?;
            env.truncate(base);
            rest = tail;
        }
        if rest.is_empty() {
            return Err(form.error("missing body expression"));
        }
        let result = self.body(rest, &mut env)?;
        self.unify(ret, result, span)?;
        self.active.remove(name);
        if let Some(key) = key {
            self.instances.insert(key, sig.clone());
        } else if self.ground(&sig) {
            self.concrete.insert(name.to_owned(), sig.clone());
        }
        self.output.push((form, sig.clone(), actual.is_none()));
        Ok(sig)
    }

    fn ground(&self, sig: &Signature) -> bool {
        sig.params
            .iter()
            .chain([&sig.ret])
            .all(|&t| !matches!(self.resolve(t), Var(_)))
    }

    fn expect(&mut self, expr: &mut Form, env: &mut Env, ty: Ty) -> Result<()> {
        let actual = self.expr(expr, env)?;
        self.unify(ty, actual, expr.span)
    }

    fn body(&mut self, body: &mut [Form], env: &mut Env) -> Result<Ty> {
        let mut ty = UNIT;
        for expr in body {
            ty = self.expr(expr, env)?;
        }
        Ok(ty)
    }

    fn expr(&mut self, expr: &mut Form, env: &mut Env) -> Result<Ty> {
        if self.depth >= 96 || self.budget == 0 {
            return Err(Error::new(
                expr.span,
                "E_LIMIT",
                "REPL type inference limit exceeded",
            ));
        }
        self.depth += 1;
        self.budget -= 1;
        let base = env.len();
        let result = self.inner(expr, env);
        env.truncate(base);
        self.depth -= 1;
        result
    }

    fn inner(&mut self, expr: &mut Form, env: &mut Env) -> Result<Ty> {
        let span = expr.span;
        let parts = match &mut expr.data {
            Datum::String(_) => return Ok(STR),
            Datum::Atom(name) => {
                return match name.as_str() {
                    "true" | "false" => Ok(BOOL),
                    "nil" => Ok(LIST),
                    n if n.parse::<i64>().is_ok() => Ok(INT),
                    n => env
                        .iter()
                        .rev()
                        .find(|(k, _)| k == n)
                        .map(|p| p.1)
                        .ok_or_else(|| {
                            Error::new(span, "E_NAME", format!("unbound variable '{n}'"))
                        }),
                }
            }
            Datum::List(xs) => xs,
        };
        let Some((op, args)) = parts.split_first_mut() else {
            return Ok(LIST);
        };
        let name = op.atom().ok_or_else(|| op.error("expected an operator"))?;
        if let Some(template) = self.macros.get(name) {
            *expr = template.apply(args, span, self.budget, &mut self.budget)?;
            return self.expr(expr, env);
        }
        match (name, &mut *args) {
            ("quote", _) => return Ok(LIST),
            ("progn", _) => return self.body(args, env),
            ("if", [test, yes, no]) => {
                self.expect(test, env, BOOL)?;
                let ty = self.expr(yes, env)?;
                self.expect(no, env, ty)?;
                return Ok(ty);
            }
            ("when" | "unless" | "while", [test, body @ ..]) => {
                self.expect(test, env, BOOL)?;
                self.body(body, env)?;
                return Ok(UNIT);
            }
            ("cond", _) => {
                if args.last().and_then(Form::head) != Some("else") {
                    return Err(op.error("cond requires a final (else ...) clause"));
                }
                let result = self.fresh();
                for clause in args {
                    let [test, body @ ..] = items(clause)?.as_mut_slice() else {
                        return Err(clause.error("expected condition and body"));
                    };
                    if test.atom() != Some("else") {
                        self.expect(test, env, BOOL)?;
                    }
                    let ty = self.body(body, env)?;
                    self.unify(result, ty, span)?;
                }
                return Ok(result);
            }
            ("let" | "let*", [bindings, body @ ..]) => {
                let mut pending = vec![];
                for pair in items(bindings)? {
                    let [var, init] = items(pair)?.as_mut_slice() else {
                        return Err(pair.error("expected (name value)"));
                    };
                    let binding = (check::identifier(var)?.to_owned(), self.expr(init, env)?);
                    if name == "let*" {
                        env.push(binding);
                    } else {
                        pending.push(binding);
                    }
                }
                env.extend(pending);
                return self.body(body, env);
            }
            ("fold", [range, seed, body @ ..]) => {
                let [i, start, end] = items(range)?.as_mut_slice() else {
                    return Err(range.error("expected (index start end)"));
                };
                let [a, init] = items(seed)?.as_mut_slice() else {
                    return Err(seed.error("expected (acc init)"));
                };
                self.expect(start, env, INT)?;
                self.expect(end, env, INT)?;
                let ty = self.expr(init, env)?;
                env.push((check::identifier(i)?.to_owned(), INT));
                env.push((check::identifier(a)?.to_owned(), ty));
                let result = self.body(body, env)?;
                self.unify(ty, result, span)?;
                return Ok(ty);
            }
            ("lambda", [params, ret, body @ ..]) => {
                if params.list()?.iter().any(|p| p.atom().is_some()) {
                    return Err(params.error("lambda parameters need explicit types"));
                }
                let bindings = self.parameters(params)?;
                let params = bindings.iter().map(|p| p.1).collect();
                env.extend(bindings);
                let ret = self.parse_type(ret)?;
                let result = self.body(body, env)?;
                self.unify(ret, result, span)?;
                return Ok(self.function_type(Signature {
                    name: "funcall".into(),
                    params,
                    ret,
                }));
            }
            ("function", [f]) if f.atom().is_some_and(|n| self.definitions.contains_key(n)) => {
                let sig = self.instantiate(f.atom().unwrap(), None, span)?;
                if !self.ground(&sig) {
                    return Err(mismatch(
                        span,
                        "add types before using a generic function as a closure",
                    ));
                }
                return Ok(self.function_type(sig));
            }
            _ => {}
        }
        let types = args
            .iter_mut()
            .map(|a| self.expr(a, env))
            .collect::<Result<Vec<_>>>()?;
        if self.definitions.contains_key(name) {
            let sig = self.instantiate(name, Some(&types), span)?;
            *op = atom(sig.name, op.span);
            return Ok(sig.ret);
        }
        match (name, types.as_slice()) {
            ("funcall", [f, rest @ ..]) => {
                let Ty::Function(i) = self.resolve(*f) else {
                    return Err(mismatch(span, "funcall needs a known function type"));
                };
                self.constrain(&self.functions[i].clone(), rest, span)
            }
            ("=" | "/=", [a, b]) => {
                self.unify(*a, *b, span)?;
                if !matches!(self.resolve(*a), INT | BOOL | STR | Var(_)) {
                    return Err(mismatch(span, "equality requires i64, bool or str"));
                }
                Ok(BOOL)
            }
            ("print", [_]) => Ok(UNIT),
            ("+" | "*" | "list", _)
            | ("-", [_] | [_, _])
            | ("and" | "or", _)
            | ("implies", [_, _]) => {
                let ty = if matches!(name, "and" | "or" | "implies") {
                    BOOL
                } else {
                    INT
                };
                for actual in types {
                    self.unify(ty, actual, span)?;
                }
                Ok(if name == "list" { LIST } else { ty })
            }
            _ => {
                let (params, ret) = primitive(name).ok_or_else(|| {
                    Error::new(
                        span,
                        "E_NAME",
                        format!("unknown operator or invalid arguments for '{name}'"),
                    )
                })?;
                if params.len() != types.len() {
                    return Err(arity(span, name, params.len(), types.len()));
                }
                for (expected, actual) in params.into_iter().zip(types) {
                    self.unify(expected, actual, span)?;
                }
                Ok(ret)
            }
        }
    }
}

fn primitive(name: &str) -> Option<(Vec<Ty>, Ty)> {
    if let Some((_, _, args, ret)) = check::PRIMITIVES.iter().find(|p| p.0 == name) {
        return Some((
            args.iter().map(|a| Named(a.name())).collect(),
            Named(ret.name()),
        ));
    }
    match name {
        "decreases" => Some((vec![INT], INT)),
        "invariant" | "requires" => Some((vec![BOOL], BOOL)),
        _ => hosted::PRIMITIVES
            .iter()
            .find(|p| p.0 == name)
            .map(|&(_, params, ret)| (params.iter().copied().map(Named).collect(), Named(ret))),
    }
}

fn infer(forms: &[Form]) -> Result<Inference<'_>> {
    let mut ctx = Inference {
        budget: 100_000,
        ..Default::default()
    };
    let mut names = HashSet::new();
    for form in forms.iter().filter(|f| super::is_definition(f)) {
        let [_, label, ..] = form.list()? else {
            return Err(form.error("missing definition name"));
        };
        let name = check::identifier(label)?;
        if !names.insert(name) || check::builtins().any(|n| n == name) {
            return Err(label.error(format!("duplicate or built-in definition '{name}'")));
        }
        match form.head() {
            Some("defun") => {
                ctx.definitions.insert(name, form);
            }
            Some("defmacro") => {
                ctx.macros.insert(name, Template::parse(form)?);
            }
            _ => {}
        }
    }
    for form in forms.iter().filter(|f| f.head() == Some("defun")) {
        let name = check::identifier(&form.list()?[1])?;
        ctx.instantiate(name, None, form.span)?;
    }
    Ok(ctx)
}

fn annotate(ctx: &Inference, mut form: Form, sig: &Signature) -> Result<Form> {
    // Number type variables locally so unrelated definitions do not change
    // a signature shown by :describe.
    let mut vars = HashMap::new();
    let mut display = |ty| match ctx.resolve(ty) {
        Var(i) => {
            let next = vars.len() + 1;
            format!("?{}", vars.entry(i).or_insert(next))
        }
        _ => ctx.text(ty),
    };
    let span = form.span;
    let xs = items(&mut form)?;
    let params = items(&mut xs[2])?;
    for (p, &ty) in params.iter_mut().zip(&sig.params) {
        if p.atom().is_some() {
            p.data = Datum::List(vec![p.clone(), atom(display(ty), p.span)]);
        }
    }
    if xs.len() == 4 || !annotation(&xs[3]) {
        xs.insert(3, atom(display(sig.ret), span));
    }
    Ok(form)
}

pub fn signatures(forms: &[Form]) -> Result<Vec<Form>> {
    if !forms.iter().any(shorthand) {
        return Ok(forms
            .iter()
            .filter(|f| f.head() == Some("defun"))
            .cloned()
            .collect());
    }
    let ctx = infer(forms)?;
    ctx.output
        .iter()
        .filter(|(_, _, root)| *root)
        .map(|(f, s, _)| annotate(&ctx, f.clone(), s))
        .collect()
}

pub fn prepare(forms: &[Form], verify: bool) -> Result<Vec<Form>> {
    if !forms.iter().any(shorthand) {
        return Ok(forms.to_vec());
    }
    let mut ctx = infer(forms)?;
    let mut rest = Vec::new();
    for mut form in forms.iter().filter(|f| f.head() != Some("defun")).cloned() {
        match form.head() {
            Some("defmacro") => {}
            Some("defthm") => {
                let [_, _, params, body @ ..] = items(&mut form)?.as_mut_slice() else {
                    return Err(form.error("expected theorem parameters and claim"));
                };
                let mut env = ctx.parameters(params)?;
                ctx.body(body, &mut env)?;
            }
            _ => {
                ctx.expr(&mut form, &mut Vec::new())?;
            }
        }
        rest.push(form);
    }
    let mut typed = Vec::new();
    for (form, sig, root) in std::mem::take(&mut ctx.output) {
        if ctx.ground(&sig) {
            typed.push(annotate(&ctx, form, &sig)?);
        } else if root && (verify || !sig.params.iter().any(|&t| matches!(ctx.resolve(t), Var(_))))
        {
            return Err(mismatch(
                form.span,
                format!("'{}' needs explicit types for this operation", sig.name),
            ));
        }
    }
    typed.extend(rest);
    Ok(typed)
}
