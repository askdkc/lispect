//! C11 lowering. Every operand is first materialized in a fresh local. This
//! preserves Lisp's left-to-right ordering even for effectful arguments, and
//! makes a self-tail call a *parallel* assignment followed by a loop backedge.

use crate::ir::*;
use std::fmt::Write;

pub fn emit(program: &Program) -> String {
    let mut c = Emitter {
        out: String::new(),
        indent: 0,
        next: 0,
        scope: Vec::new(),
    };
    for (i, f) in program.functions.iter().enumerate() {
        c.line(format!("{};", signature(i, f)));
    }
    for (i, f) in program.functions.iter().enumerate() {
        c.function(i, f);
    }
    c.open("int main(int argc, char **argv)");
    c.line("const unsigned depth = 0;");
    c.line("lp_argc = argc > 0 ? argc - 1 : 0;");
    c.line("lp_argv = argv;");
    for e in &program.script {
        c.emit(e, Dest::Discard);
        // No bindings survive a top-level form, including any list cells.
        c.line("lp_release();");
    }
    c.line("return 0;");
    c.close();
    let mut result = RUNTIME.to_owned();
    result.push_str(&c.out);
    result
}

fn ctype(ty: Type) -> &'static str {
    match ty {
        Type::I64 => "int64_t",
        Type::Bool => "bool",
        Type::Str => "const char *",
        Type::List => "lp_list",
        Type::Unit => "int",
    }
}

// Only internal numeric identifiers and encoded literals reach the C source.
fn signature(i: usize, f: &Function) -> String {
    let mut s = format!("static {} f{i}(unsigned depth", ctype(f.ret));
    for (j, (_, ty)) in f.params.iter().enumerate() {
        write!(s, ", {} p{j}", ctype(*ty)).unwrap();
    }
    s.push(')');
    s
}

fn literal(s: &str) -> String {
    let mut result = String::from("\"");
    for byte in s.bytes() {
        write!(result, "\\{byte:03o}").unwrap();
    }
    result.push('"');
    result
}

#[derive(Clone, Copy)]
enum Dest<'a> {
    Discard,
    Assign(&'a str),
    // Only in tail position in a function without a postcondition.
    Return(usize),
}

struct Emitter<'a> {
    out: String,
    indent: usize,
    next: usize,
    scope: Vec<(&'a str, String)>,
}

impl<'a> Emitter<'a> {
    fn line(&mut self, code: impl AsRef<str>) {
        for _ in 0..self.indent {
            self.out.push_str("    ");
        }
        self.out.push_str(code.as_ref());
        self.out.push('\n');
    }

    fn open(&mut self, head: impl AsRef<str>) {
        self.line(format!("{} {{", head.as_ref()));
        self.indent += 1;
    }

    fn close(&mut self) {
        self.indent -= 1;
        self.line("}");
    }

    fn function(&mut self, i: usize, f: &'a Function) {
        self.open(signature(i, f));
        self.scope.extend(
            f.params
                .iter()
                .enumerate()
                .map(|(j, (name, _))| (name.as_str(), format!("p{j}"))),
        );
        self.line(format!(
            "if (depth > 1024) lp_fail({}, {}, \"call depth exceeded\");",
            f.span.line, f.span.col
        ));
        self.open("for (;;)");
        if let Some(pre) = &f.requires {
            self.check(pre, "precondition failed");
        }
        if let Some(post) = &f.ensures {
            let result = self.value(&f.body);
            self.scope.push(("result", result.clone()));
            self.check(post, "postcondition failed");
            self.line(format!("return {result};"));
        } else {
            self.emit(&f.body, Dest::Return(i));
        }
        self.close();
        self.close();
        self.scope.clear();
    }

    fn check(&mut self, expr: &'a Expr, msg: &str) {
        let b = self.value(expr);
        self.line(format!(
            "if (!{b}) lp_fail({}, {}, \"{msg}\");",
            expr.span.line, expr.span.col
        ));
    }

    fn value(&mut self, e: &'a Expr) -> String {
        let temp = format!("t{}", self.next);
        self.next += 1;
        self.line(format!("{} {temp};", ctype(e.ty)));
        self.emit(e, Dest::Assign(&temp));
        temp
    }

    fn finish(&mut self, dest: Dest, rhs: &str) {
        self.line(match dest {
            Dest::Discard => format!("(void)({rhs});"),
            Dest::Assign(target) => format!("{target} = {rhs};"),
            Dest::Return(_) => format!("return {rhs};"),
        });
    }

