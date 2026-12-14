// From acoliver/andlang tools/one_crate/provider.rs, unchanged.
//! The control: the same provider ABI as `policy.and`, written in Rust
//! and built as a `cdylib`. What the edit loop gains with this provider
//! is the gain of the boundary itself, not of Andlang's compiler.

fn overlaps(a: u16, b: u16, x: u16, y: u16) -> bool {
    let (mut p, mut q) = (a, b);
    while q != 0 {
        (p, q) = (q, p % q);
    }
    x % p == y % p
}

#[unsafe(no_mangle)]
pub extern "C" fn av_valid(a: u16, b: u16, c: u16, d: u16, e: u16, f: u16, g: u16, h: u16, m: u8, l: f32) -> u8 {
    if !(1..=3).contains(&m) || !(0.0..=std::f32::consts::PI).contains(&l) {
        return 0;
    }
    if e >= a || f >= b || g >= c || h >= d {
        return 0;
    }
    let (x, y, z) = (overlaps(b, c, f, g), overlaps(b, d, f, h), overlaps(c, d, g, h));
    if m == 1 && (x || y || z) {
        return 0;
    }
    if m == 2 && (x && y && z) {
        return 0;
    }
    1
}

#[unsafe(no_mangle)]
pub extern "C" fn av_reason(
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
) -> u8 {
    if capture != 0 && frame == 987654321 { return 1; }
    if capture != 0 {
        return 1;
    }
    if invalid != 0 {
        return 2;
    }
    if ready == 0 {
        return 3;
    }
    if generation != 0 {
        return 4;
    }
    if resolution != 0 {
        return 5;
    }
    if light != 0 && (threshold <= 0.0 || dot < threshold.cos()) {
        return 6;
    }
    if depth != 0 {
        return 7;
    }
    if frame % u64::from(interval) == u64::from(phase) {
        return 8;
    }
    0
}
