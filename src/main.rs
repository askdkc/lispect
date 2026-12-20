mod check;
mod driver;
mod eval;
mod hosted;
mod ir;
mod macros;
mod native;
mod reader;

use ir::{Error, Program, Result, Span};
use std::fmt::Write as _;
use std::io::{self, BufRead, IsTerminal, Read, Write};
use std::path::Path;
use std::process::ExitCode;

const HELP: &str = "Lispect 0.7.0 — typed Lisp for scripts, proofs and native programs

  lispect [run] FILE [ARGS...]          Run a script (FILE may be - for stdin)
  lispect eval 'FORMS'                 Evaluate forms and display their values
  lispect repl                         Start an interactive session
  lispect check FILE                   Check names, arity, types and effects
  lispect describe FILE                List checked function signatures
  lispect verify FILE                  Prove contracts and theorems with Z3
  lispect build [--verified] [--jobs N] FILE -o EXE
  lispect build --shared [--batch LAYOUT] FILE -o LIB
  lispect optimize FILE                Print proved CPU specialization and fallback
  lispect emit-proof FILE              Print candidate proof obligations as SMT-LIB
  lispect emit-kernel FILE             Print the proved Metal kernel as Lispect
  lispect emit-metal FILE               Verify a defkernel and emit Metal source
  lispect emit-metal-host FILE          Emit the Objective-C++ launcher
  lispect emit-c [--jobs N] FILE       Write generated C11 to stdout
  lispect asm [--jobs N] FILE          Write optimized host assembly to stdout

Use --hosted after build, check, run, eval, emit-c, asm or describe to force
the Lispect compiler. Closures and managed nodes select it automatically.
Use --no-interval before FILE to disable interval specialization.
Use --json before any command for JSON diagnostics and check/verify summaries.
Use --verified before FILE on run or build to require proofs. A defthm also
requires proofs before execution or compilation. Build and asm require Clang.
On build, emit-c and asm, --jobs N before or after FILE caps runtime threads for
eligible reductions (1–64, default 1).";

fn json(s: &str) -> String {
    let mut out = String::from("\"");
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            c if c.is_control() => write!(out, "\\u{:04x}", c as u32).unwrap(),
            _ => out.push(c),
        }
    }
    out.push('"');
    out
}

fn report(file: &str, e: Error, machine: bool) {
    let Span { line, col } = e.span;
    // An unavailable diagnostic stream must not cause a second failure.
    let mut err = io::stderr().lock();
    let _ = if machine {
        writeln!(err, "{{\"ok\":false,\"file\":{},\"line\":{line},\"column\":{col},\"code\":{},\"message\":{}}}",
            json(file),json(e.code),json(&e.message))
    } else if e.code == "runtime" {
        writeln!(err, "{line}:{col}: runtime error: {}", e.message)
    } else if line == 0 {
        writeln!(err, "{file}: {}: {}", e.code, e.message)
    } else {
        writeln!(err, "{file}:{line}:{col}: {}: {}", e.code, e.message)
    };
}

fn io_error(e: io::Error) -> Error {
    Error::new(Span::default(), "E_IO", e.to_string())
}
fn usage(msg: &str) -> Error {
    Error::new(
        Span::default(),
        "E_USAGE",
        format!("{msg}. See lispect --help"),
    )
}

fn describe(program: &Program, machine: bool) -> Result<()> {
    let mut out = io::stdout().lock();
    for f in &program.functions {
        let args = f
            .params
            .iter()
            .map(|(n, t)| format!("({n} {})", t.name()))
            .collect::<Vec<_>>()
            .join(" ");
        let signature = format!("(defun {} ({args}) {})", f.name, f.ret.name());
        if machine {
            writeln!(
                out,
                "{{\"signature\":{},\"line\":{},\"requires\":{},\"ensures\":{},\"decreases\":{}}}",
                json(&signature),
                f.span.line,
                f.requires.is_some(),
                f.ensures.is_some(),
                f.decreases.is_some()
            )
        } else {
            writeln!(out, "{signature}")
        }
        .map_err(io_error)?;
    }
    Ok(())
}

