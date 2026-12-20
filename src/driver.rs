//! Native output is staged next to its destination. A failed proof or compiler
//! invocation cannot replace a previous build.
use crate::ir::{Error, Program, Result, Span};
use crate::native;
use std::fs;
use std::io::{self, Write};
use std::os::unix::fs::DirBuilderExt;
use std::path::{Path, PathBuf};
use std::process::Command;

fn failure(e: impl ToString) -> Error {
    Error::new(Span::default(), "E_BUILD", e.to_string())
}

pub(crate) struct Stage(pub PathBuf);

impl Stage {
    pub fn new(dir: &Path) -> Result<Self> {
        for n in 0..100 {
            let path = dir.join(format!(".lispect-{}-{n}", std::process::id()));
            match fs::DirBuilder::new().mode(0o700).create(&path) {
                Ok(()) => return Ok(Self(path)),
                Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
                Err(e) => return Err(failure(format!("{}: {e}", dir.display()))),
            }
        }
        Err(failure("could not reserve a build directory"))
    }
}

impl Drop for Stage {
    fn drop(&mut self) {
        for file in ["program.c", "binary", "lispectc", "source.lisp", "program"] {
            let _ = fs::remove_file(self.0.join(file));
        }
        let _ = fs::remove_dir(&self.0);
    }
}

pub fn clang(program: &Program, input: &str, output: Option<&Path>) -> Result<()> {
    clang_source(&native::emit(program), input, output, 1)
}

pub fn clang_source(code: &str, input: &str, output: Option<&Path>, jobs: usize) -> Result<()> {
    let destination = match output {
        Some(path) => {
            if input != "-"
                && path.exists()
                && fs::canonicalize(input).map_err(failure)?
                    == fs::canonicalize(path).map_err(failure)?
            {
                return Err(failure("output would overwrite source"));
            }
            let absolute = std::env::current_dir().map_err(failure)?.join(path);
            absolute
                .parent()
                .ok_or_else(|| failure("invalid destination"))?
                .to_owned()
        }
        None => std::env::temp_dir(),
    };
    let stage = Stage::new(&destination)?;
    let c = stage.0.join("program.c");
    let binary = stage.0.join("binary");
    fs::write(&c, code).map_err(failure)?;
    let metal = code.starts_with("// lispect-metal\n");
    let mut command = Command::new(if metal { "clang++" } else { "clang" });
    if metal {
        command.args(["-x", "objective-c++", "-std=c++17", "-fobjc-arc"]);
        if output.is_some() {
            command.args(["-framework", "Foundation", "-framework", "Metal"]);
        }
    } else {
        command.arg("-std=c11");
    }
    if code.starts_with("#define LISPECT_SHARED\n") {
        command.args(["-shared", "-fPIC"]);
    }
    if jobs > 1 {
        command.arg("-pthread");
    }
    command.args(["-O3", "-march=native"]).arg(c);
    if output.is_some() {
        command.arg("-o").arg(&binary);
    } else {
        command.args(["-S", "-o", "-"]);
    }
    let status = command
        .output()
        .map_err(|e| failure(format!("cannot start clang: {e}")))?;
    if !status.status.success() {
        return Err(failure(format!(
            "clang {}\n{}",
            status.status,
            String::from_utf8_lossy(&status.stderr)
        )));
    }
    if let Some(path) = output {
        fs::rename(binary, path).map_err(failure)?;
    } else {
        io::stdout().write_all(&status.stdout).map_err(failure)?;
    }
    Ok(())
}
