//! A second Rust package for tests/cargo: built together with rust/glue
//! when a program depends on both. It uses memchr too, so the two share
//! one compiled copy of it.

/// A private value: changing it changes no signature.
const OFFSET: usize = 0;

/// One past the position of the last `needle` in `data[..len]`, or 0.
///
/// # Safety
/// `data` must point to `len` readable bytes.
#[no_mangle]
pub unsafe extern "C" fn extra_last(data: *const u8, len: usize, needle: u8) -> usize {
    let bytes = unsafe { std::slice::from_raw_parts(data, len) };
    memchr::memrchr(needle, bytes).map(|i| i + 1 + OFFSET).unwrap_or(0)
}