fn summary(program: &Program, proofs: Option<usize>, machine: bool) -> Result<()> {
    let mut out = io::stdout().lock();
    let f = program.functions.len();
    let t = program.theorems.len();
    let s = program.script.len();
    if machine {
        let count = proofs.map_or("null".to_owned(), |n| n.to_string());
        writeln!(out, "{{\"ok\":true,\"functions\":{f},\"theorems\":{t},\"expressions\":{s},\"obligations\":{count}}}")
    } else if let Some(n) = proofs {
        writeln!(out, "verified {n} obligations ({f} functions, {t} theorems, {s} expressions)")
    } else {
        writeln!(out, "typechecked {f} functions, {t} theorems, {s} expressions")
    }.map_err(io_error)
}

fn repl(machine: bool) -> Result<()> {
    let stdin = io::stdin();
    let interactive = stdin.is_terminal();
    let mut input = stdin.lock();
    let mut buffer = String::new();
    let mut definitions: Vec<reader::Form> = Vec::new();
    if interactive {
        writeln!(io::stdout(), "Lispect 0.7.0   :help for commands").map_err(io_error)?;
    }
    loop {
        if interactive {
            let mut out = io::stdout().lock();
            let prompt = if buffer.is_empty() {
                "lispect> "
            } else {
                "     ... "
            };
            out.write_all(prompt.as_bytes()).map_err(io_error)?;
            out.flush().map_err(io_error)?;
        }
        if input.read_line(&mut buffer).map_err(io_error)? == 0 {
            reader::read(&buffer)?;
            break;
        }
        match buffer.trim() {
            ":quit" => break,
            ":help" => writeln!(io::stdout(), ":quit   :verify   :describe   :reset   :help")
                .map_err(io_error)?,
            ":reset" => definitions.clear(),
            ":verify" | ":describe" => {
                if buffer.trim() == ":verify"
                    || (hosted::needed(&definitions) && check::check(&definitions).is_err())
                {
                    let opts = Options {
                        path: "<repl>",
                        script_args: &[],
                        output: None,
                        verified: false,
                        jobs: 1,
                        no_interval: false,
                        shared: false,
                        batch: None,
                    };
                    if let Err(e) = hosted::run(
                        &buffer.trim()[1..],
                        &hosted::render(&definitions),
                        &opts,
                        machine,
                    ) {
                        report("<repl>", e, machine)
                    }
                    buffer.clear();
                    continue;
                }
                let p = check::check(&definitions)?;
                describe(&p, machine)?;
            }
            _ => {
                let forms = match reader::read(&buffer) {
                    Err(e) if e.code == "E_INCOMPLETE" => continue,
                    other => other,
                };
                let apply = |forms: Vec<reader::Form>| -> Result<Vec<reader::Form>> {
                    let mut next = definitions.clone();
                    // Replacement re-checks every prior dependent definition.
                    // Forget old script expressions, including their effects.
                    for form in &forms {
                        if is_definition(form) {
                            if let Some(name) = form.list()?.get(1).and_then(|v| v.atom()) {
                                next.retain(|f| f.list().unwrap()[1].atom() != Some(name));
                            }
                        }
                    }
                    next.extend(forms);
                    if next.iter().any(|f| f.head() == Some("defthm"))
                        || (hosted::needed(&next) && check::check(&next).is_err())
                    {
                        let opts = Options {
                            path: "<repl>",
                            script_args: &[],
                            output: None,
                            verified: false,
                            jobs: 1,
                            no_interval: false,
                            shared: false,
                            batch: None,
                        };
                        hosted::run("eval", &hosted::render(&next), &opts, machine)?;
                        next.retain(is_definition);
                        return Ok(next);
                    }
                    let p = check::check(&next)?;
                    eval::run(&p, &[], true)?;
                    next.retain(is_definition);
                    Ok(next)
                };
                match forms.and_then(apply) {
                    Ok(next) => definitions = next,
                    Err(e) => report("<repl>", e, machine),
                }
            }
        }
        buffer.clear();
    }
    Ok(())
}

