//! Script and REPL execution of the same typed IR used for native compilation.
//! Continuations live on a heap stack so recursion never consumes the Rust stack.
use crate::ir::{Error, Expr, Function, Kind, Op, Program, Result, Span};
use std::io::{self, Write};

const MAX_CALL_DEPTH: usize = 1024;

#[derive(Clone, Copy, PartialEq)]
enum Value<'a> {
    Int(i64),
    Bool(bool),
    Str(&'a str),
    List(usize),
    Unit,
}

impl Value<'_> {
    fn int(self) -> i64 {
        let Self::Int(n) = self else {
            unreachable!("typed integer")
        };
        n
    }

    fn boolean(self) -> bool {
        let Self::Bool(b) = self else {
            unreachable!("typed boolean")
        };
        b
    }

    fn list(self) -> usize {
        let Self::List(id) = self else {
            unreachable!("typed list")
        };
        id
    }
}

// Cell zero represents nil. Links are indices so a growing arena never moves
// an observable list, and dropping a long list cannot recurse.
#[derive(Default)]
struct Cell {
    head: i64,
    tail: usize,
    len: i64,
}

enum Step<'a> {
    Eval(&'a Expr),
    Pop,
    If(&'a Expr, &'a Expr),
    ShortCircuit(bool, &'a Expr),
    Bind(&'a str, &'a Expr),
    Unbind(usize),
    Fold(&'a str, &'a str, &'a Expr),
    Prim(Op, usize, Span),
    Call(usize),
    Post(&'a Expr),
    Guard(Span, &'static str),
    Return(usize, usize),
}

struct Machine<'a> {
    functions: &'a [Function],
    args: &'a [String],
    pending: Vec<Step<'a>>,
    values: Vec<Value<'a>>,
    bindings: Vec<(&'a str, Value<'a>)>,
    cells: Vec<Cell>,
    depth: usize,
}

pub fn run(program: &Program, args: &[String], echo: bool) -> Result<()> {
    let mut output = io::stdout().lock();
    let mut machine = Machine {
        functions: &program.functions,
        args,
        pending: Vec::new(),
        values: Vec::new(),
        bindings: Vec::new(),
        cells: vec![Cell::default()],
        depth: 0,
    };
    for expr in &program.script {
        let value = machine.evaluate(expr, &mut output)?;
        if echo && value != Value::Unit {
            machine.print(value, &mut output, expr.span)?;
        }
        // No top-level mutable storage can retain a reference across forms.
        machine.cells.truncate(1);
    }
    Ok(())
}

impl<'a> Machine<'a> {
    fn pop(&mut self) -> Value<'a> {
        self.values
            .pop()
            .expect("typed expression produces one value")
    }

    fn evaluate(&mut self, expr: &'a Expr, output: &mut impl Write) -> Result<Value<'a>> {
        use Step::*;
        self.pending.push(Eval(expr));
        while let Some(step) = self.pending.pop() {
            match step {
                Eval(expr) => self.schedule(expr),
                Pop => {
                    self.pop();
                }
                If(yes, no) => {
                    let branch = if self.pop().boolean() { yes } else { no };
                    self.pending.push(Eval(branch));
                }
                ShortCircuit(stop, rhs) => {
                    if self.pop().boolean() == stop {
                        self.values.push(Value::Bool(stop));
                    } else {
                        self.pending.push(Eval(rhs));
                    }
                }
                Bind(name, body) => {
                    let value = self.pop();
                    self.pending.push(Unbind(self.bindings.len()));
                    self.bindings.push((name, value));
                    self.pending.push(Eval(body));
                }
                Unbind(base) => self.bindings.truncate(base),
                Fold(index, acc, body) => {
                    let value = self.pop();
                    let end = self.pop().int();
                    let i = self.pop().int();
                    if i < end {
                        self.values.extend([Value::Int(i + 1), Value::Int(end)]);
                        self.pending.push(Fold(index, acc, body));
                        self.pending.push(Unbind(self.bindings.len()));
                        self.bindings.extend([(index, Value::Int(i)), (acc, value)]);
                        self.pending.push(Eval(body));
                    } else {
                        self.values.push(value);
                    }
                }
                Prim(op, arity, span) => self.apply(op, arity, span, output)?,
                Call(id) => self.call(id)?,
                Post(post) => {
                    self.bindings.push(("result", *self.values.last().unwrap()));
                    self.pending.push(Guard(post.span, "postcondition failed"));
                    self.pending.push(Eval(post));
                }
                Guard(span, message) => {
                    if !self.pop().boolean() {
                        return Err(Error::new(span, "runtime", message));
                    }
                }
                Return(_, base) => {
                    self.bindings.truncate(base);
                    self.depth -= 1;
                }
            }
        }
        debug_assert_eq!(self.values.len(), 1);
        debug_assert!(self.bindings.is_empty());
        Ok(self.pop())
    }

    fn schedule(&mut self, expr: &'a Expr) {
        use Step::*;
        match &expr.kind {
            Kind::Int(n) => self.values.push(Value::Int(*n)),
            Kind::Bool(b) => self.values.push(Value::Bool(*b)),
            Kind::Str(s) => self.values.push(Value::Str(s)),
            Kind::Nil => self.values.push(Value::List(0)),
            Kind::Unit => self.values.push(Value::Unit),
            Kind::Var(name) => {
                let (_, value) = self
                    .bindings
                    .iter()
                    .rev()
                    .find(|(key, _)| key == name)
                    .expect("typechecked variable");
                self.values.push(*value);
            }
            Kind::If(test, yes, no) => self.pending.extend([If(yes, no), Eval(test)]),
            Kind::Let(name, value, body) => self.pending.extend([Bind(name, body), Eval(value)]),
            Kind::Seq(forms) => {
                if let Some((last, rest)) = forms.split_last() {
                    self.pending.push(Eval(last));
                    for form in rest.iter().rev() {
                        self.pending.extend([Pop, Eval(form)]);
                    }
                } else {
                    self.values.push(Value::Unit);
                }
            }
            Kind::Fold {
                index,
                start,
                end,
                acc,
                init,
                body,
                ..
            } => {
                self.pending
                    .extend([Fold(index, acc, body), Eval(init), Eval(end), Eval(start)]);
            }
            Kind::Prim(op @ (Op::And | Op::Or), args) => {
                self.pending
                    .extend([ShortCircuit(*op == Op::Or, &args[1]), Eval(&args[0])]);
            }
            Kind::Prim(op, args) => {
                self.pending.push(Prim(*op, args.len(), expr.span));
                self.pending.extend(args.iter().rev().map(Eval));
            }
            Kind::Call(id, args) => {
                self.pending.push(Call(*id));
                self.pending.extend(args.iter().rev().map(Eval));
            }
        }
    }

    fn call(&mut self, id: usize) -> Result<()> {
        use Step::*;
        let f = &self.functions[id];
        // Arguments have been evaluated. Leave any completed lexical scopes.
        // A pending postcondition prevents this from seeing the return frame.
        while let Some(&Unbind(base)) = self.pending.last() {
            self.bindings.truncate(base);
            self.pending.pop();
        }
        match self.pending.last() {
            Some(&Return(caller, base)) if caller == id => self.bindings.truncate(base),
            _ => {
                if self.depth == MAX_CALL_DEPTH {
                    return Err(Error::new(f.span, "runtime", "call depth exceeded"));
                }
                self.depth += 1;
                self.pending.push(Return(id, self.bindings.len()));
            }
        }
        let start = self.values.len() - f.params.len();
        let names = f.params.iter().map(|(name, _)| name.as_str());
        self.bindings.extend(names.zip(self.values.drain(start..)));
        if let Some(post) = &f.ensures {
            self.pending.push(Post(post));
        }
        self.pending.push(Eval(&f.body));
        if let Some(pre) = &f.requires {
            self.pending
                .extend([Guard(pre.span, "precondition failed"), Eval(pre)]);
        }
        Ok(())
    }

    fn apply(&mut self, op: Op, arity: usize, span: Span, output: &mut impl Write) -> Result<()> {
        use Op::*;
        use Value::*;
        let base = self.values.len() - arity;
        let args = &self.values[base..];
        let (x, y) = (|| args[0].int(), || args[1].int());
        let error = |message| Error::new(span, "runtime", message);
        let value = match op {
            Add => Int(x().wrapping_add(y())),
            Sub => Int(x().wrapping_sub(y())),
            Mul => Int(x().wrapping_mul(y())),
            Neg => Int(x().wrapping_neg()),
            Div if y() == 0 => return Err(error("division by zero")),
            Rem if y() == 0 => return Err(error("remainder by zero")),
            Div => Int(x().wrapping_div(y())),
            Rem => Int(x().wrapping_rem(y())),
            Eq => Bool(args[0] == args[1]),
            Lt => Bool(x() < y()),
            Le => Bool(x() <= y()),
            Gt => Bool(x() > y()),
            Ge => Bool(x() >= y()),
            Not => Bool(!args[0].boolean()),
            And | Or => unreachable!("short-circuit operators have their own continuation"),
            BitAnd => Int(x() & y()),
            BitOr => Int(x() | y()),
            BitXor => Int(x() ^ y()),
            Shl => Int(x().wrapping_shl(y() as u32)),
            Shr => Int(x().wrapping_shr(y() as u32)),
            Cons => {
                let tail = args[1].list();
                let id = self.cells.len();
                self.cells.push(Cell {
                    head: x(),
                    tail,
                    len: self.cells[tail].len + 1,
                });
                List(id)
            }
            Car if args[0].list() == 0 => return Err(error("car of empty list")),
            Cdr if args[0].list() == 0 => return Err(error("cdr of empty list")),
            Car => Int(self.cells[args[0].list()].head),
            Cdr => List(self.cells[args[0].list()].tail),
            Endp => Bool(args[0].list() == 0),
            Length => Int(self.cells[args[0].list()].len),
            Print => {
                self.print(args[0], output, span)?;
                Unit
            }
            Assert if !args[0].boolean() => return Err(error("assertion failed")),
            Assert => Unit,
            Argc => Int(self.args.len() as i64),
            ArgIntOr => Int(usize::try_from(x())
                .ok()
                .and_then(|i| self.args.get(i))
                .and_then(|arg| arg.parse().ok())
                .unwrap_or_else(y)),
            ArgInt => {
                let arg = usize::try_from(x())
                    .ok()
                    .and_then(|i| self.args.get(i))
                    .ok_or_else(|| error("argument index out of range"))?;
                Int(arg.parse().map_err(|_| error("argument is not an i64"))?)
            }
        };
        self.values.truncate(base);
        self.values.push(value);
        Ok(())
    }

    fn print(&self, value: Value<'_>, out: &mut impl Write, span: Span) -> Result<()> {
        let render = |out: &mut dyn Write| -> io::Result<()> {
            match value {
                Value::Int(n) => writeln!(out, "{n}"),
                Value::Bool(b) => writeln!(out, "{b}"),
                Value::Str(s) => writeln!(out, "{s}"),
                Value::Unit => writeln!(out, "()"),
                Value::List(mut id) => {
                    write!(out, "(")?;
                    while id != 0 {
                        let cell = &self.cells[id];
                        write!(out, "{}", cell.head)?;
                        id = cell.tail;
                        if id != 0 {
                            write!(out, " ")?;
                        }
                    }
                    writeln!(out, ")")
                }
            }
        };
        render(out).map_err(|e| Error::new(span, "runtime", e.to_string()))
    }
}
