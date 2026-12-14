// From acoliver/andlang tools/one_crate/sys.rs, unchanged.
//! The provider's C ABI, and safe wrappers over it. The provider is
//! `policy.and` built with `andlang build --lib`, or `provider.rs` (the
//! Rust control behind the same ABI).

// Linked statically, the crate changes whenever the library does (see
// `build_static.rs`).
#[cfg(policy_static)]
include!(concat!(env!("OUT_DIR"), "/revision.rs"));

unsafe extern "C" {
    fn av_valid(a: u16, b: u16, c: u16, d: u16, e: u16, f: u16, g: u16, h: u16, m: u8, l: f32) -> u8;
    fn av_reason(
        capture: u8,
        invalid: u8,
        ready: u8,
        generation: u8,
        resolution: u8,
        light: u8,
        dot: f32,
        threshold: f32,
        depth: u8,
        frame: u64,
        interval: u16,
        phase: u16,
    ) -> u8;
}

#[allow(clippy::too_many_arguments)]
pub fn valid(a: u16, b: u16, c: u16, d: u16, e: u16, f: u16, g: u16, h: u16, m: u8, l: f32) -> bool {
    // SAFETY: the function takes scalars by value and keeps nothing.
    unsafe { av_valid(a, b, c, d, e, f, g, h, m, l) != 0 }
}

#[allow(clippy::too_many_arguments)]
pub fn reason(
    capture: bool,
    invalid: bool,
    ready: bool,
    generation: bool,
    resolution: bool,
    light: bool,
    dot: f32,
    threshold: f32,
    depth: bool,
    frame: u64,
    interval: u16,
    phase: u16,
) -> u8 {
    // SAFETY: as above.
    unsafe {
        av_reason(
            capture as u8,
            invalid as u8,
            ready as u8,
            generation as u8,
            resolution as u8,
            light as u8,
            dot,
            threshold,
            depth as u8,
            frame,
            interval,
            phase,
        )
    }
}
