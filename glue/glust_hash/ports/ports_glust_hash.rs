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
