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
    assert!(Command::new(&seed)
        .args(["build", "compiler/lispect.lisp", "-o"])
        .arg(dir.join("lispectc"))
        .env("LISPECT_RUNTIME_DIR", "compiler")
        .status()
        .unwrap()
        .success());
    if env::var("TARGET").unwrap() == "aarch64-apple-darwin" {
        let image = dir.join("arm64-runtime");
        assert!(Command::new("clang")
            .args([
                "-std=c11",
                "-O3",
                "-mmacosx-version-min=13.0",
                "compiler/arm64-host.c",
                "-o"
            ])
            .arg(&image)
            .status()
            .unwrap()
            .success());
        assert!(Command::new(seed)
            .args(["build", "--arm64", "compiler/lispect.lisp", "-o"])
            .arg(dir.join("lispect-arm64"))
            .env("LISPECT_ARM64_RUNTIME", image)
            .status()
            .unwrap()
            .success());
    }
}
