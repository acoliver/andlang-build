//! Errors, panics and ownership across the C boundary, for tests/cargo
//! section 11j. It replaces the fixture's rust/glue/src/lib.rs.

use std::sync::atomic::{AtomicUsize, Ordering};

/// Buffers from `glue_upper` not yet given back with `glue_free`.
static LIVE: AtomicUsize = AtomicUsize::new(0);

/// Parses `data[..len]` as a decimal `i64` into `*out`. Returns 0 when it
/// parsed, 1 for text that is not a number, 2 for a number out of range,
/// and 3 when the parser panicked: a panic must not unwind into the caller.
///
/// # Safety
/// `data` must point to `len` readable bytes and `out` to a writable `i64`.
#[no_mangle]
pub unsafe extern "C" fn glue_parse(data: *const u8, len: usize, out: *mut i64) -> i32 {
    let bytes = unsafe { std::slice::from_raw_parts(data, len) };
    match std::panic::catch_unwind(|| parse(bytes)) {
        Ok(Ok(n)) => {
            unsafe { *out = n };
            0
        }
        Ok(Err(code)) => code,
        Err(_) => 3,
    }
}

fn parse(bytes: &[u8]) -> Result<i64, i32> {
    if bytes == b"panic" {
        panic!("glue_parse was asked to panic");
    }
    let text = std::str::from_utf8(bytes).map_err(|_| 1)?;
    text.parse::<i64>().map_err(|e| match e.kind() {
        std::num::IntErrorKind::PosOverflow | std::num::IntErrorKind::NegOverflow => 2,
        _ => 1,
    })
}

/// An upper-case copy of `data[..len]`, allocated by Rust. The caller owns
/// it until it gives it back with `glue_free(p, len)`.
///
/// # Safety
/// `data` must point to `len` readable bytes.
#[no_mangle]
pub unsafe extern "C" fn glue_upper(data: *const u8, len: usize) -> *mut u8 {
    let bytes = unsafe { std::slice::from_raw_parts(data, len) };
    let copy: Box<[u8]> = bytes.to_ascii_uppercase().into_boxed_slice();
    LIVE.fetch_add(1, Ordering::SeqCst);
    Box::into_raw(copy) as *mut u8
}

/// Frees a buffer `glue_upper` returned for `len` bytes.
///
/// # Safety
/// `p` must come from `glue_upper` with the same `len`, and not be freed
/// twice.
#[no_mangle]
pub unsafe extern "C" fn glue_free(p: *mut u8, len: usize) {
    drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(p, len)) });
    LIVE.fetch_sub(1, Ordering::SeqCst);
}

/// How many buffers the caller still holds.
#[no_mangle]
pub extern "C" fn glue_live() -> usize {
    LIVE.load(Ordering::SeqCst)
}
