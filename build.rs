// Cargo is an optional host for the legacy REPL and interpreter. Bootstrap
// exactly the same standalone Lispect compiler as the Rust-free Makefile.
use std::{env, path::PathBuf, process::Command};
fn main() {
    for path in ["compiler", "bootstrap/seed.c", "Makefile"] {
        println!("cargo:rerun-if-changed={path}");
    }
    let dir = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let seed = dir.join("seed");
    assert!(Command::new("clang")
        .args(["-Icompiler", "-std=c11", "-O1", "bootstrap/seed.c", "-o"])
        .arg(&seed)
        .status()
        .unwrap()
        .success());
    assert!(Command::new(seed)
        .args(["build", "compiler/lispect.lisp", "-o"])
        .arg(dir.join("lispectc"))
        .env("LISPECT_RUNTIME_DIR", "compiler")
        .status()
        .unwrap()
        .success());
}
