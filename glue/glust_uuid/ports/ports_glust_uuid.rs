//! Rust port for `glust_uuid`, over the uuid crate.

use std::cell::RefCell;
use uuid::{Builder, ContextV7, Timestamp, Uuid};

thread_local! {
    // A context keeps v7 ids strictly increasing within one millisecond.
    static CONTEXT: RefCell<ContextV7> = RefCell::new(ContextV7::new());
}

pub fn v7() -> String {
    CONTEXT.with(|ctx| Uuid::new_v7(Timestamp::now(&*ctx.borrow())).to_string())
}

pub fn v7_from(millis: i64, sequence: i64) -> String {
    // The 74 bits after the time hold the sequence, high bits first; the
    // builder keeps the version and variant bits.
    let mut bytes = [0u8; 10];
    bytes[2..].copy_from_slice(&(sequence as u64).to_be_bytes());
    let millis = (millis as u64) & 0xFFFF_FFFF_FFFF;
    Builder::from_unix_timestamp_millis(millis, &bytes).into_uuid().to_string()
}

pub fn parse(text: String) -> Result<String, ()> {
    Uuid::parse_str(text.trim()).map(|u| u.to_string()).map_err(|_| ())
}

pub fn version(text: String) -> Result<i64, ()> {
    Uuid::parse_str(text.trim())
        .map(|u| u.get_version_num() as i64)
        .map_err(|_| ())
}