    fn emit(&mut self, expr: &'a Expr, dest: Dest) {
        let rhs = match &expr.kind {
            Kind::Int(i64::MIN) => "INT64_MIN".into(),
            Kind::Int(n) if *n < 0 => format!("-INT64_C({})", -n),
            Kind::Int(n) => format!("INT64_C({n})"),
            Kind::Bool(b) => b.to_string(),
            Kind::Str(s) => literal(s),
            Kind::Nil => "NULL".into(),
            Kind::Unit => "0".into(),
            Kind::Var(name) => self
                .scope
                .iter()
                .rev()
                .find(|(n, _)| n == name)
                .expect("typed variable")
                .1
                .clone(),
            Kind::Let(name, init, body) => {
                let v = self.value(init);
                self.scope.push((name, v));
                self.emit(body, dest);
                self.scope.pop();
                return;
            }
            Kind::Seq(seq) => {
                if let Some((last, first)) = seq.split_last() {
                    for e in first {
                        self.emit(e, Dest::Discard);
                    }
                    self.emit(last, dest);
                    return;
                }
                "0".into()
            }
            Kind::If(cond, yes, no) => {
                let b = self.value(cond);
                self.open(format!("if ({b})"));
                self.emit(yes, dest);
                self.close();
                self.open("else");
                self.emit(no, dest);
                self.close();
                return;
            }
            Kind::Prim(op @ (Op::And | Op::Or), args) => {
                let b = self.value(&args[0]);
                let neg = if *op == Op::And { "" } else { "!" };
                self.open(format!("if ({neg}{b})"));
                self.emit(&args[1], dest);
                self.close();
                self.open("else");
                self.finish(dest, &b);
                self.close();
                return;
            }
            Kind::Prim(op, args) => self.primitive(*op, args, expr.span),
            Kind::Call(i, args) => {
                let values: Vec<_> = args.iter().map(|e| self.value(e)).collect();
                if matches!(dest, Dest::Return(id) if id == *i) {
                    for (j, val) in values.iter().enumerate() {
                        self.line(format!("p{j} = {val};"));
                    }
                    self.line("continue;");
                    return;
                }
                let mut call = format!("f{i}(depth + 1");
                for v in values {
                    write!(call, ", {v}").unwrap();
                }
                call.push(')');
                call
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
                let i = self.value(start);
                let limit = self.value(end);
                let state = self.value(init);
                self.open(format!("for (; {i} < {limit}; ++{i})"));
                self.scope.push((index, i));
                self.scope.push((acc, state.clone()));
                self.emit(body, Dest::Assign(&state));
                self.scope.pop();
                self.scope.pop();
                self.close();
                state
            }
        };
        self.finish(dest, &rhs);
    }

    fn primitive(&mut self, op: Op, args: &'a [Expr], span: Span) -> String {
        use Op::*;
        let pos = format!("{}, {}", span.line, span.col);
        if op == Argc {
            return "lp_argc".into();
        }
        let a = self.value(&args[0]);
        match op {
            Neg => format!("lp_signed(-(uint64_t){a})"),
            Not => format!("!{a}"),
            Car => format!("lp_car({a}, {pos})"),
            Cdr => format!("lp_cdr({a}, {pos})"),
            Endp => format!("{a} == NULL"),
            Length => format!("({a} ? {a}->len : 0)"),
            ArgInt => format!("lp_arg_int({a}, {pos})"),
            Assert => {
                self.line(format!("if (!{a}) lp_fail({pos}, \"assertion failed\");"));
                "0".into()
            }
            Print => {
                self.line(match args[0].ty {
                    Type::I64 => format!("printf(\"%\" PRId64 \"\\n\", {a});"),
                    Type::Bool => format!("puts({a} ? \"true\" : \"false\");"),
                    Type::Str => format!("puts({a});"),
                    Type::List => format!("lp_print_list({a});"),
                    Type::Unit => format!("(void){a}; puts(\"()\");"),
                });
                "0".into()
            }
            _ => {
                let b = self.value(&args[1]);
                match op {
                    ArgIntOr => format!("lp_arg_or({a}, {b})"),
                    Add => format!("lp_signed((uint64_t){a} + (uint64_t){b})"),
                    Sub => format!("lp_signed((uint64_t){a} - (uint64_t){b})"),
                    Mul => format!("lp_signed((uint64_t){a} * (uint64_t){b})"),
                    Div => format!("lp_div({a}, {b}, {pos})"),
                    Rem => format!("lp_rem({a}, {b}, {pos})"),
                    Eq if args[0].ty == Type::Str => format!("strcmp({a}, {b}) == 0"),
                    Eq => format!("{a} == {b}"),
                    Lt => format!("{a} < {b}"),
                    Le => format!("{a} <= {b}"),
                    Gt => format!("{a} > {b}"),
                    Ge => format!("{a} >= {b}"),
                    BitAnd => format!("{a} & {b}"),
                    BitOr => format!("{a} | {b}"),
                    BitXor => format!("{a} ^ {b}"),
                    Shl => format!("lp_signed((uint64_t){a} << ((uint64_t){b} & 63))"),
                    Shr => format!("lp_shr({a}, {b})"),
                    Cons => format!("lp_cons({a}, {b}, {pos})"),
                    _ => unreachable!("not a binary primitive"),
                }
            }
        }
    }
}

