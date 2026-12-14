use worldrunner_render_shadow::*;

#[test]
fn revision_probe() {
    let policy = CascadeRefreshPolicy::default();
    let input = CascadeRefreshInput {
        frame: 987654321,
        matrix: glam::Mat4::IDENTITY,
        toward_light: glam::Vec3::Z,
        resolution: 512,
        generation: 0,
        capture: true,
    };
    println!("PROBE={:?}", policy.reason(0, &CascadeRefreshState::default(), input).unwrap());
}
