Verification tags: **[lune]** automated Lune tests · **[check]** StyLua + luau-lsp · **[rust]** cargo tests · **[studio]** manual Studio playtest.

## 1. Sparse world storage

- [x] 1.1 `Shared.World` v2: chunk value buffer (uniform / dense / unloaded), dense chunks with 2-bit kinds, sorted colour entries with a default colour, split pool; same public interface **[lune]**
- [x] 1.2 Edits: densify on write, colour entry insert/remove, 0.5 m splits and merges, water rule, listeners **[lune]**
- [x] 1.3 Chunk and region loading/unloading, `isLoaded`, unloaded reads as air **[lune]**
- [x] 1.4 Random comparison test against a simple dense reference world (thousands of random edits) **[lune]**
- [x] 1.5 Memory and speed benchmarks (Mesa, 2 km map, empty 2 km world); record in this design **[lune]**

## 2. Package version 2

- [x] 2.1 `Shared.MapPackage`: region encode/decode in the chunk encoding, overview decode, version checks **[lune]**
- [x] 2.2 Rust exporter v2: chunk encoding with default colours, overview image, header v2 **[rust]**
- [x] 2.3 `bigmap` generator (2 km: hills, lake, roads, towers, bridges) writing uniform chunks directly **[rust]**
- [x] 2.4 Regenerate the testbed and its summary; cross-check test (Rust export → Luau decode) **[lune]**

## 3. Mesher

- [x] 3.1 Skip uniform air chunks; only boundary faces for uniform solid chunks; solidity via `isSolid` **[lune]**

## 4. Protocol and server

- [x] 4.1 `CL_REGION_REQUEST`, `SV_REGION`, tick on `SV_BLOCKS`; remove `SV_CHANGE_LOG`; snapshot position scale from the map size **[lune]**
- [x] 4.2 `Match`: region snapshots with per-region versions and cache, injected compressor, request limits; no change log at join **[lune]**
- [x] 4.3 Server script: decode the package into the world, replicate only header and overview, zstd via EncodingService **[check]**

## 5. Client streaming

- [x] 5.1 `Session`: region requests nearest first within 200 m, unload beyond 264 m, spawn-area prefetch while dead, queued changes for loading regions, readiness gate within 32 m **[lune]**
- [x] 5.2 End-to-end harness on streamed regions; tests for late joiners, edits during loading, walking across a big map **[lune]**
- [x] 5.3 Renderer: build only chunks with loaded regions; rebuild border chunks when a neighbour region loads **[check]**
- [x] 5.4 Client startup: header and overview from `ReplicatedStorage.Map`, no full-map decode; F3 shows loaded regions and world memory **[check]**

## 6. Docs

- [x] 6.1 Decision log (D2 map size, N6 map delivery), README map commands, improvements **[check]**

## 7. Playtests (including the checks carried over from `pivot-to-roblox`)

- [ ] 7.1 Studio: join, walk, swim, dig, build, shoot on the testbed; two-player local server: kill and respawn **[studio]**
- [ ] 7.2 Studio: Mesa and the 2 km map: join time, region loading while sprinting, frame rate, memory, mesh count **[studio]**
