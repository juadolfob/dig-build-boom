//! Browser-only pieces: bindings to `glue.js` and the entry points for the page and mesh workers.

use wasm_bindgen::prelude::*;

pub mod glue {
    use wasm_bindgen::prelude::*;

    #[wasm_bindgen(module = "/src/web/glue.js")]
    extern "C" {
        pub fn ws_attach(
            ws: &web_sys::WebSocket,
            on_message: &js_sys::Function,
            on_close: &js_sys::Function,
        );
        pub fn ws_queue(ws: &web_sys::WebSocket, bytes: &[u8]);

        pub type WtHandle;
        pub fn wt_connect(
            url: &str,
            cert_hash_hex: &str,
            on_message: &js_sys::Function,
            on_close: &js_sys::Function,
        ) -> WtHandle;
        #[wasm_bindgen(method)]
        pub fn send(this: &WtHandle, bytes: &[u8]);
        #[wasm_bindgen(method)]
        pub fn close(this: &WtHandle);

        pub fn enter_fullscreen_and_lock(canvas: &web_sys::HtmlCanvasElement) -> js_sys::Promise;
        pub fn keyboard_lock_supported() -> bool;
        pub fn is_fullscreen() -> bool;
        pub fn set_leave_guard(on: bool);

        pub fn storage_get(key: &str) -> Option<String>;
        pub fn storage_set(key: &str, value: &str) -> bool;

        pub fn reload_once_for(version: u16) -> bool;
        pub fn pointer_locked() -> bool;
        pub fn show_fatal(message: &str);

        pub fn cache_get(hash: &str) -> js_sys::Promise;
        pub fn cache_put(hash: &str, bytes: &[u8]) -> js_sys::Promise;

        pub type MeshPool;
        #[wasm_bindgen(constructor)]
        pub fn new(count: u32, on_result: &js_sys::Function) -> MeshPool;
        #[wasm_bindgen(method)]
        pub fn submit(this: &MeshPool, bytes: &[u8]);
    }
}

/// Entry point for mesh workers: neighbourhood bytes in, chunk position + mesh bytes out.
#[wasm_bindgen]
pub fn mesh_chunk_bytes(input: &[u8]) -> Vec<u8> {
    let Some(n) = crate::mesh::Neighbourhood::from_bytes(input) else {
        return Vec::new();
    };
    let mut out = input[..12].to_vec();
    out.extend(crate::mesh::mesh(&n).to_bytes());
    out
}

/// Entry point for the page: start the game on the canvas with id `webspades`.
#[wasm_bindgen]
pub fn run_web() {
    console_error_panic_hook::set_once();
    let _ = console_log::init_with_level(log::Level::Info);
    crate::app::run();
}
