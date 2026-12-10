//! Rust port for `glust_uuid`, over the uuid crate.

use std::cell::RefCell;
use uuid::{ContextV7, Timestamp, Uuid};

thread_local! {
    // A context keeps v7 ids strictly increasing within one millisecond.
    static CONTEXT: RefCell<ContextV7> = RefCell::new(ContextV7::new());
}

pub fn v7() -> String {
    CONTEXT.with(|ctx| Uuid::new_v7(Timestamp::now(&*ctx.borrow())).to_string())
}

pub fn parse(text: String) -> Result<String, ()> {
    Uuid::parse_str(text.trim()).map(|u| u.to_string()).map_err(|_| ())
}

pub fn version(text: String) -> Result<i64, ()> {
    Uuid::parse_str(text.trim())
        .map(|u| u.get_version_num() as i64)
        .map_err(|_| ())
}
