Verification tags: **[lune]** automated Lune tests · **[check]** StyLua + luau-lsp type check · **[rust]** cargo tests · **[studio]** manual Studio playtest.

## 1. Repository and tooling

- [x] 1.1 Tag the last Rust commit `rust-prototype`; mark `crates/{proto,client,server}` as frozen in the README **[check]**
- [x] 1.2 Add the Rojo project (`default.project.json`), `src/{shared,server,client}`, `.luaurc`, `stylua.toml`, `rokit.toml` with tool versions, `.gitignore` for build output **[check]**
- [x] 1.3 Add scripts: `build` (rojo build → `build/webspades.rbxl`), `test` (lune), `check` (stylua --check + luau-lsp analyze with Roblox definitions and a Rojo sourcemap) **[check]**
- [x] 1.4 Lune test runner: discovers `tests/**/*.spec.luau`, small assertion helpers, non-zero exit on failure **[lune]**

## 2. Shared modules (pure Luau)

- [x] 2.1 `Shared.Coords` and `Shared.Block`: block/cell coordinates, colours, dirt colour by depth **[lune]**
- [x] 2.2 `Shared.World`: dense 1 m cells + split-cell pool, get/set at 0.5 m, water rule, floor, change log, memory test for the budget **[lune]**
- [x] 2.3 `Shared.MapPackage`: header + region decoder with an injected decompressor; region encoder for tests **[lune]**
- [x] 2.4 `Shared.Movement`: port of the prototype's movement with its tests and the golden determinism hash **[lune]**
- [x] 2.5 `Shared.Ray`: block traversal, ray vs box, hit zones, view direction, with tests **[lune]**
- [x] 2.6 `Shared.Building` and `Shared.Tools`: aligned cubes, overlap, weapon table, tool state machine, pellets, with tests **[lune]**
- [x] 2.7 `Shared.Protocol`: buffer encoding for input frames, states and events, size limits, round-trip tests **[lune]**

## 3. Map tools (Rust)

- [x] 3.1 `webspades-tools export-roblox <map> <out-dir>`: header JSON + Base64(zstd) regions with content size, split above 200 000 characters **[rust]**
- [x] 3.2 Generate a small test map package and bundle it (`maps/testbed`); keep unlicensed imported maps out of git **[rust]**
- [x] 3.3 Cross-check: a Lune test decodes the exported test package and compares cell counts and a few known blocks with values written by the exporter **[lune]**

## 4. Server

- [x] 4.1 Game configuration module; map choice with test-map fallback; copy the package to `ReplicatedStorage.Map` **[check]**
- [x] 4.2 Remotes (`Input`, `State`, `Event`), message dispatch, malformed-message counter and kick **[check]**
- [x] 4.3 Players: join (no avatar), teams, life cycle, respawn, spawn protection, world-ready gate, change log on join **[check]**
- [x] 4.4 Fixed-tick loop: input queues with redundancy handling, movement, history, tool actions, block damage fade, 30 Hz state sends with fog-of-war culling and the 900-byte split **[check]**
- [x] 4.5 Combat port: guns with lag compensation, spade, building, colour pick, kills and kill feed events **[check]**

## 5. Client

- [x] 5.1 Map loading screen: decode regions over several frames, apply the change log, report world ready **[check]**
- [x] 5.2 Chunk mesher → EditableMesh MeshParts, 20 000-triangle splitting, nearest-first rebuild queue with a per-frame budget, water mesh **[check]**
- [x] 5.3 Input bindings (AoS defaults, Ctrl crouch), mouse lock, scripted first-person camera **[check]**
- [x] 5.4 Prediction and reconciliation with replay; remote player interpolation **[check]**
- [x] 5.5 HUD port (health, ammo, tools, palette, kill feed, respawn, team and weapon choice, damage flash, tracers) **[check]**
- [x] 5.6 Settings saved per account (DataStore via the server), defaults on failure **[check]**

## 6. Docs and playtests

- [x] 6.1 Update `docs/decisions.md`, `README.md` and `docs/improvements/` for the pivot **[check]**
- [ ] 6.2 Studio playtest: join, load the test map, walk, swim, dig, build, shoot; two-player local server: kill and respawn **[studio]** — carried over to `support-large-maps` (task 7.x)
- [ ] 6.3 Studio performance check with an imported classic map: frame rate, memory, mesh count **[studio]** — carried over to `support-large-maps` (task 7.x)
