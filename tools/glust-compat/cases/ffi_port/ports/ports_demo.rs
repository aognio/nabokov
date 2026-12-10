pub fn split_words(s: String) -> Vec<String> {
    s.split_whitespace().map(|w| w.to_string()).collect()
}
pub fn lookup(key: String) -> Result<(String, i64), String> {
    if key == "pi" { Ok(("pi".to_string(), 314)) } else { Err(format!("no {key}")) }
}
