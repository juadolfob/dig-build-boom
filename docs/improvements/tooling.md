# Tooling, CI and testing

- **CI has never run**, because the repository has no GitHub remote yet. Push it, and check that `.github/workflows/ci.yml` passes on Linux, Windows, macOS and wasm.
- **Line endings.** Git warns about converting line endings on Windows. Add a `.gitattributes` file (`* text=auto eol=lf`) so files are identical on every OS.
- **Changing the movement reference hash.** The determinism test (`crates/sim/tests/determinism.rs`) compares against a stored hash. Only update that hash when movement rules change on purpose. Write this down in a CONTRIBUTING file, and say so in the commit that changes it.
- **Web build.** Scripts in `scripts/` build and serve `dist/`. A Rust `xtask` crate would turn this into one cross-platform command (`cargo xtask web`) and could run `wasm-opt` for a smaller download.
- **Download size.** The browser client includes egui and wgpu. Measure the download and try `wasm-opt -Oz`, `opt-level = "z"` for the web build, and `lto = "fat"`.
- **A real test map in the repository.** Tests currently build synthetic maps. Add one small, permissively licensed real `.vxl` (for example an MIT-licensed Hallway C map) for an end-to-end import test.
- **Browser tests.** The wasm tests only run in Node. Running them in a headless browser (`wasm-bindgen-test` with `run_in_browser`) would also cover the WebSocket, map cache and settings storage code.
- **Benchmarks.** Add `criterion` benchmarks for meshing, importing and map loading, so slowdowns show up.
