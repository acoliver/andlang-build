// From acoliver/andlang tools/one_crate/adapter.rs: the methods of
// CascadeRefreshPolicy over the provider, unchanged. They call the
// exported crate under the name policy_sys.
impl CascadeRefreshPolicy {
    pub fn validate(self) -> Result<(), InvalidFit> {
        let [a, b, c, d] = self.intervals;
        let [e, f, g, h] = self.phases;
        if policy_sys::valid(a, b, c, d, e, f, g, h, self.max_non_near, self.light_delta_radians) {
            Ok(())
        } else {
            Err(InvalidFit)
        }
    }

    /// Returns a refresh reason without mutating the retained map evidence.
    /// The vector and matrix comparisons stay here; the decision is the
    /// provider's.
    pub fn reason(
        self,
        index: usize,
        state: &CascadeRefreshState,
        input: CascadeRefreshInput,
    ) -> Option<RefreshReason> {
        use RefreshReason as R;
        let old = state.rendered.unwrap_or(input);
        let changed = input.toward_light != old.toward_light;
        let dot = if changed {
            input.toward_light.normalize().dot(old.toward_light.normalize()).clamp(-1.0, 1.0)
        } else {
            1.0
        };
        let depth = input.matrix.transpose().z_axis != old.matrix.transpose().z_axis;
        match policy_sys::reason(
            input.capture,
            state.invalidated,
            state.rendered.is_some(),
            input.generation != old.generation,
            input.resolution != old.resolution,
            changed,
            dot,
            self.light_delta_radians,
            depth,
            input.frame,
            self.intervals[index],
            self.phases[index],
        ) {
            0 => None,
            1 => Some(R::Capture),
            2 => Some(R::Invalidated),
            3 => Some(R::Uninitialized),
            4 => Some(R::Generation),
            5 => Some(R::Resolution),
            6 => Some(R::Light),
            7 => Some(R::DepthRange),
            8 => Some(R::Interval),
            tag => panic!("the provider returned the unknown reason {tag}"),
        }
    }
}
