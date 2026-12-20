use super::COMMANDS;
use crate::{check, hosted, ir::Error, reader, report};
use rustyline::completion::Completer;
use rustyline::error::ReadlineError;
use rustyline::highlight::Highlighter;
use rustyline::hint::Hinter;
use rustyline::history::DefaultHistory;
use rustyline::validate::{ValidationContext, ValidationResult, Validator};
use rustyline::{CompletionType, Config, Context, Editor, Helper, Result};
use std::path::PathBuf;

#[derive(Default)]
struct Symbols {
    names: Vec<String>,
}

impl Helper for Symbols {}
impl Highlighter for Symbols {}
impl Hinter for Symbols {
    type Hint = String;
}

impl Validator for Symbols {
    fn validate(&self, ctx: &mut ValidationContext) -> Result<ValidationResult> {
        // Leave syntax errors to the normal diagnostic path.
        Ok(
            if reader::read(ctx.input()).is_err_and(|e| e.code == "E_INCOMPLETE") {
                ValidationResult::Incomplete
            } else {
                ValidationResult::Valid(None)
            },
        )
    }
}

// Return a byte offset, even after non-ASCII strings or comments.
fn token_start(input: &str) -> Option<usize> {
    let mut chars = input.char_indices();
    let mut start = 0;
    while let Some((i, c)) = chars.next() {
        match c {
            ';' => start = chars.find(|&(_, c)| c == '\n')?.0 + 1,
            '"' => loop {
                match chars.next()? {
                    (_, '\\') => {
                        chars.next()?;
                    }
                    (end, '"') => {
                        start = end + 1;
                        break;
                    }
                    _ => {}
                }
            },
            _ if c.is_whitespace() || "()'`,".contains(c) => start = i + c.len_utf8(),
            _ => {}
        }
    }
    Some(start)
}

impl Completer for Symbols {
    type Candidate = String;

    fn complete(&self, line: &str, pos: usize, _: &Context<'_>) -> Result<(usize, Vec<String>)> {
        let Some(start) = token_start(&line[..pos]) else {
            return Ok((pos, vec![]));
        };
        let prefix = line[start..pos].to_ascii_lowercase();
        let mut matches: Vec<_> = if prefix.starts_with(':') && line[..start].trim().is_empty() {
            COMMANDS
                .split_whitespace()
                .filter(|s| s.starts_with(&prefix))
                .map(str::to_owned)
                .collect()
        } else {
            check::builtins()
                .chain(hosted::builtins())
                .chain([
                    "nil", "true", "false", "else", "result", "bool", "str", "unit", "i64",
                ])
                .filter(|s| s.starts_with(&prefix))
                .map(str::to_owned)
                .chain(
                    self.names
                        .iter()
                        .filter(|s| s.starts_with(&prefix))
                        .cloned(),
                )
                .collect()
        };
        matches.sort_unstable();
        matches.dedup();
        Ok((start, matches))
    }
}

pub struct Terminal {
    editor: Editor<Symbols, DefaultHistory>,
    history: Option<PathBuf>,
    machine: bool,
}

pub fn error(e: ReadlineError) -> Error {
    Error::new(Default::default(), "E_IO", e.to_string())
}

impl Terminal {
    pub fn new(machine: bool) -> Result<Self> {
        Self::with_history(
            machine,
            std::env::home_dir().map(|home| home.join(".lispect_history")),
        )
    }

    fn with_history(machine: bool, mut history: Option<PathBuf>) -> Result<Self> {
        let config = Config::builder()
            .completion_type(CompletionType::List)
            .max_history_size(1000)?
            .history_ignore_space(true)
            .build();
        let mut editor = Editor::with_config(config)?;
        editor.set_helper(Some(Symbols::default()));
        if let Some(path) = &history {
            match editor.load_history(path) {
                Ok(()) => {}
                Err(ReadlineError::Io(e)) if e.kind() == std::io::ErrorKind::NotFound => {}
                Err(e) => {
                    report(&path.to_string_lossy(), error(e), machine);
                    history = None;
                }
            }
        }
        Ok(Self {
            editor,
            history,
            machine,
        })
    }

    pub fn read(&mut self, definitions: &[reader::Form]) -> Result<Option<String>> {
        self.editor.helper_mut().unwrap().names = definitions
            .iter()
            .filter_map(|f| f.list().ok()?.get(1)?.atom().map(str::to_owned))
            .collect();
        loop {
            match self.editor.readline("lispect> ") {
                Ok(line) => {
                    if !matches!(line.trim(), "" | ":quit") {
                        self.editor.add_history_entry(line.as_str())?;
                    }
                    return Ok(Some(line));
                }
                Err(ReadlineError::Interrupted) => continue,
                Err(ReadlineError::Eof) => return Ok(None),
                Err(e) => return Err(e),
            }
        }
    }
}

impl Drop for Terminal {
    fn drop(&mut self) {
        if let Some(path) = &self.history {
            if let Err(e) = self.editor.append_history(path) {
                report(&path.to_string_lossy(), error(e), self.machine);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn history_preserves_multiline_entries_across_sessions() {
        let dir = crate::driver::Stage::new(&std::env::temp_dir()).unwrap();
        let path = dir.0.join(".lispect_history");
        let source = "(defun square (x)\n  (* x x))";
        {
            let mut term = Terminal::with_history(false, Some(path.clone())).unwrap();
            term.editor.add_history_entry(source).unwrap();
            term.editor.add_history_entry(" (print 123)").unwrap();
        }
        let term = Terminal::with_history(false, Some(path.clone())).unwrap();
        assert_eq!(term.editor.history().iter().collect::<Vec<_>>(), [source]);
        std::fs::remove_file(path).unwrap();
    }

    #[test]
    fn completes_only_the_current_symbol() {
        let history = DefaultHistory::new();
        let ctx = Context::new(&history);
        let symbols = Symbols {
            names: vec!["my-square".into()],
        };
        for (line, want) in [
            (":de", ":describe"),
            ("(PRI", "print"),
            ("(if true (my-sq", "my-square"),
            ("; comment\n(byte-a", "byte-at"),
            ("(print \"検証\") (arg-int-o", "arg-int-or"),
        ] {
            let (start, matches) = symbols.complete(line, line.len(), &ctx).unwrap();
            assert_eq!(matches, [want]);
            assert!(want.starts_with(&line[start..].to_ascii_lowercase()));
        }
        for line in ["; (pri", "(print \"a \\\" pri", "(:de", "(no-such-name"] {
            assert!(symbols
                .complete(line, line.len(), &ctx)
                .unwrap()
                .1
                .is_empty());
        }
        assert_eq!(
            symbols.complete("(def 1)", 4, &ctx).unwrap().1,
            ["defkernel", "defmacro", "defthm", "defun"]
        );
    }
}
