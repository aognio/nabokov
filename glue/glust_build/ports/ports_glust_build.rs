//! Rust port for `glust_build`: Glust writes `GLUST_VERSION` into the root
//! of every crate it generates (Glust patch 0125).

pub fn glust_version() -> String {
    crate::GLUST_VERSION.to_string()
}
