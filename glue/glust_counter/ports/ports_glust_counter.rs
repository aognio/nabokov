//! Rust port for `glust_counter`, over the standard library.

use std::cell::RefCell;
use std::collections::HashMap;

thread_local! {
    static COUNTERS: RefCell<HashMap<String, i64>> = RefCell::new(HashMap::new());
}

pub fn next(name: String) -> i64 {
    COUNTERS.with(|c| {
        let mut c = c.borrow_mut();
        let n = c.entry(name).or_insert(0);
        *n += 1;
        *n
    })
}

pub fn current(name: String) -> i64 {
    COUNTERS.with(|c| *c.borrow().get(&name).unwrap_or(&0))
}
