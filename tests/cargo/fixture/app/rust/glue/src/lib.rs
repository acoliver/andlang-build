//! A C interface over the memchr crate, for tests/cargo.

/// A private value: changing it changes no signature.
const BONUS: usize = 0;

/// How many bytes of `data[..len]` equal `needle`, plus `BONUS`.
///
/// # Safety
/// `data` must point to `len` readable bytes.
#[no_mangle]
pub unsafe extern "C" fn glue_count(data: *const u8, len: usize, needle: u8) -> usize {
    let bytes = unsafe { std::slice::from_raw_parts(data, len) };
    memchr::memchr_iter(needle, bytes).count() + BONUS
}
