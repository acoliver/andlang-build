// From acoliver/andlang tools/one_crate/build_shared.rs, unchanged.
//! Mode B: the provider is a shared library that the Andlang driver (or
//! `cargo build` of the Rust control) replaces in `native/`. Cargo is told
//! only where it is, so replacing it reruns nothing here.
fn main() {
    let native = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../native");
    println!("cargo::rerun-if-changed=build.rs");
    println!("cargo::rustc-check-cfg=cfg(policy_static)");
    println!("cargo::rustc-link-search=native={}", native.canonicalize().unwrap().display());
    println!("cargo::rustc-link-lib=dylib=policy");
}
