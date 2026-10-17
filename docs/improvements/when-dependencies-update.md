# When dependencies, browsers or web APIs update

| Item | Today | Trigger | What to do |
|---|---|---|---|
| **zstd compression level** | `ruzstd` only has its "fastest" level (≈ zstd level 1). Hallway C.3 is 13.8 MB as `.wsmap`, versus 2.8 MB as `.vxl` | `ruzstd` implements its `Default`/`Better`/`Best` levels | Switch the map writers to a higher level. Same format and same content hash, so no migration. Until then, native tools could use the C `zstd` crate for writing (`crates/sim/src/map.rs`) |
| **winit 0.31** | Pinned to 0.30.13, because egui 0.37 uses it. 0.31 is in beta | egui and egui-winit release on winit 0.31 | Upgrade them together. 0.31 reworks the application and window API |
| **wgpu** | 30.x, tied to egui-wgpu 0.37 | Each egui release | Upgrade wgpu and egui together, and check that the WebGL2 fallback still works |
| **WebTransport and Keyboard Lock in `web-sys`** | Called through `crates/client/src/web/glue.js`, because the `web-sys` bindings are unstable (they need `--cfg web_sys_unstable_apis`) or missing (`navigator.keyboard`) | The bindings become stable | Move the JS glue into Rust and delete the matching JS functions |
| **WebTransport in Safari** | Safari's support is recent and partial, so WebSocket is the main transport | Safari ships full WebTransport, including `serverCertificateHashes` | Make WebTransport the default when available. Self-hosted servers without a domain then work in every browser |
| **WebTransport datagrams** | Everything goes over one reliable stream | Available now | Send inputs and player snapshots as datagrams, so a lost packet doesn't delay everything behind it (see [netcode.md](netcode.md)) |
| **WebGPU everywhere** | WebGPU, with WebGL2 as the fallback | Firefox and Safari ship WebGPU on every platform | Consider dropping the WebGL2-only workarounds (no base instance, no storage buffers in vertex shaders) and use storage buffers for chunk positions |
| **Wasm threads** | In the browser, meshing uses separate Web Workers, and each one loads its own copy of the wasm module | Wasm threads with `SharedArrayBuffer` become practical. They need cross-origin isolation headers on the host | Use one shared-memory thread pool (for example `wasm-bindgen-rayon`). That removes the duplicated module memory and the copying of chunk data |
| **Pure-Rust Opus decoder** | Ogg Vorbis is planned (`add-asset-pipeline`), because Opus has no pure-Rust decoder | A mature pure-Rust Opus decoder exists | Switch sounds to Opus for better quality per byte |
| **GPU texture formats** | PNG only | A texture-heavy feature appears | Add KTX2 with Basis Universal |
| **Cache busting** | Build script stamps `?v=<build>` onto the JS and wasm URLs | A bundler or hashed filenames get introduced | Switch to content-hashed filenames, which also allow long cache lifetimes |
| **Rust edition and toolchain** | Edition 2024, toolchain pinned to 1.99 in `rust-toolchain.toml` | Every few months | Bump the pin, run the determinism test on native and wasm, and check that the stored reference hash (in `crates/sim/tests/determinism.rs`) still matches |
