//! The optional combined CLI delegates native builds to the same self-contained
//! Lispect image. The image never needs a Rust launcher for its own children.
use crate::ir::Result;

pub fn requested(command: &str, args: &[String]) -> bool {
    let mut iter = args.iter();
    while let Some(arg) = iter.next() {
        match arg.as_str() {
            "--arm64" | "--arm64-reference" => return true,
            "-o" | "--jobs" | "--batch" => {
                iter.next();
            }
            "--verified" | "--no-interval" | "--shared" => {}
            _ if command == "run" => break, // The program owns all following flags.
            _ => {}
        }
    }
    false
}

#[cfg(all(target_os = "macos", target_arch = "aarch64"))]
pub fn run(command: &str, args: &[String]) -> Result<()> {
    use crate::{driver::Stage, io_error};
    use std::{fs, os::unix::fs::PermissionsExt, process::Command};
    let stage = Stage::new(&std::env::temp_dir())?;
    let exe = stage.0.join("lispectc");
    fs::write(
        &exe,
        include_bytes!(concat!(env!("OUT_DIR"), "/lispect-arm64")),
    )
    .map_err(io_error)?;
    fs::set_permissions(&exe, fs::Permissions::from_mode(0o700)).map_err(io_error)?;
    let status = Command::new(exe)
        .arg(command)
        .args(args)
        .status()
        .map_err(io_error)?;
    if !status.success() {
        drop(stage);
        std::process::exit(status.code().unwrap_or(1));
    }
    Ok(())
}

#[cfg(not(all(target_os = "macos", target_arch = "aarch64")))]
pub fn run(_: &str, _: &[String]) -> Result<()> {
    Err(crate::usage("--arm64 needs an Apple silicon host"))
}