fn is_definition(f: &reader::Form) -> bool {
    matches!(f.head(), Some("defun" | "defthm" | "defmacro"))
}

struct Options<'a> {
    path: &'a str,
    script_args: &'a [String],
    output: Option<&'a Path>,
    verified: bool,
    jobs: usize,
    no_interval: bool,
    shared: bool,
    batch: Option<&'a str>,
}

fn options<'a>(command: &str, mut args: &'a [String], file: &mut String) -> Result<Options<'a>> {
    let mut input = None;
    let mut output = None;
    let mut verified = false;
    let mut no_interval = false;
    let mut jobs = None;
    let mut shared = false;
    let mut batch = None;
    while let Some((arg, rest)) = args.split_first() {
        args = rest;
        match arg.as_str() {
            "--no-interval" if matches!(command, "run" | "build" | "emit-c" | "asm") => {
                no_interval = true
            }
            "--verified" if matches!(command, "run" | "build" | "emit-c") => verified = true,
            "--shared" if matches!(command, "build" | "emit-c") && !shared => shared = true,
            "--batch" if matches!(command, "build" | "emit-c") && batch.is_none() => {
                let Some((layout, tail)) = args.split_first() else {
                    return Err(usage("missing batch layout"));
                };
                batch = Some(layout.as_str());
                args = tail;
            }
            "--jobs" if matches!(command, "build" | "asm" | "emit-c") => {
                if jobs.is_some() {
                    return Err(usage("duplicate --jobs"));
                }
                let count = args
                    .first()
                    .and_then(|n| n.parse::<usize>().ok())
                    .filter(|n| (1..=64).contains(n))
                    .ok_or_else(|| usage("--jobs expects an integer from 1 to 64"))?;
                jobs = Some(count);
                args = &args[1..];
            }
            "-o" if command == "build" && output.is_none() => {
                let Some((path, tail)) = args.split_first() else {
                    return Err(usage("missing output path"));
                };
                if path.is_empty() || matches!(path.as_str(), "-o" | "--jobs" | "--verified") {
                    return Err(usage("missing output path"));
                }
                output = Some(Path::new(path));
                args = tail;
            }
            flag if command != "eval" && flag != "-" && flag.starts_with('-') => {
                return Err(usage("unexpected option"));
            }
            path if input.is_none() => {
                *file = if command == "eval" {
                    "<eval>".into()
                } else {
                    path.to_owned()
                };
                input = Some(path);
                // The script owns all arguments after FILE, including flags.
                if command == "run" {
                    break;
                }
            }
            _ => return Err(usage("unexpected arguments")),
        }
    }
    let path = input.ok_or_else(|| usage("missing input"))?;
    if command == "build" && output.is_none() {
        return Err(usage("build requires -o EXE"));
    }
    if batch.is_some() && !shared {
        return Err(usage("--batch requires --shared"));
    }
    Ok(Options {
        path,
        script_args: args,
        output,
        verified,
        jobs: jobs.unwrap_or(1),
        no_interval,
        shared,
        batch,
    })
}

