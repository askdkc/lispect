//! Dispatch extensions to the bootstrapped Lispect compiler. Embed the compiler
//! and runtime so a relocated CLI never depends on the Cargo build directory.
use crate::driver::{clang_source, Stage};
use crate::ir::{Error, Result, Span};
use crate::reader::{Datum, Form};
use std::os::unix::fs::PermissionsExt;
use std::{
    fs,
    io::{self, Write},
    path::Path,
    process::Command,
};

const COMPILER: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/lispectc"));
const METAL: &str = include_str!("../compiler/lispect-metal.h");
const RUNTIME: &str = include_str!("../compiler/lispect.h");

// Only route the candidate to the compiler. Recognition, cost, proof and
// whether to take the fast path are Lispect decisions.
pub fn possible_grid(forms: &[Form]) -> bool {
    fn contains(form: &Form, op: &str) -> bool {
        form.head() == Some(op)
            || matches!(&form.data,Datum::List(xs) if xs.iter().any(|x|contains(x,op)))
    }
    forms.len() <= 2
        && forms
            .first()
            .is_some_and(|f| f.head() == Some("defun") && contains(f, "fold") && contains(f, "shl"))
}

const SPECIAL: &[&str] = &[
    "defkernel",
    "lambda",
    "function",
    "funcall",
    "fn",
    "while",
    "emits",
];

// Additional primitive signatures from the self-hosted compiler's builtins.
pub const PRIMITIVES: &[(&str, &[&str], &str)] = &[
    ("arg", &["i64"], "str"),
    ("node", &["str"], "node"),
    ("tag", &["node"], "str"),
    ("set-tag!", &["node", "str"], "unit"),
    ("size", &["node"], "i64"),
    ("at", &["node", "i64"], "node"),
    ("same-node?", &["node", "node"], "bool"),
    ("push!", &["node", "node"], "unit"),
    ("set-at!", &["node", "i64", "node"], "unit"),
    ("join", &["node", "str"], "str"),
    ("cat", &["str", "str"], "str"),
    ("byte-at", &["str", "i64"], "i64"),
    ("bytes", &["str"], "i64"),
    ("slice", &["str", "i64", "i64"], "str"),
    ("lower", &["str"], "str"),
    ("decimal", &["i64"], "str"),
    ("integer", &["str"], "i64"),
    ("integer?", &["str"], "bool"),
    ("read-file", &["str"], "str"),
    ("write", &["str"], "unit"),
    ("error", &["str"], "unit"),
    ("gc", &[], "unit"),
    ("gc-live", &[], "i64"),
    ("gc-count", &[], "i64"),
    ("probe-z3", &["str"], "str"),
    ("root20", &["i64"], "i64"),
    ("z3-query", &["str"], "str"),
    ("native-build", &["str", "str", "str"], "unit"),
    ("native-run", &["str", "i64"], "unit"),
    (
        "native-assemble",
        &["str", "str", "str", "str", "(fn (i64) i64)"],
        "bool",
    ),
    ("native-arm64?", &[], "bool"),
    ("native-step", &["i64", "i64", "i64"], "i64"),
];

pub fn builtins() -> impl Iterator<Item = &'static str> {
    SPECIAL
        .iter()
        .copied()
        .chain(PRIMITIVES.iter().map(|p| p.0))
}

pub fn needed(forms: &[Form]) -> bool {
    forms.iter().any(|form| {
        form.head()
            .is_some_and(|name| builtins().any(|n| n == name))
            || form.atom() == Some("node")
            || matches!(&form.data, Datum::List(xs) if needed(xs))
    })
}

pub fn render(forms: &[Form]) -> String {
    forms
        .iter()
        .map(|f| match &f.data {
            Datum::Atom(a) => a.clone(),
            Datum::String(s) => format!("\"{}\"", s.replace('\\', "\\\\").replace('"', "\\\"")),
            Datum::List(xs) => format!("({})", render(xs)),
        })
        .collect::<Vec<_>>()
        .join(" ")
}

fn failure(msg: impl ToString) -> Error {
    Error::new(Span::default(), "E_HOSTED", msg.to_string())
}

