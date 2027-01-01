# Workflow

How to build, run, test and change the game, and how the numbers in these docs were measured. Spec: `dev/build`. Decisions: P3, P7.

## Tools

- **Toolchain:** Roblox Studio, plus Rojo, Lune, StyLua and luau-lsp. Install them with `rokit install` (versions in `rokit.toml`). Rust is needed for the map tools only.
- **StyLua needs its Luau feature.** A `cargo install stylua` without it rejects `stylua.toml` (`syntax = "Luau"`) and `scripts/check.sh` stops at formatting. Install it with `cargo install stylua --features luau --locked`, or use rokit's release build.

## Building and running in Studio

| Way | When | Note |
|---|---|---|
| `bash scripts/build.sh`, then open `build/webspades.rbxl` | a fresh place | Builds the place from the files |
| `rojo build test.project.json --output build/webspades-test.rbxl` | measuring a phone | The same game plus a stats panel that is always on (`src/testbuild`). Never publish it over the public game |
| `rojo serve` plus the Rojo plugin's **Connect** | day-to-day | Syncs every file change into the open place at once |

- **The place file goes stale.** Live sync changes the open place, not `build/webspades.rbxl`. Opening that file later without Rojo shows whatever was last built or saved: on 2026-10-25 a day of changes seemed to vanish that way. Save the place after syncing, or rebuild, or reconnect Rojo.
- **A running playtest keeps its scripts.** Stop and press Play again after syncing.
- **Settings the world needs:**
  - Game Settings → Security → **Allow Mesh / Image APIs**, or nothing renders;
  - **Enable Studio Access to API Services**, so settings save (optional).
- **Studio playtests start in god mode** (G toggles it, H toggles war mode).
- **Keep the Studio window visible** while playtesting. The client's frame runs in `BindToRenderStep`, so a minimized or hidden window doesn't advance it.

## Tests and checks

| Command | What it checks |
|---|---|
| `bash scripts/test.sh [filter]` | Lune tests of the shared Luau (170 cases) |
| `bash scripts/check.sh` | StyLua formatting and luau-lsp types against the Roblox API definitions |
| `cargo test -p webspades-tools` | The Rust map tools (import, packages, test map, 2 km map) |

What the Lune tests cover (`tests/*.spec.luau`):
- **world, map package, streaming:** storage, regions, block changes against snapshots;
- **movement:** AoS values, step-ups, wading, ledge grabs, the golden determinism hash;
- **tools, combat, collapse:** weapons, the spade, building, craters, falling groups;
- **mesher, top surface, view plan:** faces, shading, lossless merging checked at thousands of points, boxes, ranking;
- **protocol:** every message round-trips;
- **match:** end-to-end matches with `tests/lib/harness.luau`. A real `Match` and simulated `Session` clients exchange the real encoded messages with latency and optional loss: spawning, prediction without corrections, shooting, the spade, building, grenades, god and war mode, fog of war, team changes, drawing between ticks.

Benchmarks and experiments (`lune run tests/bench/<name> maps/<map>`; Mesa and the 2 km map must be generated or imported locally):

| Bench | Measures |
|---|---|
| `mesh` | Meshing time for chunks around a map's centre |
| `view` | Triangles the whole view needs, before and after merging |
| `merge_experiment` | Quads per view ring, with lossless merging, flat shading, fewer colour bits (and, temporarily, colours ignored, for the options document) |
| `far_terrain` | How many boxes distant terrain needs |
| `collapse` | Support checks after a crater, a tower cut and a bridge cut |

## Measuring in Studio

Many numbers in these docs come from probes run inside Studio through the Studio MCP server (enabled in Studio's Assistant panel). It runs Luau in the edit, server or client data model of the open place:
- **Editable-mesh budget:** fill fixed-size meshes of 2 000 triangles until Roblox refuses. Disable the game's client script first (`StarterPlayer.StarterPlayerScripts.Client.Main.Enabled = false`), since the running renderer fills the budget. Re-enable it afterwards.
- **Bake costs and frame time:** time the API calls and sample `Heartbeat` deltas.
- **Is a part drawn?** Scripts can't see the picture, but `Stats.SceneTriangleCount` counts the triangles drawn each frame, one frame late. Adding or removing a part and sampling it per frame showed that baked parts are drawn a frame late, the cause of the chunk flicker. Hide other geometry and keep the camera still, or move the test parts with the camera, or the numbers mean nothing.
- **Memory and disk:** `Stats:GetTotalMemoryUsageMb()`, and baked content's session storage in `%LOCALAPPDATA%\Roblox\rbx-storage-sc\<process id>`.
- **Screenshots:** the MCP server only captures in edit mode, so in-play visuals need a human eye.

Probes should create and destroy their own instances and leave the player's game as it was.

## Specs and changes (OpenSpec)

Behaviour is specified before it's built (`openspec/config.yaml` holds the project's rules: SI units, a testable scenario per requirement, Roblox APIs named in designs, small tasks tagged with how they're verified).
1. **Propose** a change in `openspec/changes/<name>/`: `proposal.md` (why and what), `design.md` (how, measurements, alternatives, risks), `tasks.md` (each tagged **[lune]**, **[check]**, **[rust]** or **[studio]**), and delta specs (ADDED / MODIFIED / REMOVED requirements) under `specs/`.
2. **Apply:** implement the tasks, keeping the delta specs true to what was built, and commit.
3. **Sync:** merge the deltas into `openspec/specs/`, so the main specs describe the game as it is. Every implemented change up to 2026-10-25 is synced.
4. **Playtest** the **[studio]** tasks.
5. **Archive** once those pass: `openspec archive <name> --skip-specs`. `--skip-specs` is needed because the deltas are already in the main specs, and applying them again would fail.

`openspec validate --specs --strict` checks the main specs, and `openspec validate <change> --strict` a change. Requirement text must stay under 500 characters: put details in scenarios or split the requirement.

## Documentation map

| Document | Keep it current when… |
|---|---|
| `openspec/specs/` | a change is implemented (sync) |
| [../decisions.md](../decisions.md) | a decision is made or replaced (⛔ marks superseded ones) |
| [../changes.md](../changes.md) | a change is proposed, built, synced or archived |
| `docs/architecture/` | how something works changes |
| [../improvements/](../improvements/README.md) | something is left for later (delete the entry when done) |
| `README.md` | keys, commands or layout change |

## Publishing checklist

- **Mesh APIs:** the owner is 13+ and ID-verified, and **Allow Mesh / Image APIs** is on, or no world renders.
- **Settings storage:** API services are on for the DataStore.
- **Maps:** every bundled map is ours to ship (`GameConfig.map`).
- **God mode on live servers:** `GameConfig.developers` lists only real developer accounts. `godModeInStudio` only affects Studio.
- **Server size:** set in the experience settings (32 default, at most 64).
- **Two players:** check with a two-player local server first (Test → Clients and Servers).