fn dispatch(mut args: &[String], machine: bool, file: &mut String) -> Result<()> {
    let first = args.first().map_or("repl", String::as_str);
    let command = match first {
        "--version" | "-V" => {
            return writeln!(io::stdout(), "lispect {}", env!("CARGO_PKG_VERSION"))
                .map_err(io_error)
        }
        "--help" | "-h" | "help" => return writeln!(io::stdout(), "{HELP}").map_err(io_error),
        "repl" if args.len() <= 1 => return repl(machine),
        "repl" => return Err(usage("repl takes no arguments")),
        "run" | "eval" | "build" | "check" | "describe" | "verify" | "emit-c" | "emit-metal"
        | "optimize" | "emit-kernel" | "emit-proof" | "emit-metal-host" | "asm" => {
            args = &args[1..];
            first
        }
        flag if flag.starts_with('-') && flag != "-" => return Err(usage("unknown option")),
        _ => "run",
    };
    let hosted_only = args.first().is_some_and(|x| x == "--hosted")
        && matches!(
            command,
            "verify" | "run" | "check" | "build" | "emit-c" | "describe" | "asm" | "eval"
        );
    if hosted_only {
        args = &args[1..];
    }
    let opts = options(command, args, file)?;
    let Options {
        path,
        script_args,
        output,
        verified,
        jobs,
        no_interval,
        shared,
        ..
    } = opts;
    let source = if command == "eval" {
        path.to_owned()
    } else if path == "-" {
        let mut s = String::new();
        io::stdin().read_to_string(&mut s).map_err(io_error)?;
        s
    } else {
        std::fs::read_to_string(path).map_err(io_error)?
    };
    let forms = reader::read(&source)?;
    if hosted_only
        || shared
        || matches!(
            command,
            "verify" | "emit-metal" | "emit-metal-host" | "optimize" | "emit-kernel" | "emit-proof"
        )
        || no_interval
        || (matches!(command, "run" | "build" | "emit-c" | "asm") && hosted::possible_grid(&forms))
        || verified
        || jobs > 1
    {
        return hosted::run(command, &source, &opts, machine);
    }
    let program = match check::check(&forms) {
        Err(_) if hosted::needed(&forms) => return hosted::run(command, &source, &opts, machine),
        other => other?,
    };
    if !matches!(command, "describe" | "check") && !program.theorems.is_empty() {
        return hosted::run(command, &source, &opts, machine);
    }
    match command {
        "check" => summary(&program, None, machine),
        "describe" => describe(&program, machine),
        "run" | "eval" => eval::run(&program, script_args, command == "eval"),
        "emit-c" => io::stdout()
            .write_all(native::emit(&program).as_bytes())
            .map_err(io_error),
        "build" | "asm" => driver::clang(&program, path, output),
        _ => unreachable!(),
    }
}

fn main() -> ExitCode {
    let mut raw = std::env::args_os().skip(1).peekable();
    let machine = raw.next_if(|s| s == "--json").is_some();
    let args = raw
        .map(|s| {
            s.into_string()
                .map_err(|_| usage("arguments must be valid UTF-8"))
        })
        .collect::<Result<Vec<_>>>();
    let mut file = "lispect".to_owned();
    match args.and_then(|args| dispatch(&args, machine, &mut file)) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            report(&file, e, machine);
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(s: &str) -> Vec<String> {
        s.split_whitespace().map(str::to_owned).collect()
    }

    #[test]
    fn build_options_can_surround_the_input() {
        for line in [
            "--verified --jobs 64 - -o app",
            "--jobs 64 --verified - -o app",
            "- --verified -o app --jobs 64",
        ] {
            let tokens = args(line);
            let opts = options("build", &tokens, &mut String::new()).unwrap();
            assert_eq!(opts.path, "-");
            assert_eq!(opts.jobs, 64);
            assert!(opts.verified);
            assert_eq!(opts.output, Some(Path::new("app")));
        }
    }

    #[test]
    fn jobs_are_bounded_and_cannot_consume_script_arguments() {
        for line in [
            "- --jobs",
            "- --jobs 0",
            "--jobs 65 -",
            "--jobs 2 - --jobs 3",
        ] {
            assert!(options("asm", &args(line), &mut String::new()).is_err());
        }
        let tokens = args("- --jobs 2");
        assert!(options("check", &tokens, &mut String::new()).is_err());
        let opts = options("run", &tokens, &mut String::new()).unwrap();
        assert_eq!(opts.jobs, 1);
        assert_eq!(opts.script_args, &tokens[1..]);
    }
}