pub fn run(command: &str, source: &str, opts: &crate::Options<'_>, machine: bool) -> Result<()> {
    let stage = Stage::new(&std::env::temp_dir())?;
    let exe = stage.0.join("lispectc");
    let file = stage.0.join("source.lisp");
    fs::write(&exe, COMPILER).map_err(failure)?;
    fs::set_permissions(&exe, fs::Permissions::from_mode(0o700)).map_err(failure)?;
    fs::write(&file, source).map_err(failure)?;
    let mut cmd = Command::new(exe);
    cmd.arg(match command {
        "emit-metal" | "emit-metal-host" | "emit-proof" | "optimize" | "emit-kernel" => command,
        "eval" => "emit-eval",
        "verify" => "verify",
        "check" | "describe" => "check",
        _ => "emit-c",
    })
    .arg(file);
    if machine && command == "verify" {
        cmd.arg("--json");
    }
    if opts.shared {
        cmd.arg("--shared");
        if let Some(layout) = opts.batch {
            cmd.arg("--batch").arg(layout);
        }
    }
    if opts.no_interval {
        cmd.arg("--no-interval");
    }
    if opts.verified {
        cmd.arg("--verified");
    }
    if opts.jobs > 1 {
        cmd.arg("--jobs").arg(opts.jobs.to_string());
    }
    let result = cmd.output().map_err(failure)?;
    if !result.status.success() {
        let raw = String::from_utf8_lossy(&result.stderr);
        let e = raw.trim().trim_start_matches("lispect: ");
        for code in [
            "E_PROOF",
            "E_TYPE",
            "E_NAME",
            "E_TERMINATION",
            "E_UNSUPPORTED",
            "E_SOLVER",
            "E_EFFECT",
            "E_CONTRADICTION",
        ] {
            if let Some(message) = e.strip_prefix(&format!("{code}: ")) {
                let name = message.split(':').next().unwrap_or("");
                let span = crate::reader::read(source)?
                    .iter()
                    .find(|f| {
                        matches!(f.head(), Some("defun" | "defthm"))
                            && f.list().ok().and_then(|l| l.get(1)).and_then(Form::atom)
                                == Some(name)
                    })
                    .map(|f| f.span)
                    .unwrap_or_default();
                return Err(Error::new(span, code, message));
            }
        }
        return Err(failure(if e.is_empty() {
            result.status.to_string()
        } else {
            e.to_owned()
        }));
    }
    if matches!(
        command,
        "verify" | "emit-metal" | "emit-metal-host" | "emit-proof" | "optimize" | "emit-kernel"
    ) {
        return io::stdout().write_all(&result.stdout).map_err(failure);
    }
    let c = String::from_utf8(result.stdout).map_err(failure)?.replacen(
        "#include \"lispect.h\"",
        RUNTIME,
        1,
    );
    let c = if c.starts_with("// lispect-metal\n") {
        c.replacen("#include \"lispect-metal.h\"", METAL, 1)
    } else {
        c
    };
    match command {
        "describe" | "check" => {
            let forms = crate::reader::read(source)?;
            let mut out = io::stdout().lock();
            let mut count = 0;
            for f in &forms {
                if f.head() != Some("defun") {
                    continue;
                }
                count += 1;
                if command == "describe" {
                    let fields = f.list()?;
                    let signature = format!("({})", render(&fields[..4]));
                    if machine {
                        writeln!(
                            out,
                            "{{\"signature\":{},\"line\":{}}}",
                            crate::json(&signature),
                            f.span.line
                        )
                    } else {
                        writeln!(out, "{signature}")
                    }
                    .map_err(failure)?;
                }
            }
            if command == "check" {
                if machine {writeln!(out,"{{\"ok\":true,\"functions\":{count},\"backend\":\"self-hosted\",\"obligations\":null}}")}
                else{writeln!(out,"typechecked {count} functions (self-hosted)")}.map_err(failure)?;
            }
            Ok(())
        }
        "emit-c" => io::stdout().write_all(c.as_bytes()).map_err(failure),
        "build" | "asm" => clang_source(&c, opts.path, opts.output, opts.jobs),
        "eval" | "run" => {
            let program = stage.0.join("program");
            clang_source(&c, opts.path, Some(Path::new(&program)), 1)?;
            let status = Command::new(program)
                .args(opts.script_args)
                .status()
                .map_err(failure)?;
            if !status.success() {
                return Err(failure(format!("program {status}")));
            }
            Ok(())
        }
        _ => unreachable!(),
    }
}
