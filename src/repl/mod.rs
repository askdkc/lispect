//! Terminal editing and REPL-only syntax stop here. Both execution paths
//! receive ordinary Lispect forms with explicit signatures.
mod editor;
mod infer;

use crate::ir::Result;
use crate::reader::{self, Form};
use crate::{check, eval, hosted, io_error, report, Options};
use std::io::{self, BufRead, IsTerminal, Write};

const COMMANDS: &str = ":quit   :verify   :describe   :reset   :help";

pub fn run(machine: bool) -> Result<()> {
    let stdin = io::stdin();
    let mut session = Session {
        machine,
        definitions: Vec::new(),
    };
    if stdin.is_terminal() {
        let mut terminal = editor::Terminal::new(machine).map_err(editor::error)?;
        writeln!(io::stdout(), "Lispect 0.7.0   :help for commands").map_err(io_error)?;
        while let Some(line) = terminal.read(&session.definitions).map_err(editor::error)? {
            if !session.submit(&line, reader::read(&line)) {
                break;
            }
        }
    } else {
        let mut input = stdin.lock();
        let mut buffer = String::new();
        while input.read_line(&mut buffer).map_err(io_error)? != 0 {
            let forms = reader::read(&buffer);
            if matches!(&forms, Err(e) if e.code == "E_INCOMPLETE") {
                continue;
            }
            if !session.submit(&buffer, forms) {
                return Ok(());
            }
            buffer.clear();
        }
        reader::read(&buffer)?;
    }
    Ok(())
}

fn is_definition(f: &Form) -> bool {
    matches!(f.head(), Some("defun" | "defthm" | "defmacro"))
}

struct Session {
    machine: bool,
    definitions: Vec<Form>,
}

impl Session {
    fn submit(&mut self, line: &str, forms: Result<Vec<Form>>) -> bool {
        let result = match line.trim() {
            ":quit" => return false,
            ":help" => writeln!(
                io::stdout(),
                "{COMMANDS}\nUp/Down: history   Ctrl-R: search   Tab: complete   Ctrl-C: cancel\nTry (defun square (x) (* x x)), then (square 6) or :describe."
            )
            .map_err(io_error),
            ":reset" => {
                self.definitions.clear();
                Ok(())
            }
            ":describe" => self.describe(),
            ":verify" => infer::prepare(&self.definitions, true)
                .and_then(|forms| self.hosted("verify", &forms)),
            _ => forms.and_then(|forms| self.apply(forms)),
        };
        if let Err(e) = result {
            report("<repl>", e, self.machine);
        }
        true
    }

    fn hosted(&self, command: &str, forms: &[Form]) -> Result<()> {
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
        hosted::run(command, &hosted::render(forms), &opts, self.machine)
    }

    fn describe(&self) -> Result<()> {
        let mut out = io::stdout().lock();
        for form in infer::signatures(&self.definitions)? {
            let items = form.list()?;
            let signature = format!("({})", hosted::render(&items[..4]));
            let has = |name| items[4..].iter().any(|f| f.head() == Some(name));
            crate::write_signature(
                &mut out,
                self.machine,
                &signature,
                form.span,
                [has("requires"), has("ensures"), has("decreases")],
            )?;
        }
        Ok(())
    }

    fn apply(&mut self, forms: Vec<Form>) -> Result<()> {
        let mut next = self.definitions.clone();
        for form in forms.iter().filter(|f| is_definition(f)) {
            if let Some(name) = form.list()?.get(1).and_then(Form::atom) {
                next.retain(|f| f.list().unwrap()[1].atom() != Some(name));
            }
        }
        next.extend(forms);
        let typed = infer::prepare(&next, false)?;
        if typed.iter().any(|f| f.head() == Some("defthm")) {
            self.hosted("eval", &typed)?;
        } else {
            match check::check(&typed) {
                Ok(program) => eval::run(&program, &[], true)?,
                Err(_) if hosted::needed(&typed) => self.hosted("eval", &typed)?,
                Err(e) => return Err(e),
            }
        }
        // Keep the original definitions for fresh inference on every call.
        // Commit only after all dependents and expressions have succeeded.
        next.retain(is_definition);
        self.definitions = next;
        Ok(())
    }
}
