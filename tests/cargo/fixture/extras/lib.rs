//! rust/glue's library as tests/cargo uses it with extras/build.rs: the
//! bonus comes from code the build script generates.

include!(concat!(env!("OUT_DIR"), "/gen.rs"));

/// How many bytes of `data[..len]` equal `needle`, plus `GENERATED`.
///
/// # Safety
/// `data` must point to `len` readable bytes.
#[no_mangle]
pub unsafe extern "C" fn glue_count(data: *const u8, len: usize, needle: u8) -> usize {
    let bytes = unsafe { std::slice::from_raw_parts(data, len) };
    memchr::memchr_iter(needle, bytes).count() + GENERATED
}
