//! A stand-in for memchr that tests/cargo section 11k patches in. Its
//! answers differ from memchr's, so a program shows which one it linked.

/// Each position of `needle` in `haystack`, then 100 zeros.
pub fn memchr_iter(needle: u8, haystack: &[u8]) -> impl Iterator<Item = usize> + '_ {
    haystack
        .iter()
        .enumerate()
        .filter(move |(_, b)| **b == needle)
        .map(|(i, _)| i)
        .chain(std::iter::repeat(0).take(100))
}

/// The last position of `needle` in `haystack`, plus 1000.
pub fn memrchr(needle: u8, haystack: &[u8]) -> Option<usize> {
    haystack.iter().rposition(|b| *b == needle).map(|i| i + 1000)
}
