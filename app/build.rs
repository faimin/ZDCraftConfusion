//! Build the native Swift application and stage it atomically for the checker.
use std::path::{Path, PathBuf};
use std::process::Command;

fn find_swift() -> PathBuf {
    let candidates = [
        "/usr/bin/swift",
        "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift",
    ];
    for candidate in candidates {
        if Path::new(candidate).exists() {
            return PathBuf::from(candidate);
        }
    }
    if let Some(path) = std::env::var_os("PATH") {
        for dir in std::env::split_paths(&path) {
            let candidate = dir.join("swift");
            if candidate.exists() {
                return candidate;
            }
        }
    }
    PathBuf::from("swift")
}

fn main() {
    let manifest_dir = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap());
    let profile = std::env::var("PROFILE").unwrap_or_else(|_| "debug".to_string());
    let swift_profile = if profile == "release" { "release" } else { "debug" };

    println!("cargo:rerun-if-changed=Package.swift");
    println!("cargo:rerun-if-changed=Sources");
    println!("cargo:rerun-if-changed=Tests");

    let swift = find_swift();
    let mut cmd = Command::new(&swift);
    cmd.arg("build").arg("--package-path").arg(&manifest_dir)
        .arg("--cache-path").arg(manifest_dir.join(".build/swift-cache"))
        .arg("--disable-sandbox");
    cmd.env("CLANG_MODULE_CACHE_PATH", manifest_dir.join(".build/ModuleCache"));
    cmd.env("SWIFTPM_MODULECACHE_OVERRIDE", manifest_dir.join(".build/ModuleCache"));
    if swift_profile == "release" {
        cmd.arg("-c").arg("release");
    }
    let output = cmd.output().expect("failed to run swift build");
    if !output.status.success() {
        eprint!("{}", String::from_utf8_lossy(&output.stdout));
        eprint!("{}", String::from_utf8_lossy(&output.stderr));
        panic!("swift build failed with status {:?}", output.status);
    }

    let built = manifest_dir
        .join(".build")
        .join(swift_profile)
        .join("ConfutionApp");
    let target_dir = manifest_dir.join("target").join(&profile);
    std::fs::create_dir_all(&target_dir).expect("create target dir");
    let resource_name = "Confution_ConfutionApp.bundle";
    let source_resources = manifest_dir.join(".build").join(swift_profile).join(resource_name);
    let target_resources = target_dir.join(resource_name);
    let resource_status = Command::new("/usr/bin/ditto")
        .arg(&source_resources).arg(&target_resources)
        .status().expect("stage tokenizer resource bundle");
    assert!(resource_status.success(), "Tokenizer resource bundle copy failed");
    // Replacing an existing signed inode in place leaves stale executable-page
    // validation in macOS. Stage a new inode, sign it, then rename atomically.
    let dest = target_dir.join("ConfutionAppReal");
    let staged = target_dir.join(format!(".ConfutionAppReal-{}", std::process::id()));
    std::fs::copy(&built, &staged).expect("stage Swift executable");
    let status = Command::new("/usr/bin/codesign")
        .args(["--force", "--sign", "-", "--identifier", "com.zdcraft.workbench"])
        .arg(&staged).status().expect("sign Swift executable");
    assert!(status.success(), "Swift executable signing failed");
    std::fs::rename(&staged, &dest).expect("replace Swift executable atomically");
    println!("cargo:warning=Swift app built and copied to {}", dest.display());
}
