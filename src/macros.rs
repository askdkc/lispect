//! Closed template macros. No host code runs during expansion.
use crate::ir::{Error, Result, Span};
use crate::reader::{Datum, Form};
use std::collections::HashMap;

pub struct Template<'a> {
    params: Vec<&'a str>,
    body: &'a Form,
}

impl<'a> Template<'a> {
    pub fn parse(form: &'a Form) -> Result<Self> {
        let [_, _, names, template] = form.list()? else {
            return Err(form.error("expected (defmacro name (params...) `template)"));
        };
        let mut params = Vec::new();
        for p in names.list()? {
            let name = crate::check::identifier(p)?;
            if params.contains(&name) {
                return Err(p.error("duplicate macro parameter"));
            }
            params.push(name);
        }
        let [q, body] = template.list()? else {
            return Err(template.error("expected one backquoted template"));
        };
        if q.atom() != Some("quasiquote") {
            return Err(template.error("expected a backquoted template"));
        }
        validate(body, &params)?;
        Ok(Self { params, body })
    }

    pub fn apply(&self, args: &[Form], span: Span, id: usize, budget: &mut usize) -> Result<Form> {
        if self.params.len() != args.len() {
            return Err(Error::new(
                span,
                "E_ARITY",
                format!(
                    "macro expects {} arguments, got {}",
                    self.params.len(),
                    args.len()
                ),
            ));
        }
        let bindings: HashMap<_, _> = self.params.iter().copied().zip(args).collect();
        substitute(self.body, Some(&bindings), span, id, budget, 0)
    }
}

fn validate(form: &Form, params: &[&str]) -> Result<()> {
    if form.head() == Some("unquote") {
        if let [_, p] = form.list()? {
            if p.atom().is_some_and(|name| params.contains(&name)) {
                return Ok(());
            }
        }
        return Err(form.error("unquote expects a macro parameter"));
    }
    if form.head() == Some("quasiquote") {
        return Err(form.error("nested backquote is unsupported"));
    }
    if let Datum::List(items) = &form.data {
        for item in items {
            validate(item, params)?;
        }
    }
    Ok(())
}

fn substitute(
    form: &Form,
    bindings: Option<&HashMap<&str, &Form>>,
    site: Span,
    id: usize,
    budget: &mut usize,
    depth: usize,
) -> Result<Form> {
    if depth > 128 || *budget == 0 {
        return Err(Error::new(
            site,
            "E_LIMIT",
            "macro expansion limit exceeded",
        ));
    }
    *budget -= 1;
    if let Some(args) = bindings {
        if form.head() == Some("unquote") {
            let name = form.list()?[1].atom().expect("validated parameter");
            // Copy each operand literally. Commas inside it belong to the caller.
            return substitute(args[name], None, site, id, budget, depth);
        }
        if let Some(name) = form.atom().and_then(|a| a.strip_prefix("#:")) {
            return Ok(Form {
                data: Datum::Atom(format!("@{id}-{name}")),
                span: site,
            });
        }
    }
    let data = match &form.data {
        Datum::List(items) => Datum::List(
            items
                .iter()
                .map(|f| substitute(f, bindings, site, id, budget, depth + 1))
                .collect::<Result<_>>()?,
        ),
        other => other.clone(),
    };
    Ok(Form {
        data,
        span: if bindings.is_some() { site } else { form.span },
    })
}
