#[derive(serde::Deserialize)]
struct Data {
    n: usize,
}

#[derive(clap::Parser)]
struct Args {
    n: usize,
}

/// # Safety
/// The caller supplies a readable slice of len bytes.
#[no_mangle]
pub unsafe extern "C" fn glue_count(data: *const u8, len: usize, needle: u8) -> usize {
    let bytes = unsafe { std::slice::from_raw_parts(data, len) };
    let n = bytes.iter().filter(|&&x| x == needle).count();
    let _runtime = tokio::runtime::Builder::new_current_thread().build().unwrap();
    let args = <Args as clap::Parser>::parse_from(["app", &n.to_string()]);
    let json = format!(r#"{{"n":{}}}"#, args.n);
    serde_json::from_str::<Data>(&json).unwrap().n
}
