//! Read data only. In particular there is no read-time evaluation.
use crate::ir::{Error, Result, Span};

#[derive(Debug, Clone)]
pub struct Form {
    pub data: Datum,
    pub span: Span,
}

#[derive(Debug, Clone)]
pub enum Datum {
    Atom(String),
    String(String),
    List(Vec<Form>),
}

impl Form {
    pub fn atom(&self) -> Option<&str> {
        match &self.data {
            Datum::Atom(text) => Some(text),
            _ => None,
        }
    }

    pub fn list(&self) -> Result<&[Form]> {
        match &self.data {
            Datum::List(items) => Ok(items),
            _ => Err(self.error("expected a list")),
        }
    }

    pub fn head(&self) -> Option<&str> {
        self.list().ok()?.first()?.atom()
    }

    pub fn error(&self, message: impl Into<String>) -> Error {
        Error::new(self.span, "E_SYNTAX", message)
    }
}

struct Reader<'a> {
    chars: std::iter::Peekable<std::str::Chars<'a>>,
    pos: Span,
}

pub fn read(source: &str) -> Result<Vec<Form>> {
    let mut reader = Reader {
        chars: source.chars().peekable(),
        pos: Span { line: 1, col: 1 },
    };
    if source.starts_with("#!") {
        reader.comment();
    }
    let mut forms = Vec::new();
    while reader.skip().is_some() {
        forms.push(reader.form(0)?);
    }
    Ok(forms)
}

impl Reader<'_> {
    fn next(&mut self) -> Option<char> {
        let c = self.chars.next()?;
        if c == '\n' {
            self.pos.line += 1;
            self.pos.col = 1;
        } else {
            self.pos.col += 1;
        }
        Some(c)
    }

    fn comment(&mut self) {
        while !matches!(self.next(), None | Some('\n')) {}
    }

    fn skip(&mut self) -> Option<char> {
        loop {
            match self.chars.peek().copied()? {
                ';' => self.comment(),
                c if c.is_whitespace() => {
                    self.next();
                }
                c => return Some(c),
            }
        }
    }

    fn form(&mut self, depth: usize) -> Result<Form> {
        let span = self.pos;
        if depth >= 128 {
            return Err(Error::new(span, "E_LIMIT", "reader nesting exceeds 128"));
        }
        let data = match self.next().expect("called after skip") {
            '(' => {
                let mut items = Vec::new();
                loop {
                    match self.skip() {
                        None => return Err(Error::new(span, "E_INCOMPLETE", "unclosed list")),
                        Some(')') => {
                            self.next();
                            break;
                        }
                        _ => items.push(self.form(depth + 1)?),
                    }
                }
                Datum::List(items)
            }
            ')' => return Err(Error::new(span, "E_SYNTAX", "unexpected ')'")),
            '"' => {
                let mut s = String::new();
                loop {
                    let c = match self.next() {
                        None => return Err(Error::new(span, "E_INCOMPLETE", "unclosed string")),
                        Some('"') => break,
                        Some('\\') => match self.next() {
                            Some('n') => '\n',
                            Some('t') => '\t',
                            Some('r') => '\r',
                            Some('"') => '"',
                            Some('\\') => '\\',
                            None => {
                                return Err(Error::new(span, "E_INCOMPLETE", "incomplete escape"))
                            }
                            _ => {
                                return Err(Error::new(
                                    self.pos,
                                    "E_SYNTAX",
                                    "invalid string escape",
                                ))
                            }
                        },
                        Some(c) => c,
                    };
                    if c == '\0' {
                        return Err(Error::new(
                            span,
                            "E_SYNTAX",
                            "NUL is not allowed in strings",
                        ));
                    }
                    s.push(c);
                }
                Datum::String(s)
            }
            c @ ('\'' | '`' | ',') => {
                let prefix = match c {
                    '\'' => "quote",
                    '`' => "quasiquote",
                    _ => "unquote",
                };
                if self.skip().is_none() {
                    return Err(Error::new(
                        span,
                        "E_INCOMPLETE",
                        "missing form after reader prefix",
                    ));
                }
                Datum::List(vec![
                    Form {
                        data: Datum::Atom(prefix.into()),
                        span,
                    },
                    self.form(depth + 1)?,
                ])
            }
            c => {
                let mut word = String::from(c);
                while let Some(&c) = self.chars.peek() {
                    if c.is_whitespace() || "();\"'`,".contains(c) {
                        break;
                    }
                    self.next();
                    word.push(c);
                }
                if word.contains('@') {
                    return Err(Error::new(
                        span,
                        "E_SYNTAX",
                        "@ is reserved for generated names",
                    ));
                }
                Datum::Atom(word.to_ascii_lowercase())
            }
        };
        Ok(Form { data, span })
    }
}
