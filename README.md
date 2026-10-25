# WebSpades

A voxel FPS inspired by Ace of Spades 0.75 (build, dig, shoot), made as a **Roblox experience**. Blocks are 0.5 m, movement and weapons use AoS values in meters, and the server decides positions and hits. The client predicts your movement and the server compensates for lag.

## Documentation

| Document | What's in it |
|---|---|
| `openspec/specs/` | What the game must do: every requirement with testable scenarios ([OpenSpec](https://github.com/Fission-AI/OpenSpec)), kept in sync with what's built |
| [docs/architecture/](docs/architecture/README.md) | How it works and why: world and maps, networking, gameplay, rendering, client, workflow |
| [docs/decisions.md](docs/decisions.md) | Every decision in one line, what it replaced, and where it's specified |
| [docs/changes.md](docs/changes.md) | Every change so far: why, what, commits, and what's left to playtest |
| `openspec/changes/` | Open and planned changes with their proposals, designs and tasks (done ones in `archive/`) |
| [docs/improvements/](docs/improvements/README.md) | What to improve later, including the options compared for drawing more of the world |
| [docs/reference/](docs/reference/betterspades-vs-webspades.md) | How WebSpades compares with BetterSpades and AoS 0.75 |

## Layout

| Path | What |
|---|---|
| `src/shared` | Pure Luau rules shared by server and client: world, map package, movement (with AoS water and ledge grabs), raycasts, tools, grenades and craters, falling blocks, protocol, mesher, the authoritative match, the client session |
| `src/common` | Roblox helpers used by both sides (map loading, units) |
| `src/server` | Server script: remotes, 60 Hz loop, players, settings storage, game configuration |
| `src/client` | Client scripts: renderer (baked and editable chunk meshes), distant terrain, falling blocks, controls, camera, first-person models, characters, effects, HUD |
| `maps/` | Map packages (only the generated `testbed` is in git; generate `bigmap` locally) |
| `tests/` | Lune tests (run without Roblox) |
| `crates/tools` | Rust map tools: `.vxl` → `.wsmap`, Roblox map packages, the test map and the 2 km map |
| `crates/{sim,proto,client,server}` | The frozen Rust + WASM prototype (tag `rust-prototype`) |

## Tools

- [Roblox Studio](https://create.roblox.com/) and a Roblox account.
- Rojo, Lune, StyLua and luau-lsp. Install them with `rokit install` (see `rokit.toml`), or `cargo install rojo lune stylua` plus luau-lsp from its GitHub releases.
- Rust, for the map tools only.

## Play it in Studio

```bash
bash scripts/build.sh
```

1. Open `build/webspades.rbxl` in Roblox Studio.
2. In **Game Settings → Security**, turn on **Allow Mesh / Image APIs**. The world is drawn with editable meshes; without this setting nothing renders. For a published game, Roblox only allows it when the owner is 13+ and ID-verified.
3. Optional: turn on **Enable Studio Access to API Services** so settings save.
4. Press **Play**. For two players, use **Test → Clients and Servers → 2 Players**.

Live editing: run `rojo serve` and connect with the Rojo Studio plugin. Live sync changes the open place, not `build/webspades.rbxl`: save the place (or run `scripts/build.sh` again) before opening it without Rojo.

Frame rate: Roblox caps it at 60 by default. Players raise it in Roblox's own menu (Esc → Settings → Maximum Frame Rate: 120, 144 or 240 on Windows); games can't change it.

Default keys (AoS):

| Action | Key |
|---|---|
| Move | W A S D |
| Jump | Space |
| Crouch | Ctrl |
| Sprint | Shift |
| Sneak | V |
| Grab ledge | C |
| Tools | 1 spade · 2 blocks · 3 gun · 4 grenades · mouse wheel |
| Primary | Left click: fire / 1 m spade hit / place / throw |
| Secondary | Right click: aim / carve 0.5 m |
| 0.5 m block | Alt (or Shift) while placing |
| Reload | R |
| Pick colour | E |
| Palette | arrow keys |
| Team / weapon | `,` / `.` |
| Game menu | F1 or ☰ (god mode, third person, sensitivity, field of view, key bindings) |
| Third person | F5 |
| Debug overlay | F3 |
| God mode / war mode | G / H (Studio and developer accounts; war mode makes every bullet explode) |

## Checks

```bash
bash scripts/test.sh
```

```bash
bash scripts/check.sh
```

```bash
cargo test -p webspades-tools
```

- `test.sh` runs the Lune tests: shared rules, plus end-to-end matches with simulated clients.
- `check.sh` checks formatting and types against the Roblox API.
- The `cargo` command runs the map tool tests.

## Maps

```bash
cargo run --release -p webspades-tools -- export-roblox path/to/map.vxl maps/mymap
```

Then set `map = "mymap"` in `src/server/GameConfig.luau`. Only bundle maps you have the rights to; `maps/*` other than `testbed` is ignored by git.

```bash
cargo run --release -p webspades-tools -- testbed maps/testbed --summary tests/fixtures/testbed-summary.json
```

That regenerates the CC0 test map with its walls, lake, quay, tower and stairs.

```bash
cargo run --release -p webspades-tools -- bigmap maps/bigmap
```

That generates the CC0 2 km map (2048 m × 2048 m × 64 m) for big-map tests: hills, lakes, a road grid with bridges and towers. Set `map = "bigmap"` to play it. It is not in git because it is 5 MB of text; it takes about a second to generate.

Map packages are version 2 (see the `support-large-maps` change). Packages exported before that must be exported again. The server keeps the package and sends players the regions around them as they move.
