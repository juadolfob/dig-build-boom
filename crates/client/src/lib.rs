//! The WebSpades client: browser (WASM) and native builds from the same code.

pub mod app;
pub mod mesh;
pub mod mesher;
pub mod net;
pub mod platform;
pub mod render;
pub mod session;
pub mod settings;
#[cfg(target_arch = "wasm32")]
pub mod web;