const RUNTIME: &str = r#"#include <inttypes.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int64_t lp_argc;
static char **lp_argv;

typedef const struct lp_node *lp_list;
struct lp_node { int64_t head, len; lp_list tail; };
struct lp_block {
    struct lp_block *prev;
    size_t used;
    struct lp_node nodes[1024];
};
static struct lp_block *lp_pool;

static void lp_release(void) {
    while (lp_pool) {
        struct lp_block *prev = lp_pool->prev;
        free(lp_pool);
        lp_pool = prev;
    }
}

static _Noreturn void lp_fail(size_t line, size_t col, const char *message) {
    fprintf(stderr, "%zu:%zu: runtime error: %s\n", line, col, message);
    lp_release();
    exit(1);
}

static lp_list lp_cons(int64_t head, lp_list tail, size_t line, size_t col) {
    if (!lp_pool || lp_pool->used == 1024) {
        struct lp_block *p = malloc(sizeof *p);
        if (!p) lp_fail(line, col, "out of memory");
        p->prev = lp_pool;
        p->used = 0;
        lp_pool = p;
    }
    struct lp_node *n = &lp_pool->nodes[lp_pool->used++];
    n->head = head;
    n->tail = tail;
    n->len = tail ? tail->len + 1 : 1;
    return n;
}

static int64_t lp_car(lp_list xs, size_t line, size_t col) {
    if (!xs) lp_fail(line, col, "car of empty list");
    return xs->head;
}

static lp_list lp_cdr(lp_list xs, size_t line, size_t col) {
    if (!xs) lp_fail(line, col, "cdr of empty list");
    return xs->tail;
}

static void lp_print_list(lp_list xs) {
    putchar('(');
    for (; xs; xs = xs->tail) {
        printf("%" PRId64, xs->head);
        if (xs->tail) putchar(' ');
    }
    puts(")");
}

// Map the unsigned residue to a signed value using only in-range conversions.
static inline int64_t lp_signed(uint64_t x) {
    return x <= INT64_MAX ? (int64_t)x : -1 - (int64_t)(~x);
}

static inline int64_t lp_shr(int64_t x, int64_t count) {
    unsigned n = (uint64_t)count & 63;
    return x < 0 ? -1 - (int64_t)(~(uint64_t)x >> n) : x >> n;
}

static int64_t lp_div(int64_t a, int64_t b, size_t line, size_t col) {
    if (!b) lp_fail(line, col, "division by zero");
    if (a == INT64_MIN && b == -1) return INT64_MIN;
    return a / b;
}

static int64_t lp_rem(int64_t a, int64_t b, size_t line, size_t col) {
    if (!b) lp_fail(line, col, "remainder by zero");
    if (a == INT64_MIN && b == -1) return 0;
    return a % b;
}

static bool lp_parse_int(const char *s, int64_t *out) {
    bool neg = *s == '-';
    if (neg || *s == '+') ++s;
    uint64_t limit = (uint64_t)INT64_MAX + neg;
    uint64_t n = 0;
    if (!*s) return false;
    for (; *s; ++s) {
        unsigned digit = (unsigned)(*s - '0');
        if (digit > 9 || n > (limit - digit) / 10) return false;
        n = 10 * n + digit;
    }
    *out = lp_signed(neg ? -n : n);
    return true;
}

static int64_t lp_arg_int(int64_t index, size_t line, size_t col) {
    int64_t result;
    if (index < 0 || index >= lp_argc) lp_fail(line, col, "argument index out of range");
    if (!lp_parse_int(lp_argv[index + 1], &result)) lp_fail(line, col, "argument is not an i64");
    return result;
}

static int64_t lp_arg_or(int64_t index, int64_t fallback) {
    int64_t result;
    if (index < 0 || index >= lp_argc) return fallback;
    return lp_parse_int(lp_argv[index + 1], &result) ? result : fallback;
}

"#;
