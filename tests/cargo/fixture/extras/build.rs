// A build script for tests/cargo: generates a constant from a file outside
// the package. andlang-build cannot see what a build script reads, so it
// must let Cargo decide, on every build, whether to run this again.
fn main() {
    let value = std::fs::read_to_string("../value.txt").unwrap();
    let out = std::env::var("OUT_DIR").unwrap();
    let code = format!("pub const GENERATED: usize = {};\n", value.trim());
    std::fs::write(format!("{out}/gen.rs"), code).unwrap();
    println!("cargo:rerun-if-changed=../value.txt");
}
