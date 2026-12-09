use proc_macro::TokenStream;

#[proc_macro]
pub fn bonus(_: TokenStream) -> TokenStream {
    let text = std::fs::read_to_string("../bonus.txt").unwrap();
    let value: usize = text.trim().parse().unwrap();
    // Tell rustc about the external input so Cargo can detect later edits.
    format!(r#"{{ const _: &str = include_str!("../../bonus.txt"); {value}usize }}"#)
        .parse()
        .unwrap()
}
