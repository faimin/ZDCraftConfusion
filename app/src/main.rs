//! Packaging shim: the real application is the Swift 6 / SwiftUI program
//! built by build.rs (see ../Package.swift and ../Sources/ConfutionApp).
//! This binary only replaces itself with the sibling `ConfutionApp`
//! executable (same arguments) so Craft Anything's Cargo-based build
//! check can build and run the Swift app. Using `exec` (not spawn+wait)
//! means timeouts/signals from the checker reach the Swift app directly
//! and no orphaned window process is left behind.
use std::os::unix::process::CommandExt;

fn main() {
    let exe = std::env::current_exe().unwrap_or_else(|_| "confution".into());
    let dir = exe.parent().unwrap_or(std::path::Path::new("."));
    // build.rs stages and ad-hoc signs this native Swift executable on a
    // fresh inode before atomically replacing the previous build.
    let sibling = dir.join("ConfutionAppReal");
    if !sibling.exists() {
        eprintln!(
            "ConfutionApp not found next to this binary ({}); run `cargo build` first",
            sibling.display()
        );
        std::process::exit(127);
    }
    let err = std::process::Command::new(&sibling)
        .args(std::env::args().skip(1))
        .exec();
    eprintln!("failed to launch Swift app: {err}");
    std::process::exit(127);
}
