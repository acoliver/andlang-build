#[derive(serde::Deserialize)]
struct Data {
    n: usize,
}

/// # Safety
/// The caller supplies a readable slice of len bytes.
#[no_mangle]
pub unsafe extern "C" fn glue_count(data: *const u8, len: usize, needle: u8) -> usize {
    let bytes = unsafe { std::slice::from_raw_parts(data, len) };
    let n = bytes.iter().filter(|&&x| x == needle).count();
    Data { n }.n
}
