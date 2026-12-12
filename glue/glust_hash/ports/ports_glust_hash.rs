//! Rust port for `glust_hash`, over the sha2 crate.

use sha2::{Digest, Sha256};

fn hex(bytes: &[u8]) -> String {
    Sha256::digest(bytes).iter().map(|b| format!("{b:02x}")).collect()
}

pub fn sha256_text(text: String) -> String {
    hex(text.as_bytes())
}

pub fn sha256_bytes(bytes: Vec<u8>) -> String {
    hex(&bytes)
}

/// `count` bytes from the operating system's random source, as hex.
/// Rust std has no stable random API, so this reads `/dev/urandom`
/// (Linux, macOS, the BSDs). Elsewhere it returns an error.
pub fn random_hex(count: i64) -> Result<String, String> {
    use std::io::Read;
    if !(1..=1024).contains(&count) {
        return Err(format!("random_hex: count must be 1..1024, got {count}"));
    }
    let mut bytes = vec![0u8; count as usize];
    std::fs::File::open("/dev/urandom")
        .and_then(|mut f| f.read_exact(&mut bytes))
        .map_err(|e| format!("random_hex: {e}"))?;
    Ok(bytes.iter().map(|b| format!("{b:02x}")).collect())
}
